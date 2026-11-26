import SwiftUI

struct CardEditor: View {
    let library: StackLibrary
    @State private var card: StackCard
    @State private var error: String?
    @State private var index: PairedIconIndex?
    @State private var issues: [IconSlotIssue] = []
    @Environment(\.dismiss) private var dismiss

    init(card: StackCard, library: StackLibrary) {
        self.library = library
        _card = State(initialValue: card)
    }

    private var visibleIssues: [IconSlotIssue] { issues.filter { $0.position < card.size.capacity } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(Copy.text("Card label (optional)", "卡片标签（选填）"), text: $card.name)
                        .accessibilityIdentifier("cardName")
                    Picker(Copy.text("Size", "尺寸"), selection: $card.size) {
                        ForEach(CardSize.allCases, id: \.self) { size in
                            Text(verbatim: size.dimensions).tag(size)
                        }
                    }.pickerStyle(.segmented).accessibilityIdentifier("cardSize")
                    if let original = library.cards.first(where: { $0.id == card.id }), original.size != card.size {
                        Text(Copy.text("Add a widget of the new size on your Home Screen and configure its positions.", "请在桌面添加新尺寸的组件，并为其选择 App。"))
                    }
                }
                Section {
                    CardPreview(card: card)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("editorPreview")
                } header: { Text(card.size.description) } footer: {
                    if #available(iOS 27, *) {
                        Text(Copy.text("Choose the app for each numbered position in Edit Widget on the Home Screen.",
                                       "在主屏幕长按卡片，进入「编辑小组件」，为对应编号的位置选择 App。"))
                    } else {
                        Text(AppSelectionGuide.instructions)
                    }
                }
                CardColors(card: $card)
                if let index, !visibleIssues.isEmpty {
                    Section(Copy.text("Review icon matches", "核对卡位图标")) {
                        ForEach(visibleIssues) { issue in
                            NavigationLink {
                                DeviceIconChoice(index: index, issue: issue, selection: card.iconCorrections?[issue.id]) { id in
                                    var choices = card.iconCorrections ?? [:]
                                    choices[issue.id] = id
                                    card.iconCorrections = choices.isEmpty ? nil : choices
                                }
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(Copy.text("Configuration position \(issue.position + 1) · \(issue.title)", "配置位置 \(issue.position + 1) · \(issue.title)"))
                                    if let id = card.iconCorrections?[issue.id], let app = index.apps[id] {
                                        Text(app.displayName(for: issue.title)).font(.caption)
                                    }
                                }
                            }
                        }
                    }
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
        .task {
            guard let store = PairedIconIndexStore.shared else { return }
            let id = card.id
            let (imported, found) = await Task.detached {
                let found = store.issues(on: id)
                guard !found.isEmpty, let bytes = try? store.contents(),
                      let index = try? PairedIconIndex(data: bytes) else { return (nil as PairedIconIndex?, [IconSlotIssue]()) }
                return (Optional(index), found)
            }.value
            index = imported
            issues = found
        }
        .alert(Copy.text("Unable to save card", "无法保存卡片"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(Copy.text("Close", "关闭"), role: .cancel) {}
        } message: { Text(error ?? "") }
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
                        withAnimation(reduced ? nil : .spring(response: 0.30, dampingFraction: 0.85)) {
                            card.tintRGB = tint.rawValue
                        }
                    } label: {
                        ZStack {
                            Circle().fill(Color(cardRGB: tint.rawValue).gradient).frame(width: 31, height: 31)
                            if selected {
                                Circle().strokeBorder(.primary, lineWidth: 1.5).frame(width: 39, height: 39)
                                    .matchedGeometryEffect(id: "selection", in: selection)
                                Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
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
            Text(Copy.text("Card color", "卡片颜色"))
        }
    }
}

private struct DeviceIconChoice: View {
    let index: PairedIconIndex
    let issue: IconSlotIssue
    let selection: String?
    let choose: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let name = IconName.normalize(issue.title)
        let candidates = index.candidates(for: name)
        let text = IconName.normalize(search)
        let apps = index.apps.values.filter { app in
            text.isEmpty || ([app.name, app.bundleID] + (app.aliases ?? [])).contains { IconName.normalize($0).contains(text) }
        }.sorted { ($0.name, $0.bundleID) < ($1.name, $1.bundleID) }
        List {
            Button(Copy.text("Use automatic matching", "使用自动匹配")) { choose(nil); dismiss() }
            let matches = apps.filter { candidates.contains($0.bundleID) }
            if !matches.isEmpty {
                Section(Copy.text("Matches for “\(issue.title)”", "「\(issue.title)」的候选图标")) {
                    ForEach(matches, id: \.bundleID) { app in row(app) }
                }
            }
            let others = apps.filter { !candidates.contains($0.bundleID) }
            if !others.isEmpty {
                Section(Copy.text("Other installed apps", "其他已安装的 App")) {
                    ForEach(others, id: \.bundleID) { app in row(app) }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle(issue.title)
    }

    private func row(_ app: PairedIconIndex.Entry) -> some View {
        Button {
            choose(app.bundleID)
            dismiss()
        } label: {
            HStack {
                DeviceIconPreview(index: index, bundleID: app.bundleID)
                VStack(alignment: .leading) {
                    Text(app.displayName(for: issue.title))
                    Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                }
                if app.bundleID == selection { Spacer(); Image(systemName: "checkmark") }
            }
        }
    }
}

private struct DeviceIconPreview: View {
    let index: PairedIconIndex
    let bundleID: String
    @State private var icon: UIImage?
    var body: some View {
        Group {
            if let icon { Image(uiImage: icon).resizable().scaledToFit() }
            else { Image(systemName: "app.dashed").foregroundStyle(.secondary) }
        }
        .frame(width: 36, height: 36).clipShape(.rect(cornerRadius: 8))
        .task(id: bundleID) {
            let data = await Task.detached { PairedIconIndexStore.shared?.image(bundleID, in: index)?.color }.value
            if !Task.isCancelled { icon = data.flatMap { UIImage(data: $0) } }
        }
    }
}
