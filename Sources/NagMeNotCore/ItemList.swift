import Foundation
import Combine

/// One dropped item and what happened to it.
@MainActor
public final class Item: ObservableObject, Identifiable {
    public let id = UUID()
    public let url: URL
    /// nil while it's being worked on.
    @Published public var result: UnquarantineResult?

    public init(url: URL) { self.url = url }
}

/// The dropped apps, cleared one at a time so admin password prompts never stack up.
@MainActor
public final class ItemList: ObservableObject {
    @Published public private(set) var items: [Item] = []
    private var tail: Task<Void, Never>?

    public init() {}

    public var isBusy: Bool { items.contains { $0.result == nil } }

    public func add(_ urls: [URL]) {
        for url in urls {
            let key = url.standardizedFileURL
            // Dropping the same app again runs it again instead of listing it twice.
            items.removeAll { $0.url.standardizedFileURL == key && $0.result != nil }
            guard !items.contains(where: { $0.url.standardizedFileURL == key }) else { continue }
            let item = Item(url: url)
            items.append(item)
            let previous = tail
            tail = Task {
                await previous?.value
                let result = await Unquarantine.clear(url)
                self.objectWillChange.send()   // views reading items[].result through the list refresh too
                item.result = result
            }
        }
    }

    /// Returns once every queued app has been dealt with, including any added while waiting.
    public func waitUntilIdle() async {
        while isBusy, let tail { await tail.value }
    }

    public func remove(_ item: Item) { items.removeAll { $0 === item } }

    public func clearFinished() { items.removeAll { $0.result != nil } }
}
