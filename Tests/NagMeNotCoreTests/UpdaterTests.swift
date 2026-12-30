import XCTest
@testable import NagMeNotCore

final class UpdaterTests: XCTestCase {
    func testVersionParsingAndOrdering() {
        XCTAssertEqual(AppVersion("v1.0.3")?.description, "1.0.3")
        XCTAssertEqual(AppVersion("1.2"), AppVersion("1.2.0"))
        XCTAssertLessThan(AppVersion("1.0.2")!, AppVersion("v1.0.10")!)
        XCTAssertLessThan(AppVersion("1.9.9")!, AppVersion("2.0")!)
        XCTAssertNil(AppVersion("latest"))
        XCTAssertNil(AppVersion(""))
    }

    func testParsesGitHubReleaseAndPicksZip() throws {
        let json = """
        {"tag_name":"v1.0.1","html_url":"https://github.com/ceadd/nagmenot/releases/tag/v1.0.1",
         "body":"notes","draft":false,"prerelease":false,
         "assets":[{"name":"other.txt","browser_download_url":"https://example.com/other.txt"},
                   {"name":"NagMeNot.zip","browser_download_url":"https://github.com/ceadd/nagmenot/releases/download/v1.0.1/NagMeNot.zip"}]}
        """
        let r = try UpdateChecker.parse(Data(json.utf8))
        XCTAssertEqual(r.version, AppVersion("1.0.1"))
        XCTAssertEqual(r.zipURL.lastPathComponent, "NagMeNot.zip")
        XCTAssertEqual(r.notes, "notes")
    }

    func testReleaseWithoutZipOrPrereleaseIsRejected() {
        let noZip = #"{"tag_name":"v1.0.1","html_url":"https://x","body":"","assets":[]}"#
        XCTAssertThrowsError(try UpdateChecker.parse(Data(noZip.utf8)))
        let pre = #"{"tag_name":"v2.0","html_url":"https://x","prerelease":true,"assets":[{"name":"NagMeNot.zip","browser_download_url":"https://x/NagMeNot.zip"}]}"#
        XCTAssertThrowsError(try UpdateChecker.parse(Data(pre.utf8)))
    }

    func testTranslocatedOrReadOnlyLocationsCannotUpdate() {
        let translocated = URL(fileURLWithPath: "/private/var/folders/xy/AppTranslocation/ABC/d/NagMeNot.app")
        XCTAssertNotNil(UpdateInstaller.cannotReplaceReason(translocated))
        XCTAssertNotNil(UpdateInstaller.cannotReplaceReason(URL(fileURLWithPath: "/Volumes/NagMeNot/NagMeNot.app")))
        XCTAssertNotNil(UpdateInstaller.cannotReplaceReason(URL(fileURLWithPath: "/System/Applications/NagMeNot.app")))
    }

    // MARK: - Swap script

    private var dir: URL!
    private var log: URL { dir.appendingPathComponent("update.log") }
    private var status: URL { dir.appendingPathComponent("status.txt") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("nmn-swap-\(UUID()) it's here")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        _ = try? UpdateInstaller.run("/bin/chmod", ["-R", "u+w", dir.path])
        try? FileManager.default.removeItem(at: dir)
    }

    /// A minimal real, ad-hoc signed app bundle whose version lives in a sealed resource.
    private func fakeApp(_ name: String, version: String, short: String = "1.0", in folder: URL? = nil, megabytes: Int = 0) throws -> URL {
        let fm = FileManager.default
        let app = (folder ?? dir).appendingPathComponent(name)
        try fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "io.github.nagmenot.test", "CFBundleExecutable": "fake",
                                    "CFBundlePackageType": "APPL", "CFBundleShortVersionString": short]
        (plist as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
        try fm.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent("Contents/MacOS/fake").path)
        try version.write(to: app.appendingPathComponent("Contents/Resources/version.txt"), atomically: true, encoding: .utf8)
        if megabytes > 0 {
            try Data(count: megabytes << 20).write(to: app.appendingPathComponent("Contents/Resources/big"))
        }
        XCTAssertEqual(try UpdateInstaller.run("/usr/bin/codesign", ["--force", "-s", "-", app.path]), 0)
        return app
    }
    private func version(_ app: URL) throws -> String {
        try String(contentsOf: app.appendingPathComponent("Contents/Resources/version.txt"), encoding: .utf8)
    }
    private func swap(_ staged: URL, _ target: URL, pid: Int32 = 0, quitTimeout: Double = 15) throws -> Int32 {
        let spawned = try UpdateInstaller.launchSwap(staged: staged, target: target, waitForPID: pid, relaunch: false,
                                                     quitTimeout: quitTimeout, logURL: log, statusURL: status)
        var st: Int32 = 0
        waitpid(spawned, &st, 0)
        return (st >> 8) & 0xff
    }
    private func leftovers(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".old-") || $0.contains(".new-") }
    }

    /// Runs the real swap script on two fake app bundles.
    func testSwapReplacesAppAndClearsQuarantine() throws {
        let target = try fakeApp("NagMeNot.app", version: "old")
        let staged = try fakeApp("staged/NagMeNot.app", version: "new")
        setxattr(staged.path, "com.apple.quarantine", "0081;00000000;Test;", 19, 0, 0)

        XCTAssertEqual(try swap(staged, target), 0)
        XCTAssertEqual(try version(target), "new")
        XCTAssertLessThan(getxattr(target.path, "com.apple.quarantine", nil, 0, 0, 0), 0, "quarantine flag should be gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertEqual(try leftovers(in: dir), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: status.path), "no failure report on success")
    }

    /// The old app refuses to quit (ignores TERM): the helper must force it closed, then swap.
    func testSwapKillsHungProcess() throws {
        let target = try fakeApp("NagMeNot.app", version: "old")
        let staged = try fakeApp("staged/NagMeNot.app", version: "new")
        let hung = Process()
        hung.executableURL = URL(fileURLWithPath: "/bin/sh")
        hung.arguments = ["-c", "trap '' TERM; while true; do sleep 1; done"]
        try hung.run()

        let started = Date()
        XCTAssertEqual(try swap(staged, target, pid: hung.processIdentifier, quitTimeout: 1), 0)
        hung.waitUntilExit()
        XCTAssertFalse(hung.isRunning)
        XCTAssertEqual(try version(target), "new")
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
    }

    /// Nothing to swap in: the old app stays where it was and the failure is reported.
    func testSwapRollsBackWhenStagedMissing() throws {
        let target = try fakeApp("NagMeNot.app", version: "old")
        XCTAssertEqual(try swap(dir.appendingPathComponent("staged/NagMeNot.app"), target), 1)
        XCTAssertEqual(try version(target), "old")
        XCTAssertEqual(try leftovers(in: dir), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: status.path))
    }

    /// A staged update that was changed after download is refused before anything moves.
    func testSwapRefusesDamagedUpdate() throws {
        let target = try fakeApp("NagMeNot.app", version: "old")
        let staged = try fakeApp("staged/NagMeNot.app", version: "new")
        try "tampered".write(to: staged.appendingPathComponent("Contents/Resources/version.txt"), atomically: true, encoding: .utf8)

        XCTAssertEqual(try swap(staged, target), 1)
        XCTAssertEqual(try version(target), "old")
        XCTAssertEqual(try leftovers(in: dir), [])
        XCTAssertTrue(try String(contentsOf: status, encoding: .utf8).contains("damaged"))
    }

    /// The folder holding the app can't be written: the old app is left alone.
    func testSwapFailsCleanlyWhenTargetFolderReadOnly() throws {
        let apps = dir.appendingPathComponent("apps")
        let target = try fakeApp("apps/NagMeNot.app", version: "old")
        let staged = try fakeApp("staged/NagMeNot.app", version: "new")
        XCTAssertEqual(try UpdateInstaller.run("/bin/chmod", ["555", apps.path]), 0)

        XCTAssertEqual(try swap(staged, target), 1)
        XCTAssertEqual(try version(target), "old")
        XCTAssertEqual(try leftovers(in: apps), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: status.path))
    }

    /// The new app can't be moved next to the old one: the old one is never touched.
    func testSwapLeavesOldAppWhenNewAppCannotMoveIn() throws {
        let apps = dir.appendingPathComponent("apps")
        let target = try fakeApp("apps/NagMeNot.app", version: "old")
        let staged = try fakeApp("staged/NagMeNot.app", version: "new")
        XCTAssertEqual(try UpdateInstaller.run("/bin/chmod", ["555", staged.deletingLastPathComponent().path]), 0)

        XCTAssertEqual(try swap(staged, target), 1)
        XCTAssertEqual(try version(target), "old")
        XCTAssertEqual(try leftovers(in: apps), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: status.path))
    }

    /// The update is on another disk from the app, and that disk fills up halfway through the copy.
    /// Also covers disks that can't swap two folders in one step (HFS+).
    func testSwapSurvivesAFullDisk() throws {
        let mount = dir.appendingPathComponent("disk"), image = dir.appendingPathComponent("disk.dmg").path
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        guard try UpdateInstaller.run("/usr/bin/hdiutil", ["create", "-size", "8m", "-fs", "HFS+", "-volname", "NMNTest", image]) == 0,
              try UpdateInstaller.run("/usr/bin/hdiutil", ["attach", image, "-nobrowse", "-mountpoint", mount.path]) == 0
        else { throw XCTSkip("can't make a disk image here") }
        defer { _ = try? UpdateInstaller.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        let target = try fakeApp("NagMeNot.app", version: "old", in: mount)

        XCTAssertEqual(try swap(try fakeApp("big/NagMeNot.app", version: "new", megabytes: 20), target), 1)
        XCTAssertEqual(try version(target), "old")
        XCTAssertEqual(try UpdateInstaller.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path]), 0)
        XCTAssertEqual(try leftovers(in: mount), [])

        XCTAssertEqual(try swap(try fakeApp("small/NagMeNot.app", version: "new"), target), 0)
        XCTAssertEqual(try version(target), "new")
        XCTAssertEqual(try leftovers(in: mount), [])
        XCTAssertTrue(try String(contentsOf: log, encoding: .utf8).contains("separate moves"))
    }

    /// The user installed something newer by hand while an update was waiting.
    func testSwapNeverDowngrades() throws {
        let target = try fakeApp("NagMeNot.app", version: "newer", short: "1.0.10")
        XCTAssertEqual(try swap(try fakeApp("staged/NagMeNot.app", version: "older", short: "1.0.9"), target), 0)
        XCTAssertEqual(try version(target), "newer")
        XCTAssertFalse(FileManager.default.fileExists(atPath: status.path), "nothing went wrong")
    }

    func testSwapUsesOneStepOnNormalDisks() throws {
        let target = try fakeApp("NagMeNot.app", version: "old", short: "1.0.9")
        XCTAssertEqual(try swap(try fakeApp("staged/NagMeNot.app", version: "new", short: "1.0.10"), target), 0)
        XCTAssertEqual(try version(target), "new")
        XCTAssertFalse(try String(contentsOf: log, encoding: .utf8).contains("separate moves"))
    }

    func testDownloadsHaveATimeLimit() {
        XCTAssertEqual(UpdateInstaller.session.configuration.timeoutIntervalForResource, 600)
    }

    /// If the log can't be written, the helper still does its job (it used to exit at `exec`).
    func testSwapStillWorksWhenLogIsUnwritable() throws {
        let target = try fakeApp("NagMeNot.app", version: "old")
        let staged = try fakeApp("staged/NagMeNot.app", version: "new")
        let spawned = try UpdateInstaller.launchSwap(staged: staged, target: target, waitForPID: 0, relaunch: false,
                                                     logURL: URL(fileURLWithPath: "/nonexistent-dir/x/update.log"),
                                                     statusURL: status)
        var st: Int32 = 0
        waitpid(spawned, &st, 0)
        XCTAssertEqual((st >> 8) & 0xff, 0)
        XCTAssertEqual(try version(target), "new")
    }

    func testFailureReportIsReadOnce() throws {
        try "The downloaded update is damaged.".write(to: status, atomically: true, encoding: .utf8)
        XCTAssertEqual(UpdateInstaller.takeFailureReport(at: status), "The downloaded update is damaged.")
        XCTAssertNil(UpdateInstaller.takeFailureReport(at: status))
    }

    func testOnlyInterruptedDownloadsRetryRightAway() {
        XCTAssertTrue(UpdateInstaller.shouldRetrySoon(after: URLError(.networkConnectionLost)))
        XCTAssertTrue(UpdateInstaller.shouldRetrySoon(after: CancellationError()))
        XCTAssertFalse(UpdateInstaller.shouldRetrySoon(after: UpdateError("The downloaded app is damaged.")))
    }
}
