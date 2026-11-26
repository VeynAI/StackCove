import SwiftUI
import XCTest
@testable import StackCove

final class StackCoveTests: XCTestCase {
    private func tempDisk() throws -> StackDisk {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return StackDisk(directory: directory)
    }

    func testSharedGroupForBothTargetsAndResignedBundles() throws {
        let configured = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "StackCoveAppGroup") as? String)
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: plugins.appending(path: "StackCoveWidget.appex")))
        XCTAssertEqual(widget.object(forInfoDictionaryKey: "StackCoveAppGroup") as? String, configured)
        var info: [String: Any] = ["StackCoveAppGroup": configured]
        XCTAssertEqual(StackDisk.groupIdentifier(in: info), configured)
        let remapped = configured + ".EXAMPLETEAM"
        info["ALTAppGroups"] = ["group.other", remapped]
        XCTAssertEqual(StackDisk.groupIdentifier(in: info), remapped)
        info["ALTAppGroups"] = ["group.other"]
        XCTAssertNil(StackDisk.groupIdentifier(in: info))
        info["ALTAppGroups"] = [remapped, configured + ".SECONDTEAM"]
        XCTAssertNil(StackDisk.groupIdentifier(in: info))
        XCTAssertNotNil(StackDisk.sharedDirectory)
    }

    func testAppAndWidgetTargetOnlyIPhone() throws {
        let extensions = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: extensions.appending(path: "StackCoveWidget.appex")))
        for bundle in [Bundle.main, widget] {
            XCTAssertEqual(bundle.object(forInfoDictionaryKey: "UIDeviceFamily") as? [Int], [1])
        }
    }

    func testOnlyWidgetPublishesCardConfigurationIntents() throws {
        func actions(in bundle: Bundle) throws -> Set<String> {
            let file = bundle.bundleURL.appending(path: "Metadata.appintents/extract.actionsdata")
            guard FileManager.default.fileExists(atPath: file.path) else { return [] }
            let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let actions = try XCTUnwrap(metadata["actions"] as? [String: Any])
            return Set(actions.keys)
        }
        let expected: Set<String> = ["SelectSmallCard", "SelectCard", "SelectLargeCard",
                                     "SelectSmallCardOn26", "SelectCardOn26", "SelectLargeCardOn26"]
        let extensions = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: extensions.appending(path: "StackCoveWidget.appex")))
        XCTAssertTrue(try actions(in: Bundle.main).isDisjoint(with: expected))
        XCTAssertTrue(try expected.isSubset(of: actions(in: widget)))
    }

    func testLegacySlotOrderSurvivesEditingSavingAndResizing() throws {
        let original = try JSONSerialization.data(withJSONObject: [
            "id": UUID().uuidString, "name": "One", "size": "medium", "slotOrder": [7, 0, 2, 3, 4, 5, 6, 1]
        ])
        var card = try JSONDecoder().decode(StackCard.self, from: original)
        let issue = IconSlotIssue(position: 0, title: "Maps")
        card.iconCorrections = [issue.id: "map.bundle"]
        card.name = "Renamed"
        let disk = try tempDisk()
        try disk.write([card])
        var saved = try XCTUnwrap(disk.read().first)
        XCTAssertEqual(saved.orderedSlots, [7, 0, 2, 3, 4, 5, 6, 1])
        XCTAssertEqual(saved.iconCorrections?[issue.id], "map.bundle")
        saved.size = .small
        XCTAssertEqual(saved.orderedSlots, [0, 2, 3, 1])
        saved.size = .large
        XCTAssertEqual(saved.orderedSlots, card.orderedSlots + Array(8..<16))
        let damaged = try JSONSerialization.data(withJSONObject: ["id": card.id.uuidString, "name": "", "size": "small",
                                                                 "slotOrder": [3, 3, 42, -1, 0]])
        XCTAssertEqual(try JSONDecoder().decode(StackCard.self, from: damaged).orderedSlots, [3, 0, 1, 2])
    }

    func testIndependentCardSizes() {
        XCTAssertEqual(CardSize.allCases.map(\.capacity), [4, 8, 16])
        XCTAssertEqual(CardSize.allCases.map(\.columns), [2, 4, 4])
        XCTAssertEqual(CardSize.medium.widgetKind, "StackCoveCard")
        XCTAssertEqual(Set(CardSize.allCases.map(\.widgetKind)).count, 3)
    }

    func testClearanceForLargeIconsAtEveryCardSize() {
        for (smallWidth, wideWidth, expected) in [(170.0, 360.0, 75.0), (183.0, 390.0, 80.0)] {
            for size in CardSize.allCases {
                let w: CGFloat = size == .small ? smallWidth : wideWidth
                let h: CGFloat = size == .large ? wideWidth : smallWidth
                let grid = CardGrid(size: size, bounds: .init(width: w, height: h), scale: 3)
                let cols = CGFloat(size.columns), rows = CGFloat(size.rows)
                XCTAssertEqual(grid.iconSide, expected)
                XCTAssertLessThanOrEqual(grid.iconSide * cols + (cols - 1) * CardGrid.columnGap + 2 * grid.horizontalInset, w + 0.01)
                XCTAssertLessThanOrEqual(grid.iconSide * rows + (rows - 1) * CardGrid.rowGap + 2 * grid.verticalInset, h + 0.01)
            }
        }
        let tight = CardGrid(size: .large, bounds: .init(width: 275, height: 170), scale: 3)
        XCTAssertLessThanOrEqual(tight.iconSide * 4 + 3 * CardGrid.rowGap + 2 * tight.verticalInset, 170)
    }

    func testPerCardTintSupportsExistingCardsAndCustomRGB() throws {
        let old = try JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "size": "small", "name": "Old"])
        let original = try JSONDecoder().decode(StackCard.self, from: old)
        XCTAssertEqual(original.cardRGB, CoveTint.teal.rawValue)
        let custom: UInt32 = 0x5C32D2
        XCTAssertEqual(Color(cardRGB: custom).cardRGB(in: EnvironmentValues()), custom)
        var recolored = original
        recolored.tintRGB = custom
        let other = StackCard(tintRGB: CoveTint.amber.rawValue)
        let disk = try tempDisk()
        try disk.write([recolored, other])
        XCTAssertEqual(try disk.read(), [recolored, other])
    }

    func testLegacyClearCardsRestoreSavedTintOrDefault() throws {
        let tinted = StackCard(name: "Travel", size: .small, iconCorrections: ["slot": "app.id"], tintRGB: 0x5C32D2)
        let untinted = StackCard(name: "Daily", size: .large)
        let disk = try tempDisk()
        let file = disk.directory.appending(path: "cards-v3.json")
        let encoded = try JSONEncoder().encode([tinted, untinted])
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])
        for i in legacy.indices { legacy[i]["usesClearBackground"] = true }
        try JSONSerialization.data(withJSONObject: legacy).write(to: file)
        let recovered = try disk.read()
        XCTAssertEqual(recovered, [tinted, untinted])
        XCTAssertEqual(recovered.map(\.cardRGB), [0x5C32D2, CoveTint.teal.rawValue])
        try disk.write(recovered)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        XCTAssertTrue(saved.allSatisfy { $0["usesClearBackground"] == nil })
    }

    func testNoCardLimitAndInvalidWritesPreserveRevision() throws {
        let disk = try tempDisk()
        let cards = (0..<100).map { StackCard(name: "Card \($0)", size: CardSize.allCases[$0 % 3]) }
        try disk.write(cards)
        XCTAssertThrowsError(try disk.write([cards[1], cards[1]]))
        XCTAssertEqual(try disk.read(), cards)
    }

    func testUnnamedCardsRoundTripAndKeepSelectionLabelsWhenReordered() throws {
        let disk = try tempDisk()
        let cards = [StackCard(), StackCard(name: "  \n "), StackCard(name: "  Focus  ")]
        try disk.write(Array(cards.reversed()))
        let saved = try disk.read()
        XCTAssertEqual(saved.map(\.visibleTitle), ["Focus", nil, nil])
        XCTAssertEqual(saved[0].selectionTitle, "Focus")
        XCTAssertEqual(saved[2].selectionTitle, cards[0].selectionTitle)
        XCTAssertNotEqual(saved[1].selectionTitle, saved[2].selectionTitle)
        XCTAssertFalse(saved[2].selectionTitle.isEmpty)
    }

    func testLegacyVersionsFlattenReadOnlyUntilSave() throws {
        for version in [1, 2] {
            let disk = try tempDisk()
            let source = disk.directory.appending(path: "stacks-v\(version).json")
            let stackID = UUID(), first = UUID(), second = UUID(), third = UUID()
            let old = Data("""
            [{"id":"\(stackID)","name":"Daily","cards":[{"id":"\(first)","items":[]},{"id":"\(second)","name":"Travel"}]},
             {"id":"\(UUID())","name":"Daily","cards":[{"id":"\(third)"}]}]
            """.utf8)
            try old.write(to: source)
            var cards = try disk.read()
            XCTAssertEqual(cards.map(\.id), [first, second, third])
            XCTAssertEqual(cards.map(\.name), ["Daily", "Travel", "Daily"])
            XCTAssertEqual(cards.map(\.size), [.medium, .medium, .medium])
            XCTAssertEqual(try disk.legacyCardIDs(for: stackID), [first, second])
            XCTAssertFalse(FileManager.default.fileExists(atPath: disk.directory.appending(path: "cards-v3.json").path))
            cards[1].name = "Work"
            cards.swapAt(0, 1)
            try disk.write(cards)
            XCTAssertEqual(try disk.read().first?.id, second)
            try disk.write([])
            XCTAssertEqual(try disk.read(), [])
            try Data("broken".utf8).write(to: disk.directory.appending(path: "cards-v3.json"))
            XCTAssertThrowsError(try disk.read())
            XCTAssertEqual(try Data(contentsOf: source), old)
        }
    }

    func testLegacyV2HasPrecedenceAndRejectsDuplicateIDs() throws {
        let disk = try tempDisk()
        try Data("broken".utf8).write(to: disk.directory.appending(path: "stacks-v1.json"))
        let url = disk.directory.appending(path: "stacks-v2.json")
        try Data("[]".utf8).write(to: url)
        XCTAssertEqual(try disk.read(), [])
        let id = UUID()
        try Data("""
        [{"id":"\(UUID())","name":"Daily","cards":[{"id":"\(id)"},{"id":"\(id)"}]}]
        """.utf8).write(to: url)
        XCTAssertThrowsError(try disk.read())
    }

    func testRoutesPreserveLegacyWidgetCardIDs() {
        let card = UUID(), stack = UUID()
        for route in [StackRoute.library, .create, .createSized(.small), .createSized(.large), .card(card), .legacyStack(stack)] {
            XCTAssertEqual(StackRoute(url: route.url), route)
        }
        XCTAssertEqual(StackRoute(url: URL(string: "stackcove://edit/\(stack)/\(card)")!), .card(card))
        XCTAssertEqual(StackRoute(url: URL(string: "stackcove://launch/\(UUID())")!), .library)
        XCTAssertNil(StackRoute(url: URL(string: "stackcove://card/bad")!))
    }
}
