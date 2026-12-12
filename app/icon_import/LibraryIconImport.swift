import SwiftUI

struct IconReviewItem: Identifiable {
    let card: StackCard
    let missing: [IconSlotIssue]
    var id: UUID { card.id }

    static func scan(_ cards: [StackCard], index: PairedIconIndex,
                     store: PairedIconIndexStore) -> [Self] {
        var items = [Self]()
        for card in cards {
            if Task.isCancelled { break }
            guard let snapshot = store.preview(for: card.id, size: card.size) else { continue }
            let missing = snapshot.occupied.filter {
                store.image(for: $0, on: card, in: index, recordIssues: false) == nil
            }
            if !missing.isEmpty { items.append(Self(card: card, missing: missing)) }
        }
        return items
    }
}

struct LibraryIconImportView: View {
    @Binding var incomingIndex: URL?
    let library: StackLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var transfer = IconTransfer()
    @State private var confirmUndo = false
    @State private var confirmRemoval = false
    @State private var reviews: [IconReviewItem] = []
    @State private var repair: Repair?
    @State private var revision = 0
    @State private var failure: String?
    @Environment(\.scenePhase) private var phase

    private struct Repair: Identifiable {
        let card: StackCard
        let slot: IconSlotIssue
        let index: PairedIconIndex
        var id: String { card.id.uuidString + slot.id }
    }

    private struct ReviewRequest: Equatable {
        let generation: UUID?
        let revision: Int
        let cards: [StackCard]
    }

    var body: some View {
        NavigationStack {
            List {
                PairedIndexImport(incoming: $incomingIndex, transfer: transfer, cards: library.cards)
                if let index = transfer.index, !transfer.busy {
                    Section {
                        NavigationLink {
                            IconBrowser(index: index)
                        } label: {
                            LabeledContent(Copy.text("Device icons", "设备图标"),
                                           value: "\(index.iconCount) / \(index.appCount)")
                                .monospacedDigit()
                        }.accessibilityIdentifier("browseIcons")
                        if transfer.previous != nil {
                            Button(Copy.text("Restore previous index", "恢复上一份索引")) { confirmUndo = true }
                                .accessibilityIdentifier("undoImport")
                        }
                    } footer: {
                        let absent = index.appCount - index.iconCount
                        if absent > 0 {
                            let summary = absent == 1
                                ? "One app had no image in the export. Browse the index to find it."
                                : "\(absent) apps had no image in the export. Browse the index to check which ones."
                            Text(Copy.text(summary,
                                           "有 \(absent) 个 App 在导出时未取得图片，点开索引即可查看。"))
                        }
                    }
                    if !reviews.isEmpty { unassigned(index: index) }
                }
                HelperDownloads()
                if transfer.hasIndexFiles && !transfer.busy {
                    Section {
                        Button(Copy.text("Remove imported icons", "清除已导入的图标"), role: .destructive) {
                            confirmRemoval = true
                        }.accessibilityIdentifier("removeIndex")
                    }
                }
            }
            .navigationTitle(Copy.text("Device icons", "设备图标"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Copy.text("Done", "完成")) { dismiss() }.disabled(transfer.busy)
                }
            }
            .confirmationDialog(Copy.text("Remove all imported icons?", "清除所有已导入的图标？"),
                                isPresented: $confirmRemoval, titleVisibility: .visible) {
                Button(Copy.text("Remove", "清除"), role: .destructive) {
                    Task { await transfer.removeIndex() }
                }
            } message: {
                Text(Copy.text("This removes the current and previous indexes from StackCove. Cards, position names, manual choices and launch actions stay in place. You can import your file again.",
                               "栈湾将清除当前及历史图标索引。卡片、位置名称、手选记录和启动动作都会保留。之后可重新导入原文件。"))
            }
            .confirmationDialog(Copy.text("Restore the previous icon index?", "恢复上一份图标索引？"),
                                isPresented: $confirmUndo, titleVisibility: .visible) {
                Button(Copy.text("Restore", "恢复"), role: .destructive) {
                    if let id = transfer.index?.generation { Task { await transfer.start(.reverting(id)) } }
                }
            } message: {
                if let prior = transfer.previous {
                    Text(Copy.text("Return to \(prior.iconCount) icons. Card layouts and launch actions stay the same.",
                                   "将恢复到 \(prior.iconCount) 张图标。卡片布局和启动动作保持不变。"))
                }
            }
        }
        .sheet(item: $transfer.review) { request in
            IconReplacementView(review: request) {
                transfer.review = nil
                Task {
                    await transfer.start(.importing(request.url), protecting: library.cards, accepting: request.impact)
                }
            }
        }
        .sheet(item: $repair) { edit in
            NavigationStack {
                IconBrowser(index: edit.index, issue: edit.slot, selection: edit.card.iconCorrections?[edit.slot.id]) { choice in
                    guard let generation = edit.index.generation else { return }
                    do {
                        try library.correctIcon(choice, for: edit.slot, on: edit.card.id, generation: generation)
                        transfer.reportChoice(on: edit.card, slot: edit.slot)
                        repair = nil
                    } catch {
                        failure = error.localizedDescription
                        revision &+= 1
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(Copy.text("Cancel", "取消")) { repair = nil }
                    }
                }
                .alert(Copy.text("Check position", "核对卡位"),
                       isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                    Button(Copy.text("Close", "关闭")) { repair = nil }
                } message: { Text(failure ?? "") }
            }
        }
        .onChange(of: phase) { _, next in
            if next == .active { revision &+= 1 }
        }
        .interactiveDismissDisabled(transfer.busy)
        .task { await transfer.load() }
        .task(id: ReviewRequest(generation: transfer.index?.generation, revision: revision, cards: library.cards)) {
            reviews = []
            guard let index = transfer.index, index.iconCount > 0, let store = PairedIconIndexStore.shared else { return }
            let cards = library.cards
            let worker = Task.detached(priority: .utility) { IconReviewItem.scan(cards, index: index, store: store) }
            let missing = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled { reviews = missing }
        }
    }

    private func unassigned(index: PairedIconIndex) -> some View {
        Section {
            ForEach(reviews) { item in
                ForEach(item.missing) { slot in
                    Button { repair = Repair(card: item.card, slot: slot, index: index) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(slot.title)
                                Text(Copy.text("\(item.card.selectionTitle) · Position \(slot.position + 1)",
                                               "\(item.card.selectionTitle) · 位置 \(slot.position + 1)"))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("repair.\(item.card.id).\(slot.position)")
                }
            }
        } header: {
            Text(Copy.text("Positions without an icon", "尚未匹配图标的卡位")).textCase(nil)
        } footer: {
            Text(Copy.text("Tap a position from the last widget preview. Choosing an icon saves it immediately and leaves the launch action unchanged.",
                           "按最近一次小组件预览列出。点开卡位选择图标后立即保存，启动动作保持不变。"))
        }
    }
}

private struct IconReplacementView: View {
    let review: IconTransfer.Review
    let replace: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(review.impact.changes) { change in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(change.title).font(.body.weight(.medium))
                            Text(Copy.text("\(change.cardName) · Position \(change.position + 1)",
                                           "\(change.cardName) · 位置 \(change.position + 1)"))
                                .font(.subheadline).foregroundStyle(.secondary)
                            Label(change.missing
                                  ? Copy.text("Will show the name only", "将只显示名称")
                                  : Copy.text("Will use a different app’s icon", "将匹配到另一个 App 的图标"),
                                  systemImage: change.missing ? "textformat" : "arrow.left.arrow.right")
                                .font(.footnote).foregroundStyle(.secondary)
                        }.padding(.vertical, 3)
                    }
                } header: {
                    Text(review.url.lastPathComponent).textCase(nil)
                } footer: {
                    Text(Copy.text("Based on the last widget preview for each card. Launch actions won't change. Keep your current icons if this file came from another phone.",
                                   "按每张卡片最近一次预览核对。启动动作不会改变。如果文件来自另一台手机，建议保留现有图标。"))
                }
                Section {
                    Button(Copy.text("Keep current icons", "保留现有图标")) { dismiss() }
                        .accessibilityIdentifier("keepCurrentIcons")
                    Button(Copy.text("Replace index anyway", "仍然替换索引"), role: .destructive, action: replace)
                        .accessibilityIdentifier("replaceIndex")
                }
            }
            .navigationTitle(Copy.text("Review icon changes", "核对图标变化"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Copy.text("Cancel", "取消")) { dismiss() }
                }
            }
        }
    }
}
