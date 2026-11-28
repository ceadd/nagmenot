import AppKit
import SwiftUI
import NagMeNotCore

/// Developer tool for the README images: `scripts/screenshots.sh` launches the app with
/// NAGMENOT_SCREENSHOTS=<dir> and NAGMENOT_DEMO_FILES=<a:b:c>. The app photographs its own
/// windows (no Screen Recording permission needed) and quits. Inactive otherwise.
@MainActor
enum ScreenshotMode {
    static var outputDir: URL? {
        ProcessInfo.processInfo.environment["NAGMENOT_SCREENSHOTS"].map { URL(fileURLWithPath: $0) }
    }

    static func run(list: ItemList, openWindow: OpenWindowAction) {
        guard let dir = outputDir else { return }
        let files = (ProcessInfo.processInfo.environment["NAGMENOT_DEMO_FILES"] ?? "")
            .split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        Task { @MainActor in
            NSApp.appearance = NSAppearance(named: .aqua)
            await pause(1.5)
            snap(title: "NagMeNot", to: dir.appendingPathComponent("main-empty.png"))

            list.add(files)
            for _ in 0..<100 where list.isBusy { await pause(0.1) }
            await pause(0.8)
            snap(title: "NagMeNot", to: dir.appendingPathComponent("main-working.png"))

            openWindow(id: "about")
            await pause(1.5)
            snap(title: "About NagMeNot", to: dir.appendingPathComponent("about.png"))
            NSApp.terminate(nil)
        }
    }

    private static func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private static func snap(title: String, to url: URL) {
        guard let window = NSApp.windows.first(where: { $0.title == title }) else {
            print("screenshot: no window \(title); have \(NSApp.windows.map(\.title))"); return
        }
        // The frame view includes the title bar, not just the content.
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("screenshot: \(url.lastPathComponent)")
    }
}
