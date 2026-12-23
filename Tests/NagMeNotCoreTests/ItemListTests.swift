import XCTest
import Combine
@testable import NagMeNotCore

@MainActor
final class ItemListTests: XCTestCase {
    /// The list must announce a change when an item finishes, or views that read
    /// `items[].result` through the list (like "Clear List") never refresh.
    func testListPublishesWhenItemFinishes() async throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("nmn-list-\(UUID())/Thing.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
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
        for app in apps { try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true) }
        let list = ItemList()
        list.add(apps)
        await list.waitUntilIdle()
        XCTAssertEqual(list.items.map(\.result), Array(repeating: .cleared, count: 5))
    }
}
