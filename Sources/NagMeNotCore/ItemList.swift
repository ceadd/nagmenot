import Foundation
import Combine

/// One dropped item and what happened to it.
@MainActor
public final class Item: ObservableObject, Identifiable {
    public let id = UUID()
    public let url: URL
    /// nil while it's waiting or being worked on.
    @Published public internal(set) var result: UnquarantineResult?

    /// Identifies the app however its path was written (with or without a trailing slash).
    let key: String
    fileprivate var work: Task<Void, Never>?
    fileprivate var whenDone: CheckedContinuation<Void, Never>?

    public init(url: URL) { self.url = url; key = Item.key(url) }

    static func key(_ url: URL) -> String { url.standardizedFileURL.path }
}

/// The dropped apps, cleared one at a time so admin password prompts never stack up.
@MainActor
public final class ItemList: ObservableObject {
    @Published public private(set) var items: [Item] = []
    private var tail: Task<Void, Never>?
    private let clear: @Sendable (URL) async -> UnquarantineResult

    public init(clear: @escaping @Sendable (URL) async -> UnquarantineResult = { await Unquarantine.clear($0) }) {
        self.clear = clear
    }

    public var isBusy: Bool { items.contains { $0.result == nil } }

    public func add(_ urls: [URL]) {
        // Look paths up in sets and publish once: thousands of files can arrive in one drop.
        var waiting = Set(items.lazy.filter { $0.result == nil }.map(\.key))
        let new = urls.map(Item.init).filter { waiting.insert($0.key).inserted }
        guard !new.isEmpty else { return }
        // Dropping the same app again runs it again instead of listing it twice.
        let replaced = Set(new.map(\.key))
        items = items.filter { $0.result == nil || !replaced.contains($0.key) } + new
        for item in new {
            let previous = tail
            tail = Task {
                await previous?.value
                await self.process(item)
            }
        }
    }

    /// Returns when the item is done or stopped. Stopping doesn't wait for the command to end,
    /// because one stuck on a dead network drive may never do so.
    private func process(_ item: Item) async {
        guard item.result == nil else { return }   // stopped while waiting
        await withCheckedContinuation { continuation in
            item.whenDone = continuation
            item.work = Task { self.finish(item, await self.clear(item.url)) }
        }
    }

    private func finish(_ item: Item, _ result: UnquarantineResult) {
        guard item.result == nil else { return }
        objectWillChange.send()   // views reading items[].result through the list refresh too
        item.result = result
        item.work = nil
        item.whenDone?.resume()
        item.whenDone = nil
    }

    /// Gives up on an app that's waiting or taking too long, so the next one can start.
    public func stop(_ item: Item) {
        item.work?.cancel()
        finish(item, .stopped)
    }

    /// Returns once every queued app has been dealt with, including any added while waiting.
    public func waitUntilIdle() async {
        while isBusy, let tail { await tail.value }
    }

    /// Waits like `waitUntilIdle`, then says whether everything it waited for went well.
    /// False means there's a problem the user hasn't seen yet.
    public func finishPending() async -> Bool {
        let seen = Set(items.lazy.filter { $0.result != nil }.map(\.id))
        await waitUntilIdle()
        return !items.contains { !seen.contains($0.id) && $0.result?.isProblem == true }
    }

    public func remove(_ item: Item) { items.removeAll { $0 === item } }

    public func clearFinished() { items.removeAll { $0.result != nil } }
}
