import SwiftUI

struct DeviceIconChoice: View {
    let index: PairedIconIndex
    let issue: IconSlotIssue
    let selection: String?
    let choose: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        IconBrowser(index: index, issue: issue, selection: selection) { id in
            choose(id)
            dismiss()
        }
    }
}

/// The same local directory is used for inspection and for per-position fixes.
/// The display search can be permissive. Only exact identities are saved.
struct IconBrowser: View {
    let index: PairedIconIndex
    var issue: IconSlotIssue?
    var selection: String?
    var choose: ((String?) -> Void)?
    @State private var catalog: IconCatalog?
    @State private var search = ""
    @State private var missingOnly = false
    @State private var matches: [PairedIconIndex.Entry] = []
    @State private var others: [PairedIconIndex.Entry] = []
    @State private var ready = false

    private struct Filter: Equatable {
        let text: String
        let missing: Bool
    }

    var body: some View {
        List {
            if let choose, selection != nil {
                Button(Copy.text("Use automatic matching", "使用自动匹配")) { choose(nil) }
                    .accessibilityIdentifier("automaticIcon")
            } else if choose == nil, index.appCount > index.iconCount {
                Toggle(Copy.text("Missing icons only", "只看缺少图标的 App"), isOn: $missingOnly)
                    .accessibilityIdentifier("missingIconsOnly")
            }
            if !ready {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                if let issue, !matches.isEmpty {
                    Section {
                        ForEach(matches, id: \.bundleID) { app in row(app) }
                    } header: {
                        Text(Copy.text("Matches for “\(issue.title)”", "「\(issue.title)」的候选图标")).textCase(nil)
                    }
                }
                if !others.isEmpty {
                    Section {
                        ForEach(others, id: \.bundleID) { app in row(app) }
                    } header: {
                        if !matches.isEmpty { Text(Copy.text("Other apps", "其他 App")).textCase(nil) }
                    }
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Copy.text("Name, alias or bundle ID", "名称、别名或 Bundle ID"))
        .navigationTitle(issue?.title ?? Copy.text("Icon index", "图标索引"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Filter(text: search, missing: missingOnly)) {
            let query = search, missing = missingOnly, previous = catalog
            let title = issue?.title
            let worker = Task.detached(priority: .userInitiated) { [index] in
                let catalog = previous ?? IconCatalog(index: index)
                let candidates = title.map { index.candidates(for: IconName.normalize($0)) } ?? []
                let apps = catalog.results(matching: query, missingOnly: missing)
                let suggested = apps.filter { candidates.contains($0.bundleID) }
                let remaining = candidates.isEmpty ? apps : apps.filter { !candidates.contains($0.bundleID) }
                return (catalog, suggested, remaining)
            }
            let response = await worker.value
            guard !Task.isCancelled else { return }
            (catalog, matches, others) = response
            ready = true
        }
    }

    @ViewBuilder private func row(_ app: PairedIconIndex.Entry) -> some View {
        let isAvailable = (app.iconBytes ?? 0) > 0
        let label = HStack(spacing: 12) {
            IndexThumbnail(index: index, bundleID: app.bundleID)
            VStack(alignment: .leading, spacing: 3) {
                Text(issue.map { app.displayName(for: $0.title) } ?? app.name)
                Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                if !isAvailable {
                    Text(Copy.text("No icon in this file", "此文件未包含图标")).font(.caption)
                }
            }
            if app.bundleID == selection { Spacer(); Image(systemName: "checkmark").foregroundStyle(.tint) }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        if let choose {
            Button { choose(app.bundleID) } label: { label }
                .buttonStyle(.plain).disabled(!isAvailable)
                .accessibilityIdentifier("iconChoice.\(app.bundleID)")
                .accessibilityAddTraits(app.bundleID == selection ? .isSelected : [])
        } else { label }
    }
}

struct IconThumbnail: View {
    let image: UIImage?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 9.5, style: .continuous))
            } else { Image(systemName: "app.dashed").foregroundStyle(.secondary) }
        }.frame(width: 36, height: 36).accessibilityHidden(true)
    }
}

private struct IndexThumbnail: View {
    let index: PairedIconIndex
    let bundleID: String
    @State private var image: UIImage?

    var body: some View {
        IconThumbnail(image: image)
            .task(id: bundleID) {
                image = nil
                let next = await Task.detached { [index, bundleID] in
                    PairedIconIndexStore.shared?.image(bundleID, in: index).flatMap { PreviewImages.image($0.color) }
                }.value
                if !Task.isCancelled { image = next }
            }
    }
}
