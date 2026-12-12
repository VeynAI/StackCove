import Foundation

enum Copy {
    static func text(_ english: String, _ chinese: String) -> String {
        let language = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return language.hasPrefix("zh") ? chinese : english
    }
}

enum CardSize: String, CaseIterable, Codable {
    case small, medium, large

    var columns: Int { self == .small ? 2 : 4 }
    var rows: Int { self == .large ? 4 : 2 }
    var capacity: Int { columns * rows }
    var dimensions: String {
        switch self {
        case .small: "2×2"
        case .medium: "4×2"
        case .large: "4×4"
        }
    }
    var description: String {
        Copy.text("\(dimensions) · \(capacity) positions", "\(dimensions) · \(capacity) 个位置")
    }
    var widgetKind: String {
        switch self {
        case .small: "StackCoveSmallCard"
        case .medium: "StackCoveCard" // Keep existing Home Screen instances.
        case .large: "StackCoveLargeCard"
        }
    }
}

enum CoveTint: UInt32, CaseIterable {
    case teal = 0x187F80, ocean = 0x347EC0, violet = 0x8867B4
    case rose = 0xC36180, amber = 0xCC8933, graphite = 0x68727D

    var name: String {
        switch self {
        case .teal: Copy.text("Deep teal", "墨青")
        case .ocean: Copy.text("Ocean", "海蓝")
        case .violet: Copy.text("Wisteria", "藤紫")
        case .rose: Copy.text("Rose", "玫瑰")
        case .amber: Copy.text("Amber", "琥珀")
        case .graphite: Copy.text("Graphite", "石墨")
        }
    }
}

struct StackCard: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var size = CardSize.medium
    var iconCorrections: [String: String]?
    var tintRGB: UInt32?
    // Values identify the fixed Position fields in the system widget configuration.
    private(set) var slotOrder: [Int]?
    var orderedSlots: [Int] {
        let slots = 0..<size.capacity
        guard let slotOrder else { return Array(slots) }
        var seen = Set<Int>()
        let saved = slotOrder.filter { slots.contains($0) && seen.insert($0).inserted }
        return saved + slots.filter { !seen.contains($0) }
    }

    // A smaller preview can temporarily hide fields. Keep their locations so
    // moving a visible pair does not scramble the original, larger layout.
    mutating func swapPositions(_ first: Int, _ second: Int) {
        let visible = orderedSlots
        guard visible.indices.contains(first), visible.indices.contains(second), first != second else { return }
        var order = slotOrder ?? visible
        var seen = Set<Int>()
        order = order.filter { (0..<CardSize.large.capacity).contains($0) && seen.insert($0).inserted }
        order += visible.filter { !seen.contains($0) }
        guard let a = order.firstIndex(of: visible[first]), let b = order.firstIndex(of: visible[second]) else { return }
        order.swapAt(a, b)
        slotOrder = order.elementsEqual(order.indices) ? nil : order
    }

    mutating func restorePositionOrder(from saved: Self) {
        guard id == saved.id else { return }
        slotOrder = saved.slotOrder
    }

    mutating func resetPositionOrder() {
        slotOrder = nil
    }

    mutating func setIconChoice(_ bundleID: String?, for slotID: String) {
        var choices = iconCorrections ?? [:]
        choices[slotID] = bundleID
        iconCorrections = choices.isEmpty ? nil : choices
    }

    func copyForNewCard() -> Self {
        var copy = self
        copy.id = UUID()
        copy.name = visibleTitle.map { Copy.text("\($0) copy", "\($0) 副本") } ?? ""
        // The new widget will have its own shortcuts, even if labels happen to match.
        copy.iconCorrections = nil
        return copy
    }

    var cardRGB: UInt32 { tintRGB ?? CoveTint.teal.rawValue }
    var visibleTitle: String? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    // The picker and VoiceOver need a stable label even when the card face has no title.
    var selectionTitle: String {
        visibleTitle ?? Copy.text("Untitled · \(id.uuidString.prefix(6))", "无标题 · \(id.uuidString.prefix(6))")
    }
}

enum StackRoute: Equatable {
    case library, create, createSized(CardSize), card(UUID), legacyStack(UUID)

    var url: URL {
        switch self {
        case .library: URL(string: "stackcove://library")!
        case .create: URL(string: "stackcove://create")!
        case let .createSized(size): URL(string: "stackcove://create/\(size.rawValue)")!
        case let .card(id): URL(string: "stackcove://card/\(id)")!
        case let .legacyStack(id): URL(string: "stackcove://edit/\(id)")!
        }
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == "stackcove", url.query == nil, url.fragment == nil else { return nil }
        let path = url.path.split(separator: "/")
        switch (url.host, path.count) {
        case ("library", 0): self = .library
        case ("create", 0): self = .create
        case ("create", 1):
            guard let size = CardSize(rawValue: String(path[0])) else { return nil }
            self = .createSized(size)
        case ("edit", 2) where UUID(uuidString: String(path[0])) != nil:
            guard let id = UUID(uuidString: String(path[1])) else { return nil }
            self = .card(id)
        case ("card", 1), ("edit", 1):
            guard let id = UUID(uuidString: String(path[0])) else { return nil }
            self = url.host == "card" ? .card(id) : .legacyStack(id)
        case ("launch", 1) where UUID(uuidString: String(path[0])) != nil: self = .library
        default: return nil
        }
    }
}

private struct LegacyStack: Decodable {
    struct Card: Decodable { let id: UUID; let name: String? }
    let id: UUID
    let name: String
    let cards: [Card]
}

struct StackDisk {
    // AltStore writes the provisioning profile's remapped group IDs into each bundle.
    static func groupIdentifier(in info: [String: Any]) -> String? {
        guard let configured = info["StackCoveAppGroup"] as? String,
              configured.hasPrefix("group."), configured.count > 6 else { return nil }
        guard let groups = info["ALTAppGroups"] as? [String], !groups.isEmpty else { return configured }
        if groups.contains(configured) { return configured }
        let stem = String(configured.dropFirst("group.".count))
        let matches = groups.filter {
            $0.hasPrefix("group.") && ($0.hasPrefix(configured + ".") || $0.hasSuffix("." + stem))
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static var sharedDirectory: URL? {
        guard let id = groupIdentifier(in: Bundle.main.infoDictionary ?? [:]) else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }
    let directory: URL

    static func shared() throws -> Self {
        guard let directory = sharedDirectory
        else { throw CocoaError(.fileNoSuchFile) }
        return Self(directory: directory)
    }

    private var file: URL { directory.appending(path: "cards-v3.json") }
    private func readIfPresent<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        do { return try JSONDecoder().decode(type, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private func legacyStacks() throws -> [LegacyStack] {
        for name in ["stacks-v2.json", "stacks-v1.json"] {
            if let stacks = try readIfPresent([LegacyStack].self, from: directory.appending(path: name)) {
                guard Set(stacks.map(\.id)).count == stacks.count,
                      stacks.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (1...4).contains($0.cards.count) })
                else { throw CocoaError(.fileReadCorruptFile) }
                return stacks
            }
        }
        return []
    }

    func legacyCardIDs(for stackID: UUID) throws -> [UUID] {
        try legacyStacks().first { $0.id == stackID }?.cards.map(\.id) ?? []
    }

    private func valid(_ cards: [StackCard]) -> Bool {
        Set(cards.map(\.id)).count == cards.count
    }

    func read() throws -> [StackCard] {
        let cards = try readIfPresent([StackCard].self, from: file) ?? legacyStacks().flatMap { stack in
            stack.cards.map { card in
                let title = card.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return StackCard(id: card.id, name: title.isEmpty ? stack.name : title, size: .medium)
            }
        }
        guard valid(cards) else { throw CocoaError(.fileReadCorruptFile) }
        return cards
    }

    func write(_ cards: [StackCard]) throws {
        guard valid(cards) else { throw CocoaError(.coderInvalidValue) }
        try JSONEncoder().encode(cards).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
