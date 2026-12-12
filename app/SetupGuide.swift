import SwiftUI

enum AppSelectionGuide {
    static var instructions: String {
        if #available(iOS 27, *) {
            return Copy.text("In Edit Widget, tap a position. Under Get Started, choose Open App…, then search for the app. Picking an app on the first screen shows its actions.",
                             "在「编辑小组件」中点一个位置。在「开始使用」里点「打开 App…」，再搜索要启动的 App。如果看到某个 App 的操作列表，返回上一层，选「打开 App…」。")
        }
        return Copy.text("You can place cards on this iPhone. Selecting and opening apps from their positions requires iOS 27 or later.",
                         "这台 iPhone 可以摆放卡片。为卡位选择并启动 App 需要 iOS 27 或更高版本。")
    }
}

struct HelperDownloads: View {
    var body: some View {
        Section(Copy.text("Download a desktop assistant", "下载桌面助手")) {
            row("StackCove Mac", detail: Copy.text("Apple silicon", "Apple 芯片"),
                url: URL(string: "https://stackcove-support.pages.dev/downloads/mac")!)
            row("StackCove Windows", detail: "Windows x64",
                url: URL(string: "https://stackcove-support.pages.dev/downloads/windows")!)
        }
    }

    private func row(_ name: String, detail: String, url: URL) -> some View {
        HStack {
            Link(destination: url) {
                VStack(alignment: .leading) {
                    Text(verbatim: name)
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Copy.text("Download \(name), \(detail)", "下载 \(name)，\(detail)"))
            ShareLink(item: url) {
                Image(systemName: "square.and.arrow.up")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(Copy.text("Share download link for \(name)", "分享 \(name) 下载链接"))
        }
        .buttonStyle(.borderless)
    }
}

struct SetupGuide: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section(Copy.text("On your iPhone", "在 iPhone 上操作")) {
                step("1.circle", Copy.text("Choose a widget size", "选择组件尺寸"), Copy.text("Touch and hold the Home Screen. Choose Edit → Add Widget, then find StackCove and select the size of your card.", "长按主屏幕空白处，选择「编辑」→「添加小组件」，搜索「栈湾」，添加与卡片尺寸一致的组件。"))
                step("2.circle", Copy.text("Choose its card", "绑定卡片"), Copy.text("While the icons are jiggling, tap the widget and choose a card. To edit it later, touch and hold a blank area of the Home Screen first.", "趁图标还在晃动，轻点栈湾小组件并选择卡片。以后想更换 App，先长按主屏幕空白处，等图标开始晃动后再点小组件。"))
                step("3.circle", Copy.text("Fill the positions", "为卡位选择 App"), AppSelectionGuide.instructions)
                if #available(iOS 27, *) {
                    Text(Copy.text("For device icons, open Device icons in StackCove and import the index exported from your paired iPhone by StackCove Mac or StackCove Windows. Unmatched positions show the selected name and can still launch the app.", "要显示设备图标，请用 Mac 或 Windows 助手从配对的 iPhone 导出索引，在栈湾的「设备图标」中导入。没有匹配的卡位显示所选名称，仍可启动 App。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                step("4.circle", Copy.text("Stack and swipe", "叠放并上下滑动"), Copy.text("Repeat for each remaining card. In Home Screen edit mode, drag a widget onto another of the same size. Set their order in Edit Stack. Turn off Smart Rotate and Widget Suggestions for a fixed set.", "为其余卡片重复添加。编辑主屏幕时，把一个组件拖到另一个同尺寸的组件上，再到「编辑叠放」调整顺序。关闭智能轮换和小组件建议，可保留固定的一组卡片。"))
            }
            HelperDownloads()
            Section {
                if #available(iOS 27, *) {
                    step("arrow.left.arrow.right", Copy.text("Swap positions", "交换位置"),
                         Copy.text("Open a card. Drag one position onto another, or tap two positions. Save to update the widget. The original Position numbers in Edit Widget stay attached to the same actions.",
                                   "打开卡片，拖动或依次轻点两格，保存后桌面会更新。系统「编辑小组件」的原位置编号仍对应原来的动作。"))
                }
                step("list.bullet", Copy.text("Find and reorder cards", "查找和整理卡片"),
                     Copy.text("Search for a card by its label or size. Open Card list from the top-left menu to change the order. On iOS 27, you can also search by app and export a text checklist of the last widget positions.",
                               "可以按标签或尺寸搜索。在首页左上角打开「卡片清单」可调整顺序。iOS 27 起还可以按 App 搜索，并导出最近一次小组件预览的位置清单。"))
                step("square.and.arrow.up", Copy.text("Back up layouts", "备份卡片布局"),
                     Copy.text("Use the library menu to export or import layouts. A file contains labels, sizes, colors, position order and manual icon choices. After moving to a new phone, import its own icon index and set up widget actions on the Home Screen.",
                               "在首页左上角菜单导出或导入布局。备份包含标签、尺寸、颜色、位置顺序和手选图标的标识。换机后请导入新设备的图标索引，在主屏幕重新配置启动动作。"))
            }
            Section {
                Link(Copy.text("Privacy policy", "隐私政策"), destination: URL(string: "https://stackcove-support.pages.dev/privacy")!)
                Link(Copy.text("Support", "技术支持"), destination: URL(string: "https://stackcove-support.pages.dev/")!)
            }
        }
        .navigationTitle(Copy.text("Home Screen guide", "桌面添加指南"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Copy.text("Done", "完成")) { dismiss() }.accessibilityIdentifier("guideDone") } }
    }
    private func step(_ symbol: String, _ title: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Color.cove).font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium))
                Text(description).font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }
}
