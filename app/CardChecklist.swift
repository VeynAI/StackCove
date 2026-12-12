import SwiftUI
import UniformTypeIdentifiers

/// A guide for rebuilding a widget by hand. This file is never read as a card
/// archive and cannot configure the system's shortcut selections.
struct CardChecklist: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    static var notice: String {
        Copy.text("Each card shows the last widget to refresh. Use the position numbers in Edit Widget to set up actions again. The text file includes app and shortcut names.",
                  "每张卡片只记录最近刷新的一个小组件。请按「编辑小组件」中的位置编号重新选择动作。导出的文本包含 App 和快捷指令名称。")
    }
    static var unavailable: String { Copy.text("No widget preview yet", "还没有小组件预览") }

    struct Line: Identifiable {
        let id: Int
        let grid: Int
        let title: String?
        var number: String { Copy.text("Position \(id + 1)", "位置 \(id + 1)") }
        var location: String { Copy.text("Cell \(grid + 1)", "桌面第 \(grid + 1) 格") }
        var name: String { title ?? Copy.text("Empty", "空位") }
    }

    static func lines(for card: StackCard, snapshot: WidgetPreviewSnapshot?) -> [Line] {
        guard let snapshot, card.size == snapshot.size, snapshot.titles.count == card.size.capacity else { return [] }
        return card.orderedSlots.enumerated().map { grid, field in
            Line(id: field, grid: grid, title: snapshot.titles[field])
        }.sorted { $0.id < $1.id }
    }

    let text: String

    init(cards: [StackCard], previews: [UUID: WidgetPreviewSnapshot]) {
        func clean(_ value: String) -> String {
            value.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
        }
        var rows = [Copy.text("StackCove · Home Screen checklist", "栈湾 · 桌面配置清单"), Self.notice]
        for card in cards {
            rows += ["", clean(card.selectionTitle) + " · " + card.size.dimensions]
            let lines = Self.lines(for: card, snapshot: previews[card.id])
            if lines.isEmpty { rows.append(Self.unavailable) }
            for line in lines {
                let moved = line.id == line.grid ? "" : " · " + line.location
                rows.append("\(line.number)\(moved)  \(clean(line.name))")
            }
        }
        text = rows.joined(separator: "\n") + "\n"
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents,
              let string = String(data: bytes, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
        text = string
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct CardListView: View {
    let library: StackLibrary
    @State private var previews: [UUID: WidgetPreviewSnapshot] = [:]
    @State private var loading = true
    @State private var editing = false
    @State private var exporting = false
    @State private var document: CardChecklist?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(library.cards) { card in
                        row(card)
                    }
                    .onMove { offsets, destination in
                        do { try library.move(fromOffsets: offsets, toOffset: destination) }
                        catch { self.error = error.localizedDescription }
                    }
                } footer: {
                    if editing {
                        Text(Copy.text("Drag to change the order in StackCove. Manage Home Screen stacks separately.",
                                       "拖动右侧手柄调整栈湾里的顺序。桌面叠放顺序由 iOS 单独管理。"))
                    } else if #available(iOS 27, *) { Text(CardChecklist.notice) }
                }
                if !editing, !previews.isEmpty {
                    Button {
                        document = CardChecklist(cards: library.cards, previews: previews)
                        exporting = true
                    } label: {
                        Label(Copy.text("Export text checklist", "导出文字清单"), systemImage: "square.and.arrow.up")
                    }.accessibilityIdentifier("exportChecklist")
                }
            }
            .environment(\.editMode, .constant(editing ? .active : .inactive))
            .navigationTitle(Copy.text("Card list", "卡片清单"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if library.cards.count > 1 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(editing ? Copy.text("View list", "查看清单") : Copy.text("Reorder", "排序")) {
                            editing.toggle()
                        }.accessibilityIdentifier("reorderCards")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Copy.text("Done", "完成")) { dismiss() }.accessibilityIdentifier("closeCardList")
                }
            }
        }
        .task {
            defer { loading = false }
            guard #available(iOS 27, *), let store = PairedIconIndexStore.shared else { return }
            let cards = library.cards
            let job = Task.detached(priority: .userInitiated) {
                var result: [UUID: WidgetPreviewSnapshot] = [:]
                for card in cards {
                    if Task.isCancelled { break }
                    result[card.id] = store.preview(for: card.id, size: card.size)
                }
                return result
            }
            let next = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { previews = next }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .plainText,
                      defaultFilename: CardBackup.filename() + "-positions") { result in
            document = nil
            if case let .failure(problem) = result, (problem as NSError).code != NSUserCancelledError {
                error = problem.localizedDescription
            }
        }
        .alert(Copy.text("Card list", "卡片清单"),
               isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(Copy.text("Close", "关闭"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private func row(_ card: StackCard) -> some View {
        let lines = CardChecklist.lines(for: card, snapshot: previews[card.id])
        let label = HStack(spacing: 10) {
            Circle().fill(Color(cardRGB: card.cardRGB)).frame(width: 12, height: 12).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.selectionTitle)
                if #available(iOS 27, *), lines.isEmpty && !editing && !loading {
                    Text(CardChecklist.unavailable).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(card.size.dimensions).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        if editing || lines.isEmpty { label }
        else {
            DisclosureGroup {
                ForEach(lines) { line in
                    LabeledContent {
                        Text(line.name).foregroundStyle(line.title == nil ? .secondary : .primary)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(line.number).monospacedDigit()
                            if line.id != line.grid { Text(line.location).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            } label: { label }
            .accessibilityIdentifier("checklist.\(card.id)")
        }
    }
}
