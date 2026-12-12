import SwiftUI

extension Color {
    // Keep white glyphs legible on the filled action in both appearances.
    static let coveAction = Color(red: 0.02, green: 0.39, blue: 0.42)
    static let cove = Color(uiColor: UIColor { traits in
        let stronger = traits.accessibilityContrast == .high
        if traits.userInterfaceStyle == .dark {
            return stronger ? UIColor(red: 0.56, green: 0.96, blue: 0.91, alpha: 1)
                            : UIColor(red: 0.32, green: 0.85, blue: 0.81, alpha: 1)
        }
        return UIColor(red: 0.02, green: stronger ? 0.30 : 0.39, blue: stronger ? 0.33 : 0.42, alpha: 1)
    })

    init(cardRGB: UInt32) {
        self.init(.sRGB, red: Double((cardRGB >> 16) & 255) / 255,
                  green: Double((cardRGB >> 8) & 255) / 255, blue: Double(cardRGB & 255) / 255)
    }

    func cardRGB(in environment: EnvironmentValues) -> UInt32 {
        let c = resolve(in: environment)
        func byte(_ v: Float) -> UInt32 { UInt32((max(0, min(1, v)) * 255).rounded()) }
        return (byte(c.red) << 16) | (byte(c.green) << 8) | byte(c.blue)
    }
}

struct CardGradient: View {
    let rgb: UInt32
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let color = Color(cardRGB: rgb)
        let dark = scheme == .dark
        LinearGradient(colors: [
            color.mix(with: dark ? .black : .white, by: dark ? 0.57 : 0.86),
            color.mix(with: dark ? .black : .white, by: dark ? 0.40 : 0.69),
            color.mix(with: dark ? .black : .white, by: dark ? 0.26 : 0.48)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct CardGrid {
    let iconSide: CGFloat
    let horizontalInset: CGFloat
    let verticalInset: CGFloat
    static let columnGap: CGFloat = 4
    static let rowGap: CGFloat = 6

    init(size: CardSize, bounds: CGSize, scale: CGFloat) {
        let columns = CGFloat(size.columns), rows = CGFloat(size.rows)
        // Calibrated against the large Home Screen icons on 402 pt and 440 pt iPhones.
        let referenceWidth: CGFloat = size == .small ? 170 : 360
        let target = min(80, max(75, (75 * bounds.width / referenceWidth).rounded()))
        let gaps = (columns - 1) * Self.columnGap
        let rowGaps = (rows - 1) * Self.rowGap
        horizontalInset = max(4, min(14, (bounds.width - columns * target - gaps) / 2))
        verticalInset = max(4, min(14, (bounds.height - rows * target - rowGaps) / 2))
        let columnWidth = (bounds.width - 2 * horizontalInset - gaps) / columns
        let rowHeight = (bounds.height - 2 * verticalInset - rowGaps) / rows
        iconSide = floor(max(0, min(target, columnWidth, rowHeight)) * scale) / scale
    }
}

struct CardFace<Slot: View>: View {
    let size: CardSize
    @ViewBuilder let slot: (Int, CGFloat) -> Slot
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { area in
            let grid = CardGrid(size: size, bounds: area.size, scale: scale)
            VStack(spacing: CardGrid.rowGap) {
                ForEach(0..<size.rows, id: \.self) { row in
                    HStack(spacing: CardGrid.columnGap) {
                        ForEach(0..<size.columns, id: \.self) { col in
                            slot(row * size.columns + col, grid.iconSide)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
            .padding(.horizontal, grid.horizontalInset)
            .padding(.vertical, grid.verticalInset)
        }
    }
}

struct CovePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
            .animation(reduced ? nil : configuration.isPressed ? .easeOut(duration: 0.10)
                       : .easeOut(duration: 0.18), value: configuration.isPressed)
    }
}
