import CryptoKit
import UIKit
import XCTest
@testable import StackCove

final class PairedIconIndexTests: XCTestCase {
    private func index(_ entries: [(String, String)], version: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["format": PairedIconIndex.format, "version": version,
            "apps": entries.map { ["name": $0.0, "bundleID": $0.1] }])
    }

    func testFullReplacementValidationAndCollisions() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PairedIconIndexStore(file: root.appending(path: "private/index"))
        let input = root.appending(path: "export.stackcoveindex")
        try index([("Muse", "a.b"), (" ＭUSE ", "a.b"), ("Muse", "b.c"), ("One", "c.d")]).write(to: input)
        let first = try store.importFile(input)
        XCTAssertEqual(first.appCount, 3)
        XCTAssertEqual(first.match("muse"), .ambiguous)
        let valid = try store.contents()
        for malformed in [try index([("Muse", "invalid/query")]), try index([], version: 2),
                          Data(repeating: 0, count: PairedIconIndex.maxBytes + 1)] {
            try malformed.write(to: input)
            XCTAssertThrowsError(try store.importFile(input))
            XCTAssertEqual(try store.contents(), valid)
        }
        try index([("Muse", "com.example.muse")]).write(to: input)
        let next = try store.importFile(input)
        XCTAssertEqual(next.match("muse"), .bundle("com.example.muse"))
        XCTAssertNil(next.match("one"))
    }

    func testFeishuAliasesRequireInstalledIdentityAndPreserveCollisions() throws {
        let id = "com.bytedance.ee.lark"
        let other = ("Lark", "com.example.international")
        let paired = try PairedIconIndex(data: index([("Feishu", id), other]))
        for name in ["feishu", "飞书", "飛書"] { XCTAssertEqual(paired.match(name), .bundle(id)) }
        XCTAssertEqual(paired.appCount, 2)
        XCTAssertEqual(paired.match("lark"), .bundle(other.1))
        let absent = try PairedIconIndex(data: index([other]))
        XCTAssertNil(absent.match("飞书"))
        let duplicate = try PairedIconIndex(data: index([("Feishu", id), ("飞书", other.1)]))
        XCTAssertEqual(duplicate.match("飞书"), .ambiguous)
    }

    private func bundle(_ entries: [(String, String, [String], Data)], digest: Data? = nil) throws -> Data {
        let apps: [[String: Any]] = entries.map { ["name": $0.0, "bundleID": $0.1, "aliases": $0.2, "iconBytes": $0.3.count] }
        var document: [String: Any] = ["format": PairedIconIndex.format, "version": 2, "apps": apps]
        if let digest { document["iconDataSHA256"] = digest.base64EncodedString() }
        let manifest = try JSONSerialization.data(withJSONObject: document)
        var bytes = Data("SCICON2\n".utf8)
        withUnsafeBytes(of: UInt32(manifest.count).bigEndian) { bytes.append(contentsOf: $0) }
        bytes.append(manifest)
        for entry in entries { bytes.append(entry.3) }
        return bytes
    }

    private func png(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
    }

    func testTransportDigestCoversValidReorderedPNGsAndReusedIcons() throws {
        let (store, source, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let blue = png(.blue), red = png(.red)
        let normal: [(String, String, [String], Data)] = [
            ("Blue", "one", [], blue), ("Empty", "other", [], Data()), ("Red", "two", [], red)
        ]
        let reversed: [(String, String, [String], Data)] = [
            ("Blue", "one", [], red), ("Empty", "other", [], Data()), ("Red", "two", [], blue)
        ]
        let digest = Data(SHA256.hash(data: blue + red))
        // Old v2 exports still import. A checked export can reuse both matching images.
        try bundle(normal).write(to: source)
        _ = try store.importFile(source)
        try bundle(normal, digest: digest).write(to: source)
        var reused = 0
        let active = try store.importFile(source) { reused = $0.reused }
        XCTAssertEqual(reused, 2)
        XCTAssertEqual(try store.importFile(source).generation, active.generation)
        let original = try store.contents()
        let prior = try XCTUnwrap(store.previousIndex(for: active)?.generation)
        for bad in [try bundle(reversed, digest: digest),
                    try bundle(normal, digest: Data(SHA256.hash(data: red + blue))),
                    try bundle(normal, digest: digest.dropLast())] {
            try bad.write(to: source)
            XCTAssertThrowsError(try store.importFile(source)) { error in
                guard case IconImportError.checksumMismatch = error else { return XCTFail("Unexpected error: \(error)") }
            }
            XCTAssertEqual(try store.contents(), original)
            XCTAssertEqual(store.previousIndex(for: active)?.generation, prior)
            XCTAssertEqual(store.image("one", in: active), try StoreArtwork.thumbnail(from: blue))
        }
    }

    func testPortableIconsOfflineAcrossAliasesAndAtomicReplacement() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PairedIconIndexStore(file: root.appending(path: "index"))
        let source = root.appending(path: "input")
        let blue = png(.blue), red = png(.red)
        let id = "enterprise.no.store"
        let full = try bundle([("Compass", id, ["指南工具", "軟體庫", "コンパス"], blue), ("Missing", "other.no.image", [], Data())])
        try full.write(to: source)
        let first = try store.importFile(source)
        XCTAssertEqual(first.iconCount, 1)
        XCTAssertEqual(first.appCount, 2)
        XCTAssertLessThan(try Data(contentsOf: store.file).count, full.count)
        let expected = try XCTUnwrap(store.image(id, in: first))
        XCTAssertEqual(expected, try StoreArtwork.thumbnail(from: blue))
        let card = StackCard()
        for name in ["指南工具", "コンパス", "Compass", "软体库"] {
            let slot = IconSlotIssue(position: 0, title: name)
            XCTAssertEqual(store.image(for: slot, on: card, in: first, recordIssues: false), expected)
        }
        let missing = IconSlotIssue(position: 1, title: "Missing")
        XCTAssertNil(store.image(for: missing, on: card, in: first, recordIssues: true))
        XCTAssertEqual(store.issues(on: card.id).map(\.id), [missing.id])
        for invalid in [Data(full.dropLast()), full + Data([1]), try bundle([("Bad", id, [], Data([1, 2, 3]))]),
                        try bundle([("A", id, [], blue), ("B", id, [], red)])] {
            try invalid.write(to: source)
            XCTAssertThrowsError(try store.importFile(source))
            let surviving = try PairedIconIndex(data: XCTUnwrap(store.contents()))
            XCTAssertEqual(store.image(id, in: surviving), expected)
        }
        let previous = root.appending(path: "PairedDeviceIcons").appending(path: try XCTUnwrap(first.generation).uuidString)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: previous.path)
        try bundle([("Compass", id, ["指南工具"], red)]).write(to: source)
        let second = try store.importFile(source)
        XCTAssertNotEqual(first.generation, second.generation)
        XCTAssertEqual(store.image(id, in: first), expected)
        let updated = store.image(for: IconSlotIssue(position: 0, title: "指南工具"), on: card, in: second, recordIssues: false)
        XCTAssertNotEqual(try XCTUnwrap(updated), expected)
    }

    func testVendorNamesDistinguishActionsWithTheSameLabel() {
        for vendor in ["Google", "Microsoft"] {
            let app = PairedIconIndex.Entry(name: "Authenticator", bundleID: "test",
                                            aliases: ["Authenticator", "\(vendor) Authenticator"], iconBytes: 10)
            XCTAssertEqual(app.displayName(for: "Authenticator"), "\(vendor) Authenticator")
        }
    }

    func testAppleAppWinsAmongSystemServicesButNotOtherInstallableApps() throws {
        let purple = png(.purple)
        let system = [("Wallet", "com.apple.Passbook", ["钱包"], purple),
                      ("Wallet", "com.apple.CredentialSharingService", ["钱包"], png(.gray))]
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PairedIconIndexStore(file: root.appending(path: "index"))
        let input = root.appending(path: "file")
        try bundle(system).write(to: input)
        let first = try store.importFile(input)
        XCTAssertEqual(first.match("wallet"), .bundle("com.apple.Passbook"))
        XCTAssertEqual(first.match("钱包"), .bundle("com.apple.Passbook"))
        for other in ["com.example.wallet", "com.apple.AppStore"] {
            try bundle(system + [("Wallet", other, [], png(.blue))]).write(to: input)
            let next = try store.importFile(input)
            XCTAssertEqual(next.match("wallet"), .ambiguous)
        }
    }

    func testSharedDeviceArtSurvivesAnExpandedIndexWithoutChoosingAnIdentity() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PairedIconIndexStore(file: root.appending(path: "index"))
        let source = root.appending(path: "input")
        let card = StackCard()
        let issue = IconSlotIssue(position: 3, title: "Assistant")
        try index([("Assistant", "system.main")]).write(to: source)
        let namesOnly = try store.importFile(source)
        XCTAssertNil(store.image(for: issue, on: card, in: namesOnly, recordIssues: true))
        let gray = png(UIColor(white: 128.0 / 255, alpha: 1))
        let close = png(UIColor(white: 129.0 / 255, alpha: 1))
        let same = [("Assistant", "system.main", ["助理"], gray), ("Assistant", "system.ui", ["助理"], close)]
        for extra in [Data(), png(.red)] {
            try bundle(same + [("Assistant", "dev.assistant", [], extra)]).write(to: source)
            let index = try store.importFile(source)
            XCTAssertNil(store.image(for: issue, on: card, in: index, recordIssues: true))
            XCTAssertEqual(store.issues(on: card.id).map(\.id), [issue.id])
        }
        try bundle(same + [("Assistant", "system.service", ["助理"], gray)]).write(to: source)
        let imported = try store.importFile(source)
        XCTAssertEqual(imported.match("assistant"), .ambiguous)
        for name in ["Assistant", "助理"] {
            let slot = IconSlotIssue(position: 3, title: name)
            let result = store.image(for: slot, on: card, in: imported, recordIssues: true)
            XCTAssertEqual(try XCTUnwrap(result), store.image("system.main", in: imported))
        }
        XCTAssertTrue(store.issues(on: card.id).isEmpty)

    }

    func testAmbiguityCanBeCorrectedPerCardSlotAndTitle() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PairedIconIndexStore(file: root.appending(path: "index"))
        let source = root.appending(path: "input")
        let ids = ["test.internal", "test.beta"]
        try bundle([("Authenticator", ids[0], [], png(.blue)), ("Authenticator", ids[1], [], png(.red))]).write(to: source)
        let index = try store.importFile(source)
        var card = StackCard()
        let slots = [IconSlotIssue(position: 0, title: "Authenticator"), IconSlotIssue(position: 1, title: "Authenticator")]
        for slot in slots {
            XCTAssertNil(store.image(for: slot, on: card, in: index, recordIssues: true))
        }
        XCTAssertEqual(store.issues(on: card.id).count, 2)
        card.iconCorrections = [slots[0].id: ids[0], slots[1].id: ids[1]]
        let disk = StackDisk(directory: root)
        try disk.write([card])
        let saved = try XCTUnwrap(disk.read().first)
        for (n, slot) in slots.enumerated() {
            XCTAssertEqual(store.image(for: slot, on: saved, in: index, recordIssues: false),
                           try XCTUnwrap(store.image(ids[n], in: index)))
        }
        XCTAssertNil(store.image(for: slots[0], on: StackCard(), in: index, recordIssues: false))
        XCTAssertNil(store.image(for: IconSlotIssue(position: 0, title: "New Title"), on: saved, in: index, recordIssues: false))

        // A partial re-export can leave only the other Authenticator. Never substitute its artwork.
        try bundle([("Authenticator", ids[1], [], png(.red))]).write(to: source)
        let partial = try store.importFile(source)
        store.clear(slots[0], on: saved.id)
        XCTAssertNil(store.image(for: slots[0], on: saved, in: partial, recordIssues: true))
        XCTAssertTrue(store.issues(on: saved.id).contains { $0.id == slots[0].id })
        XCTAssertEqual(store.image(for: slots[1], on: saved, in: partial, recordIssues: false),
                       try XCTUnwrap(store.image(ids[1], in: partial)))
    }
}

extension PairedIconIndexTests {
    @MainActor
    func testMissingIconReviewSearchAndPickerFollowEachCorrection() async throws {
        let (store, url, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let entries = [("Authenticator", "app.1", ["A Authenticator"], png(.red)),
                       ("Authenticator", "app.2", ["B Authenticator"], png(.blue))]
        try bundle(entries).write(to: url)
        var refreshes = 0
        let transfer = IconTransfer(store: store) { refreshes += 1 }
        await transfer.start(.importing(url))
        let index = try XCTUnwrap(transfer.index)
        let generation = try XCTUnwrap(index.generation)
        XCTAssertEqual(refreshes, 1)
        await transfer.start(.importing(url))
        XCTAssertEqual(refreshes, 1)
        var card = StackCard(name: "登录", size: .small)
        let snapshot = WidgetPreviewSnapshot(size: .small, titles: ["Authenticator", "Authenticator", nil, nil])
        try store.savePreview(snapshot, for: card.id)
        let search = CardSearchIndex(cards: [card], store: store)
        XCTAssertTrue(search.includes(card.id, words: ["登录", "auth", "2x2"]))
        XCTAssertFalse(search.includes(card.id, words: ["auth", "4x2"]))
        XCTAssertEqual(IconReviewItem.scan([card], index: index, store: store).first?.missing.count, 2)
        card.iconCorrections = [snapshot.occupied[0].id: "app.1", snapshot.occupied[1].id: "app.2"]
        card.swapPositions(0, 3)
        XCTAssertTrue(IconReviewItem.scan([card], index: index, store: store).isEmpty)
        let preview = await CardContents.load(card: card, store: store)
        XCTAssertEqual(preview.slots[0]?.title, "Authenticator")
        XCTAssertNotNil(preview.icons[0])
        XCTAssertNotNil(preview.icons[1])
        XCTAssertNil(preview.icons[3])
        try bundle([entries[1]]).write(to: url)
        await transfer.start(.importing(url))
        XCTAssertEqual(refreshes, 2)
        XCTAssertEqual(transfer.previous?.generation, generation)
        let partial = try XCTUnwrap(transfer.index)
        let missing = IconReviewItem.scan([card], index: partial, store: store)
        XCTAssertEqual(missing.first?.missing.map(\.position), [0])
        XCTAssertTrue(store.issues(on: card.id).isEmpty)
        await transfer.start(.reverting(try XCTUnwrap(partial.generation)))
        XCTAssertEqual(transfer.index?.generation, generation)
        XCTAssertNil(transfer.previous)
        XCTAssertFalse(transfer.busy)
        XCTAssertEqual(refreshes, 3)
    }

    private func makeStore() throws -> (PairedIconIndexStore, URL, URL) {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (.init(file: root.appending(path: "index")), root.appending(path: "file"), root)
    }

    func testSelectiveImportRepairUndoAndInvalidation() throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let blue = png(.blue), red = png(.red)
        let original = try bundle([("First", "a", [], blue), ("Second", "b", [], red)])
        try original.write(to: input)
        var updates: [IconImportProgress] = []
        let first = try store.importFile(input) { updates.append($0) }
        let firstID = try XCTUnwrap(first.generation)
        XCTAssertEqual(updates.last, IconImportProgress(completed: 2, total: 2, reused: 0))
        let same = try store.importFile(input) { updates.append($0) }
        XCTAssertEqual(firstID, same.generation)
        XCTAssertEqual(updates.last?.reused, 2)
        XCTAssertNil(store.previousIndex(for: same))
        try bundle([("First", "a", ["Uno"], blue), ("Second", "b", [], blue)]).write(to: input)
        let second = try store.importFile(input) { updates.append($0) }
        let secondID = try XCTUnwrap(second.generation)
        XCTAssertEqual(updates.last?.reused, 1)
        XCTAssertEqual(try store.load()?.match("uno"), .bundle("a"))
        XCTAssertEqual(store.previousIndex(for: second)?.generation, firstID)
        XCTAssertThrowsError(try store.undoImport(generation: firstID))
        XCTAssertEqual(try store.undoImport(generation: secondID).generation, firstID)
        XCTAssertNil(try store.load()?.match("uno"))
        XCTAssertThrowsError(try store.undoImport(generation: secondID))
        XCTAssertEqual(store.image("b", in: first), try StoreArtwork.thumbnail(from: red))
        try Data("broken copy".utf8).write(to: store.imageFile("a", generation: firstID), options: .atomic)
        try original.write(to: input)
        let fixed = try store.importFile(input) { updates.append($0) }
        XCTAssertEqual(updates.last?.reused, 1)
        XCTAssertNotEqual(firstID, fixed.generation)
        XCTAssertEqual(store.image("a", in: fixed), try StoreArtwork.thumbnail(from: blue))
        XCTAssertThrowsError(try store.undoImport(generation: XCTUnwrap(fixed.generation)))
        XCTAssertEqual(try store.load()?.generation, fixed.generation)
    }

    func testNoArtworkCannotReplaceUsableIndexAndCatalogSupportsAliases() throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try bundle([("First", "org.example.first", ["軟體庫"], png(.red)),
                    ("Second", "org.other.missing", ["天空"], Data())]).write(to: input)
        let first = try store.importFile(input)
        let catalog = IconCatalog(index: first)
        for query in ["ｆｉＲＳＴ", "软体", "軟體", "example"] {
            XCTAssertEqual(catalog.results(matching: query).map(\.bundleID), ["org.example.first"])
        }
        XCTAssertEqual(catalog.results(matching: "", missingOnly: true).map(\.name), ["Second"])
        for empty in [try index([("New", "c")]), try bundle([("New", "c", [], Data())])] {
            try empty.write(to: input)
            XCTAssertThrowsError(try store.importFile(input))
            XCTAssertEqual(try store.load()?.generation, first.generation)
        }
    }

    @MainActor
    func testQuickIconFixTargetsTheExactActionAndRejectsStaleSelections() throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try bundle([("Authenticator", "one", [], png(.blue)), ("Authenticator", "two", [], png(.red)),
                    ("Other", "no.art", [], Data())]).write(to: input)
        let index = try store.importFile(input)
        let id = try XCTUnwrap(index.generation)
        let disk = StackDisk(directory: root)
        var card = StackCard(name: "Login", size: .small)
        card.swapPositions(0, 3)
        try disk.write([card])
        let preview = WidgetPreviewSnapshot(size: .small, titles: ["Authenticator", "Authenticator", nil, nil])
        try store.savePreview(preview, for: card.id)
        var refreshed: [CardSize] = []
        let library = StackLibrary(disk: disk, icons: store) { refreshed.append($0) }
        let first = preview.occupied[0], second = preview.occupied[1]
        XCTAssertThrowsError(try library.correctIcon("one", for: first, on: card.id, generation: UUID()))
        XCTAssertThrowsError(try library.correctIcon("no.art", for: first, on: card.id, generation: id))
        XCTAssertTrue(refreshed.isEmpty)
        try library.correctIcon("one", for: first, on: card.id, generation: id)
        try library.correctIcon("two", for: second, on: card.id, generation: id)
        let saved = try XCTUnwrap(try disk.read().first)
        XCTAssertEqual(saved.orderedSlots, card.orderedSlots)
        XCTAssertEqual(saved.iconCorrections, [first.id: "one", second.id: "two"])
        XCTAssertTrue(IconReviewItem.scan([saved], index: index, store: store).isEmpty)
        try library.correctIcon(nil, for: second, on: card.id, generation: id)
        try store.savePreview(.init(size: .small, titles: ["Other", nil, nil, nil]), for: card.id)
        XCTAssertThrowsError(try library.correctIcon("two", for: first, on: card.id, generation: id))
        XCTAssertEqual(try disk.read().first?.iconCorrections, [first.id: "one"])
        XCTAssertEqual(refreshed, [.small, .small, .small])
    }

    func testCardSearchIncludesOnlyUnambiguousOrChosenVendors() throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let image = png(.red)
        try bundle([("飛書", "test.work", ["Feishu"], image),
                    ("Authenticator", "test.one", ["Apex Authenticator"], image),
                    ("Authenticator", "test.two", ["Sapphire Authenticator"], image)]).write(to: input)
        _ = try store.importFile(input)
        var card = StackCard(name: "日常", size: .small)
        let snapshot = WidgetPreviewSnapshot(size: .small, titles: ["Feishu", "Authenticator", nil, nil])
        try store.savePreview(snapshot, for: card.id)
        let automatic = CardSearchIndex(cards: [card], store: store)
        XCTAssertTrue(automatic.includes(card.id, words: ["日常", "飞书", "test.work"]))
        XCTAssertFalse(automatic.includes(card.id, words: ["apex"]))
        card.iconCorrections = [snapshot.occupied[1].id: "test.one"]
        let manual = CardSearchIndex(cards: [card], store: store)
        XCTAssertTrue(manual.includes(card.id, words: ["apex", "auth", "2x2"]))
        XCTAssertFalse(manual.includes(card.id, words: ["sapphire"]))
        XCTAssertEqual(IconCatalog.searchText(" ＡUTH   飛書"), "auth 飞书")
    }

    func testLibraryAndWidgetUseTheSameLocalizedAliasesForOlderIndexes() throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try bundle([("Feishu", PairedIconIndex.feishuBundleID, [], png(.blue))]).write(to: input)
        _ = try store.importFile(input)
        let card = StackCard(size: .small)
        try store.savePreview(.init(size: .small, titles: ["Feishu", nil, nil, nil]), for: card.id)
        let search = CardSearchIndex(cards: [card], store: store)
        XCTAssertTrue(search.includes(card.id, words: ["飞书", "feishu"]))
    }

    @MainActor
    func testReplacementProtectsOccupiedAndManuallyCorrectedPositionsWithoutTouchingActions() async throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let red = png(.red), green = png(.green), blue = png(.blue)
        let old = try bundle([("Maps", "maps", [], red), ("Authenticator", "a", [], blue),
                              ("Authenticator", "b", [], green), ("Mail", "mail", [], red)])
        try old.write(to: input)
        let first = try store.importFile(input)
        var card = StackCard(name: "Work", size: .small)
        card.swapPositions(0, 3)
        let snapshot = WidgetPreviewSnapshot(size: .small, titles: ["Maps", "Authenticator", "Mail", "Unknown"])
        card.setIconChoice("a", for: snapshot.occupied[1].id)
        try store.savePreview(snapshot, for: card.id)
        var refreshes = 0
        let transfer = IconTransfer(store: store) { refreshes += 1 }
        await transfer.load()
        let update = try bundle([("Maps", "maps", [], blue), ("Authenticator", "b", [], green),
                                 ("Mail", "other.mail", [], green)])
        try update.write(to: input)
        await transfer.start(.importing(input), protecting: [card])
        let change = try XCTUnwrap(transfer.review?.impact)
        XCTAssertEqual(change.changes.map(\.position), [1, 2])
        XCTAssertEqual(change.changes.map(\.missing), [true, false])
        XCTAssertEqual(change.changes.map(\.cardName), ["Work", "Work"])
        XCTAssertEqual(try store.load()?.generation, first.generation)
        XCTAssertFalse(transfer.busy)
        XCTAssertEqual(refreshes, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.images.path).count, 1)
        transfer.review = nil // Dismissing the sheet leaves the old index intact.
        XCTAssertNil(store.previousIndex(for: first))
        await transfer.start(.importing(input), protecting: [card], accepting: change)
        XCTAssertNil(transfer.review)
        let updated = try XCTUnwrap(transfer.index)
        XCTAssertNotEqual(updated.generation, first.generation)
        XCTAssertEqual(transfer.previous?.generation, first.generation)
        XCTAssertEqual(refreshes, 1)
        XCTAssertNil(store.image(for: snapshot.occupied[1], on: card, in: updated, recordIssues: false))
        XCTAssertEqual(store.preview(for: card.id, size: card.size), snapshot)
        await transfer.start(.reverting(try XCTUnwrap(updated.generation)))
        XCTAssertEqual(transfer.index?.generation, first.generation)
        XCTAssertEqual(refreshes, 2)
    }

    func testReplacementRechecksFileContentsAndTheLatestPreviewBeforePublishing() throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let red = png(.red), blue = png(.blue)
        try bundle([("A", "a", [], red), ("B", "b", [], red)]).write(to: input)
        let valid = try store.importFile(input)
        let card = StackCard(name: "Test", size: .small)
        try store.savePreview(.init(size: .small, titles: ["A", nil, nil, nil]), for: card.id)
        func review(_ prior: IconReplacement? = nil) throws -> IconReplacement {
            do {
                _ = try store.importFile(input, protecting: [card], accepting: prior)
                XCTFail("Should have requested review")
                throw CocoaError(.fileReadUnknown)
            } catch let change as IconReplacement { return change }
        }
        let partial = try bundle([("B", "b", [], blue)])
        try partial.write(to: input)
        let approval = try review()
        try bundle([("B", "b", [], red)]).write(to: input)
        let edited = try review(approval)
        XCTAssertEqual(edited.changes, approval.changes)
        XCTAssertNotEqual(edited.fingerprint, approval.fingerprint)
        try store.savePreview(.init(size: .small, titles: [nil, nil, "A", nil]), for: card.id)
        let moved = try review(edited)
        XCTAssertEqual(moved.changes.first?.position, 2)
        XCTAssertEqual(try store.load()?.generation, valid.generation)
        // Only an unused icon disappeared. No prompt for a normal update.
        try store.savePreview(.init(size: .small, titles: ["B", nil, nil, nil]), for: card.id)
        let next = try store.importFile(input, protecting: [card])
        XCTAssertEqual(next.iconCount, 1)
        XCTAssertNotEqual(next.generation, valid.generation)
    }

    func testReplacementWarnsWhenANewNameCollisionActuallyCostsArtwork() throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let red = png(.red)
        let card = StackCard(size: .small)
        try store.savePreview(.init(size: .small, titles: ["Auth", nil, nil, nil]), for: card.id)
        try bundle([("Auth", "a", [], red)]).write(to: input)
        _ = try store.importFile(input)
        try bundle([("Auth", "a", [], red), ("Auth", "b", [], red)]).write(to: input)
        let shared = try store.importFile(input, protecting: [card])
        try bundle([("Auth", "a", [], red), ("Auth", "b", [], png(.blue))]).write(to: input)
        XCTAssertThrowsError(try store.importFile(input, protecting: [card])) { error in
            XCTAssertEqual((error as? IconReplacement)?.changes.first?.missing, true)
        }
        XCTAssertEqual(try store.load()?.generation, shared.generation)
    }

    @MainActor
    func testExplicitRemovalLeavesLayoutLabelsAndSourceFileAlone() async throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let card = StackCard(name: "Keep", size: .small, iconCorrections: ["choice": "app.1"])
        let disk = StackDisk(directory: root)
        try disk.write([card])
        let snapshot = WidgetPreviewSnapshot(size: .small, titles: ["Maps", nil, nil, nil])
        try store.savePreview(snapshot, for: card.id)
        try bundle([("One", "app.1", [], png(.red))]).write(to: input)
        let first = try store.importFile(input)
        let replacement = try bundle([("One", "app.1", [], png(.blue))])
        try replacement.write(to: input)
        let second = try store.importFile(input)
        XCTAssertThrowsError(try store.removeIndex(matching: first.generation))
        XCTAssertEqual(try store.load()?.generation, second.generation)
        var refreshes = 0
        let transfer = IconTransfer(store: store) { refreshes += 1 }
        await transfer.load()
        XCTAssertNotNil(transfer.previous)
        XCTAssertTrue(transfer.hasIndexFiles)
        await transfer.removeIndex()
        XCTAssertNil(transfer.index)
        XCTAssertNil(transfer.previous)
        XCTAssertFalse(transfer.busy)
        XCTAssertFalse(transfer.hasIndexFiles)
        XCTAssertNil(try store.load())
        XCTAssertNil(store.image("app.1", in: first))
        XCTAssertNil(store.image("app.1", in: second))
        XCTAssertEqual(try disk.read(), [card])
        XCTAssertEqual(store.preview(for: card.id, size: .small), snapshot)
        XCTAssertEqual(try Data(contentsOf: input), replacement)
        XCTAssertEqual(refreshes, 1)
        await transfer.start(.importing(input))
        XCTAssertEqual(transfer.index?.iconCount, 1)
        XCTAssertNil(transfer.previous)
        XCTAssertEqual(refreshes, 2)
    }

    func testDamagedBatchCannotPublishAndProgressNeverRunsAhead() throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let blue = png(.blue)
        try bundle([("First", "a", [], blue)]).write(to: input)
        let first = try store.importFile(input)
        let entries: [(String, String, [String], Data)] = (0..<24).map {
            ("App \($0)", "app.\($0)", [], $0 == 11 ? Data("not a PNG".utf8) : blue)
        }
        try bundle(entries).write(to: input)
        var progress: [Int] = []
        XCTAssertThrowsError(try store.importFile(input) { progress.append($0.completed) })
        XCTAssertEqual(progress, [1, 8])
        XCTAssertEqual(try store.load()?.generation, first.generation)
        XCTAssertNotNil(store.image("a", in: first))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.images.path),
                       [try XCTUnwrap(first.generation).uuidString])
        try bundle(entries + [entries[0]]).write(to: input)
        XCTAssertThrowsError(try store.importFile(input))
    }

    func testCancelledImportDiscardsStagingWithoutRetiringPublishedFiles() async throws {
        let (store, input, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try bundle([("First", "a", [], png(.red))]).write(to: input)
        let original = try store.importFile(input)
        try bundle([("Changed", "a", [], png(.green)), ("Extra", "b", [], png(.yellow))]).write(to: input)
        let task = Task.detached {
            try store.importFile(input) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled job published")
        } catch is CancellationError {}
        XCTAssertEqual(try store.load()?.generation, original.generation)
        let folders = try FileManager.default.contentsOfDirectory(atPath: store.images.path)
        XCTAssertEqual(folders, [try XCTUnwrap(original.generation).uuidString])
    }
}
