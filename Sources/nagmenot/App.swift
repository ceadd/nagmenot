import SwiftUI
import NagMeNotCore

@main
struct NagMeNotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var list = AppDelegate.list
    @StateObject private var updater = AppDelegate.updater
    @Environment(\.openWindow) private var openWindow

    init() {
        // When launched outside a .app bundle (swift run), still behave like a normal app.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("NagMeNot", id: "main") {
            ContentView()
                .environmentObject(list)
                .environmentObject(updater)
                .environmentObject(appDelegate)
                .frame(width: 560, height: 480)
                .onAppear {
                    appDelegate.windowAppeared(isMain: true) { [openWindow] in openWindow(id: "main") }
                    ScreenshotMode.run(list: list, openWindow: openWindow)
                }
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About NagMeNot") { openWindow(id: "about") }
                Button("Check for Updates…") { Task { await updater.check(userInitiated: true) } }
                    .disabled(updater.isBusy)
            }
            CommandGroup(replacing: .newItem) {}
        }

        Window("About NagMeNot", id: "about") {
            AboutView()
                .environmentObject(list)
                .environmentObject(updater)
                .onAppear {
                    appDelegate.windowAppeared(isMain: false) { [openWindow] in openWindow(id: "main") }
                }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

/// Owns the app's state, so nothing depends on which window happens to open: macOS can bring
/// the app back with only the About window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    static let list = ItemList()
    static let updater = UpdateManager()

    /// True once the user has quit while apps are still waiting.
    @Published private(set) var isFinishing = false
    private var skipWaiting = false
    private var showMainWindow: (() -> Void)?

    // MARK: Windows

    /// Called by each window as it appears. If the first one isn't the main window, brings that up too.
    func windowAppeared(isMain: Bool, showMain: @escaping () -> Void) {
        let isFirst = showMainWindow == nil
        showMainWindow = showMain
        if isFirst, !isMain { showMain() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) { Self.updater.checkOnLaunch() }

    // MARK: Quitting

    /// Closing the window or quitting finishes the apps still waiting instead of silently skipping
    /// them. The app stays fully usable meanwhile, so a stuck app can be stopped, and stays open if
    /// something went wrong that the user hasn't seen.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !skipWaiting, Self.list.isBusy else { return .terminateNow }
        if Self.isSystemShuttingDown { return finishBriefly(sender) }
        if isFinishing { showMainWindow?() } else { finishThenQuit() }
        return .terminateCancel
    }

    func quitNow() {
        skipWaiting = true
        NSApp.terminate(nil)
    }

    private func finishThenQuit() {
        isFinishing = true
        Task {
            // Most apps take a moment, so only bring a closed window back if this drags on.
            try? await Task.sleep(nanoseconds: 700_000_000)
            if isFinishing { showMainWindow?() }
        }
        Task {
            let allWell = await Self.list.finishPending()
            isFinishing = false
            if allWell { NSApp.terminate(nil) } else { showMainWindow?() }
        }
    }

    /// A logout or restart can't be held up by a stuck app or an unanswered password prompt.
    private func finishBriefly(_ sender: NSApplication) -> NSApplication.TerminateReply {
        var replied = false
        func reply() {
            guard !replied else { return }
            replied = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        Task { await Self.list.waitUntilIdle(); reply() }
        Task { try? await Task.sleep(nanoseconds: 10_000_000_000); reply() }
        return .terminateLater
    }

    /// macOS gives a reason when it, rather than the user, asks the app to quit.
    private static var isSystemShuttingDown: Bool {
        NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }

    func applicationWillTerminate(_ notification: Notification) { Self.updater.installOnQuitIfReady() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // MARK: Opening apps

    /// Apps dropped on the Dock icon or opened with "Open With → NagMeNot". These arrive as
    /// "open documents" Apple Events. SwiftUI's own handling drops some of them on a cold launch
    /// (macOS splits a multi-file open into several events), so take the events directly.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleOpenDocuments(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
    }

    @objc private func handleOpenDocuments(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let direct = event.paramDescriptor(forKeyword: keyDirectObject) else { return }
        let descriptors = direct.numberOfItems > 0
            ? (1...direct.numberOfItems).compactMap { direct.atIndex($0) }
            : [direct]
        Self.list.add(descriptors.compactMap(\.fileURLValue).filter(\.isFileURL))
        showMainWindow?()   // in case only the About window is open
    }
}
