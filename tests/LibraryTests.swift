import XCTest
@testable import StackCove

final class LibraryTests: XCTestCase {
    func testPreviewDragHitTestingAcrossSizesAndScales() {
        for scale in [2.0, 3.0] {
            for size in CardSize.allCases {
                let widths: [CGFloat] = size == .small ? [132, 162, 170] : [280, 350, 390]
                for width in widths {
                    let height = width / (size == .medium ? 2.12 : size == .large ? 0.96 : 1)
                    let grid = PreviewGrid(size: size, bounds: CGSize(width: width, height: height), scale: scale)
                    for index in 0..<size.capacity {
                        XCTAssertEqual(grid.cell(at: grid.center(index)), index)
                    }
                    XCTAssertNil(grid.cell(at: CGPoint(x: -1, y: 20)))
                    XCTAssertNil(grid.cell(at: CGPoint(x: width + 1, y: height / 2)))
                    XCTAssertNil(grid.cell(at: CGPoint(x: 10, y: height + 1)))
                }
            }
        }
    }

    func testAllPositionPairsIncludingEmptySlotsAreReversible() throws {
        for size in CardSize.allCases {
            var card = StackCard(size: size)
            let slot = IconSlotIssue(position: 1, title: "Authenticator")
            card.iconCorrections = [slot.id: "test.vendor"]
            let original = card
            for a in -1...size.capacity {
                for b in -1...size.capacity {
                    var expected = Array(0..<size.capacity)
                    if expected.indices.contains(a), expected.indices.contains(b) { expected.swapAt(a, b) }
                    card.swapPositions(a, b)
                    XCTAssertEqual(card.orderedSlots, expected)
                    XCTAssertEqual(card.iconCorrections, original.iconCorrections)
                    card.swapPositions(a, b)
                    XCTAssertEqual(card, original)
                }
            }
        }
    }

    func testSwapPreservesHiddenSlotsAndCopyDoesNotStealIdentity() throws {
        var card = StackCard(name: "Tools", size: .large, iconCorrections: ["key": "com.example.a"], tintRGB: 0x101010)
        card.swapPositions(1, 14)
        card.size = .small
        XCTAssertEqual(card.orderedSlots, [0, 2, 3, 1])
        card.swapPositions(1, 3)
        let copy = card.copyForNewCard()
        XCTAssertNotEqual(card.id, copy.id)
        XCTAssertNil(copy.iconCorrections)
        XCTAssertEqual(copy.cardRGB, card.cardRGB)
        XCTAssertEqual(copy.orderedSlots, [0, 1, 3, 2])
        card.size = .large
        XCTAssertEqual(card.orderedSlots, [0, 14, 1, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 2, 15])
        card.resetPositionOrder()
        XCTAssertEqual(card.orderedSlots, Array(0..<16))
    }

    func testDisplaySnapshotIsSizeSpecificAndDiscardable() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PairedIconIndexStore(file: root.appending(path: "index"))
        let id = UUID()
        let snapshot = WidgetPreviewSnapshot(size: .small, titles: ["Clock", nil, "天气", nil])
        try store.savePreview(snapshot, for: id)
        XCTAssertEqual(store.preview(for: id, size: .small), snapshot)
        XCTAssertNil(store.preview(for: id, size: .large))
        XCTAssertEqual(snapshot.occupied.map(\.position), [0, 2])
        XCTAssertThrowsError(try store.savePreview(.init(size: .small, titles: ["Maps"]), for: id))
        XCTAssertEqual(store.preview(for: id, size: .small), snapshot)
        store.removePreview(for: id)
        XCTAssertNil(store.preview(for: id, size: .small))
    }

    @MainActor
    func testChecklistSeparatesSystemNumbersFromDisplayOrderAndDoesNotLeakPrivateIDs() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var card = StackCard(name: "Quick\naccess", size: .small, iconCorrections: ["key": "hidden.identity"])
        card.swapPositions(0, 3)
        let snapshot = WidgetPreviewSnapshot(size: .small, titles: ["Maps", nil, "Check\nin", "Calendar"])
        let lines = CardChecklist.lines(for: card, snapshot: snapshot)
        XCTAssertEqual(lines.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(lines.map(\.grid), [3, 1, 2, 0])
        XCTAssertNil(lines[1].title)
        XCTAssertTrue(CardChecklist.lines(for: StackCard(), snapshot: snapshot).isEmpty)
        let other = StackCard(name: "Other")
        let report = CardChecklist(cards: [card, other], previews: [card.id: snapshot]).text
        XCTAssertTrue(report.contains("Quick access"))
        XCTAssertTrue(report.contains("Check in"))
        XCTAssertTrue(report.contains(CardChecklist.unavailable))
        XCTAssertFalse(report.contains("hidden.identity"))
        XCTAssertFalse(report.contains(card.id.uuidString))
        XCTAssertFalse(String(decoding: try CardBackup(cards: [card]).encoded(), as: UTF8.self).contains("Maps"))
        let disk = StackDisk(directory: root)
        let last = StackCard(name: "Last")
        try disk.write([card, other, last])
        let library = StackLibrary(disk: disk, icons: nil) { _ in XCTFail("Reordering must not refresh widgets") }
        try library.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(try disk.read(), [last, card, other])
        try library.move(fromOffsets: IndexSet([0, 1]), toOffset: 3)
        XCTAssertEqual(try disk.read(), [other, last, card])
        try library.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        XCTAssertEqual(try disk.read(), [other, last, card])
    }

    func testBackupFilenameUsesTheLocalCalendarDay() throws {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-12T17:00:00Z"))
        let local = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        XCTAssertEqual(CardBackup.filename(on: instant, timeZone: local), "StackCove-2026-12-13")
    }

    func testLayoutArchiveRoundTripAndMergePreservesExistingIDs() throws {
        var first = StackCard(name: "旧标签", size: .small, iconCorrections: ["x": "vendor"], tintRGB: 0xff1133)
        first.swapPositions(0, 2)
        let second = StackCard(name: "")
        let original = [first, second]
        let bytes = try CardBackup(cards: original).encoded()
        let backup = try CardBackup(data: bytes)
        XCTAssertEqual(backup.cards, original)
        XCTAssertThrowsError(try CardBackup(data: Data(bytes.dropLast())))
        XCTAssertThrowsError(try CardBackup(data: CardBackup(cards: [second, second]).encoded()))
        XCTAssertThrowsError(try CardBackup(data: Data(String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: "org.stackcove.card-layouts", with: "other").utf8)))
        var changed = first
        changed.name = "新标签"
        let other = StackCard()
        let existing = [other, changed]
        let merged = backup.merging(into: existing, restoreChanges: false)
        XCTAssertEqual(merged, [other, changed, second])
        XCTAssertEqual(backup.merging(into: merged, restoreChanges: false), merged)
        XCTAssertEqual(backup.merging(into: merged, restoreChanges: true), [first, second, other])
    }

    @MainActor
    func testDiskFirstSavesTargetedRefreshAndUndoDeletion() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = StackDisk(directory: root)
        let icons = PairedIconIndexStore(file: root.appending(path: "index"))
        var refreshes: [CardSize] = []
        let library = StackLibrary(disk: disk, icons: icons) { refreshes.append($0) }
        var card = StackCard(size: .small)
        let other = StackCard(size: .large)
        try library.save(card)
        try library.save(card)
        try library.save(other)
        try library.move(other, by: -1)
        XCTAssertEqual(refreshes, [.small, .large])
        let snapshot = WidgetPreviewSnapshot(size: .small, titles: ["Tools", nil, nil, nil])
        try icons.savePreview(snapshot, for: card.id)
        icons.note(snapshot.occupied[0], on: card.id)
        try library.delete(card)
        XCTAssertNil(icons.preview(for: card.id, size: .small))
        XCTAssertTrue(icons.issues(on: card.id).isEmpty)
        try library.undoDeletion()
        XCTAssertEqual(try disk.read(), [other, card])
        XCTAssertEqual(icons.preview(for: card.id, size: .small), snapshot)
        XCTAssertEqual(icons.issues(on: card.id).map(\.id), snapshot.occupied.map(\.id))
        XCTAssertNil(library.lastDeletion)
        refreshes.removeAll()
        card.size = .medium
        try library.save(card)
        XCTAssertEqual(Set(refreshes), [.small, .medium])
        try library.delete(card)
        try library.restore(CardBackup(cards: [card]), restoreChanges: false)
        XCTAssertNil(library.lastDeletion)
        XCTAssertEqual(library.cards, [other, card])
        try FileManager.default.removeItem(at: root)
        XCTAssertThrowsError(try library.delete(other))
        XCTAssertEqual(library.cards, [other, card])
        XCTAssertNil(library.lastDeletion)
    }

    @MainActor
    func testUnreadableLibraryCannotBeOverwrittenByRestore() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "cards-v3.json")
        let bad = Data("invalid".utf8)
        try bad.write(to: file)
        let library = StackLibrary(disk: .init(directory: root), icons: nil) { _ in XCTFail("Unexpected refresh") }
        XCTAssertNotNil(library.loadError)
        XCTAssertThrowsError(try library.restore(CardBackup(cards: [StackCard()]), restoreChanges: true))
        XCTAssertEqual(try Data(contentsOf: file), bad)
    }
}
