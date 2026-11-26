import SwiftUI
import WidgetKit

@MainActor
@Observable
final class StackLibrary {
    private(set) var cards: [StackCard] = []
    private(set) var loadError: String?

    init() {
        reload()
    }
    func reload() {
        do {
            cards = try StackDisk.shared().read()
            loadError = nil
        } catch { loadError = error.localizedDescription }
    }

    func save(_ card: StackCard) throws {
        var next = cards
        if let index = next.firstIndex(where: { $0.id == card.id }) {
            next[index] = card
        } else { next.append(card) }
        try persist(next)
    }

    func delete(_ card: StackCard) throws {
        try persist(cards.filter { $0.id != card.id })
        PairedIconIndexStore.shared?.removeIssues(on: card.id)
    }

    func move(_ card: StackCard, by offset: Int) throws {
        guard let from = cards.firstIndex(where: { $0.id == card.id }),
              cards.indices.contains(from + offset) else { return }
        var next = cards
        next.swapAt(from, from + offset)
        try persist(next)
    }

    private func persist(_ next: [StackCard]) throws {
        guard loadError == nil else { throw CocoaError(.fileReadCorruptFile) }
        try StackDisk.shared().write(next)
        cards = next
        WidgetCenter.shared.reloadAllTimelines()
    }

}
