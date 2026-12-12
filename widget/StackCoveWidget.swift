import AppIntents
import SwiftUI
import WidgetKit

enum WidgetContent {
    case card(StackCard), placeholder, gallery, create, choose, removed, sizeChanged, unavailable
}

struct CardEntry<Configuration: CardConfiguration>: TimelineEntry {
    let date = Date()
    let content: WidgetContent
    let configuration: Configuration
    var retryIconRead = false
    var images: [Int: StoreIconImages] = [:]
}

struct CardTimeline<Configuration: CardConfiguration>: AppIntentTimelineProvider {
    let size: CardSize

    func placeholder(in context: Context) -> CardEntry<Configuration> {
        CardEntry(content: .placeholder, configuration: Configuration())
    }
    func snapshot(for configuration: Configuration, in context: Context) async -> CardEntry<Configuration> {
        // The gallery must never reveal the user's cards or actions. A Home
        // Screen placeholder must also never suggest that a position is set.
        guard context.isPreview else { return await entry(for: configuration, refresh: false) }
        if #available(iOS 27, *) { return CardEntry(content: .gallery, configuration: Configuration()) }
        return placeholder(in: context)
    }
    func timeline(for configuration: Configuration, in context: Context) async -> Timeline<CardEntry<Configuration>> {
        let entry = await entry(for: configuration, refresh: true)
        let policy: TimelineReloadPolicy = if case .unavailable = entry.content {
            .after(Date.now.addingTimeInterval(300))
        } else if entry.retryIconRead { .after(Date.now.addingTimeInterval(300)) } else { .never }
        return Timeline(entries: [entry], policy: policy)
    }
    private func entry(for configuration: Configuration, refresh: Bool) async -> CardEntry<Configuration> {
        var entry = current(configuration)
        guard case let .card(card) = entry.content, #available(iOS 27, *),
              let selected = configuration as? any AppSlotConfiguration else { return entry }
        guard let store = PairedIconIndexStore.shared else { return entry }
        let snapshot = WidgetPreviewSnapshot(size: size, titles: selected.slots.map { target in
            target.map { String(localized: $0.displayRepresentation.title) }
        })
        if refresh { try? store.savePreview(snapshot, for: card.id) }
        do {
            guard snapshot.titles.contains(where: { $0 != nil }), let index = try store.load() else { return entry }
            for slot in snapshot.occupied {
                entry.images[slot.position] = store.image(for: slot, on: card, in: index, recordIssues: refresh)
            }
        } catch {
            // Preserve the configured launch buttons if the shared file is temporarily inaccessible.
            entry.retryIconRead = true
        }
        return entry
    }

    private func current(_ configuration: Configuration) -> CardEntry<Configuration> {
        let content: WidgetContent
        do {
            let cards = try StackDisk.shared().read()
            if let id = configuration.card?.id {
                if let card = cards.first(where: { $0.id == id }) {
                    content = card.size == size ? .card(card) : .sizeChanged
                } else { content = .removed }
            } else {
                content = cards.contains { $0.size == size } ? .choose : .create
            }
        } catch { content = .unavailable }
        return CardEntry(content: content, configuration: configuration)
    }
}

struct WidgetFace<Slot: View>: View {
    let content: WidgetContent
    let size: CardSize
    @ViewBuilder let slot: (Int, CGFloat) -> Slot
    private var rgb: UInt32 {
        if case let .card(card) = content { return card.cardRGB }
        return CoveTint.teal.rawValue
    }
    var body: some View {
        Group {
            switch content {
            case let .card(card):
                let order = card.orderedSlots
                ZStack {
                    // An explicit edit target covers the gutters. With widgetURL
                    // alone, SpringBoard may route a near miss to a nearby action.
                    Link(destination: StackRoute.card(card.id).url) { Color.clear.contentShape(.rect) }
                        .accessibilityHidden(true)
                    CardFace(size: size) { visual, side in slot(order[visual], side) }
                }
                .widgetURL(StackRoute.card(card.id).url)
            case .placeholder:
                Color.clear
            case .gallery:
                CardFace(size: size) { index, side in
                    GalleryIcon(index: index, side: side)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: size.description))
            case .create: message("rectangle", Copy.text("Create a \(size.dimensions) card", "创建 \(size.dimensions) 卡片"), Copy.text("Tap to open StackCove.", "轻点打开栈湾。"), .createSized(size))
            case .sizeChanged: message("rectangle.expand.vertical", Copy.text("Card size changed", "卡片尺寸已更改"), Copy.text("Add the matching widget on your Home Screen.", "请在桌面添加对应尺寸的组件。"), .library)
            case .choose: message("rectangle.stack", Copy.text("Choose a card", "选择卡片"), Copy.text("In Home Screen edit mode, tap this widget.", "在主屏幕编辑模式下轻点此组件。"), .library)
            case .removed: message("rectangle.stack.badge.minus", Copy.text("Card removed", "卡片已移除"), Copy.text("Choose a new card in Edit Widget.", "在「编辑小组件」中重新选择卡片。"), .library)
            case .unavailable: message("lock", Copy.text("Cards unavailable", "暂时无法读取卡片"), Copy.text("Unlock iPhone and open StackCove.", "解锁 iPhone 后打开栈湾。"), .library)
            }
        }
        .containerBackground(for: .widget) {
            CardGradient(rgb: rgb)
        }
    }
    private func message(_ icon: String, _ title: String, _ subtitle: String, _ route: StackRoute) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).widgetURL(route.url)
    }
}

private extension CardSize {
    var family: WidgetFamily {
        switch self {
        case .small: .systemSmall
        case .medium: .systemMedium
        case .large: .systemLarge
        }
    }
    var galleryDescription: LocalizedStringKey {
        switch self {
        case .small: "Up to 4 apps. Choose a card, then select Open App… for each position."
        case .medium: "Up to 8 apps. Choose a card, then select Open App… for each position."
        case .large: "Up to 16 apps. Choose a card, then select Open App… for each position."
        }
    }
    var galleryTitle: LocalizedStringKey {
        switch self {
        case .small: "StackCove 2×2"
        case .medium: "StackCove 4×2"
        case .large: "StackCove 4×4"
        }
    }
}

/// These symbols only describe the grid. They are not selectable or launchable.
private struct GalleryIcon: View {
    let index: Int
    let side: CGFloat
    private static let samples: [(symbol: String, color: UInt32)] = [
        ("location.fill", 0x176D97), ("headphones", 0xA14363),
        ("book.closed.fill", 0xA45722), ("camera.fill", 0x40546A),
        ("paperplane.fill", 0x6651A2), ("leaf.fill", 0x217661),
        ("cloud.fill", 0x266993), ("heart.fill", 0xAC455C),
        ("moon.stars.fill", 0x4E52A0), ("tram.fill", 0x36556E),
        ("flag.fill", 0x167462), ("cup.and.saucer.fill", 0x935931),
        ("waveform", 0xAB475F), ("photo.fill", 0x336AA0),
        ("pencil", 0x965A1D), ("folder.fill", 0x20746B)
    ]

    var body: some View {
        let sample = Self.samples[index % Self.samples.count]
        ZStack {
            SlotIconShape().fill(Color(cardRGB: sample.color).gradient)
            Image(systemName: sample.symbol)
                .font(.system(size: side * 0.43, weight: .medium))
                .foregroundStyle(.white)
                .widgetAccentable()
        }
        .frame(width: side, height: side)
    }
}

private struct SlotIconShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) * 0.265
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
    }
}

private struct SlotPressStyle: ButtonStyle {
    let side: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        // WidgetKit can include a label's oversized overlay in its interaction
        // bounds. Keep the artwork outside the button and the feedback inside.
        let hitSide = min(side, max(44, side * 0.75))
        configuration.label
            .frame(width: hitSide, height: hitSide)
            .background {
                SlotIconShape().fill(.black.opacity(configuration.isPressed ? 0.24 : 0))
                    .scaleEffect(configuration.isPressed ? side / hitSide : 1)
            }
            .contentShape(.interaction, SlotIconShape())
    }
}

private struct SlotLabel: View {
    let title: LocalizedStringResource
    let images: StoreIconImages?
    let side: CGFloat
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let images, let image = UIImage(data: mode == .accented ? images.mask : images.color) {
                let accented = mode == .accented
                let shape = SlotIconShape()
                Image(uiImage: image)
                    .renderingMode(accented ? .template : .original)
                    .resizable()
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(shape)
                    .background {
                        if accented {
                            Color.clear.glassEffect(.regular, in: shape)
                        }
                    }
                    .overlay {
                        shape.stroke(
                            LinearGradient(colors: [.white.opacity(accented ? 0.45 : 0.29), .white.opacity(0.05),
                                                    .black.opacity(accented ? 0.13 : 0.10)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: accented ? 0.8 : 0.55
                        )
                        .allowsHitTesting(false)
                    }
                    .shadow(color: accented ? .clear : .black.opacity(scheme == .dark ? 0.24 : 0.14), radius: 1.4, y: 1)
                    .frame(width: side, height: side)
            } else {
                Text(title).font(.subheadline.weight(.medium)).lineLimit(2).minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

@available(iOS 27.0, *)
private func interactiveCard<Intent: AppSlotConfiguration>(_ intent: Intent.Type, size: CardSize) -> some WidgetConfiguration {
    AppIntentConfiguration(kind: size.widgetKind, intent: intent, provider: CardTimeline<Intent>(size: size)) { entry in
        WidgetFace(content: entry.content, size: size) { index, side in
            if let target = entry.configuration.slots[index] {
                ZStack {
                    SlotLabel(title: target.displayRepresentation.title, images: entry.images[index], side: side)
                        .frame(width: side, height: side)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    Button(intent: RunSystemShortcutIntent(shortcut: target)) { Color.clear }
                        .buttonStyle(SlotPressStyle(side: side))
                        .accessibilityLabel(Text(target.displayRepresentation.title))
                }
            } else {
                Color.clear.accessibilityHidden(true)
            }
        }
    }
    .configurationDisplayName(size.galleryTitle)
    .description(size.galleryDescription)
    .supportedFamilies([size.family])
    .contentMarginsDisabled()
}

private func emptyCard<Intent: CardConfiguration>(_ intent: Intent.Type, size: CardSize) -> some WidgetConfiguration {
    AppIntentConfiguration(kind: size.widgetKind, intent: intent, provider: CardTimeline<Intent>(size: size)) { entry in
        WidgetFace(content: entry.content, size: size) { _, _ in Color.clear.accessibilityHidden(true) }
    }
    .configurationDisplayName(size.galleryTitle)
    .description("Choose a card. App selection requires iOS 27.")
    .supportedFamilies([size.family])
    .contentMarginsDisabled()
}

struct StackCoveWidget: Widget {
    var body: some WidgetConfiguration {
        if #available(iOS 27, *) { return interactiveCard(SelectCard.self, size: .medium) }
        return emptyCard(SelectCardOn26.self, size: .medium)
    }
}

struct SmallCardWidget: Widget {
    var body: some WidgetConfiguration {
        if #available(iOS 27, *) { return interactiveCard(SelectSmallCard.self, size: .small) }
        return emptyCard(SelectSmallCardOn26.self, size: .small)
    }
}

struct LargeCardWidget: Widget {
    var body: some WidgetConfiguration {
        if #available(iOS 27, *) { return interactiveCard(SelectLargeCard.self, size: .large) }
        return emptyCard(SelectLargeCardOn26.self, size: .large)
    }
}

@main
struct StackCoveWidgets: WidgetBundle {
    var body: some Widget {
        SmallCardWidget()
        StackCoveWidget()
        LargeCardWidget()
    }
}
