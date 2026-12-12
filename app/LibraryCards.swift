import SwiftUI

struct CardSearchIndex {
    private let terms: [UUID: [String]]

    init(cards: [StackCard] = [], store: PairedIconIndexStore? = .shared) {
        let index = cards.isEmpty ? nil : try? store?.load()
        var terms: [UUID: [String]] = [:]
        // Use the same localized aliases as the widget matcher, including
        // device names supplied by compatibility mappings for older exports.
        var labelsByID: [String: [String]] = [:]
        if let index {
            for (label, ids) in index.names {
                for id in ids { labelsByID[id, default: []].append(label) }
            }
        }
        var aliases: [String: String] = [:]
        for card in cards {
            if Task.isCancelled { break }
            let size = card.size.dimensions
            var labels = [IconCatalog.searchText(card.selectionTitle), size, size.replacingOccurrences(of: "×", with: "x")]
            for slot in store?.preview(for: card.id, size: card.size)?.occupied ?? [] {
                labels.append(IconCatalog.searchText(slot.title))
                // An ambiguous title alone must not make the card appear under every vendor.
                let key: String
                if let choice = card.iconCorrections?[slot.id] { key = choice }
                else if case let .bundle(id) = index?.match(IconName.normalize(slot.title)) { key = id }
                else { continue }
                if aliases[key] == nil, let labels = labelsByID[key] {
                    aliases[key] = IconCatalog.searchText(([key] + labels).joined(separator: " "))
                }
                if let names = aliases[key] { labels.append(names) }
            }
            terms[card.id] = labels
        }
        self.terms = terms
    }

    func includes(_ id: UUID, words: [String]) -> Bool {
        guard let text = terms[id] else { return words.isEmpty }
        return words.allSatisfy { word in text.contains { $0.contains(word) } }
    }
}

struct LibraryCards: View {
    let library: StackLibrary
    let revision: Int
    let transition: Namespace.ID
    let edit: (StackCard) -> Void
    let remove: (StackCard) -> Void
    let onError: (Error) -> Void
    @State private var search = ""
    @State private var filteredDeletion: UUID?
    @State private var index = CardSearchIndex(cards: [], store: nil)
    @State private var indexed = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced

    private struct Row: Identifiable {
        var id: UUID { first.id }
        let first: StackCard
        var second: StackCard?
    }

    private struct SearchRequest: Equatable {
        let active: Bool
        let revision: Int
        let cards: [StackCard]
    }

    private var rows: [Row] {
        let words = IconCatalog.searchText(search).split(separator: " ").map(String.init)
        var rows: [Row] = []
        for card in library.cards where words.isEmpty || index.includes(card.id, words: words) {
            if !type.isAccessibilitySize, card.size == .small,
               let previous = rows.last, previous.first.size == .small, previous.second == nil {
                rows[rows.count - 1].second = card
            } else { rows.append(Row(first: card)) }
        }
        return rows
    }

    var body: some View {
        let visible = rows
        LazyVStack(alignment: .leading, spacing: 16) {
            // Active iOS search hides the library toolbar. Keep undo available
            // without requiring the user to abandon the current search.
            if let deleted = library.lastDeletion, filteredDeletion == deleted.card.id, !search.isEmpty {
                Button {
                    do { try library.undoDeletion() } catch { onError(error) }
                } label: {
                    let title = deleted.card.selectionTitle
                    Label(Copy.text("Undo delete “\(title)”", "撤销删除「\(title)」"),
                          systemImage: "arrow.uturn.backward").lineLimit(2)
                }
                .buttonStyle(.glass)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("undoFilteredDeletion")
            }
            if visible.isEmpty {
                if indexed {
                    ContentUnavailableView.search(text: search)
                } else { ProgressView().frame(maxWidth: .infinity) }
            }
            ForEach(visible) { row in
                HStack(alignment: .top, spacing: 14) {
                    tile(row.first)
                    if let second = row.second { tile(second) }
                    else if row.first.size == .small && !type.isAccessibilitySize {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Copy.text("Card, app or size", "搜索卡片、App 或尺寸"))
        .onChange(of: search) { filteredDeletion = nil }
        .onChange(of: library.lastDeletion?.card.id) { _, id in
            filteredDeletion = search.isEmpty ? nil : id
        }
        .task(id: SearchRequest(active: !search.isEmpty, revision: revision, cards: library.cards)) {
            guard !search.isEmpty else { return }
            let cards = library.cards
            let job = Task.detached(priority: .userInitiated) { CardSearchIndex(cards: cards) }
            let next = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            index = next
            indexed = true
        }
    }

    private func tile(_ card: StackCard) -> some View {
        LibraryTile(card: card, revision: revision, transition: transition) { edit(card) } actions: {
            Button { edit(card) } label: { Label(Copy.text("Edit card", "编辑卡片"), systemImage: "pencil") }
            Button { edit(card.copyForNewCard()) } label: {
                Label(Copy.text("Duplicate layout", "复制布局"), systemImage: "doc.on.doc")
            }
            if search.isEmpty, let offset = library.cards.firstIndex(where: { $0.id == card.id }) {
                if offset > 0 {
                    Button { move(card, by: -1) } label: { Label(Copy.text("Move up", "上移"), systemImage: "arrow.up") }
                }
                if offset + 1 < library.cards.count {
                    Button { move(card, by: 1) } label: { Label(Copy.text("Move down", "下移"), systemImage: "arrow.down") }
                }
            }
            Button(role: .destructive) { remove(card) } label: {
                Label(Copy.text("Delete card", "删除卡片"), systemImage: "trash")
            }
        }
        // Filtering can leave the first card in a row in place and change its
        // neighbor. Scope async images to the card, not its column in that row.
        .id(card.id)
    }

    private func move(_ card: StackCard, by offset: Int) {
        do { try withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) { try library.move(card, by: offset) } }
        catch { onError(error) }
    }
}

private struct LibraryTile<Actions: View>: View {
    let card: StackCard
    let revision: Int
    let transition: Namespace.ID
    let edit: () -> Void
    @ViewBuilder let actions: () -> Actions
    @State private var contents = CardContents()

    private struct Request: Equatable {
        let revision: Int
        let size: CardSize
        let corrections: [String: String]?
    }

    var body: some View {
        Button(action: edit) {
            VStack(alignment: .leading, spacing: 3) {
                Text(card.selectionTitle)
                    .font(.system(.body, design: .rounded, weight: .medium))
                    .lineLimit(1).truncationMode(card.visibleTitle == nil ? .head : .tail)
                    .minimumScaleFactor(0.86).padding(.trailing, 44)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                CardPreview(card: card, contents: contents)
            }
            .contentShape(.rect)
        }
        .buttonStyle(CovePressStyle())
        .matchedTransitionSource(id: card.id, in: transition)
        .accessibilityLabel(card.selectionTitle)
        .accessibilityValue(card.size.description)
        .accessibilityIdentifier("card.\(card.id)")
        .overlay(alignment: .topTrailing) {
            Menu(content: actions) {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityIdentifier("actions.\(card.id)")
            .accessibilityLabel(Copy.text("Options for \(card.selectionTitle)", "「\(card.selectionTitle)」的选项"))
        }
        .task(id: Request(revision: revision, size: card.size, corrections: card.iconCorrections)) {
            guard #available(iOS 27, *) else { return }
            let updated = await CardContents.load(card: card)
            if !Task.isCancelled { contents = updated }
        }
    }
}
