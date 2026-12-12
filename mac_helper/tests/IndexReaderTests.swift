import Foundation

/// A local subprocess exercises the same byte stream, interruption and commit
/// boundaries as the packaged reader. No USB device or device data is used.
@main
struct IndexReaderTests {
    static func main() async throws {
        let args = CommandLine.arguments
        if args.count > 1 {
            precondition(args.count == 6 && args[1] == "--device" && args[3] == "--output")
            let output = URL(fileURLWithPath: args[4])
            let header = Data("SCICON2\n".utf8) + Data([0, 0, 0, 2, 123, 125])
            try (args[2] == "broken" ? Data("not an index".utf8) : header).write(to: output)
            FileHandle.standardOutput.write(Data("{\"progress\":{\"done\":1,\"total\":2,\"icons\":1}}\n".utf8))
            if args[2] == "cancel" { try await Task.sleep(for: .seconds(6)) }
            print(#"{"apps":2,"icons":1,"missing":[{"name":"Two","bundleID":"example.two"}],"usedDeveloperInventory":false}"#)
            return
        }
        let reader = URL(fileURLWithPath: args[0])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("existing.stackcoveindex")
        let prior = Data("original".utf8)
        try prior.write(to: file)
        let cancelled = DeviceReader(executable: reader)
        let start = Date()
        do {
            _ = try await cancelled.export(id: "cancel", to: file) { progress in
                precondition(progress.done == 1 && progress.total == 2)
                precondition(cancelled.stop())
            }
            fatalError("Stopped export published")
        } catch is CancellationError {}
        precondition(Date().timeIntervalSince(start) < 5)
        precondition(!cancelled.stop())
        let early = DeviceReader(executable: reader)
        precondition(early.stop())
        do {
            _ = try await early.export(id: "cancel", to: file) { _ in }
            fatalError("Export ignored cancellation before launch")
        } catch is CancellationError {}
        do {
            _ = try await DeviceReader(executable: reader).export(id: "broken", to: file) { _ in }
            fatalError("Invalid reader output published")
        } catch let e as CocoaError where e.code == .fileReadCorruptFile {}
        let intact = try Data(contentsOf: file)
        precondition(intact == prior)
        let saved = DeviceReader(executable: reader)
        let report = try await saved.export(id: "success", to: file) { _ in }
        precondition(report.missing.first?["bundleID"] == "example.two")
        precondition(!saved.stop())
        let published = try Data(contentsOf: file)
        precondition(published.starts(with: Data("SCICON2\n".utf8)))
        print("macOS reader tests passed (stop before launch, stop during progress, corrupt output, save, late stop)")
    }
}
