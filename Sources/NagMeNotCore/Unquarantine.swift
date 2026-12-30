import Foundation

public enum UnquarantineResult: Equatable, Sendable {
    /// The quarantine flag was removed from the app and everything in it.
    case cleared
    /// The dropped item isn't an .app bundle, so nothing was done.
    case notAnApp
    /// The admin password prompt was cancelled.
    case cancelled
    /// macOS privacy protection (App Management) blocked the change, even for an admin.
    case notPermitted
    /// The user's account can't write to the app; an admin password is needed.
    case permissionDenied
    /// The app is on a disk that can't be written to, usually the disk image it came in.
    case readOnlyDisk
    /// A file in the app (named here) is locked in Finder.
    case locked(String)
    /// The user stopped it before it finished.
    case stopped
    case failed(String)

    /// Something went wrong that the user should hear about.
    public var isProblem: Bool {
        switch self {
        case .cleared, .notAnApp, .cancelled, .stopped: return false
        case .notPermitted, .permissionDenied, .readOnlyDisk, .locked, .failed: return true
        }
    }
}

/// Removes the quarantine flag from an app so macOS stops showing the "can't verify" warning.
public enum Unquarantine {
    static let xattr = "/usr/bin/xattr"
    static let find = "/usr/bin/find"
    static let flag = "com.apple.quarantine"
    /// What follows the app's path in the `find` command. Only files that carry the flag are touched:
    /// clearing every attribute (`xattr -cr`) also deletes the signatures of scripts inside the app,
    /// and `xattr -dr` fails on read-only files that don't have the flag. Neither `find` nor
    /// `xattr -s` follows links, so files outside the app are left alone.
    static let clearArguments = ["-xattrname", flag, "-exec", xattr, "-ds", flag, "{}", "+"]
    static let osascript = "/usr/bin/osascript"

    /// True for a directory whose name ends in `.app` and that's laid out like an app: `Contents`
    /// for Mac apps, `Wrapper` for iPhone and iPad apps, `Info.plist` for simulator apps.
    public static func isAppBundle(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return false }
        var isDir: ObjCBool = false
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return false }
        // Can't look inside without a password: take its word for it.
        guard fm.isExecutableFile(atPath: url.path) else { return true }
        return ["Contents", "Wrapper", "Info.plist"].contains { fm.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    /// Clears the app's quarantine flag. If the user's account can't write to it and
    /// `allowAdminPrompt` is true, retries through the standard macOS administrator prompt.
    public static func clear(_ app: URL, allowAdminPrompt: Bool = true) async -> UnquarantineResult {
        // Work on the real app, and check that rather than the link: a link can be called
        // "X.app" and point at any folder.
        let app = app.resolvingSymlinksInPath()
        guard isAppBundle(app) else { return .notAnApp }
        let first = await run(find, [app.path] + clearArguments)
        let result = explain(classify(status: first.status, stderr: first.stderr), app)
        guard result == .permissionDenied, allowAdminPrompt, !Task.isCancelled else { return result }

        // The path is passed as an argument and quoted by AppleScript, never spliced into the source.
        let script = [
            "on run argv",
            "do shell script \"\(find) \" & quoted form of (item 1 of argv) & \" \(clearArguments.joined(separator: " "))\" with administrator privileges",
            "end run",
        ]
        let admin = await run(osascript, script.flatMap { ["-e", $0] } + [app.path])
        let adminResult = explain(classify(status: admin.status, stderr: admin.stderr), app)
        return adminResult == .permissionDenied ? .failed("Permission denied, even as administrator.") : adminResult
    }

    /// A locked file and App Management both say "Operation not permitted", but need different advice.
    private static func explain(_ result: UnquarantineResult, _ app: URL) -> UnquarantineResult {
        guard result == .notPermitted, let name = firstLockedFile(in: app) else { return result }
        return .locked(name)
    }

    /// The name of the first locked file in the app, checking the app itself first.
    static func firstLockedFile(in app: URL) -> String? {
        func isLocked(_ url: URL) -> Bool {
            var info = stat()
            return lstat(url.path, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) != 0
        }
        if isLocked(app) { return app.lastPathComponent }
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            if isLocked(file) { return file.lastPathComponent }
        }
        return nil
    }

    /// Turns a command's exit status and error output into a result.
    public static func classify(status: Int32, stderr: String) -> UnquarantineResult {
        if status == 0 { return .cleared }
        if stderr.contains("(-128)") || stderr.contains("User canceled") { return .cancelled }
        if stderr.contains("Read-only file system") { return .readOnlyDisk }
        if stderr.contains("Operation not permitted") { return .notPermitted }
        if stderr.contains("Permission denied") { return .permissionDenied }
        // There's a line per file, so show only the first, and keep it to a sensible length.
        let line = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isNewline).first.map(String.init) ?? "Exit status \(status)."
        return .failed(line.count > 200 ? line.prefix(200) + "…" : line)
    }

    struct Output: Sendable { var status: Int32; var stderr: String }

    /// Lets a cancelled task end its command, whether or not it has started yet.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private let process: Process
        private var cancelled = false
        init(_ process: Process) { self.process = process }

        func start() throws {
            lock.lock(); defer { lock.unlock() }
            if cancelled { throw CancellationError() }
            try process.run()
        }
        func cancel() {
            lock.lock(); defer { lock.unlock() }
            cancelled = true
            if process.isRunning { process.terminate() }
        }
    }

    static func run(_ exe: String, _ args: [String]) async -> Output {
        let p = Process()
        let running = Running(p)
        return await withTaskCancellationHandler {
            await launch(p, running, exe, args)
        } onCancel: {
            running.cancel()
        }
    }

    private static func launch(_ p: Process, _ running: Running, _ exe: String, _ args: [String]) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                let err = Pipe()
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = FileHandle.nullDevice
                p.standardError = err
                do {
                    try running.start()
                } catch {
                    continuation.resume(returning: Output(status: -1, stderr: error.localizedDescription)); return
                }
                // Read before waiting so a chatty command can't fill the pipe and stall.
                let data = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                continuation.resume(returning: Output(status: p.terminationStatus,
                                                      stderr: String(decoding: data, as: UTF8.self)))
            }
        }
    }
}
