# StackCove · 栈湾

把常用 App 放进 iPhone 主屏幕的小组件。小、中、大三种卡片分别有 4、8、16 个位置。卡片标签用于在栈湾里区分卡片，桌面留给 App 图标。相同尺寸的卡片可以拖到一起，上下滑动切换。

| iPhone 系统 | 可以使用的功能 |
| --- | --- |
| iOS 26 | 创建卡片、选择颜色、添加小组件和叠放 |
| iOS 27 或更高版本 | 以上功能，以及在「编辑小组件」选择「打开 App」、点击启动、导入设备图标和区分同名 App |

## 下载与安装

- **iPhone**：从 GitHub Releases 下载 `StackCove.ipa` 并用自己的 Apple 开发签名安装。签名工具需要同时保留小组件扩展，并给两个目标配置同一个 App Group。[最新 IPA](https://github.com/VeynAI/StackCove/releases/latest/download/StackCove.ipa) · [自签安装指南](docs/self_sign.md)
- **StackCove Mac**：Apple 芯片、macOS 14 或以上。解压后打开 Mac 助手，从配对的 iPhone 导出索引。[Mac 助手下载](https://github.com/JeremyCruzFang/StackCove-Downloads/releases/download/desktop-1.0.0/StackCove-Mac-arm64.zip)
- **StackCove Windows**：Windows 11 x64。完整解压后运行 `StackCove Windows.exe`，用 USB 连接已信任的 iPhone。[Windows 助手下载](https://github.com/JeremyCruzFang/StackCove-Downloads/releases/download/desktop-1.0.0/StackCove-Windows-x64.zip) · [Windows 使用说明](windows_helper/README.md)

## 添加第一张卡片

1. 在栈湾新建卡片，选择尺寸与配色并保存。标签可以留空。
2. 在 iPhone 主屏幕长按空白处，添加相同尺寸的栈湾小组件。趁图标还在晃动，轻点小组件，选中刚才保存的卡片。若已退出编辑，先长按主屏幕空白处。
3. 在 iOS 27 或以上，点一个位置，选择「打开 App…」后搜索目标 App。退出桌面编辑，轻点卡位即可启动。空位会留白。
4. 若希望显示自己设备的图标，可用 Mac 或 Windows 助手导出 `.stackcoveindex`，传回 iPhone，在栈湾的「设备图标」中导入。同名 App 可在卡片编辑页分别选图标。没有图标时，已配置的卡位仍可按名称启动。

图标索引含个人安装清单和设备图标，仅供用户在自己设备间传送。发行包只提供栈湾自身的素材。反馈问题请附系统版本、组件尺寸和操作步骤，公开 issue 中请勿附上个人索引、布局备份、配置清单、配对记录或签名文件。

## 这条分支中的新功能

本节介绍源码中的新功能。上方下载链接仍指向已发布的版本。

- **查找和排列**　按标签或尺寸搜索。iOS 27 的小组件刷新后，还可搜索 App 名称、别名和应用标识。输入 `4x2` 或 `4×2` 均可。在左上角打开「卡片清单」可拖动排序。每张卡片的菜单可以复制布局或删除。关闭栈湾前可在左上角撤销最近一次删除。搜索中删除卡片时，还可以在结果里直接撤销。
- **交换卡位**　iOS 27 及以上可打开卡片，按住一格拖到另一格，或依次点两格，空位也能参与。保存后会更新所有引用这张卡片的小组件。系统「编辑小组件」中的位置编号始终对应原动作。如果多个小组件共用同一卡片，栈湾展示其中最近刷新的一个。
- **备份与换机**　在左上角导出 `.stackcovecards`。导入时先预览，默认只补入缺少的卡片。勾选恢复后才会覆盖相同 ID 的布局及顺序。需要重设动作时，可另从「卡片清单」导出包含 App 或快捷指令名称的文本。换机后按系统位置编号手动重选，图标索引用新设备另外生成。
- **核对图标**　「设备图标」可搜索索引、只看缺图项、恢复上一份索引或清除导入记录。点开尚未匹配的卡位，选择设备图标即保存。通过卡片编辑页修改时，仍需点右上角「保存」。两个入口都只更换外观。
- **更换图标索引**　导入前会根据最近预览核对现有卡位。如果有图标即将丢失或改为另一个 App 的图标，可先查看受影响的位置，选择保留原索引或继续替换。
- **电脑助手**　Mac 与 Windows 的导出过程可以停止。换成另一台 iPhone 要重新选择设备。结果中的缺图列表支持搜索。

[版本说明、文件格式与验证方法](docs/quality.md)

## 源码与构建

| 目录 | 内容 |
| --- | --- |
| `app/`、`widget/`、`shared/` | SwiftUI 主程序、WidgetKit 扩展、卡片与图标共享存储 |
| `desktop_ui/` | 两个桌面助手共用的离线 React 界面 |
| `mac_helper/` | macOS 原生壳与配对设备导出逻辑 |
| `windows_helper/` | Windows 原生启动器、WebView2 界面和 USB 导出 |
| `scripts/` | 构建 iPhone IPA 与使用本地开发描述文件重签 |

iOS 用 Xcode 27.2 打开 `StackCove.xcodeproj`。工程已生成，修改 `project.yml` 后用 XcodeGen 重新生成。`scripts/build_ipa.sh` 从源码构建 Release 版，输出位于 `delivery/`。

Mac 助手在 Apple 芯片 Mac 上通过 `bash mac_helper/build.sh` 构建，需要 Xcode 命令行工具、Node.js 22.12+、npm、uv 和 Python 3.13。Windows 助手的原生构建步骤见[说明](windows_helper/README.md)。两个助手的 Python 依赖分别锁定，桌面界面使用 npm 锁文件。

在项目根目录可以执行以下检查。iOS 测试需要一个已安装运行时的 iPhone 模拟器；桌面界面测试使用固定的设备数据。

```sh
xcodebuild -project StackCove.xcodeproj -scheme StackCove \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
  -parallel-testing-enabled NO -only-testing:StackCoveTests test
(cd desktop_ui && npm ci && npm run build && npx playwright-core install chromium webkit && npm test)
```

## 许可证

栈湾自有源码使用 [MIT](LICENSE)。第三方组件及依赖保留各自的许可证，随源码分发的 UI 组件声明见 [desktop_ui/licenses](desktop_ui/licenses)。MIT 许可范围不包括用户导入的第三方 App 图标和商标。
