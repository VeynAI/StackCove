import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private struct Phone: Codable { let id, name, connection: String }
@MainActor private final class DeviceHost: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    weak var view: WKWebView?
    let document = Bundle.main.url(forResource: "index", withExtension: "html")!
    var phones = Set<String>()
    var busy = false
    var saved: URL?
    private var active: (token: String, job: DeviceReader)?

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url == document ? .allow : .cancel)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler reply: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url == document,
              let body = message.body as? [String: String], let action = body["action"] else {
            reply(nil, "操作不可用，请稍后重试。"); return
        }
        if action == "cancel_export" {
            guard let active, active.token == body["token"] else { reply(false, nil); return }
            reply(active.job.stop(), nil)
            return
        }
        guard !busy else { reply(nil, "操作不可用，请稍后重试。"); return }
        busy = true
        Task {
            defer { active = nil; busy = false }
            do {
                switch action {
                case "discover":
                    phones.removeAll()
                    let data = try await DeviceReader().read([])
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
                    guard let token = body["token"], !token.isEmpty else { reply(nil, "请重新导出。"); return }
                    let reader = DeviceReader()
                    active = (token, reader)
                    await sendProgress(.init(done: 0, total: 0, icons: 0), token: token)
                    let report = try await reader.export(id: id, to: file) { counts in
                        await self.sendProgress(counts, token: token)
                    }
                    saved = file
                    reply(["apps": report.apps, "icons": report.icons, "usedDeveloperInventory": report.usedDeveloperInventory,
                           "missing": report.missing, "filename": file.lastPathComponent] as [String: Any], nil)
                case "reveal":
                    guard let saved, FileManager.default.fileExists(atPath: saved.path) else { throw CocoaError(.fileNoSuchFile) }
                    NSWorkspace.shared.activateFileViewerSelecting([saved]); reply(NSNull(), nil)
                default: reply(nil, "未知操作。")
                }
            } catch is CancellationError {
                reply(NSNull(), nil)
            } catch { reply(nil, error.localizedDescription) }
        }
    }

    private func sendProgress(_ counts: ProgressEvent.Counts, token: String) async {
        guard let active, !active.job.cancelled, active.token == token else { return }
        _ = try? await view?.callAsyncJavaScript("window.stackcoveProgress?.({done, total, icons, token})",
            arguments: ["done": counts.done, "total": counts.total, "icons": counts.icons, "token": token], in: nil, contentWorld: .page)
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
