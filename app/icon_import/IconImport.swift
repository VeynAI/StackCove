import CryptoKit
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

struct IconImportProgress: Equatable {
    let completed: Int
    let total: Int
    let reused: Int
}

enum IconImportError: LocalizedError {
    case noArtwork, invalidPrevious, checksumMismatch
    var errorDescription: String? {
        switch self {
        case .noArtwork:
            Copy.text("This file has no icons. Your current icons are still available. Export again from your unlocked iPhone.",
                      "这份文件没有图标，已保留当前索引。请解锁 iPhone 后重新导出。")
        case .checksumMismatch:
            Copy.text("The icon data changed in transit. Send the original file again. Your current icons are unchanged.",
                      "图标数据校验失败。请重新传送原文件，现有图标已保留。")
        case .invalidPrevious:
            Copy.text("The previous index is unavailable. Import the original file again.",
                      "上次的索引已不可用，请重新导入原文件。")
        }
    }
}

// Only names from rendered timelines participate. A changed bitmap for the
// same app is a normal update. Losing a working icon or switching to a different
// identity with the same display name deserves a decision before publication.
struct IconReplacement: Error, Equatable {
    struct Change: Identifiable, Equatable {
        let cardID: UUID
        let cardName: String
        let position: Int
        let title: String
        let missing: Bool
        var id: String { cardID.uuidString + "-" + String(position) }
    }

    let generation: UUID
    let fingerprint: Data
    let changes: [Change]
}

private extension PairedIconIndex {
    func identities(for slot: IconSlotIssue, on card: StackCard) -> Set<String> {
        if let choice = card.iconCorrections?[slot.id] { return [choice] }
        let name = IconName.normalize(slot.title)
        switch match(name) {
        case let .bundle(id): return [id]
        case .ambiguous: return candidates(for: name)
        case nil: return []
        }
    }
}

// Receipts are generated locally. A portable manifest cannot vouch for a cached image.
private struct IconReceipt: Codable {
    struct Stamp: Codable {
        let source: Data
        let rendered: Data
    }
    var revision = StoreIconImages.currentMaskRevision
    let manifest: Data
    var icons: [String: Stamp] = [:]

    static func read(from directory: URL) -> Self? {
        guard let data = try? Data(contentsOf: directory.appending(path: "receipt.plist")),
              let receipt = try? PropertyListDecoder().decode(Self.self, from: data),
              receipt.revision == StoreIconImages.currentMaskRevision else { return nil }
        return receipt
    }
}

extension PairedIconIndexStore {
    private static let magic = Data("SCICON2\n".utf8)
    // One writer in the main app. Widgets always read immutable generations.
    private static let writer = NSLock()

    private struct RenderJob {
        let id: String
        let source: Data
        let png: Data
        let destination: URL

        func write() throws -> IconReceipt.Stamp {
            let encoded = try PairedIconIndexStore.render(png)
            try encoded.write(to: destination)
            return .init(source: source, rendered: Data(SHA256.hash(data: encoded)))
        }
    }

    // Limit both the number of live PNGs and the number of concurrent Core Image
    // operations. Never publish or remove a staging directory until all workers join.
    private static func renderBatch(_ jobs: [RenderJob], into receipt: inout IconReceipt) throws {
        guard jobs.count > 1 else {
            if let job = jobs.first { receipt.icons[job.id] = try job.write() }
            return
        }
        let results = OSAllocatedUnfairLock(initialState: [String: Result<IconReceipt.Stamp, Error>]())
        let workers = min(3, jobs.count)
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            for i in stride(from: worker, to: jobs.count, by: workers) {
                let job = jobs[i]
                let result = Result { try autoreleasepool { try job.write() } }
                results.withLock { $0[job.id] = result }
            }
        }
        for (id, result) in results.withLock({ $0 }) {
            receipt.icons[id] = try result.get()
        }
    }

    private func checkReplacement(of prior: PairedIconIndex, with index: PairedIconIndex,
                                  receipt: IconReceipt, protecting cards: [StackCard],
                                  accepting accepted: IconReplacement?) throws {
        guard let generation = prior.generation, !cards.isEmpty else { return }
        var changes = [IconReplacement.Change]()
        for card in cards {
            try Task.checkCancellation()
            guard let preview = preview(for: card.id, size: card.size) else { continue }
            for slot in preview.occupied {
                let before = prior.identities(for: slot, on: card)
                guard !before.isEmpty else { continue }
                let after = index.identities(for: slot, on: card)
                // Each rendered artifact has already been checked in this transaction.
                if before == after, after.count == 1, let id = after.first, receipt.icons[id] != nil { continue }
                guard image(for: slot, on: card, in: prior, recordIssues: false) != nil else { continue }
                let missing = image(for: slot, on: card, in: index, recordIssues: false) == nil
                if missing || before.isDisjoint(with: after) {
                    changes.append(.init(cardID: card.id, cardName: card.selectionTitle,
                                         position: slot.position, title: slot.title, missing: missing))
                }
            }
        }
        guard !changes.isEmpty else { return }
        // A Files provider may replace the URL while the review is visible.
        // Bind confirmation to the actual bytes, prior generation and affected slots.
        var hash = SHA256()
        hash.update(data: receipt.manifest)
        for key in receipt.icons.keys.sorted() {
            if let stamp = receipt.icons[key] { hash.update(data: stamp.source) }
        }
        let impact = IconReplacement(generation: generation, fingerprint: Data(hash.finalize()), changes: changes)
        if impact != accepted { throw impact }
    }

    func importFile(_ url: URL, protecting cards: [StackCard] = [], accepting review: IconReplacement? = nil,
                    progress: ((IconImportProgress) -> Void)? = nil) throws -> PairedIconIndex {
        try Self.writer.withLock {
            try Task.checkCancellation()
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let fm = FileManager.default
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let oldData = try contents()
            let old = oldData.flatMap { try? PairedIconIndex(data: $0) }
            guard try Self.read(Self.magic.count, from: handle) == Self.magic else {
                try handle.seek(toOffset: 0)
                let bytes = try handle.read(upToCount: PairedIconIndex.maxBytes + 1) ?? Data()
                guard bytes.count <= PairedIconIndex.maxBytes else { throw CocoaError(.fileReadTooLarge) }
                let index = try PairedIconIndex(data: bytes)
                guard index.version == 1, index.generation == nil else { throw CocoaError(.fileReadCorruptFile) }
                guard (old?.iconCount ?? 0) == 0 else { throw IconImportError.noArtwork }
                try Task.checkCancellation()
                try publish(bytes, retiring: old?.generation)
                return index
            }

            let length = try Self.read(4, from: handle).reduce(0) { ($0 << 8) | Int($1) }
            guard length <= PairedIconIndex.manifestLimit else { throw CocoaError(.fileReadTooLarge) }
            let raw = try Self.read(length, from: handle)
            var document = try JSONDecoder().decode(PairedIconIndex.Document.self, from: raw)
            guard document.version == 2 else { throw CocoaError(.fileReadCorruptFile) }
            if let digest = document.iconDataSHA256, digest.count != SHA256.Digest.byteCount {
                throw IconImportError.checksumMismatch
            }
            var payloadHash: SHA256? = document.iconDataSHA256 == nil ? nil : SHA256()
            let generation = UUID()
            document.generation = generation
            let index = try PairedIconIndex(document)
            let expected = document.apps.reduce(0) { $0 + ($1.iconBytes ?? 0) }
            guard try handle.seekToEnd() == UInt64(Self.magic.count + 4 + length + expected)
            else { throw CocoaError(.fileReadCorruptFile) }
            try handle.seek(toOffset: UInt64(Self.magic.count + 4 + length))
            guard index.iconCount > 0 || (old?.iconCount ?? 0) == 0 else { throw IconImportError.noArtwork }

            let folder = images.appending(path: generation.uuidString)
            let previous = old?.generation.map { images.appending(path: $0.uuidString) }
            let priorReceipt = previous.flatMap(IconReceipt.read)
            var receipt = IconReceipt(manifest: Data(SHA256.hash(data: raw)))
            var reused: [String] = []
            var jobs: [RenderJob] = []
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var published = false
            defer { if !published { try? fm.removeItem(at: folder) } }

            for (offset, app) in document.apps.enumerated() {
                try Task.checkCancellation()
                if let count = app.iconBytes, count > 0 {
                    try autoreleasepool {
                        let png = try Self.read(count, from: handle)
                        payloadHash?.update(data: png)
                        let id = app.bundleID
                        let fingerprint = Data(SHA256.hash(data: png))
                        if let oldID = old?.generation, let stamp = priorReceipt?.icons[id],
                           stamp.source == fingerprint,
                           let artifact = try? Data(contentsOf: imageFile(id, generation: oldID)),
                           stamp.rendered == Data(SHA256.hash(data: artifact)) {
                            reused.append(id)
                            receipt.icons[id] = stamp
                        } else {
                            jobs.append(RenderJob(id: id, source: fingerprint, png: png,
                                                  destination: imageFile(id, generation: generation)))
                        }
                    }
                }
                if offset == 0 || (offset + 1).isMultiple(of: 8) || offset + 1 == index.appCount {
                    try Self.renderBatch(jobs, into: &receipt)
                    jobs.removeAll(keepingCapacity: true)
                    progress?(.init(completed: offset + 1, total: index.appCount, reused: reused.count))
                }
            }
            guard (try handle.read(upToCount: 1))?.isEmpty != false else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            if let expectedHash = document.iconDataSHA256, let payloadHash,
               Data(payloadHash.finalize()) != expectedHash {
                throw IconImportError.checksumMismatch
            }
            if let old, priorReceipt?.manifest == receipt.manifest, reused.count == index.iconCount {
                return old
            }

            if let oldID = old?.generation, let previous, let oldData, fm.fileExists(atPath: previous.path) {
                for id in reused {
                    try Task.checkCancellation()
                    let source = imageFile(id, generation: oldID)
                    let destination = imageFile(id, generation: generation)
                    do { try fm.linkItem(at: source, to: destination) }
                    catch { try fm.copyItem(at: source, to: destination) }
                }
                if let old {
                    try checkReplacement(of: old, with: index, receipt: receipt, protecting: cards, accepting: review)
                }
                try oldData.write(to: folder.appending(path: "previous.json"))
            }
            try PropertyListEncoder().encode(receipt).write(to: folder.appending(path: "receipt.plist"))
            let manifest = try JSONEncoder().encode(document)
            guard manifest.count <= PairedIconIndex.manifestLimit else { throw CocoaError(.fileReadTooLarge) }
            try Task.checkCancellation()
            try publish(manifest, retiring: old?.generation)
            published = true
            if let previous { try? fm.removeItem(at: previous.appending(path: "previous.json")) }
            pruneRetired(keeping: [generation, old?.generation].compactMap { $0 })
            return index
        }
    }

    var hasIndexFiles: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: file.path) || fm.fileExists(atPath: images.path)
    }

    /// Remove only the paired-device index and its generations. Preview labels,
    /// per-card choices, external files and system-owned shortcuts are independent.
    func removeIndex(matching generation: UUID?) throws {
        try Self.writer.withLock {
            let fm = FileManager.default
            let data = try contents()
            let current = data.flatMap { try? PairedIconIndex(data: $0) }
            guard current?.generation == generation else { throw IconImportError.invalidPrevious }
            if data != nil { try fm.removeItem(at: file) }
            Self.clearCache()
            if fm.fileExists(atPath: images.path) { try fm.removeItem(at: images) }
        }
    }

    func previousIndex(for current: PairedIconIndex) -> PairedIconIndex? {
        guard let id = current.generation,
              let data = try? Data(contentsOf: images.appending(path: id.uuidString).appending(path: "previous.json")),
              let previous = try? PairedIconIndex(data: data), let priorID = previous.generation,
              priorID != id, FileManager.default.fileExists(atPath: images.appending(path: priorID.uuidString).path)
        else { return nil }
        return previous
    }

    func undoImport(generation: UUID) throws -> PairedIconIndex {
        try Self.writer.withLock {
            guard let current = try load(), current.generation == generation,
                  let previous = previousIndex(for: current), let oldID = previous.generation
            else { throw IconImportError.invalidPrevious }
            let oldFolder = images.appending(path: oldID.uuidString)
            let receipt = IconReceipt.read(from: oldFolder)
            for app in previous.apps.values where (app.iconBytes ?? 0) > 0 {
                try Task.checkCancellation()
                let bytes = try Data(contentsOf: imageFile(app.bundleID, generation: oldID))
                if let stamp = receipt?.icons[app.bundleID] {
                    guard stamp.rendered == Data(SHA256.hash(data: bytes)) else { throw IconImportError.invalidPrevious }
                } else {
                    _ = try PropertyListDecoder().decode(StoreIconImages.self, from: bytes)
                }
            }
            let data = try Data(contentsOf: images.appending(path: generation.uuidString).appending(path: "previous.json"))
            try Task.checkCancellation()
            try publish(data, retiring: generation)
            return previous
        }
    }

    private static func render(_ png: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, (1...256).contains(w),
              let h = props[kCGImagePropertyPixelHeight] as? Int, (1...256).contains(h)
        else { throw CocoaError(.fileReadCorruptFile) }
        return try PropertyListEncoder().encode(StoreArtwork.thumbnail(from: png))
    }

    private func publish(_ manifest: Data, retiring oldID: UUID?) throws {
        if let oldID {
            try? FileManager.default.setAttributes([.modificationDate: Date.now],
                ofItemAtPath: images.appending(path: oldID.uuidString).path)
        }
        try manifest.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func pruneRetired(keeping generations: [UUID]) {
        let fm = FileManager.default
        let retired = Date.now.addingTimeInterval(-86_400)
        let folders = (try? fm.contentsOfDirectory(at: images, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for item in folders {
            guard let id = UUID(uuidString: item.lastPathComponent), !generations.contains(id),
                  let date = try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date < retired else { continue }
            try? fm.removeItem(at: item)
        }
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
