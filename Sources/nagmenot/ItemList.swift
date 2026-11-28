import Foundation
import NagMeNotCore

/// One dropped item and what happened to it.
@MainActor
final class Item: ObservableObject, Identifiable {
    let id = UUID()
    let url: URL
    /// nil while it's being worked on.
    @Published var result: UnquarantineResult?

    init(url: URL) { self.url = url }
}

/// The dropped apps, cleared one at a time so admin password prompts never stack up.
@MainActor
final class ItemList: ObservableObject {
    @Published private(set) var items: [Item] = []
    private var tail: Task<Void, Never>?

    var isBusy: Bool { items.contains { $0.result == nil } }

    func add(_ urls: [URL]) {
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
                item.result = await Unquarantine.clear(url)
            }
        }
    }

    func remove(_ item: Item) { items.removeAll { $0 === item } }

    func clearFinished() { items.removeAll { $0.result != nil } }
}
