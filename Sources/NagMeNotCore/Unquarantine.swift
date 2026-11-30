import Foundation

public enum UnquarantineResult: Equatable, Sendable {
    /// The app's extended attributes (including the quarantine flag) were removed.
    case cleared
    /// The dropped item isn't an .app bundle, so nothing was done.
    case notAnApp
    /// The admin password prompt was cancelled.
    case cancelled
    /// macOS privacy protection (App Management) blocked the change, even for an admin.
    case notPermitted
    /// The user's account can't write to the app; an admin password is needed.
    case permissionDenied
    case failed(String)
}

/// Runs `xattr -cr` on an app so macOS stops showing the "can't verify" warning.
public enum Unquarantine {
    static let xattr = "/usr/bin/xattr"
    static let osascript = "/usr/bin/osascript"

    /// True for a directory whose name ends in `.app`.
    public static func isAppBundle(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return false }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Clears the app's extended attributes. If the user's account can't write to it and
    /// `allowAdminPrompt` is true, retries through the standard macOS administrator prompt.
    public static func clear(_ app: URL, allowAdminPrompt: Bool = true) async -> UnquarantineResult {
        guard isAppBundle(app) else { return .notAnApp }
        // xattr -r doesn't descend into a symlinked folder, so work on the real app.
        let app = app.resolvingSymlinksInPath()
        let first = await run(xattr, ["-cr", app.path])
        let result = classify(status: first.status, stderr: first.stderr)
        guard result == .permissionDenied, allowAdminPrompt else { return result }

        // The path is passed as an argument and quoted by AppleScript, never spliced into the source.
        let script = [
            "on run argv",
            "do shell script \"\(xattr) -cr \" & quoted form of (item 1 of argv) with administrator privileges",
            "end run",
        ]
        let admin = await run(osascript, script.flatMap { ["-e", $0] } + [app.path])
        let adminResult = classify(status: admin.status, stderr: admin.stderr)
        return adminResult == .permissionDenied ? .failed("Permission denied, even as administrator.") : adminResult
    }

    /// Turns a command's exit status and error output into a result.
    public static func classify(status: Int32, stderr: String) -> UnquarantineResult {
        if status == 0 { return .cleared }
        if stderr.contains("(-128)") || stderr.contains("User canceled") { return .cancelled }
        if stderr.contains("Operation not permitted") { return .notPermitted }
        if stderr.contains("Permission denied") { return .permissionDenied }
        let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failed(message.isEmpty ? "Exit status \(status)." : message)
    }

    struct Output: Sendable { var status: Int32; var stderr: String }

    static func run(_ exe: String, _ args: [String]) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                let err = Pipe()
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = FileHandle.nullDevice
                p.standardError = err
                do {
                    try p.run()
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
