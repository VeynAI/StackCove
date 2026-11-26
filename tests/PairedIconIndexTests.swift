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

    private func bundle(_ entries: [(String, String, [String], Data)]) throws -> Data {
        let apps: [[String: Any]] = entries.map { ["name": $0.0, "bundleID": $0.1, "aliases": $0.2, "iconBytes": $0.3.count] }
        let manifest = try JSONSerialization.data(withJSONObject: ["format": PairedIconIndex.format, "version": 2, "apps": apps])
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
