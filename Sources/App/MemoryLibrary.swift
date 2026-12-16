import Combine
import Foundation

@MainActor
final class MemoryLibrary: ObservableObject {
    @MainActor
    final class Editor: ObservableObject, Identifiable {
        let id: UUID
        let original: MemoryItem
        let isExisting: Bool
        @Published var draft: MemoryItem

        init(_ item: MemoryItem, isExisting: Bool) {
            id = item.id
            original = item
            draft = item
            self.isExisting = isExisting
        }
    }

    @Published private(set) var items: [MemoryItem] = []
    @Published private(set) var hasLoaded = false
    @Published var editor: Editor?
    @Published private(set) var selectedID: UUID?
    @Published var alert: String?

    let readingPosition = TFReadingPosition()
    private let store: MemoryStore

    init(store: MemoryStore) {
        self.store = store
    }

    func loadIfNeeded() {
        guard !hasLoaded else { return }
        do {
            items = try store.items().sorted(by: MemoryItem.comesFirst)
            hasLoaded = true
            alert = nil
        } catch {
            alert = "Memory could not be opened. Try again when your device is unlocked."
        }
    }

    func add(text: String = "", kind: MemoryItem.Kind = .note) {
        editor = Editor(MemoryItem(text: text, kind: kind), isExisting: false)
    }

    func edit(_ item: MemoryItem) {
        selectedID = item.id
        editor = Editor(item, isExisting: true)
    }

    func save(_ item: MemoryItem) {
        guard apply(.save(item)) else { return }
        selectedID = item.id
        editor = nil
    }

    func togglePin(_ item: MemoryItem) {
        var changed = item
        changed.pinned.toggle()
        _ = apply(.save(changed))
    }

    func delete(_ item: MemoryItem) {
        if apply(.delete(item.id)), selectedID == item.id { selectedID = nil }
    }

    func deleteAll() {
        guard apply(.deleteAll) else { return }
        selectedID = nil
        editor = nil
        readingPosition.keeper.reset(startsAtTop: true)
    }

    func export() -> Data? {
        do {
            return try store.export()
        } catch {
            alert = "TensorFold couldn’t prepare the memory export. Try again."
            return nil
        }
    }

    @discardableResult
    private func apply(_ change: MemoryChange) -> Bool {
        do {
            items = try store.apply(change).sorted(by: MemoryItem.comesFirst)
            hasLoaded = true
            alert = nil
            return true
        } catch {
            alert = "TensorFold couldn’t save the change to Memory. Try again when your device is unlocked."
            return false
        }
    }
}
