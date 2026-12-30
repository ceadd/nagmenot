import XCTest
@testable import NagMeNotCore

final class UnquarantineTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("nmn-\(UUID()) it's here")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func quarantine(_ url: URL) {
        let value = "0081;00000000;Safari;"
        XCTAssertEqual(setxattr(url.path, "com.apple.quarantine", value, value.utf8.count, 0, XATTR_NOFOLLOW), 0)
    }

    private func hasQuarantine(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    func testClearsEverythingInsideASymlinkedApp() async throws {
        let fm = FileManager.default
        let real = dir.appendingPathComponent("Real/Thing.app")
        let inner = real.appendingPathComponent("Contents/MacOS")
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        quarantine(real); quarantine(inner)
        let link = dir.appendingPathComponent("Thing.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: real)

        let result = await Unquarantine.clear(link, allowAdminPrompt: false)
        XCTAssertEqual(result, .cleared)
        XCTAssertFalse(hasQuarantine(real))
        XCTAssertFalse(hasQuarantine(inner), "the flag inside the linked app must be cleared too")
    }

    func testLinksInsideTheAppAreNotFollowed() async throws {
        let fm = FileManager.default
        let app = dir.appendingPathComponent("Links.app")
        let contents = app.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        quarantine(contents)
        let outside = dir.appendingPathComponent("outside.txt")
        try "x".write(to: outside, atomically: true, encoding: .utf8)
        quarantine(outside)
        try fm.createSymbolicLink(at: contents.appendingPathComponent("out"), withDestinationURL: outside)
        try fm.createSymbolicLink(atPath: contents.appendingPathComponent("broken").path,
                                  withDestinationPath: "/nonexistent/file")

        let result = await Unquarantine.clear(app, allowAdminPrompt: false)
        XCTAssertEqual(result, .cleared, "a broken link inside the app isn't a failure")
        XCTAssertFalse(hasQuarantine(contents))
        XCTAssertTrue(hasQuarantine(outside), "files outside the app must be left alone")
    }

    func testLockedFileIsReportedAsLocked() async throws {
        let app = dir.appendingPathComponent("Locked.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let file = app.appendingPathComponent("held.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        quarantine(file)
        XCTAssertEqual(chflags(file.path, UInt32(UF_IMMUTABLE)), 0)
        defer { chflags(file.path, 0) }

        let result = await Unquarantine.clear(app, allowAdminPrompt: false)
        XCTAssertEqual(result, .locked("held.txt"))
    }

    func testReadOnlyDiskIsRecognised() {
        XCTAssertEqual(Unquarantine.classify(status: 1, stderr: "xattr: [Errno 30] Read-only file system: 'X.app'\n"),
                       .readOnlyDisk)
    }

    func testLongErrorsAreShortened() {
        let many = (1...300).map { "xattr: something odd: 'file\($0)'" }.joined(separator: "\n")
        XCTAssertEqual(Unquarantine.classify(status: 1, stderr: many), .failed("xattr: something odd: 'file1'"))
        guard case .failed(let m) = Unquarantine.classify(status: 1, stderr: String(repeating: "a", count: 5000)) else {
            return XCTFail("expected a failure")
        }
        XCTAssertLessThanOrEqual(m.count, 201)
    }

    func testIsAppBundle() throws {
        let fm = FileManager.default
        let app = dir.appendingPathComponent("Thing.app")
        try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let txt = dir.appendingPathComponent("Notes.txt")
        try "hi".write(to: txt, atomically: true, encoding: .utf8)
        let folder = dir.appendingPathComponent("Folder")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let fakeApp = dir.appendingPathComponent("NotReally.app")
        try "x".write(to: fakeApp, atomically: true, encoding: .utf8)

        XCTAssertTrue(Unquarantine.isAppBundle(app))
        XCTAssertFalse(Unquarantine.isAppBundle(txt))
        XCTAssertFalse(Unquarantine.isAppBundle(folder))
        let renamed = dir.appendingPathComponent("Photos.app")
        try fm.createDirectory(at: renamed, withIntermediateDirectories: true)
        XCTAssertFalse(Unquarantine.isAppBundle(renamed), "an ordinary folder renamed to .app isn't an app")
        chmod(renamed.path, 0)
        XCTAssertTrue(Unquarantine.isAppBundle(renamed), "can't look inside, so let the password prompt sort it out")
        chmod(renamed.path, 0o755)
        XCTAssertFalse(Unquarantine.isAppBundle(fakeApp), "a plain file named .app isn't an app")
        XCTAssertFalse(Unquarantine.isAppBundle(dir.appendingPathComponent("Missing.app")))
    }

    func testClearsQuarantineRecursively() async throws {
        let app = dir.appendingPathComponent(#"Weird App's "X".app"#)
        let bin = app.appendingPathComponent("Contents/MacOS/bin")
        try FileManager.default.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh".write(to: bin, atomically: true, encoding: .utf8)
        quarantine(app); quarantine(bin)
        XCTAssertTrue(hasQuarantine(app))

        let result = await Unquarantine.clear(app, allowAdminPrompt: false)
        XCTAssertEqual(result, .cleared)
        XCTAssertFalse(hasQuarantine(app))
        XCTAssertFalse(hasQuarantine(bin))
    }

    /// A link can be named like an app and point at any folder.
    func testLinkToAnOrdinaryFolderIsRejected() async throws {
        let folder = dir.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("a.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        quarantine(file)
        let link = dir.appendingPathComponent("X.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        let result = await Unquarantine.clear(link, allowAdminPrompt: false)
        XCTAssertEqual(result, .notAnApp)
        XCTAssertTrue(hasQuarantine(file))
    }

    /// A script's signature lives in its extended attributes, so only the flag may be removed.
    func testSignedScriptsKeepTheirSignature() async throws {
        let app = dir.appendingPathComponent("Signed.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        (["CFBundleIdentifier": "com.example.signed", "CFBundleExecutable": "main", "CFBundlePackageType": "APPL"] as NSDictionary)
            .write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macOS.appendingPathComponent("main").path)
        let script = macOS.appendingPathComponent("helper")
        try "#!/bin/sh\n".write(to: script, atomically: true, encoding: .utf8)
        chmod(script.path, 0o755)
        XCTAssertEqual(try UpdateInstaller.run("/usr/bin/codesign", ["-f", "-s", "-", script.path]), 0)
        XCTAssertEqual(try UpdateInstaller.run("/usr/bin/codesign", ["-f", "-s", "-", app.path]), 0)
        quarantine(app); quarantine(script)

        let result = await Unquarantine.clear(app, allowAdminPrompt: false)
        XCTAssertEqual(result, .cleared)
        XCTAssertFalse(hasQuarantine(script))
        XCTAssertEqual(try UpdateInstaller.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]), 0)
    }

    func testReadOnlyFilesWithoutTheFlagDontNeedAPassword() async throws {
        let contents = dir.appendingPathComponent("RO.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let file = contents.appendingPathComponent("f")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        chmod(file.path, 0o444)
        quarantine(contents)
        let result = await Unquarantine.clear(contents.deletingLastPathComponent(), allowAdminPrompt: false)
        XCTAssertEqual(result, .cleared)
        XCTAssertFalse(hasQuarantine(contents))
    }

    func testCancellingEndsTheCommand() async {
        let started = Date()
        let task = Task { await Unquarantine.run("/bin/sleep", ["30"]) }
        try? await Task.sleep(nanoseconds: 200_000_000)
        task.cancel()
        _ = await task.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testClearRejectsNonApps() async throws {
        let txt = dir.appendingPathComponent("Notes.txt")
        try "hi".write(to: txt, atomically: true, encoding: .utf8)
        let result = await Unquarantine.clear(txt, allowAdminPrompt: false)
        XCTAssertEqual(result, .notAnApp)
    }

    func testClassify() {
        XCTAssertEqual(Unquarantine.classify(status: 0, stderr: ""), .cleared)
        XCTAssertEqual(Unquarantine.classify(status: 1, stderr: "0:68: execution error: User canceled. (-128)"), .cancelled)
        XCTAssertEqual(Unquarantine.classify(status: 1, stderr: "xattr: [Errno 1] Operation not permitted: '/Applications/X.app'"), .notPermitted)
        XCTAssertEqual(Unquarantine.classify(status: 1, stderr: "xattr: [Errno 13] Permission denied: '/Applications/X.app'"), .permissionDenied)
        XCTAssertEqual(Unquarantine.classify(status: 2, stderr: "boom\n"), .failed("boom"))
    }
}
