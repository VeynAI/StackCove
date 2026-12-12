import Foundation

/// A display-only record of the last timeline for a card. The widget extension
/// keeps ownership of the configuration intent and all executable shortcuts.
struct WidgetPreviewSnapshot: Codable, Equatable {
    let size: CardSize
    let titles: [String?] // Indexed by the system's Position fields, never by visual order.

    var occupied: [IconSlotIssue] {
        titles.enumerated().compactMap { index, name in
            name.map { IconSlotIssue(position: index, title: $0) }
        }
    }
}

extension PairedIconIndexStore {
    private var previewsDirectory: URL {
        file.deletingLastPathComponent().appending(path: "WidgetPreviews")
    }

    private func previewFile(_ id: UUID) -> URL {
        previewsDirectory.appending(path: id.uuidString + ".json")
    }

    func savePreview(_ snapshot: WidgetPreviewSnapshot, for id: UUID) throws {
        guard snapshot.titles.count == snapshot.size.capacity else { throw CocoaError(.coderInvalidValue) }
        let destination = previewFile(id)
        if preview(for: id, size: snapshot.size) == snapshot { return }
        let fm = FileManager.default
        var directory = previewsDirectory
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? directory.setResourceValues(flags)
        try JSONEncoder().encode(snapshot).write(to: destination,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func preview(for id: UUID, size: CardSize) -> WidgetPreviewSnapshot? {
        guard let data = try? Data(contentsOf: previewFile(id)),
              let value = try? JSONDecoder().decode(WidgetPreviewSnapshot.self, from: data),
              value.size == size, value.titles.count == size.capacity else { return nil }
        return value
    }

    func removePreview(for id: UUID) {
        try? FileManager.default.removeItem(at: previewFile(id))
    }
}
