import AppIntents
import WidgetKit

struct PageEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Card"
    static var defaultQuery = PageQuery()
    let id: UUID
    let title: String
    let detail: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(detail)")
    }
}

struct PageQuery: EntityQuery {
    static func options(for size: CardSize) throws -> [PageEntity] {
        let cards = try StackDisk.shared().read().filter { $0.size == size }
        let groups = Dictionary(grouping: cards, by: \.selectionTitle)
        return cards.map { card in
            let suffix = groups[card.selectionTitle, default: []].count > 1 ? " · \(card.id.uuidString.prefix(4))" : ""
            return PageEntity(id: card.id, title: card.selectionTitle, detail: size.dimensions + suffix)
        }
    }

    func entities(for identifiers: [UUID]) async throws -> [PageEntity] {
        let cards = try StackDisk.shared().read()
        let byID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        return identifiers.map { id in
            if let card = byID[id] { return PageEntity(id: id, title: card.selectionTitle, detail: card.size.dimensions) }
            return PageEntity(id: id, title: Copy.text("Removed card", "已移除的卡片"), detail: "")
        }
    }
    func suggestedEntities() async throws -> [PageEntity] { try Self.options(for: .medium) }
}

struct SmallCardOptions: DynamicOptionsProvider {
    func results() async throws -> [PageEntity] { try PageQuery.options(for: .small) }
}

struct LargeCardOptions: DynamicOptionsProvider {
    func results() async throws -> [PageEntity] { try PageQuery.options(for: .large) }
}

protocol CardConfiguration: WidgetConfigurationIntent {
    var card: PageEntity? { get }
}

@available(iOS 27.0, *)
protocol AppSlotConfiguration: CardConfiguration {
    var slots: [SystemShortcut?] { get }
}

struct SelectCardOn26: CardConfiguration {
    static var title: LocalizedStringResource = "Select a card"
    @Parameter(title: "Card") var card: PageEntity?
}

@available(iOS 27.0, *)
struct SelectCard: AppSlotConfiguration {
    static var title: LocalizedStringResource = "Select a card"
    static var allowedExecutionTargets: IntentExecutionTargets { .widgetKitExtension }
    @Parameter(title: "Card") var card: PageEntity?
    @Parameter(title: "Position 1") var first: SystemShortcut?
    @Parameter(title: "Position 2") var second: SystemShortcut?
    @Parameter(title: "Position 3") var third: SystemShortcut?
    @Parameter(title: "Position 4") var fourth: SystemShortcut?
    @Parameter(title: "Position 5") var fifth: SystemShortcut?
    @Parameter(title: "Position 6") var sixth: SystemShortcut?
    @Parameter(title: "Position 7") var seventh: SystemShortcut?
    @Parameter(title: "Position 8") var eighth: SystemShortcut?

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$card
            \.$first
            \.$second
            \.$third
            \.$fourth
            \.$fifth
            \.$sixth
            \.$seventh
            \.$eighth
        }
    }
    var slots: [SystemShortcut?] {
        [first, second, third, fourth, fifth, sixth, seventh, eighth]
    }
}

struct SelectSmallCardOn26: CardConfiguration {
    static var title: LocalizedStringResource = "Select a card"
    @Parameter(title: "Card", optionsProvider: SmallCardOptions()) var card: PageEntity?
}

@available(iOS 27.0, *)
struct SelectSmallCard: AppSlotConfiguration {
    static var title: LocalizedStringResource = "Select a card"
    static var allowedExecutionTargets: IntentExecutionTargets { .widgetKitExtension }
    @Parameter(title: "Card", optionsProvider: SmallCardOptions()) var card: PageEntity?
    @Parameter(title: "Position 1") var first: SystemShortcut?
    @Parameter(title: "Position 2") var second: SystemShortcut?
    @Parameter(title: "Position 3") var third: SystemShortcut?
    @Parameter(title: "Position 4") var fourth: SystemShortcut?

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$card
            \.$first
            \.$second
            \.$third
            \.$fourth
        }
    }
    var slots: [SystemShortcut?] {
        [first, second, third, fourth]
    }
}

struct SelectLargeCardOn26: CardConfiguration {
    static var title: LocalizedStringResource = "Select a card"
    @Parameter(title: "Card", optionsProvider: LargeCardOptions()) var card: PageEntity?
}

@available(iOS 27.0, *)
struct SelectLargeCard: AppSlotConfiguration {
    static var title: LocalizedStringResource = "Select a card"
    static var allowedExecutionTargets: IntentExecutionTargets { .widgetKitExtension }
    @Parameter(title: "Card", optionsProvider: LargeCardOptions()) var card: PageEntity?
    @Parameter(title: "Position 1") var first: SystemShortcut?
    @Parameter(title: "Position 2") var second: SystemShortcut?
    @Parameter(title: "Position 3") var third: SystemShortcut?
    @Parameter(title: "Position 4") var fourth: SystemShortcut?
    @Parameter(title: "Position 5") var fifth: SystemShortcut?
    @Parameter(title: "Position 6") var sixth: SystemShortcut?
    @Parameter(title: "Position 7") var seventh: SystemShortcut?
    @Parameter(title: "Position 8") var eighth: SystemShortcut?
    @Parameter(title: "Position 9") var ninth: SystemShortcut?
    @Parameter(title: "Position 10") var tenth: SystemShortcut?
    @Parameter(title: "Position 11") var eleventh: SystemShortcut?
    @Parameter(title: "Position 12") var twelfth: SystemShortcut?
    @Parameter(title: "Position 13") var thirteenth: SystemShortcut?
    @Parameter(title: "Position 14") var fourteenth: SystemShortcut?
    @Parameter(title: "Position 15") var fifteenth: SystemShortcut?
    @Parameter(title: "Position 16") var sixteenth: SystemShortcut?

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$card
            \.$first
            \.$second
            \.$third
            \.$fourth
            \.$fifth
            \.$sixth
            \.$seventh
            \.$eighth
            \.$ninth
            \.$tenth
            \.$eleventh
            \.$twelfth
            \.$thirteenth
            \.$fourteenth
            \.$fifteenth
            \.$sixteenth
        }
    }
    var slots: [SystemShortcut?] {
        [first, second, third, fourth, fifth, sixth, seventh, eighth,
         ninth, tenth, eleventh, twelfth, thirteenth, fourteenth, fifteenth, sixteenth]
    }
}
