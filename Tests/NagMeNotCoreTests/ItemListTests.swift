import XCTest
import Combine
@testable import NagMeNotCore

@MainActor
final class ItemListTests: XCTestCase {
    /// The list must announce a change when an item finishes, or views that read
    /// `items[].result` through the list (like "Clear List") never refresh.
    func testListPublishesWhenItemFinishes() async throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("nmn-list-\(UUID())/Thing.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }

        let list = ItemList()
        let finished = expectation(description: "list changed after the item finished")
        var bag = Set<AnyCancellable>()
        list.objectWillChange.sink {
            DispatchQueue.main.async { if list.items.first?.result != nil { finished.fulfill() } }
        }.store(in: &bag)

        list.add([app])
        XCTAssertTrue(list.isBusy)
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(list.items.first?.result, .cleared)
        XCTAssertFalse(list.isBusy)
    }

    func testDuplicateDropRunsAgainInsteadOfListingTwice() async throws {
        let txt = FileManager.default.temporaryDirectory.appendingPathComponent("nmn-list-\(UUID()).txt")
        try "x".write(to: txt, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: txt) }
        let list = ItemList()
        list.add([txt])
        while list.isBusy { try await Task.sleep(nanoseconds: 20_000_000) }
        list.add([txt])
        XCTAssertEqual(list.items.count, 1)
        while list.isBusy { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(list.items.first?.result, .notAnApp)
    }

    func testWaitUntilIdleFinishesEverythingQueued() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nmn-list-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let apps = (1...5).map { root.appendingPathComponent("App\($0).app") }
        for app in apps { try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true) }
        let list = ItemList()
        list.add(apps)
        await list.waitUntilIdle()
        XCTAssertEqual(list.items.map(\.result), Array(repeating: .cleared, count: 5))
    }

    private func app(_ name: String) -> URL { URL(fileURLWithPath: "/nonexistent/\(name).app", isDirectory: false) }

    /// A clear that never returns, like one stuck on a dead network drive, mustn't block the rest.
    func testStoppingAStuckAppLetsTheNextOneRun() async {
        let list = ItemList { url in
            if url.lastPathComponent == "Stuck.app" { await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in } }
            return .cleared
        }
        list.add([app("Stuck"), app("Next")])
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(list.items[1].result, "one at a time")
        list.stop(list.items[0])
        await list.waitUntilIdle()
        XCTAssertEqual(list.items.map(\.result), [.stopped, .cleared])
    }

    func testStoppingAWaitingAppMeansItNeverRuns() async {
        let list = ItemList { url in
            XCTAssertNotEqual(url.lastPathComponent, "Waiting.app")
            try? await Task.sleep(nanoseconds: 50_000_000)
            return .cleared
        }
        list.add([app("First"), app("Waiting")])
        list.stop(list.items[1])
        await list.waitUntilIdle()
        XCTAssertEqual(list.items.map(\.result), [.cleared, .stopped])
    }

    /// Quitting asks this: only problems from the apps it waited for should keep the window open.
    func testFinishPendingReportsOnlyNewProblems() async {
        let list = ItemList { $0.lastPathComponent == "Bad.app" ? .failed("x") : .cleared }
        list.add([app("Good")])
        let good = await list.finishPending()
        XCTAssertTrue(good)
        list.add([app("Bad"), app("Good")])
        let bad = await list.finishPending()
        XCTAssertFalse(bad)
        list.add([app("Good")])
        let seenAlready = await list.finishPending()
        XCTAssertTrue(seenAlready, "the old failure is already on screen")
    }

    func testDroppingThousandsOfFilesIsQuick() {
        let list = ItemList { _ in .notAnApp }
        let started = Date()
        list.add((0..<5000).map { app("File\($0)") })
        XCTAssertEqual(list.items.count, 5000)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)   // used to take about 30 seconds
    }

    func testSameAppWithAndWithoutTrailingSlashIsListedOnce() {
        let list = ItemList { _ in .cleared }
        list.add([app("Thing"), URL(fileURLWithPath: "/nonexistent/Thing.app", isDirectory: true)])
        XCTAssertEqual(list.items.count, 1)
    }
}
