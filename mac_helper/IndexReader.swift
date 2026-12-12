import CryptoKit
import Foundation

struct Report: Decodable {
    let apps, icons: Int
    let usedDeveloperInventory: Bool
    let missing: [[String: String]]
}
struct ProgressEvent: Decodable {
    struct Counts: Codable { let done, total, icons: Int }
    let progress: Counts
}

/// The bundled reader must supply a complete image digest. The iPhone also
/// accepts older documents without one, but a new export must not regress.
private struct ExportManifest: Decodable {
    struct Record: Decodable {
        let bundleID: String
        let iconBytes: Int
    }
    let format: String
    let version: Int
    let apps: [Record]
    let iconDataSHA256: Data

    static func valid(_ bytes: Data, report: Report) -> Bool {
        guard bytes.count > 12, bytes.starts(with: "SCICON2\n".utf8),
              (1...10_000).contains(report.apps) else { return false }
        let length = bytes[8..<12].reduce(0) { ($0 << 8) | Int($1) }
        let end = 12 + length
        guard length <= 16 * 1024 * 1024, end < bytes.count,
              let manifest = try? JSONDecoder().decode(Self.self, from: bytes[12..<end]),
              manifest.format == "com.stevefang.stackcove.icon-index", manifest.version == 2,
              manifest.apps.count == report.apps else { return false }
        var ids = Set<String>()
        var missing = [String]()
        var payloadBytes = 0
        for app in manifest.apps {
            guard !app.bundleID.isEmpty, ids.insert(app.bundleID).inserted,
                  (0...262_144).contains(app.iconBytes) else { return false }
            payloadBytes += app.iconBytes
            if app.iconBytes == 0 { missing.append(app.bundleID) }
        }
        guard payloadBytes == bytes.count - end, missing.count == report.missing.count,
              missing == report.missing.compactMap({ $0["bundleID"] }) else { return false }
        return manifest.iconDataSHA256 == Data(SHA256.hash(data: bytes[end...]))
    }
}

final class DeviceReader: @unchecked Sendable {
    private let gate = NSLock()
    private var current: Process?
    private var stopped = false
    private var publishing = false
    private let executable: URL?

    init(executable: URL? = Bundle.main.resourceURL?.appendingPathComponent("reader/stackcove-reader")) {
        self.executable = executable
    }

    var cancelled: Bool { gate.withLock { stopped } }

    func stop() -> Bool {
        gate.withLock {
            guard !stopped, !publishing else { return false }
            stopped = true
            if let current, current.isRunning { current.terminate() }
            return true
        }
    }

    private func start(_ process: Process) throws {
        try gate.withLock {
            guard !stopped else { throw CancellationError() }
            try process.run()
            current = process
        }
    }

    func export(id: String, to file: URL, progress: @escaping @Sendable (ProgressEvent.Counts) async -> Void) async throws -> Report {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let temporary = scratch.appendingPathComponent("index")
        let data = try await read(["--device", id, "--output", temporary.path, "--progress"], progress: progress)
        let report = try JSONDecoder().decode(Report.self, from: data)
        guard report.icons > 0, report.apps >= report.icons,
              report.missing.count == report.apps - report.icons else { throw CocoaError(.fileReadCorruptFile) }
        try await Task.detached {
            let bytes = try Data(contentsOf: temporary, options: .mappedIfSafe)
            guard ExportManifest.valid(bytes, report: report) else { throw CocoaError(.fileReadCorruptFile) }
            // A late Stop must not claim success once the atomic save has begun.
            try self.gate.withLock {
                guard !self.stopped else { throw CancellationError() }
                self.publishing = true
            }
            try bytes.write(to: file, options: .atomic)
        }.value
        return report
    }

    func read(_ arguments: [String], progress: (@Sendable (ProgressEvent.Counts) async -> Void)? = nil) async throws -> Data {
        try await Task.detached {
            guard let executable = self.executable else { throw CocoaError(.fileNoSuchFile) }
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            let output = Pipe(), errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            try self.start(process)
            defer { self.gate.withLock { self.current = nil } }
            let diagnostics = Task.detached { errors.fileHandleForReading.readDataToEndOfFile() }
            var final = Data()
            for try await line in output.fileHandleForReading.bytes.lines {
                let data = Data(line.utf8)
                if let progress, let event = try? JSONDecoder().decode(ProgressEvent.self, from: data) {
                    await progress(event.progress)
                } else { final = data }
            }
            process.waitUntilExit()
            let detail = await String(decoding: diagnostics.value.prefix(1200), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if self.cancelled { throw CancellationError() }
            guard process.terminationStatus == 0 else {
                throw NSError(domain: "StackCoveMac", code: Int(process.terminationStatus), userInfo: [
                    NSLocalizedDescriptionKey: detail.isEmpty ? "读取失败，请解锁 iPhone 后重试。" : detail])
            }
            return final
        }.value
    }
}
