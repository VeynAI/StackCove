import SwiftUI

struct CardEditor: View {
    let library: StackLibrary
    @State private var card: StackCard
    @State private var error: String?
    private let initial: StackCard
    @State private var contents = CardContents()
    @State private var selection: Int?
    @State private var history: [StackCard] = []
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss

    init(card: StackCard, library: StackLibrary) {
        self.library = library
        self.initial = card
        _card = State(initialValue: card)
    }

    private struct PreviewRequest: Equatable {
        let active: Bool
        let size: CardSize
        let corrections: [String: String]?
    }

    private var reviewSlots: [IconSlotIssue] {
        if !contents.hasSnapshot { return contents.legacyIssues }
        return card.orderedSlots.compactMap { contents.slots[$0] }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(Copy.text("Card label (optional)", "卡片标签（选填）"), text: $card.name)
                        .accessibilityIdentifier("cardName").submitLabel(.done)
                    Picker(Copy.text("Size", "尺寸"), selection: $card.size) {
                        ForEach(CardSize.allCases, id: \.self) { size in
                            Text(verbatim: size.dimensions).tag(size)
                        }
                    }.pickerStyle(.segmented).accessibilityIdentifier("cardSize")
                    if let original = library.cards.first(where: { $0.id == card.id }), original.size != card.size {
                        Text(Copy.text("Add a widget of the new size on your Home Screen and configure its positions.", "请在桌面添加新尺寸的组件，并为其选择 App。"))
                    }
                }
                positionEditor
                CardColors(card: $card)
                if let index = contents.index, index.iconCount > 0, !reviewSlots.isEmpty {
                    matches(in: index)
                }
            }
            .navigationTitle(library.cards.contains { $0.id == card.id } ? Copy.text("Edit card", "编辑卡片") : Copy.text("New card", "新建卡片"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Copy.text("Cancel", "取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Copy.text("Save", "保存")) {
                        do {
                            card.name = card.name.trimmingCharacters(in: .whitespacesAndNewlines)
                            try library.save(card)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.accessibilityIdentifier("saveCard")
                }
            }
        }
        .interactiveDismissDisabled(card != initial)
        .onChange(of: card.size) { selection = nil; contents = CardContents() }
        .task(id: PreviewRequest(active: phase == .active, size: card.size, corrections: card.iconCorrections)) {
            guard #available(iOS 27, *), phase == .active, card.size == initial.size,
                  library.cards.contains(where: { $0.id == card.id }) else { return }
            let updated = await CardContents.load(card: card, forEditor: true)
            if !Task.isCancelled { contents = updated }
        }
        .alert(Copy.text("Unable to save card", "无法保存卡片"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(Copy.text("Close", "关闭"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private var positionEditor: some View {
        Section {
            Group {
                if #available(iOS 27, *) {
                    CardPreview(card: card, contents: contents, selected: selection, select: select, swap: swap)
                } else { CardPreview(card: card) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("editorPreview")
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .sensoryFeedback(.selection, trigger: selection)
            if !history.isEmpty || card.slotOrder != nil {
                HStack {
                    Button {
                        if let saved = history.popLast() { card.restorePositionOrder(from: saved) }
                        selection = nil
                    } label: { Label(Copy.text("Undo", "撤销"), systemImage: "arrow.uturn.backward") }
                        .disabled(history.isEmpty).accessibilityIdentifier("undoSwap")
                    Spacer()
                    Button(Copy.text("Reset order", "恢复默认顺序")) {
                        history.append(card)
                        card.resetPositionOrder()
                        selection = nil
                    }.disabled(card.slotOrder == nil).accessibilityIdentifier("resetOrder")
                }
                .buttonStyle(.borderless).font(.subheadline).listRowBackground(Color.clear)
            }
        } header: {
            Text(card.size.description).textCase(nil)
        } footer: {
            if #available(iOS 27, *) {
                if let selection {
                    Text(Copy.text("Position \(selection + 1) selected. Tap another to swap, or tap it again to cancel.",
                                   "已选位置 \(selection + 1)。轻点另一格交换，再点本格取消。"))
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Copy.text("Drag or tap two positions to swap, including empty ones.",
                                       "拖动或依次轻点两格即可交换，空位也可以。"))
                        Text(contents.hasSnapshot && !contents.slots.isEmpty
                             ? Copy.text("This preview shows the last widget to refresh. Saving reorders all widgets using this card. Position numbers in Edit Widget stay the same.",
                                         "预览来自最近刷新的小组件。保存会改变所有使用此卡片的小组件顺序，系统中的位置编号保持不变。")
                             : Copy.text("Touch and hold a blank area of the Home Screen. When the icons jiggle, tap the widget to assign apps.",
                                         "长按主屏幕空白处，等图标开始晃动后轻点小组件，为对应编号选择 App。"))
                    }
                }
            } else { Text(AppSelectionGuide.instructions) }
        }
    }

    private func select(_ position: Int) {
        if let selection { swap(selection, position) }
        else { selection = position }
    }

    private func swap(_ first: Int, _ second: Int) {
        selection = nil
        let order = card.orderedSlots
        guard first != second, let a = order.firstIndex(of: first), let b = order.firstIndex(of: second) else { return }
        history.append(card)
        withAnimation(reduced ? nil : .easeInOut(duration: 0.18)) { card.swapPositions(a, b) }
    }

    private func matches(in index: PairedIconIndex) -> some View {
        Section {
            ForEach(reviewSlots) { issue in
                let chosen = card.iconCorrections?[issue.id]
                NavigationLink {
                    DeviceIconChoice(index: index, issue: issue, selection: chosen) { id in
                        card.setIconChoice(id, for: issue.id)
                    }
                } label: {
                    HStack(spacing: 12) {
                        IconThumbnail(image: contents.icons[issue.position])
                        VStack(alignment: .leading, spacing: 3) {
                            Text(issue.title)
                            let field = Copy.text("Position \(issue.position + 1)", "位置 \(issue.position + 1)")
                            let detail = chosen.flatMap { index.apps[$0]?.displayName(for: issue.title) }
                            let state = contents.icons[issue.position] == nil
                                ? Copy.text("Choose icon", "选择图标")
                                : detail ?? Copy.text("Automatic", "自动匹配")
                            Text("\(field) · \(state)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.accessibilityIdentifier("match.\(issue.position)")
            }
        } header: {
            Text(Copy.text("Review icons", "核对图标")).textCase(nil)
        } footer: {
            Text(Copy.text("A manual choice changes the image only. Save to update the widget.",
                           "手选图标只改变外观。点右上角「保存」后更新桌面。"))
        }
    }
}

private struct CardColors: View {
    @Binding var card: StackCard
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var selection

    var body: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 2)], alignment: .leading, spacing: 4) {
                ForEach(CoveTint.allCases, id: \.self) { tint in
                    let selected = card.cardRGB == tint.rawValue
                    Button {
                        withAnimation(reduced ? nil : .easeOut(duration: 0.18)) {
                            card.tintRGB = tint.rawValue
                        }
                    } label: {
                        ZStack {
                            Circle().fill(Color(cardRGB: tint.rawValue)).frame(width: 31, height: 31)
                            if selected {
                                Circle().strokeBorder(.primary, lineWidth: 1.5).frame(width: 39, height: 39)
                                    .matchedGeometryEffect(id: "selection", in: selection)
                                Image(systemName: "checkmark").font(.caption.weight(.medium)).foregroundStyle(.white)
                            }
                        }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(CovePressStyle()).accessibilityLabel(tint.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("tint." + String(tint.rawValue, radix: 16))
                }
            }
            ColorPicker(Copy.text("Custom color", "自选颜色"), selection: Binding(
                get: { Color(cardRGB: card.cardRGB) },
                set: { card.tintRGB = $0.cardRGB(in: environment) }
            ), supportsOpacity: false)
        } header: {
            Text(Copy.text("Card color", "卡片颜色")).textCase(nil)
        }
    }
}
