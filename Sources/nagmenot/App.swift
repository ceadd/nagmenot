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
                .frame(minWidth: 520, minHeight: 360)
                .onAppear {
                    appDelegate.attach { [list] urls in list.add(urls) }
                    appDelegate.onQuit = { [updater] in updater.installOnQuitIfReady() }
                    updater.checkOnLaunch()
                    ScreenshotMode.run(list: list, openWindow: openWindow)
                }
        }
        .defaultSize(width: 640, height: 600)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About NagMeNot") { openWindow(id: "about") }
                Button("Check for Updates…") { Task { await updater.check(userInitiated: true) } }
            }
            CommandGroup(replacing: .newItem) {}
        }

        Window("About NagMeNot", id: "about") {
            AboutView()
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

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { onQuit?() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Apps dropped on the Dock icon or opened with "Open With → NagMeNot".
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter { $0.isFileURL }
        if let handler { handler(files) } else { pending += files }
    }

    func attach(_ handler: @escaping ([URL]) -> Void) {
        self.handler = handler
        if !pending.isEmpty { handler(pending); pending = [] }
    }
}
