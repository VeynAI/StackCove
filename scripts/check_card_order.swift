import Foundation

/// Cross-check the production card model against a fixed 16-field reference.
/// All data is synthetic. No App Group or simulator is required.
@main
struct CardOrderCheck {
    private static func pick(_ size: Int, state: inout UInt64) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(state >> 32) % size
    }

    static func main() throws {
        let count = 100_000
        let sizes: [CardSize] = [.small, .medium, .large]
        let choices = Dictionary(uniqueKeysWithValues: (0..<16).map { ("slot\($0)", "example.app\($0)") })
        var card = StackCard(name: "Work", size: .large, iconCorrections: choices)
        let originalID = card.id
        var expected = Array(0..<16)
        var state: UInt64 = 0x535441434B
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        var exchanges = 0
        for step in 1...count {
            card.size = sizes[pick(sizes.count, state: &state)]
            let capacity = card.size.capacity
            // In the reference, resizing hides cells without moving them.
            let visible = expected.indices.filter { expected[$0] < capacity }
            let first = pick(capacity + 2, state: &state) - 1
            let second = pick(capacity + 2, state: &state) - 1
            if first != second, visible.indices.contains(first), visible.indices.contains(second) {
                expected.swapAt(visible[first], visible[second])
                exchanges += 1
            }
            card.swapPositions(first, second)
            if step.isMultiple(of: 10) {
                card = try decoder.decode(StackCard.self, from: encoder.encode(card))
            }
            precondition(card.id == originalID && card.iconCorrections == choices, "Identity lost at \(step)")
            precondition(card.orderedSlots == visible.map { expected[$0] }, "Visible order changed at \(step)")
            var full = card
            full.size = .large
            precondition(full.orderedSlots == expected, "Hidden field moved at \(step)")
            if step.isMultiple(of: 997) {
                card.resetPositionOrder()
                expected = Array(0..<16)
            }
        }
        print("\(count) steps, \(exchanges) exchanges, \(count / 10) JSON round trips. All orders and choices match.")
    }
}
