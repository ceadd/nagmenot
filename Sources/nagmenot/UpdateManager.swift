import AppKit
import NagMeNotCore

/// Checks GitHub for new releases once a day, downloads them in the background, and installs
/// on restart (or when the app quits). The new version has `xattr -crs` run on it, so it never nags.
@MainActor
final class UpdateManager: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate                    // only shown after "Check for Updates…"
        case downloading(AppVersion)
        case ready(AppVersion)           // downloaded, installs on restart/quit
        case unavailable(String)         // can't self-update from this location
        case failed(String)
    }

    static let lastCheckKey = "lastUpdateCheck"

    @Published private(set) var state: State = .idle
    private var staged: URL?
    private let env = ProcessInfo.processInfo.environment

    var currentVersion: AppVersion? {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
    }
    private var bundleID: String? { Bundle.main.bundleIdentifier }
    private var isRealAppBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" && bundleID != nil }

    /// Called once at launch: checks at most once a day.
    func checkOnLaunch() {
        guard isRealAppBundle, ScreenshotMode.outputDir == nil else { return }
        if let reason = UpdateInstaller.takeFailureReport() {
            state = .failed("The last update didn't install. \(reason) Details: ~/Library/Logs/NagMeNot-update.log")
            return
        }
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        let forced = env["NAGMENOT_UPDATE_FEED"] != nil
        guard forced || Date().timeIntervalSince1970 - last > 24 * 3600 else { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        guard isRealAppBundle, let current = currentVersion else {
            state = .failed("Updates only work in the installed app."); return
        }
        switch state { case .checking, .downloading, .ready: return; default: break }
        state = .checking
        do {
            let release = try await UpdateChecker.fetchLatest()
            guard current < release.version else {
                markChecked()
                state = userInitiated ? .upToDate : .idle; return
            }
            releasePage = release.pageURL
            if let reason = UpdateInstaller.cannotReplaceReason(Bundle.main.bundleURL) {
                markChecked()
                state = .unavailable("NagMeNot \(release.version) is available. \(reason)"); return
            }
            await download(release)
        } catch {
            state = userInitiated ? .failed("Couldn't check for updates: \(error.localizedDescription)") : .idle
        }
    }

    private func download(_ release: ReleaseInfo) async {
        guard let bundleID else { return }
        state = .downloading(release.version)
        do {
            staged = try await UpdateInstaller.stage(release, bundleID: bundleID)
            markChecked()
            state = .ready(release.version)
            if env["NAGMENOT_UPDATE_AUTORESTART"] == "1" { restartNow() }   // end-to-end test hook
        } catch {
            if !UpdateInstaller.shouldRetrySoon(after: error) { markChecked() }
            state = .failed("Couldn't download NagMeNot \(release.version): \(error.localizedDescription)")
        }
    }

    /// The page of the newest release, for when it can't be installed automatically.
    private(set) var releasePage: URL?

    private func markChecked() { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey) }

    /// True while a check or download is under way.
    var isBusy: Bool {
        switch state { case .checking, .downloading: return true; default: return false }
    }

    func dismiss() {
        switch state { case .upToDate, .failed, .unavailable: state = .idle; default: break }
    }

    /// Swaps in the new version and reopens it. This always ends the app: the helper is
    /// waiting for this process to exit, and forces it after 15 seconds if something hangs.
    func restartNow() {
        guard install(relaunch: true) else { return }
        NSApp.terminate(nil)
        exit(0)   // Only reached if quitting was cancelled.
    }

    /// Called when the app quits: installs a downloaded update without reopening.
    func installOnQuitIfReady() { _ = install(relaunch: false) }

    private func install(relaunch: Bool) -> Bool {
        guard case .ready = state, let staged else { return false }
        do {
            try UpdateInstaller.launchSwap(staged: staged, target: Bundle.main.bundleURL,
                                           waitForPID: ProcessInfo.processInfo.processIdentifier, relaunch: relaunch)
            self.staged = nil
            state = .idle
            return true
        } catch {
            state = .failed("Couldn't install the update: \(error.localizedDescription)")
            return false
        }
    }

    var statusText: String {
        switch state {
        case .idle: return currentVersion.map { "You have version \($0)." } ?? ""
        case .checking: return "Checking for updates…"
        case .upToDate: return "You're up to date (version \(currentVersion?.description ?? "?"))."
        case .downloading(let v): return "Downloading version \(v)…"
        case .ready(let v): return "Version \(v) is ready. It installs when you restart NagMeNot."
        case .unavailable(let msg), .failed(let msg): return msg
        }
    }
}
