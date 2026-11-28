import Foundation

/// "1.0.3" / "v1.0.3", compared numerically part by part.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    public let parts: [Int]

    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        let parts = s.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        self.parts = parts.compactMap { $0 }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    private func padded(_ n: Int) -> [Int] { parts + Array(repeating: 0, count: max(0, n - parts.count)) }

    public static func == (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.parts.count, b.parts.count); return a.padded(n) == b.padded(n)
    }
    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.parts.count, b.parts.count); return a.padded(n).lexicographicallyPrecedes(b.padded(n))
    }
}

public struct ReleaseInfo: Sendable, Equatable {
    public var version: AppVersion
    public var zipURL: URL
    public var pageURL: URL
    public var notes: String
}

public struct UpdateError: Error, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum UpdateChecker {
    public static let assetName = "NagMeNot.zip"
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/ceadd/nagmenot/releases/latest")!

    /// NAGMENOT_UPDATE_FEED lets tests point at a local JSON file instead of GitHub.
    public static var feedURL: URL {
        ProcessInfo.processInfo.environment["NAGMENOT_UPDATE_FEED"].flatMap(URL.init(string:)) ?? latestReleaseURL
    }

    public static func fetchLatest(from url: URL = feedURL) async throws -> ReleaseInfo {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("NagMeNot-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw UpdateError("GitHub answered with status \(http.statusCode).")
        }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> ReleaseInfo {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Release: Decodable {
            let tag_name: String; let html_url: URL; let body: String?
            let draft: Bool?; let prerelease: Bool?; let assets: [Asset]
        }
        let r = try JSONDecoder().decode(Release.self, from: data)
        guard r.draft != true, r.prerelease != true, let version = AppVersion(r.tag_name) else {
            throw UpdateError("The latest release isn't a normal version (\(r.tag_name)).")
        }
        guard let zip = r.assets.first(where: { $0.name == assetName }) else {
            throw UpdateError("The latest release has no \(assetName) to download.")
        }
        return ReleaseInfo(version: version, zipURL: zip.browser_download_url, pageURL: r.html_url, notes: r.body ?? "")
    }
}

public enum UpdateInstaller {
    static let workPrefix = "nagmenot-update-"

    /// Where the swap helper writes what it did, for troubleshooting.
    public static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/NagMeNot-update.log")
    }

    /// nil when the app at `target` can be replaced in place, otherwise a reason to show the user.
    public static func cannotReplaceReason(_ target: URL) -> String? {
        let path = target.path
        if path.contains("/AppTranslocation/") {
            return "Move NagMeNot to your Applications folder to turn on automatic updates."
        }
        if path.hasPrefix("/Volumes/") {
            return "NagMeNot is running from a disk image. Copy it to Applications to turn on automatic updates."
        }
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path),
              fm.isWritableFile(atPath: target.path) else {
            return "NagMeNot can't write to \(target.deletingLastPathComponent().path), so it can't update itself there."
        }
        return nil
    }

    /// Downloads and unpacks the release, checks it really is NagMeNot at the expected
    /// version, and runs `xattr -cr` on it. Returns the staged .app, ready to swap in.
    public static func stage(_ release: ReleaseInfo, bundleID: String) async throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("\(workPrefix)\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)

        let (downloaded, response) = try await URLSession.shared.download(from: release.zipURL)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw UpdateError("Download failed (status \(http.statusCode)).")
        }
        let zip = work.appendingPathComponent(UpdateChecker.assetName)
        try fm.moveItem(at: downloaded, to: zip)

        let unzipDir = work.appendingPathComponent("unzipped")
        try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        guard try run("/usr/bin/ditto", ["-x", "-k", zip.path, unzipDir.path]) == 0 else {
            throw UpdateError("The downloaded update couldn't be unzipped.")
        }
        guard let app = try fm.contentsOfDirectory(at: unzipDir, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError("The download didn't contain the app.")
        }
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleID,
              let v = (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init),
              v == release.version else {
            throw UpdateError("The download doesn't look like NagMeNot \(release.version), so it wasn't installed.")
        }
        // Same as running `xattr -cr` on it: removes the "downloaded from the internet" warning.
        _ = try run("/usr/bin/xattr", ["-cr", app.path])
        guard try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
            throw UpdateError("The downloaded app is damaged (signature check failed).")
        }
        return app
    }

    /// The helper. Arguments: pid staged target relaunch quitTimeoutTicks log.
    /// Waits for the old app to quit (forcing it if it hangs), swaps the new app in with a
    /// backup to roll back to, runs `xattr -cr` on the result, and reopens it.
    static let swapScript = #"""
    pid="$1"; staged="$2"; target="$3"; relaunch="$4"; ticks="$5"; log="$6"
    exec >>"$log" 2>&1
    echo "$(date '+%Y-%m-%d %H:%M:%S') update: pid=$pid target=$target"
    alive() { [ "$pid" -gt 0 ] && kill -0 "$pid" 2>/dev/null; }
    waitgone() { n=0; while alive && [ $n -lt "$1" ]; do sleep 0.2; n=$((n+1)); done; }
    reopen() {
      [ "$relaunch" = 1 ] || return 0
      n=0
      until /usr/bin/open "$target"; do
        n=$((n+1)); [ $n -ge 5 ] && { echo "couldn't reopen"; return 1; }
        sleep 1
      done
    }
    waitgone "$ticks"
    if alive; then echo "still running, sending TERM"; kill -TERM "$pid" 2>/dev/null; waitgone 25; fi
    if alive; then echo "still running, sending KILL"; kill -KILL "$pid" 2>/dev/null; waitgone 25; fi
    if alive; then echo "old app won't quit, giving up"; exit 1; fi

    if [ ! -d "$staged" ]; then echo "nothing staged at $staged"; reopen; exit 1; fi
    backup="$target.old-$$"
    if ! mv "$target" "$backup"; then echo "couldn't move the old app aside"; reopen; exit 1; fi
    if ! mv "$staged" "$target"; then
      echo "couldn't move the new app in, rolling back"
      mv "$backup" "$target"; reopen; exit 1
    fi
    rm -rf "$backup"
    /usr/bin/xattr -cr "$target"
    work="$(dirname "$(dirname "$staged")")"
    case "$(basename "$work")" in nagmenot-update-*) rm -rf "$work" ;; esac
    echo "installed"
    reopen
    exit 0
    """#

    /// Starts the helper in its own session so it outlives this app, and returns its pid.
    /// - Parameter quitTimeout: seconds to wait for `waitForPID` to quit before forcing it.
    @discardableResult
    public static func launchSwap(staged: URL, target: URL, waitForPID: Int32, relaunch: Bool,
                                  quitTimeout: Double = 15) throws -> pid_t {
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ticks = max(1, Int(quitTimeout / 0.2))
        let args = ["/bin/sh", "-c", swapScript, "nagmenot-update", String(waitForPID), staged.path, target.path,
                    relaunch ? "1" : "0", String(ticks), logURL.path]

        var attr = posix_spawnattr_t(bitPattern: 0)
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // New session: not tied to this app's process group or terminal. Close every other fd.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        var actions = posix_spawn_file_actions_t(bitPattern: 0)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for fd: Int32 in [0, 1, 2] {
            posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
        }

        let cArgs = args.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, "/bin/sh", &actions, &attr, cArgs, environ)
        guard rc == 0 else { throw UpdateError("Couldn't start the installer (error \(rc)).") }
        return pid
    }

    @discardableResult
    static func run(_ exe: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }
}
