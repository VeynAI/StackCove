import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

extension UTType {
    static let stackCoveIndex = UTType(exportedAs: PairedIconIndex.format, conformingTo: .data)
}

struct PairedIndexImport: View {
    @Binding var incoming: URL?
    @Binding var busy: Bool
    @Binding var result: String?
    @State private var picking = false

    var body: some View {
        Section {
            Button {
                if let url = incoming {
                    incoming = nil
                    begin(url)
                } else { picking = true }
            } label: {
                Label(incoming?.lastPathComponent ?? Copy.text("Import icon index", "导入图标索引"), systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("importMacIndex")
            .disabled(busy)
        } footer: {
            Text(Copy.text("Choose the .stackcoveindex file from StackCove Mac or StackCove Windows. Importing replaces your last index and refreshes existing widgets.",
                           "选择 Mac 或 Windows 助手生成的 .stackcoveindex 文件。导入会替换上一次的索引，并刷新已有卡片。"))
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.stackCoveIndex]) { selection in
            switch selection {
            case .success(let url): begin(url)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { result = error.localizedDescription }
            }
        }
    }

    @MainActor private func begin(_ url: URL) {
        guard !busy else { return }
        busy = true
        result = nil
        Task {
            defer { busy = false }
            do {
                let index = try await Task.detached {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let store = PairedIconIndexStore.shared else { throw CocoaError(.fileWriteUnknown) }
                    return try store.importFile(url)
                }.value
                WidgetCenter.shared.reloadAllTimelines()
                if index.version == 2 {
                    result = Copy.text("Imported \(index.appCount) apps and \(index.iconCount) device icons. Existing widgets will refresh.",
                                       "已导入 \(index.appCount) 个 App 和 \(index.iconCount) 张设备图标，已有卡片会自动刷新。")
                    return
                }
                result = Copy.text("This index contains names only. Export a new index with the Mac or Windows assistant to include device icons.",
                                   "这份索引只有名称。请用 Mac 或 Windows 助手重新导出包含设备图标的索引。")
            } catch {
                result = Copy.text("Couldn’t import index. ", "索引导入失败。") + error.localizedDescription
            }
        }
    }
}
