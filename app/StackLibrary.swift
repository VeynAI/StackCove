import SwiftUI
import WidgetKit

@MainActor
@Observable
final class StackLibrary {
    struct Deletion {
        let card: StackCard
        let index: Int
        let preview: WidgetPreviewSnapshot?
        let issues: [IconSlotIssue]
    }

    private let disk: StackDisk?
    private let icons: PairedIconIndexStore?
    private let refresh: (CardSize) -> Void
    private(set) var cards: [StackCard] = []
    private(set) var loadError: String?
    private(set) var lastDeletion: Deletion?

    init(disk: StackDisk? = try? .shared(), icons: PairedIconIndexStore? = .shared,
         refresh: @escaping (CardSize) -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: $0.widgetKind) }) {
        self.disk = disk
        self.icons = icons
        self.refresh = refresh
        reload()
    }

    func reload() {
        do {
            guard let disk else { throw CocoaError(.fileNoSuchFile) }
            cards = try disk.read()
            loadError = nil
        } catch {
            loadError = disk == nil
                ? Copy.text("Make sure the app and widget are signed with the same App Group, then try again.",
                            "请确认栈湾和小组件签名使用同一 App Group，然后重试。")
                : error.localizedDescription
        }
    }

    func save(_ card: StackCard) throws {
        var next = cards
        if let index = next.firstIndex(where: { $0.id == card.id }) {
            next[index] = card
        } else { next.append(card) }
        try persist(next)
    }

    // A Home Screen edit may have refreshed the preview while the picker was open.
    // Apply a single choice to the current card only if this exact action is still there.
    func correctIcon(_ bundleID: String?, for slot: IconSlotIssue, on cardID: UUID, generation: UUID) throws {
        guard let icons, var current = cards.first(where: { $0.id == cardID }),
              let snapshot = icons.preview(for: cardID, size: current.size),
              snapshot.occupied.contains(where: { $0.id == slot.id }),
              let index = try icons.load(), index.generation == generation,
              bundleID.map({ icons.image($0, in: index) != nil }) ?? true else {
            throw NSError(domain: "StackCove.Icons", code: 1, userInfo: [
                NSLocalizedDescriptionKey: Copy.text("This position or icon changed. Check the list and try again.",
                                                      "卡位或图标已变化，请重新核对后再选。")
            ])
        }
        current.setIconChoice(bundleID, for: slot.id)
        try save(current)
    }

    func delete(_ card: StackCard) throws {
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else { return }
        var next = cards
        let deleted = next.remove(at: index)
        let deletion = Deletion(card: deleted, index: index, preview: icons?.preview(for: deleted.id, size: deleted.size),
                                issues: icons?.issues(on: deleted.id) ?? [])
        try persist(next)
        lastDeletion = deletion
        icons?.removeIssues(on: deleted.id)
        icons?.removePreview(for: deleted.id)
    }

    func undoDeletion() throws {
        guard let lastDeletion else { return }
        var next = cards
        let id = lastDeletion.card.id
        next.insert(lastDeletion.card, at: min(lastDeletion.index, next.count))
        try persist(next)
        if let snapshot = lastDeletion.preview { try? icons?.savePreview(snapshot, for: id) }
        for issue in lastDeletion.issues { icons?.note(issue, on: id) }
    }

    func move(_ card: StackCard, by offset: Int) throws {
        guard let from = cards.firstIndex(where: { $0.id == card.id }),
              cards.indices.contains(from + offset) else { return }
        var next = cards
        next.swapAt(from, from + offset)
        try persist(next)
    }

    func move(fromOffsets indices: IndexSet, toOffset offset: Int) throws {
        guard !indices.isEmpty, indices.allSatisfy(cards.indices.contains), (0...cards.count).contains(offset) else { return }
        var next = cards
        next.move(fromOffsets: indices, toOffset: offset)
        try persist(next)
    }

    func restore(_ backup: CardBackup, restoreChanges: Bool) throws {
        try persist(backup.merging(into: cards, restoreChanges: restoreChanges))
    }

    private func persist(_ next: [StackCard]) throws {
        guard loadError == nil, let disk else { throw CocoaError(.fileReadCorruptFile) }
        guard next != cards else { return }
        try disk.write(next)
        // Reordering the library does not change a configured widget. A resize
        // affects both the old size (now unbound) and the new size.
        var prior = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        var changed = Set<CardSize>()
        for card in next {
            let old = prior.removeValue(forKey: card.id)
            if card != old {
                if let old { changed.insert(old.size) }
                changed.insert(card.size)
            }
        }
        changed.formUnion(prior.values.map(\.size))
        cards = next
        if let lastDeletion, next.contains(where: { $0.id == lastDeletion.card.id }) {
            self.lastDeletion = nil
        }
        for size in changed { refresh(size) }
    }
}
