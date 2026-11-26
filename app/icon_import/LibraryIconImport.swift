import SwiftUI

struct LibraryIconImportView: View {
    @Binding var incomingIndex: URL?
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            List {
                PairedIndexImport(incoming: $incomingIndex, busy: $busy, result: $result)
                if busy { ProgressView(Copy.text("Checking icons…", "正在核对图标…")) }
                if let result { Text(result).accessibilityIdentifier("iconImportResult") }
                HelperDownloads()
            }
            .navigationTitle(Copy.text("Device icons", "设备图标"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Copy.text("Done", "完成")) { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }
}
