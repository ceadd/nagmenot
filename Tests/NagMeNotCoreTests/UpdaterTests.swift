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
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("nmn-swap-\(UUID()) it's here")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func fakeApp(_ name: String, version: String) throws -> URL {
        let app = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try version.write(to: app.appendingPathComponent("Contents/version.txt"), atomically: true, encoding: .utf8)
        return app
    }
    private func version(_ app: URL) throws -> String {
        try String(contentsOf: app.appendingPathComponent("Contents/version.txt"), encoding: .utf8)
    }
    private func wait(_ pid: pid_t) -> Int32 {
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        return (status >> 8) & 0xff
    }

    /// Runs the real swap script on two fake app bundles.
    func testSwapReplacesAppAndClearsQuarantine() throws {
        let target = try fakeApp("NagMeNot.app", version: "old")
        let staged = try fakeApp("staged/NagMeNot.app", version: "new")
        setxattr(staged.path, "com.apple.quarantine", "0081;00000000;Test;", 19, 0, 0)

        let pid = try UpdateInstaller.launchSwap(staged: staged, target: target, waitForPID: 0, relaunch: false)
        XCTAssertEqual(wait(pid), 0)
        XCTAssertEqual(try version(target), "new")
        XCTAssertLessThan(getxattr(target.path, "com.apple.quarantine", nil, 0, 0, 0), 0, "quarantine flag should be gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".old-") }
        XCTAssertEqual(leftovers, [])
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
        let pid = try UpdateInstaller.launchSwap(staged: staged, target: target, waitForPID: hung.processIdentifier,
                                                 relaunch: false, quitTimeout: 1)
        XCTAssertEqual(wait(pid), 0)
        hung.waitUntilExit()
        XCTAssertFalse(hung.isRunning)
        XCTAssertEqual(try version(target), "new")
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
    }

    /// Nothing to swap in: the old app stays where it was and the script reports failure.
    func testSwapRollsBackWhenStagedMissing() throws {
        let target = try fakeApp("NagMeNot.app", version: "old")
        let staged = dir.appendingPathComponent("staged/NagMeNot.app")
        let pid = try UpdateInstaller.launchSwap(staged: staged, target: target, waitForPID: 0, relaunch: false)
        XCTAssertEqual(wait(pid), 1)
        XCTAssertEqual(try version(target), "old")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".old-") }
        XCTAssertEqual(leftovers, [])
    }
}
