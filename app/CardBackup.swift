import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let stackCoveCards = UTType(exportedAs: "org.stackcove.card-layouts", conformingTo: .json)
}

/// The backup includes layout and manual icon identities only. Files generated
/// from a paired phone and the system's executable actions are separate.
struct CardBackup: FileDocument {
    private struct Archive: Codable {
        let format: String
        let version: Int
        let cards: [StackCard]
    }

    static var readableContentTypes: [UTType] { [.stackCoveCards] }
    private static let limit = 16 * 1024 * 1024

    static func filename(on date: Date = .now, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let style = Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
        return "StackCove-" + style.format(date)
    }
    let cards: [StackCard]

    init(cards: [StackCard]) { self.cards = cards }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        try self.init(data: data)
    }

    init(reading url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard try handle.seekToEnd() <= Self.limit else { throw CocoaError(.fileReadTooLarge) }
        try handle.seek(toOffset: 0)
        try self.init(data: handle.read(upToCount: Self.limit + 1) ?? Data())
    }

    init(data: Data) throws {
        guard data.count <= Self.limit else { throw CocoaError(.fileReadTooLarge) }
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.format == UTType.stackCoveCards.identifier, archive.version == 1,
              !archive.cards.isEmpty, Set(archive.cards.map(\.id)).count == archive.cards.count,
              archive.cards.allSatisfy({ $0.cardRGB <= 0xFFFFFF }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        cards = archive.cards
    }

    func encoded() throws -> Data {
        let data = try JSONEncoder().encode(Archive(format: UTType.stackCoveCards.identifier, version: 1, cards: cards))
        guard data.count <= Self.limit else {
            throw NSError(domain: "StackCove.Layouts", code: 1, userInfo: [
                NSLocalizedDescriptionKey: Copy.text("This layout backup exceeds the 16 MB file limit.",
                                                      "这份布局备份超过 16 MB 的文件大小上限。")
            ])
        }
        return data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(regularFileWithContents: encoded())
    }

    /// Default import is additive and idempotent. Explicit restoration reuses
    /// the original IDs, preserving existing widget references and newer cards.
    func merging(into existing: [StackCard], restoreChanges: Bool) -> [StackCard] {
        let first = restoreChanges ? cards : existing
        let second = restoreChanges ? existing : cards
        let known = Set(first.map(\.id))
        return first + second.filter { !known.contains($0.id) }
    }
}

struct CardRestoreView: View {
    let backup: CardBackup
    let library: StackLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var restoreChanges = false
    @State private var error: String?

    var body: some View {
        let existing = Dictionary(uniqueKeysWithValues: library.cards.map { ($0.id, $0) })
        let added = backup.cards.filter { existing[$0.id] == nil }
        let conflicts = backup.cards.filter { existing[$0.id] != nil && existing[$0.id] != $0 }
        let next = backup.merging(into: library.cards, restoreChanges: restoreChanges)
        NavigationStack {
            List {
                Section {
                    LabeledContent(Copy.text("New cards", "新增卡片"), value: "\(added.count)")
                    LabeledContent(Copy.text("Changed cards", "布局不同的卡片"), value: "\(conflicts.count)")
                    if backup.cards.count > added.count {
                        Toggle(Copy.text("Restore saved layouts and order", "恢复备份中的布局和顺序"),
                               isOn: $restoreChanges)
                            .accessibilityIdentifier("restoreExisting")
                    }
                } footer: {
                    Text(restoreChanges
                         ? Copy.text("Matching cards will use the saved layouts. Other cards stay in your library. Add any missing widgets and choose their actions on the Home Screen.",
                                     "同一张卡片将用备份中的布局，其他卡片保留。请在主屏幕补充缺少的小组件和启动动作。")
                         : Copy.text("Only missing cards will be added. Set up their widgets and launch actions on the Home Screen.",
                                     "只补充缺少的卡片。请在主屏幕添加对应的小组件并设置启动动作。"))
                }
                if !added.isEmpty { cardList(added, title: Copy.text("Add", "将添加")) }
                if !conflicts.isEmpty {
                    cardList(conflicts, title: restoreChanges ? Copy.text("Update", "将更新") : Copy.text("Keep current", "沿用本机布局"))
                }
                if next == library.cards {
                    Text(Copy.text("All of these cards are already here.", "这些卡片已在本机。")).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(Copy.text("Import layouts", "导入卡片布局"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Copy.text("Cancel", "取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Copy.text("Import", "导入")) {
                        do {
                            try library.restore(backup, restoreChanges: restoreChanges)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(next == library.cards).accessibilityIdentifier("importLayouts")
                }
            }
        }
    }

    private func cardList(_ cards: [StackCard], title: String) -> some View {
        Section {
            ForEach(cards) { card in
                HStack {
                    Circle().fill(Color(cardRGB: card.cardRGB)).frame(width: 12, height: 12)
                    Text(card.selectionTitle)
                    Spacer()
                    Text(card.size.dimensions).foregroundStyle(.secondary)
                }
            }
        } header: { Text(title).textCase(nil) }
    }
}
