import SwiftUI

/// Only the widget owns the shortcuts. These are read-only labels and bitmaps.
struct CardContents {
    var slots: [Int: IconSlotIssue] = [:]
    var icons: [Int: UIImage] = [:]
    var legacyIssues: [IconSlotIssue] = []
    var hasSnapshot = false
    var index: PairedIconIndex?

    static func load(card: StackCard, store: PairedIconIndexStore? = .shared,
                     forEditor: Bool = false) async -> Self {
        guard let store else { return Self() }
        let job = Task.detached(priority: .userInitiated) { () -> Self in
            let snapshot = store.preview(for: card.id, size: card.size)
            let slots = snapshot?.occupied ?? []
            var result = Self(hasSnapshot: snapshot != nil)
            if forEditor, snapshot == nil {
                result.legacyIssues = store.issues(on: card.id).filter { (0..<card.size.capacity).contains($0.position) }
            }
            guard !slots.isEmpty || !result.legacyIssues.isEmpty else { return result }
            let index = try? store.load()
            if forEditor { result.index = index }
            for slot in slots {
                if Task.isCancelled { break }
                result.slots[slot.position] = slot
                if let index,
                   let art = store.image(for: slot, on: card, in: index, recordIssues: false) {
                    result.icons[slot.position] = PreviewImages.image(art.color)
                }
            }
            return result
        }
        return await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
    }
}

enum PreviewImages {
    private static let decoded: NSCache<NSData, UIImage> = {
        let cache = NSCache<NSData, UIImage>()
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    static func clear() {
        decoded.removeAllObjects()
    }

    static func image(_ bytes: Data) -> UIImage? {
        if let image = decoded.object(forKey: bytes as NSData) { return image }
        guard let raw = UIImage(data: bytes) else { return nil }
        let prepared = raw.preparingForDisplay() ?? raw
        let cost = prepared.cgImage.map { $0.bytesPerRow * $0.height } ?? bytes.count
        decoded.setObject(prepared, forKey: bytes as NSData, cost: cost + bytes.count)
        return prepared
    }
}

struct CardPreview: View {
    let card: StackCard
    var contents = CardContents()
    var selected: Int?
    var select: ((Int) -> Void)?
    var swap: ((Int, Int) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var drag: DragGesture.Value?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
        let order = card.orderedSlots
        GeometryReader { geometry in
            let grid = PreviewGrid(size: card.size, bounds: geometry.size, scale: scale)
            let start = drag.flatMap { grid.cell(at: $0.startLocation) }
            let target = drag.flatMap { grid.cell(at: $0.location) }
            CardFace(size: card.size) { index, side in
                let source = order[index]
                let cell = position(source, side: side, highlighted: drag == nil ? selected == source : index == target)
                if let select {
                    Button { select(source) } label: { cell }
                        .buttonStyle(CovePressStyle())
                        .accessibilityIdentifier("slot.\(source)")
                        .accessibilityLabel(cell.label)
                        .accessibilityValue(Copy.text("Grid position \(index + 1)", "第 \(index + 1) 格"))
                        .accessibilityAddTraits(selected == source ? .isSelected : [])
                        .accessibilityHint(Copy.text("Select two positions to swap them.", "依次轻点两个位置即可互换。"))
                        .opacity(start == index ? 0.22 : 1)
                } else {
                    cell.accessibilityElement(children: .ignore).accessibilityLabel(cell.label)
                        .accessibilityIdentifier("slot.\(source)")
                }
            }
            .contentShape(.rect)
            .overlay {
                if let drag, let start {
                    let origin = grid.center(start)
                    position(order[start], side: grid.layout.iconSide, highlighted: true)
                        .background(.regularMaterial, in: .rect(cornerRadius: grid.layout.iconSide * 0.265))
                        .position(x: origin.x + drag.translation.width, y: origin.y + drag.translation.height)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .simultaneousGesture(move(in: grid, order: order), isEnabled: swap != nil)
            .sensoryFeedback(.selection, trigger: target) { _, next in next != nil }
        }
        .background {
            CardGradient(rgb: card.cardRGB).clipShape(shape)
            Color.clear.glassEffect(.clear, in: shape)
        }
        .animation(reduced ? nil : .easeOut(duration: 0.18), value: card.cardRGB)
        .animation(reduced ? nil : .easeInOut(duration: 0.16), value: order)
        .aspectRatio(card.size == .medium ? 2.12 : card.size == .large ? 0.96 : 1, contentMode: .fit)
        .frame(maxWidth: card.size == .small ? 170 : 390)
        .frame(maxWidth: .infinity)
    }

    private func position(_ source: Int, side: CGFloat, highlighted: Bool) -> CardPosition {
        CardPosition(index: source, side: side, title: contents.slots[source]?.title,
                     icon: contents.icons[source], selected: highlighted)
    }

    // A brief hold distinguishes a swap from a normal vertical scroll. Use the
    // local grid only. Nothing needs to leave the app through drag and drop.
    private func move(in grid: PreviewGrid, order: [Int]) -> some Gesture {
        LongPressGesture(minimumDuration: 0.18, maximumDistance: 14)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($drag) { event, state, _ in
                if case let .second(true, value) = event { state = value }
            }
            .onEnded { event in
                guard case let .second(true, value?) = event,
                      let from = grid.cell(at: value.startLocation), let to = grid.cell(at: value.location),
                      from != to else { return }
                swap?(order[from], order[to])
            }
    }
}

struct PreviewGrid {
    let size: CardSize
    let bounds: CGSize
    let layout: CardGrid

    init(size: CardSize, bounds: CGSize, scale: CGFloat) {
        self.size = size
        self.bounds = bounds
        layout = CardGrid(size: size, bounds: bounds, scale: scale)
    }

    private var column: CGFloat {
        (bounds.width - layout.horizontalInset * 2 + CardGrid.columnGap) / CGFloat(size.columns)
    }

    private var row: CGFloat {
        (bounds.height - layout.verticalInset * 2 + CardGrid.rowGap) / CGFloat(size.rows)
    }

    func center(_ index: Int) -> CGPoint {
        CGPoint(x: layout.horizontalInset + (CGFloat(index % size.columns) + 0.5) * column - CardGrid.columnGap / 2,
                y: layout.verticalInset + (CGFloat(index / size.columns) + 0.5) * row - CardGrid.rowGap / 2)
    }

    func cell(at point: CGPoint) -> Int? {
        guard column > 0, row > 0, CGRect(origin: .zero, size: bounds).contains(point) else { return nil }
        let x = min(size.columns - 1, max(0, Int((point.x - layout.horizontalInset + CardGrid.columnGap / 2) / column)))
        let y = min(size.rows - 1, max(0, Int((point.y - layout.verticalInset + CardGrid.rowGap / 2) / row)))
        return y * size.columns + x
    }
}

private struct CardPosition: View {
    let index: Int
    let side: CGFloat
    let title: String?
    let icon: UIImage?
    let selected: Bool

    var label: String {
        let position = Copy.text("Position \(index + 1)", "位置 \(index + 1)")
        return title.map { "\(position), \($0)" } ?? position
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.265, style: .continuous)
        ZStack {
            if let icon {
                Image(uiImage: icon).resizable().scaledToFit().clipShape(shape)
            } else if let title {
                Text(title).font(.subheadline.weight(.medium)).lineLimit(2).minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
            } else {
                shape.strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.secondary)
                Text(verbatim: "\(index + 1)").font(.callout.monospacedDigit()).foregroundStyle(.primary)
            }
            if selected {
                shape.strokeBorder(.white, lineWidth: 4)
                shape.strokeBorder(Color.cove, lineWidth: 2.5)
            }
        }
        .frame(width: side, height: side).contentShape(.rect)
    }
}
