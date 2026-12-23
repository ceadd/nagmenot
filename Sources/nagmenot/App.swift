import SwiftUI
import NagMeNotCore

@main
struct NagMeNotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var list = ItemList()
    @StateObject private var updater = UpdateManager()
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
                .frame(width: 560, height: 480)
                .onAppear {
                    appDelegate.attach { [list, openWindow] urls in
                        list.add(urls)
                        openWindow(id: "main")   // in case only the About window is open
                    }
                    appDelegate.list = list
                    appDelegate.onQuit = { [updater] in updater.installOnQuitIfReady() }
                    updater.checkOnLaunch()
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
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var handler: (([URL]) -> Void)?
    private var pending: [URL] = []
    var onQuit: (() -> Void)?
    weak var list: ItemList?

    /// Closing the window or quitting finishes the apps still waiting instead of silently skipping them.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let list, list.isBusy else { return .terminateNow }
            Task {
                await list.waitUntilIdle()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { onQuit?() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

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
        let files = descriptors.compactMap(\.fileURLValue).filter(\.isFileURL)
        if let handler { handler(files) } else { pending += files }
    }

    func attach(_ handler: @escaping ([URL]) -> Void) {
        self.handler = handler
        if !pending.isEmpty { handler(pending); pending = [] }
    }
}
