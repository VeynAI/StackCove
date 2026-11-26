import SwiftUI

@main
struct StackCoveApp: App {
    @State private var library = StackLibrary()
    var body: some Scene {
        WindowGroup { LibraryView(library: library).tint(.cove) }
    }
}

struct LibraryView: View {
    let library: StackLibrary
    @State private var editor: StackCard?
    @State private var showGuide = false
    @State private var showIconImport = false
    @State private var incomingIndex: URL?
    @State private var deletion: StackCard?
    @State private var message: String?
    @State private var pendingRoute: StackRoute?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var cardTransition

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .center, spacing: 9) {
                        Image("CoveMark").resizable().frame(width: 31, height: 31)
                            .background(Color.cove.gradient, in: .rect(cornerRadius: 8))
                        Text(Copy.text("StackCove", "栈湾")).font(.subheadline.weight(.semibold))
                        Spacer()
                        if #available(iOS 27, *) {
                            Button { showIconImport = true } label: { Image(systemName: "macbook.and.iphone").font(.title3) }
                                .accessibilityLabel(Copy.text("Device icons", "设备图标"))
                                .accessibilityIdentifier("openIconImport")
                        }
                        Button { showGuide = true } label: { Image(systemName: "questionmark.circle").font(.title3) }
                            .accessibilityLabel(Copy.text("Home Screen guide", "桌面添加指南"))
                    }
                    Text(Copy.text("Your cards", "我的卡片")).font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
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
                        emptyState
                    } else {
                        ForEach(library.cards) { card in
                            HStack(alignment: .top, spacing: 8) {
                                Button { editor = card } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(card.selectionTitle)
                                            .font(.system(.headline, design: .rounded, weight: .medium))
                                            .lineLimit(1)
                                        CardPreview(card: card)
                                    }
                                    .contentShape(Rectangle())
                                }.buttonStyle(CovePressStyle())
                                .matchedTransitionSource(id: card.id, in: cardTransition)
                                .accessibilityLabel(card.selectionTitle).accessibilityIdentifier("card.\(card.id)")
                                Menu {
                                    Button(Copy.text("Edit card", "编辑卡片")) { editor = card }
                                    if let index = library.cards.firstIndex(where: { $0.id == card.id }) {
                                        if index > 0 { Button(Copy.text("Move up", "上移")) { move(card, by: -1) } }
                                        if index + 1 < library.cards.count { Button(Copy.text("Move down", "下移")) { move(card, by: 1) } }
                                    }
                                    Button(Copy.text("Delete card", "删除卡片"), role: .destructive) { deletion = card }
                                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 32) }
                                .accessibilityLabel(Copy.text("Card actions", "卡片操作"))
                                .accessibilityIdentifier("actions.\(card.id)")
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }.padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 18)
            }
            .background {
                LinearGradient(colors: scheme == .dark ? [Color(red: 0.04, green: 0.13, blue: 0.14), Color(.systemBackground)] : [Color(red: 0.88, green: 0.96, blue: 0.94), Color(red: 0.98, green: 0.98, blue: 0.96)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            }
            .safeAreaInset(edge: .bottom) {
                if library.loadError == nil {
                    Button { editor = StackCard() } label: {
                        Label(Copy.text("New card", "新建卡片"), systemImage: "plus")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 41)
                    }.buttonStyle(.glassProminent).padding(.horizontal, 22).padding(.bottom, 5)
                    .accessibilityIdentifier("newCard")
                }
            }
        }
        .sheet(item: $editor) { request in
            if !reduced, library.cards.contains(where: { $0.id == request.id }) {
                CardEditor(card: request, library: library)
                    .navigationTransition(.zoom(sourceID: request.id, in: cardTransition))
            } else {
                CardEditor(card: request, library: library)
            }
        }
        .sheet(isPresented: $showIconImport, onDismiss: { incomingIndex = nil }) {
            LibraryIconImportView(incomingIndex: $incomingIndex)
        }
        .sheet(isPresented: $showGuide) { NavigationStack { SetupGuide() } }
        .alert(Copy.text("Delete card?", "删除卡片？"), isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { card in
            Button(Copy.text("Delete", "删除"), role: .destructive) {
                do { try library.delete(card) } catch { message = error.localizedDescription }
            }
            Button(Copy.text("Cancel", "取消"), role: .cancel) {}
        } message: { card in
            if let title = card.visibleTitle {
                Text(Copy.text("Widgets for “\(title)” will need another card.", "绑定「\(title)」的组件需要重新选择卡片。"))
            } else {
                Text(Copy.text("Widgets using this card will need another card.", "使用这张卡片的组件需要重新选择卡片。"))
            }
        }
        .alert(Copy.text("StackCove", "栈湾"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(Copy.text("Close", "关闭"), role: .cancel) {}
        } message: { Text(message ?? "") }
        .onOpenURL { url in
            if url.isFileURL, url.pathExtension.lowercased() == "stackcoveindex" {
                if #available(iOS 27, *) {
                    incomingIndex = url
                    showIconImport = true
                } else {
                    message = Copy.text("Device icons require iOS 27 or later.", "使用设备图标需要 iOS 27 或更高版本。")
                }
                return
            }
            guard let route = StackRoute(url: url) else { return }
            pendingRoute = route
            if UIApplication.shared.applicationState == .active { openPendingRoute() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            openPendingRoute()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image("CoveMark").resizable().scaledToFit().frame(width: 162, height: 162)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(Copy.text("Your first card", "你的第一张卡片")).font(.title2.bold())
                Text(Copy.text("Choose a card size, then add it to your Home Screen.", "选择卡片尺寸，再把它添加到主屏幕。"))
                    .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 270)
            }
        }.padding(.vertical, 35).frame(maxWidth: .infinity)
    }

    private func openPendingRoute() {
        guard let route = pendingRoute else { return }
        pendingRoute = nil
        switch route {
        case .library: showGuide = true
        case .create: editor = StackCard()
        case let .createSized(size): editor = StackCard(size: size)
        case let .card(id):
            editor = library.cards.first { $0.id == id }
            if editor == nil { showGuide = true }
        case let .legacyStack(id):
            let ids = (try? StackDisk.shared().legacyCardIDs(for: id)) ?? []
            editor = ids.compactMap { id in library.cards.first { $0.id == id } }.first
            if editor == nil { showGuide = true }
        }
    }

    private func move(_ card: StackCard, by offset: Int) {
        do { try library.move(card, by: offset) } catch { message = error.localizedDescription }
    }
}
