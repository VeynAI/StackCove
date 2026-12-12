import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

extension UTType {
    static let stackCoveIndex = UTType(exportedAs: PairedIconIndex.format, conformingTo: .data)
}

@MainActor
@Observable
final class IconTransfer {
    enum Operation {
        case importing(URL)
        case reverting(UUID)
    }

    struct Review: Identifiable {
        let id = UUID()
        let url: URL
        let impact: IconReplacement
    }

    var review: Review?
    private(set) var index: PairedIconIndex?
    private(set) var previous: PairedIconIndex?
    private(set) var progress: IconImportProgress?
    private(set) var message: String?
    private(set) var busy = false
    private(set) var stopping = false
    private(set) var removing = false
    private(set) var hasIndexFiles = false
    private var revision = UUID()
    @ObservationIgnored private var task: Task<PairedIconIndex, Error>?
    private let store: PairedIconIndexStore?
    private let reloadWidgets: () -> Void

    init(store: PairedIconIndexStore? = .shared,
         reloadWidgets: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }) {
        self.store = store
        self.reloadWidgets = reloadWidgets
    }

    func load() async {
        guard !busy, let store else { return }
        let id = revision
        defer { if id == revision { hasIndexFiles = store.hasIndexFiles } }
        do {
            let (current, prior) = try await Task.detached {
                let current = try store.load()
                return (current, current.flatMap { store.previousIndex(for: $0) })
            }.value
            guard id == revision else { return }
            index = current
            previous = prior
        } catch {
            if id == revision { message = error.localizedDescription }
        }
    }

    func reportChoice(on card: StackCard, slot: IconSlotIssue) {
        message = Copy.text("Saved the icon for \(card.selectionTitle), position \(slot.position + 1). Widgets will refresh.",
                            "已保存「\(card.selectionTitle)」位置 \(slot.position + 1) 的图标，小组件将自动刷新。")
    }

    func removeIndex() async {
        guard !busy, let store else { return }
        let generation = index?.generation
        revision = UUID()
        progress = nil
        busy = true
        removing = true
        defer { busy = false; removing = false }
        do {
            try await Task.detached { try store.removeIndex(matching: generation) }.value
            message = Copy.text("Removed the imported icons. Widgets will show names.",
                                "已清除导入的图标，小组件将显示名称。")
        } catch {
            message = Copy.text("Couldn’t remove all icon files. ", "未能清除全部图标文件。") + error.localizedDescription
        }
        hasIndexFiles = store.hasIndexFiles
        if !FileManager.default.fileExists(atPath: store.file.path) {
            index = nil
            previous = nil
            PreviewImages.clear()
            reloadWidgets()
        }
    }

    func cancel() {
        guard busy, !removing else { return }
        stopping = true
        task?.cancel()
    }

    func start(_ operation: Operation, protecting cards: [StackCard] = [], accepting approval: IconReplacement? = nil) async {
        guard !busy else { return }
        guard let store else {
            message = Copy.text("Shared storage is unavailable. Check that the app and widget use the same App Group.",
                                "共享空间不可用。请确认 App 和小组件使用同一 App Group。")
            return
        }
        review = nil
        let id = UUID()
        revision = id
        message = nil
        progress = nil
        busy = true
        stopping = false
        defer { busy = false; stopping = false; task = nil; hasIndexFiles = store.hasIndexFiles }
        let worker = Task.detached(priority: .userInitiated) { [weak self] in
            switch operation {
            case let .importing(url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try store.importFile(url, protecting: cards, accepting: approval) { update in
                    Task { @MainActor [weak self] in
                        guard let self, self.revision == id, self.busy,
                              update.completed > (self.progress?.completed ?? 0) else { return }
                        self.progress = update
                    }
                }
            case let .reverting(generation): return try store.undoImport(generation: generation)
            }
        }
        task = worker
        do {
            let next = try await worker.value
            let unchanged = next.generation != nil && next.generation == index?.generation
            index = next
            if !unchanged { reloadWidgets() }
            previous = await Task.detached { store.previousIndex(for: next) }.value
            if unchanged {
                message = Copy.text("Already up to date. Verified \(Self.count(next.iconCount, noun: "icon")).",
                                    "索引已是最新。已核对全部 \(next.iconCount) 张图标。")
            } else if next.version == 1 || next.iconCount == 0 {
                message = Copy.text("This file contains names only. Export a new index with device icons from the desktop assistant.",
                                    "这份文件只有名称。请用桌面助手重新导出包含设备图标的索引。")
            } else if case .reverting = operation {
                message = Copy.text("Restored the previous index. Widgets will refresh.", "已恢复上一份索引，小组件将自动刷新。")
            } else {
                let apps = Self.count(next.appCount, noun: "app")
                let icons = Self.count(next.iconCount, noun: "device icon")
                message = Copy.text("Imported \(apps) and \(icons). Widgets will refresh.",
                                    "已导入 \(next.appCount) 个 App 和 \(next.iconCount) 张设备图标，小组件将自动刷新。")
            }
        } catch let impact as IconReplacement {
            if case let .importing(url) = operation {
                progress = nil
                review = Review(url: url, impact: impact)
            }
        } catch is CancellationError {
            message = Copy.text("Cancelled. Your index is unchanged.", "已取消，原索引保持不变。")
        } catch {
            message = Copy.text("Couldn’t update icons. ", "图标更新失败。") + error.localizedDescription
        }
    }

    private static func count(_ value: Int, noun: String) -> String {
        "\(value) \(noun)" + (value == 1 ? "" : "s")
    }
}

struct PairedIndexImport: View {
    @Binding var incoming: URL?
    let transfer: IconTransfer
    let cards: [StackCard]
    @State private var picking = false
    @State private var fileError: String?

    var body: some View {
        Section {
            if transfer.removing {
                ProgressView(Copy.text("Removing imported icons…", "正在清除导入的图标…"))
            } else if transfer.busy {
                VStack(alignment: .leading, spacing: 8) {
                    if let progress = transfer.progress {
                        ProgressView(value: Double(progress.completed), total: Double(progress.total))
                        Text(Copy.text("Checked \(progress.completed) of \(progress.total) · \(progress.reused) reused",
                                       "已核对 \(progress.completed)/\(progress.total) · 复用 \(progress.reused) 张"))
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    } else { ProgressView(Copy.text("Checking icons…", "正在核对图标…")) }
                }.padding(.vertical, 4)
                Button(Copy.text("Cancel", "取消"), role: .cancel) { transfer.cancel() }
                    .disabled(transfer.stopping).accessibilityIdentifier("cancelIconTransfer")
            } else {
                if let url = incoming {
                    Text(url.lastPathComponent).font(.subheadline).lineLimit(2)
                }
                Button {
                    fileError = nil
                    if let url = incoming {
                        incoming = nil
                        Task { await transfer.start(.importing(url), protecting: cards) }
                    } else { picking = true }
                } label: {
                    Label(Copy.text("Import icon index", "导入图标索引"), systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("importMacIndex")
                if let status = fileError ?? transfer.message {
                    Text(status).font(.subheadline).accessibilityIdentifier("iconImportResult")
                }
            }
        } footer: {
            Text(Copy.text("Choose a .stackcoveindex file from StackCove Mac or StackCove Windows. A new index replaces the current one. All matching happens on this iPhone.",
                           "选择 StackCove Mac 或 StackCove Windows 导出的 .stackcoveindex 文件。新索引将替换当前索引，匹配只在本机完成。"))
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.stackCoveIndex]) { selection in
            switch selection {
            case let .success(url): Task { await transfer.start(.importing(url), protecting: cards) }
            case let .failure(error):
                if (error as NSError).code != NSUserCancelledError { fileError = error.localizedDescription }
            }
        }
    }
}
