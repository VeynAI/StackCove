import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private struct Phone: Codable { let id, name, connection: String }
private struct Report: Codable { let apps, icons: Int; let usedDeveloperInventory: Bool }
private struct ProgressEvent: Decodable {
    struct Counts: Codable { let done, total, icons: Int }
    let progress: Counts
}

private enum DeviceReader {
    static func read(_ arguments: [String], progress: (@Sendable (ProgressEvent.Counts) async -> Void)? = nil) async throws -> Data {
        try await Task.detached {
            guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
            let process = Process()
            process.executableURL = resources.appendingPathComponent("reader/stackcove-reader")
            process.arguments = arguments
            let output = Pipe(), errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            try process.run()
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
            guard process.terminationStatus == 0 else {
                throw NSError(domain: "StackCoveMac", code: Int(process.terminationStatus), userInfo: [
                    NSLocalizedDescriptionKey: detail.isEmpty ? "读取失败，请解锁 iPhone 后重试。" : detail])
            }
            return final
        }.value
    }
}

@MainActor private final class DeviceHost: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    weak var view: WKWebView?
    let document = Bundle.main.url(forResource: "index", withExtension: "html")!
    var phones = Set<String>()
    var busy = false
    var saved: URL?

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url == document ? .allow : .cancel)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler reply: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url == document,
              let body = message.body as? [String: String], let action = body["action"], !busy else {
            reply(nil, "操作不可用，请稍后重试。"); return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                switch action {
                case "discover":
                    phones.removeAll()
                    let data = try await DeviceReader.read([])
                    let list = try JSONDecoder().decode([Phone].self, from: data)
                    phones = Set(list.map(\.id))
                    reply(try JSONSerialization.jsonObject(with: data), nil)
                case "export_index":
                    guard let id = body["id"], phones.contains(id) else {
                        reply(nil, "请刷新并重新选择 iPhone。"); return
                    }
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [UTType(exportedAs: "com.stevefang.stackcove.icon-index", conformingTo: .data)]
                    panel.isExtensionHidden = false
                    panel.canCreateDirectories = true
                    panel.nameFieldStringValue = "StackCove-iPhone.stackcoveindex"
                    guard panel.runModal() == .OK, let file = panel.url else { reply(NSNull(), nil); return }
                    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    await sendProgress(.init(done: 0, total: 0, icons: 0))
                    let data = try await DeviceReader.read(["--device", id, "--output", temporary.path, "--progress"]) {
                        counts in await self.sendProgress(counts)
                    }
                    let report = try JSONDecoder().decode(Report.self, from: data)
                    try await Task.detached {
                        try Data(contentsOf: temporary, options: .mappedIfSafe).write(to: file, options: .atomic)
                    }.value
                    saved = file
                    reply(["apps": report.apps, "icons": report.icons, "usedDeveloperInventory": report.usedDeveloperInventory,
                           "filename": file.lastPathComponent] as [String: Any], nil)
                case "reveal":
                    guard let saved, FileManager.default.fileExists(atPath: saved.path) else { throw CocoaError(.fileNoSuchFile) }
                    NSWorkspace.shared.activateFileViewerSelecting([saved]); reply(NSNull(), nil)
                default: reply(nil, "未知操作。")
                }
            } catch { reply(nil, error.localizedDescription) }
        }
    }

    private func sendProgress(_ counts: ProgressEvent.Counts) async {
        _ = try? await view?.callAsyncJavaScript("window.stackcoveProgress?.({done, total, icons})",
            arguments: ["done": counts.done, "total": counts.total, "icons": counts.icons], in: nil, contentWorld: .page)
    }
}

private struct HelperView: NSViewRepresentable {
    func makeCoordinator() -> DeviceHost { DeviceHost() }
    func makeNSView(context: Context) -> WKWebView {
        let host = context.coordinator
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addScriptMessageHandler(host, contentWorld: .page, name: "stackcove")
        let view = WKWebView(frame: .zero, configuration: configuration)
        host.view = view
        view.navigationDelegate = host
        view.loadFileURL(host.document, allowingReadAccessTo: host.document)
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

@main struct StackCoveMac: App {
    var body: some Scene {
        Window("StackCove Mac", id: "index") {
            HelperView().frame(minWidth: 450, minHeight: 420)
        }.defaultSize(width: 850, height: 555)
    }
}
