import Foundation

/// Prepared once off the UI thread. Search normalization never changes the widget's
/// stricter identity matching or a position's saved correction key.
struct IconCatalog {
    private struct Row {
        let app: PairedIconIndex.Entry
        let terms: [String]
    }

    private let rows: [Row]
    let index: PairedIconIndex

    init(index: PairedIconIndex) {
        self.index = index
        var terms: [String: [String]] = [:]
        for (name, ids) in index.names {
            let simplified = Self.simplify(name)
            for id in ids {
                terms[id, default: []].append(name)
                if simplified != name { terms[id, default: []].append(simplified) }
            }
        }
        rows = index.apps.values.map { app in
            Row(app: app, terms: (terms[app.bundleID] ?? []) + [IconName.normalize(app.bundleID)])
        }.sorted {
            let comparison = $0.app.name.localizedStandardCompare($1.app.name)
            if comparison == .orderedSame { return $0.app.bundleID < $1.app.bundleID }
            return comparison == .orderedAscending
        }
    }

    static func searchText(_ raw: String) -> String {
        simplify(IconName.normalize(raw))
    }

    private static func simplify(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else { return text }
        return text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
    }

    func results(matching query: String, missingOnly: Bool = false) -> [PairedIconIndex.Entry] {
        let text = Self.searchText(query)
        return rows.compactMap { row in
            if missingOnly && (row.app.iconBytes ?? 0) > 0 { return nil }
            if text.isEmpty || row.terms.contains(where: { $0.contains(text) }) { return row.app }
            return nil
        }
    }
}
