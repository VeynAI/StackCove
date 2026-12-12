import SwiftUI

@main
struct StackCoveApp: App {
    @State private var library = StackLibrary()
    var body: some Scene {
        WindowGroup { LibraryView(library: library).tint(.cove) }
    }
}

struct LibraryView: View {
    private enum Destination: Identifiable {
        case editor(StackCard), guide, icons, list, layouts(CardBackup)
        var id: String {
            switch self {
            case let .editor(card): card.id.uuidString
            case .guide: "guide"
            case .icons: "icons"
            case .list: "list"
            case .layouts: "layouts"
            }
        }
    }

    let library: StackLibrary
    @State private var destination: Destination?
    @State private var incomingIndex: URL?
    @State private var deletion: StackCard?
    @State private var message: String?
    @State private var pendingURL: URL?
    @State private var revision = 0
    @State private var example = StackCard()
    @State private var importing = false
    @State private var exporting = false
    @State private var reading = false
    @State private var archive: CardBackup?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var cardTransition

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if #unavailable(iOS 27) {
                        Text(AppSelectionGuide.instructions)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let error = library.loadError {
                        ContentUnavailableView {
                            Label(Copy.text("Unable to read cards", "无法读取卡片"), systemImage: "exclamationmark.triangle")
                        } description: { Text(error) } actions: {
                            Button(Copy.text("Try again", "重试")) { library.reload() }
                        }
                    } else if library.cards.isEmpty {
                        firstCard
                    } else {
                        LibraryCards(library: library, revision: revision, transition: cardTransition,
                                     edit: { destination = .editor($0) }, remove: { deletion = $0 },
                                     onError: { message = $0.localizedDescription })
                    }
                }
                .frame(maxWidth: 390).padding(.horizontal, 20).padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable {
                library.reload()
                revision &+= 1
            }
            .navigationTitle(Copy.text("StackCove", "栈湾"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) {
                if library.loadError == nil && library.cards.isEmpty {
                    Button {
                        destination = .editor(StackCard(size: example.size))
                    } label: {
                        Label(Copy.text("New card", "新建卡片"), systemImage: "plus")
                            .font(.body.weight(.medium)).frame(maxWidth: 340, minHeight: 36)
                    }
                    .buttonStyle(.glassProminent).tint(.coveAction).padding(.horizontal, 20).padding(.bottom, 6)
                    .accessibilityIdentifier("newCard")
                }
            }
            .disabled(reading)
            .accessibilityHidden(destination != nil)
            .overlay { if reading { ProgressView() } }
        }
        .sheet(item: $destination, onDismiss: didDismiss) { sheet in
            switch sheet {
            case .list: CardListView(library: library)
            case .guide: NavigationStack { SetupGuide() }
            case .icons: LibraryIconImportView(incomingIndex: $incomingIndex, library: library)
            case let .layouts(backup): CardRestoreView(backup: backup, library: library)
            case let .editor(card):
                if !reduced, library.cards.contains(where: { $0.id == card.id }) {
                    CardEditor(card: card, library: library)
                        .navigationTransition(.zoom(sourceID: card.id, in: cardTransition))
                } else {
                    CardEditor(card: card, library: library)
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.stackCoveCards]) { selection in
            switch selection {
            case let .success(url): readBackup(url)
            case let .failure(error): showFileError(error)
            }
        }
        .fileExporter(isPresented: $exporting, document: archive, contentType: .stackCoveCards,
                      defaultFilename: CardBackup.filename()) { result in
            archive = nil
            if case let .failure(error) = result { showFileError(error) }
        }
        .alert(Copy.text("Delete card?", "删除卡片？"), isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { card in
            Button(Copy.text("Delete", "删除"), role: .destructive) {
                do { try library.delete(card) } catch { message = error.localizedDescription }
            }
            Button(Copy.text("Cancel", "取消"), role: .cancel) {}
        } message: { card in
            Text(Copy.text("Widgets using “\(card.selectionTitle)” will need another card. Undo the last deletion from the library menu before closing StackCove.",
                           "使用「\(card.selectionTitle)」的小组件需重新选卡。关闭栈湾前可在左上角菜单撤销最近一次删除。"))
        }
        .alert(Copy.text("StackCove", "栈湾"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(Copy.text("Close", "关闭"), role: .cancel) {}
        } message: { Text(message ?? "") }
        .onOpenURL { url in
            pendingURL = url
            if UIApplication.shared.applicationState == .active { openPendingRoute() }
        }
        .onChange(of: reading || exporting || importing || message != nil || deletion != nil) { _, blocked in
            if !blocked { openPendingRoute() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            revision &+= 1
            openPendingRoute()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Menu {
                Button { destination = .list } label: {
                    Label(Copy.text("Card list", "卡片清单"), systemImage: "list.bullet")
                }.accessibilityIdentifier("cardList").disabled(library.cards.isEmpty || library.loadError != nil)
                if library.lastDeletion != nil {
                    Button {
                        do { try library.undoDeletion() } catch { message = error.localizedDescription }
                    } label: { Label(Copy.text("Undo delete", "撤销删除"), systemImage: "arrow.uturn.backward") }
                }
                Button {
                    archive = CardBackup(cards: library.cards)
                    exporting = true
                } label: { Label(Copy.text("Export layouts", "导出卡片布局"), systemImage: "square.and.arrow.up") }
                    .disabled(library.cards.isEmpty || library.loadError != nil)
                Button { importing = true } label: {
                    Label(Copy.text("Import layouts", "导入卡片布局"), systemImage: "square.and.arrow.down")
                }.disabled(library.loadError != nil)
            } label: { Image(systemName: "ellipsis") }
            .accessibilityLabel(Copy.text("Library menu", "卡片菜单")).accessibilityIdentifier("libraryMenu")
            Button { destination = .guide } label: { Image(systemName: "questionmark.circle") }
                .accessibilityLabel(Copy.text("Home Screen guide", "桌面添加指南"))
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if #available(iOS 27, *) {
                Button { destination = .icons } label: { Image(systemName: "macbook.and.iphone") }
                    .accessibilityLabel(Copy.text("Device icons", "设备图标"))
                    .accessibilityIdentifier("openIconImport")
            }
            if !library.cards.isEmpty && library.loadError == nil {
                Button { destination = .editor(StackCard()) } label: {
                    Label(Copy.text("New card", "新建卡片"), systemImage: "plus")
                }
                .buttonStyle(.glassProminent).tint(.coveAction)
                .accessibilityIdentifier("newCard")
            }
        }
    }

    private var firstCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(Copy.text("Your first card", "你的第一张卡片"))
                .font(.system(.largeTitle, design: .rounded, weight: .medium)).accessibilityAddTraits(.isHeader)
            Picker(Copy.text("Size", "尺寸"), selection: $example.size) {
                ForEach(CardSize.allCases, id: \.self) { size in
                    Text(verbatim: size.dimensions).accessibilityLabel(size.description).tag(size)
                }
            }.pickerStyle(.segmented).accessibilityIdentifier("exampleSize")
            Button { destination = .editor(StackCard(size: example.size)) } label: {
                CardPreview(card: example)
            }
            .buttonStyle(CovePressStyle()).accessibilityLabel(example.size.description)
            .animation(reduced ? nil : .easeInOut(duration: 0.20), value: example.size)
            VStack(alignment: .leading, spacing: 9) {
                Text(example.size.description).font(.body.weight(.medium))
                if #available(iOS 27, *) {
                    Text(Copy.text("Save the card and add a widget of the same size. While the icons jiggle, tap the widget, choose the card, then choose Open App for a position.",
                                   "保存后，在主屏幕添加同尺寸的栈湾小组件。趁图标还在晃动，轻点组件绑定卡片，再点一个位置，选「打开 App」。"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }.padding(.top, 18).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func didDismiss() {
        incomingIndex = nil
        revision &+= 1
        openPendingRoute()
    }

    private func openPendingRoute() {
        guard let url = pendingURL else { return }
        if case let .editor(current) = destination, StackRoute(url: url) == .card(current.id) {
            pendingURL = nil
            return
        }
        guard destination == nil, !reading, !exporting, !importing, message == nil, deletion == nil else { return }
        pendingURL = nil
        if url.isFileURL {
            switch url.pathExtension.lowercased() {
            case "stackcovecards": readBackup(url)
            case "stackcoveindex":
                if #available(iOS 27, *) {
                    incomingIndex = url
                    destination = .icons
                } else {
                    message = Copy.text("Device icons require iOS 27 or later.", "使用设备图标需要 iOS 27 或更高版本。")
                }
            default: break
            }
            return
        }
        guard let route = StackRoute(url: url) else { return }
        switch route {
        case .library: destination = .guide
        case .create: destination = .editor(StackCard())
        case let .createSized(size): destination = .editor(StackCard(size: size))
        case let .card(id): destination = library.cards.first { $0.id == id }.map(Destination.editor) ?? .guide
        case let .legacyStack(id):
            let ids = (try? StackDisk.shared().legacyCardIDs(for: id)) ?? []
            destination = ids.compactMap { id in library.cards.first { $0.id == id } }.first.map(Destination.editor) ?? .guide
        }
    }

    private func readBackup(_ url: URL) {
        guard !reading else { return }
        reading = true
        Task {
            defer { reading = false }
            do {
                let backup = try await Task.detached { try CardBackup(reading: url) }.value
                destination = .layouts(backup)
            } catch { showFileError(error) }
        }
    }

    private func showFileError(_ error: Error) {
        if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
    }
}
