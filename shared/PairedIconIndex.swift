import Foundation
import ImageIO
import UniformTypeIdentifiers

struct PairedIconIndex {
    static let format = "com.stevefang.stackcove.icon-index"
    static let maxBytes = 2 * 1024 * 1024 // v1 JSON
    static let manifestLimit = 16 * 1024 * 1024
    static let feishuBundleID = "com.bytedance.ee.lark"

    // Case-sensitive public application IDs from Apple's iPhone deployment reference:
    // https://support.apple.com/guide/deployment/depece748c41/web
    private static let appleAppIDs: Set<String> = [
        "com.apple.AppStore", "com.apple.AppStoreConnect", "com.apple.BarcodeScanner", "com.apple.Bridge",
        "com.apple.DocumentsApp", "com.apple.GenerativePlaygroundApp", "com.apple.Magnifier", "com.apple.Maps",
        "com.apple.MobileAddressBook", "com.apple.MobileSMS", "com.apple.Music", "com.apple.Numbers",
        "com.apple.Pages", "com.apple.Passbook", "com.apple.Passwords", "com.apple.Playgrounds",
        "com.apple.Preferences", "com.apple.Preview", "com.apple.RealityComposer", "com.apple.Research",
        "com.apple.TestFlight", "com.apple.Translate", "com.apple.VoiceMemos", "com.apple.business-essentials",
        "com.apple.calculator", "com.apple.camera", "com.apple.classroom", "com.apple.clips",
        "com.apple.compass", "com.apple.facetime", "com.apple.iBooks", "com.apple.ios.configurator",
        "com.apple.measure", "com.apple.mobilecal", "com.apple.mobilemail", "com.apple.mobilenotes",
        "com.apple.mobilephone", "com.apple.mobilesafari", "com.apple.mobileslideshow", "com.apple.mobiletimer",
        "com.apple.music.classical", "com.apple.musicapps.remote", "com.apple.news", "com.apple.podcasts",
        "com.apple.reminders", "com.apple.schoolwork.ClassKitApp", "com.apple.shortcuts", "com.apple.sports",
        "com.apple.stocks", "com.apple.store.Jolly", "com.apple.tips", "com.apple.tv",
        "com.apple.visionproapp", "com.apple.weather"
    ]

    enum Match: Equatable {
        case bundle(String), ambiguous
        var isUnique: Bool {
            if case .bundle = self { return true }
            return false
        }
    }
    struct Document: Codable {
        let format: String
        let version: Int
        var generation: UUID?
        let apps: [Entry]
    }
    struct Entry: Codable {
        let name: String
        let bundleID: String
        let aliases: [String]?
        let iconBytes: Int?

        func displayName(for action: String) -> String {
            let key = IconName.normalize(action)
            guard IconName.normalize(name) == key else { return name }
            return aliases?.first {
                let alias = IconName.normalize($0)
                return alias != key && alias.contains(key)
            } ?? name
        }
    }

    let names: [String: Set<String>]
    private let scriptNames: [String: Set<String>]
    let apps: [String: Entry]
    let generation: UUID?
    let version: Int
    var appCount: Int { apps.count }
    var iconCount: Int { apps.values.filter { ($0.iconBytes ?? 0) > 0 }.count }

    init(data: Data) throws {
        guard data.count <= Self.manifestLimit else { throw CocoaError(.fileReadTooLarge) }
        try self.init(JSONDecoder().decode(Document.self, from: data))
    }

    init(_ document: Document) throws {
        guard document.format == Self.format, [1, 2].contains(document.version),
              (1...10_000).contains(document.apps.count) else { throw CocoaError(.fileReadCorruptFile) }
        let legacyIDs = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        var names: [String: Set<String>] = [:]
        var apps: [String: Entry] = [:]
        for app in document.apps {
            guard (1...1024).contains(app.bundleID.utf8.count), app.bundleID.rangeOfCharacter(from: .controlCharacters) == nil,
                  document.version == 2 || app.bundleID.unicodeScalars.allSatisfy(legacyIDs.contains),
                  (app.aliases?.count ?? 0) <= 256 else { throw CocoaError(.fileReadCorruptFile) }
            if document.version == 2 {
                guard apps[app.bundleID] == nil, let count = app.iconBytes, (0...262_144).contains(count)
                else { throw CocoaError(.fileReadCorruptFile) }
            }
            for label in [app.name] + (app.aliases ?? []) {
                let name = IconName.normalize(label)
                guard !name.isEmpty, name.utf8.count <= 2048 else { throw CocoaError(.fileReadCorruptFile) }
                names[name, default: []].insert(app.bundleID)
            }
            apps[app.bundleID] = app
        }
        // Keep the known localized labels when upgrading from a name-only export.
        if apps[Self.feishuBundleID] != nil {
            for alias in ["feishu", "飞书", "飛書"] { names[alias, default: []].insert(Self.feishuBundleID) }
        }
        self.names = names
        var variants: [String: Set<String>] = [:]
        for (name, ids) in names {
            if let key = Self.scriptKey(name) { variants[key, default: []].formUnion(ids) }
        }
        scriptNames = variants
        self.apps = apps
        generation = document.generation
        version = document.version
    }

    private static func scriptKey(_ name: String) -> String? {
        guard !name.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        return name.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false)
    }

    func candidates(for normalizedName: String) -> Set<String> {
        names[normalizedName] ?? Self.scriptKey(normalizedName).flatMap { scriptNames[$0] } ?? []
    }

    func match(_ normalizedName: String) -> Match? {
        let ids = candidates(for: normalizedName)
        guard !ids.isEmpty else { return nil }
        if ids.count == 1, let id = ids.first { return .bundle(id) }
        if version == 2, ids.allSatisfy({ $0.hasPrefix("com.apple.") }) {
            let published = ids.intersection(Self.appleAppIDs)
            if published.count == 1, let app = published.first { return .bundle(app) }
        }
        return .ambiguous
    }
}

struct PairedIconIndexStore {
    let file: URL
    private static let magic = Data("SCICON2\n".utf8)
    private var images: URL { file.deletingLastPathComponent().appending(path: "PairedDeviceIcons") }
    static var shared: Self? {
        StackDisk.sharedDirectory.map {
            Self(file: $0.appending(path: "Library/Application Support/PairedIconIndex-v1.json"))
        }
    }

    func contents() throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private func imageFile(_ id: String, generation: UUID) -> URL {
        images.appending(path: generation.uuidString).appending(path: IconName.digest(Data(id.utf8)))
    }

    func image(_ id: String, in index: PairedIconIndex) -> StoreIconImages? {
        guard let generation = index.generation, (index.apps[id]?.iconBytes ?? 0) > 0,
              let bytes = try? Data(contentsOf: imageFile(id, generation: generation)) else { return nil }
        return try? PropertyListDecoder().decode(StoreIconImages.self, from: bytes)
    }

    func image(for slot: IconSlotIssue, on card: StackCard, in index: PairedIconIndex,
               recordIssues: Bool) -> StoreIconImages? {
        guard index.version == 2 else { return nil }
        if let id = card.iconCorrections?[slot.id] {
            // Keep the picker available even when a replacement index omits the chosen app.
            if recordIssues { note(slot, on: card.id) }
            return image(id, in: index)
        }
        let key = IconName.normalize(slot.title)
        let match = index.match(key)
        let result: StoreIconImages?
        switch match {
        case let .bundle(id): result = image(id, in: index)
        case .ambiguous: result = commonImage(for: index.candidates(for: key), in: index)
        case nil: result = nil
        }
        if recordIssues {
            if result == nil { note(slot, on: card.id) }
            else { clear(slot, on: card.id) }
        }
        return result
    }

    // Multiple device identities may publish the same artwork. Sharing only the bitmap
    // preserves the shortcut's original target and avoids guessing an identity.
    func commonImage(for ids: Set<String>, in index: PairedIconIndex) -> StoreIconImages? {
        guard ids.count > 1, let first = ids.min(), let reference = image(first, in: index) else { return nil }
        var referencePixels: IconPixels?
        for id in ids where id != first {
            guard let other = image(id, in: index) else { return nil }
            if other.color == reference.color { continue }
            if referencePixels == nil { referencePixels = IconPixels(reference.color) }
            guard let referencePixels, let pixels = IconPixels(other.color),
                  referencePixels.matches(pixels) else { return nil }
        }
        return reference
    }

    func importFile(_ url: URL) throws -> PairedIconIndex {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard try Self.read(Self.magic.count, from: handle) == Self.magic else {
            try handle.seek(toOffset: 0)
            let bytes = try handle.read(upToCount: PairedIconIndex.maxBytes + 1) ?? Data()
            guard bytes.count <= PairedIconIndex.maxBytes else { throw CocoaError(.fileReadTooLarge) }
            let index = try PairedIconIndex(data: bytes)
            guard index.version == 1, index.generation == nil else { throw CocoaError(.fileReadCorruptFile) }
            try publish(bytes)
            return index
        }
        let length = try Self.read(4, from: handle).reduce(0) { ($0 << 8) | Int($1) }
        guard length <= PairedIconIndex.manifestLimit else { throw CocoaError(.fileReadTooLarge) }
        var document = try JSONDecoder().decode(PairedIconIndex.Document.self, from: Self.read(length, from: handle))
        guard document.version == 2 else { throw CocoaError(.fileReadCorruptFile) }
        let generation = UUID()
        document.generation = generation
        let index = try PairedIconIndex(document)
        let folder = images.appending(path: generation.uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            for app in document.apps {
                guard let count = app.iconBytes, count > 0 else { continue }
                let png = try Self.read(count, from: handle)
                guard let source = CGImageSourceCreateWithData(png as CFData, nil),
                      CGImageSourceGetType(source) as String? == UTType.png.identifier,
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let w = props[kCGImagePropertyPixelWidth] as? Int, (1...256).contains(w),
                      let h = props[kCGImagePropertyPixelHeight] as? Int, (1...256).contains(h)
                else { throw CocoaError(.fileReadCorruptFile) }
                let icon = try StoreArtwork.thumbnail(from: png)
                try PropertyListEncoder().encode(icon).write(to: imageFile(app.bundleID, generation: generation))
            }
            guard (try handle.read(upToCount: 1))?.isEmpty != false else { throw CocoaError(.fileReadCorruptFile) }
            // Publish only after every bitmap is validated and on disk.
            try publish(JSONEncoder().encode(document))
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
        // Keep recent snapshots available to widgets still rendering an older timeline.
        let old = Date.now.addingTimeInterval(-86_400)
        let folders = (try? fm.contentsOfDirectory(at: images, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for item in folders where item != folder && UUID(uuidString: item.lastPathComponent) != nil {
            if let date = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date < old {
                try? fm.removeItem(at: item)
            }
        }
        return index
    }

    private func publish(_ manifest: Data) throws {
        struct Previous: Decodable { let generation: UUID? }
        if let bytes = try contents(), let old = try? JSONDecoder().decode(Previous.self, from: bytes),
           let generation = old.generation {
            // An older generation may have been active for months. Its retirement
            // time, rather than its creation time, protects concurrent widget reads.
            try? FileManager.default.setAttributes([.modificationDate: Date.now],
                ofItemAtPath: images.appending(path: generation.uuidString).path)
        }
        try manifest.write(to: file, options: .atomic)
    }

    private static func read(_ count: Int, from handle: FileHandle) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let chunk = try handle.read(upToCount: count - data.count), !chunk.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            data.append(chunk)
        }
        return data
    }
}

// Compare the full raster in the same 8-bit color space, including alpha and edges.
private struct IconPixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init?(_ png: Data) {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              (1...256).contains(image.width), (1...256).contains(image.height),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        width = image.width
        height = image.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = rgba.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard rendered else { return nil }
        bytes = rgba
    }

    func matches(_ other: Self) -> Bool {
        width == other.width && height == other.height &&
            zip(bytes, other.bytes).allSatisfy { abs(Int($0) - Int($1)) <= 2 }
    }
}

struct IconSlotIssue: Codable, Identifiable {
    let position: Int // zero-based, as in the widget configuration
    let title: String
    var id: String { "\(position)-" + IconName.digest(Data(IconName.normalize(title).utf8)) }
}

extension PairedIconIndexStore {
    private func issuesDirectory(_ card: UUID) -> URL {
        file.deletingLastPathComponent().appending(path: "IconSlotIssues").appending(path: card.uuidString)
    }

    func note(_ issue: IconSlotIssue, on card: UUID) {
        let directory = issuesDirectory(card)
        let path = directory.appending(path: issue.id)
        guard !FileManager.default.fileExists(atPath: path.path) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(issue).write(to: path, options: .atomic)
    }

    func clear(_ issue: IconSlotIssue, on card: UUID) {
        try? FileManager.default.removeItem(at: issuesDirectory(card).appending(path: issue.id))
    }

    func issues(on card: UUID) -> [IconSlotIssue] {
        let files = (try? FileManager.default.contentsOfDirectory(at: issuesDirectory(card), includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(IconSlotIssue.self, from: $0) }
        }.sorted { ($0.position, $0.title) < ($1.position, $1.title) }
    }

    func removeIssues(on card: UUID) { try? FileManager.default.removeItem(at: issuesDirectory(card)) }
}
