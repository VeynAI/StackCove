# 在自己的 iPhone 上安装 StackCove

从 [GitHub Releases](https://github.com/VeynAI/StackCove/releases/latest) 下载同一版本的 `StackCove.ipa` 和 `SHA256SUMS`。在 Mac 上可在下载目录运行 `shasum -a 256 -c SHA256SUMS` 校验文件，在 Windows 上可运行 `Get-FileHash .\StackCove.ipa -Algorithm SHA256` 与清单对照。

IPA 带有本地 ad hoc 签名，供签名工具识别主 App、小组件和所申请的 App Group。安装需要自己的签名和 iPhone 的设备授权。签名证书及描述文件到期时需续签；更新时沿用相同团队、App ID 和 App Group，以便继续访问原有卡片。在已有栈湾的手机上使用另一套标识会建立独立的数据容器，请保留原安装。

## 更新前保留布局

使用带「卡片清单」的版本时，先从左上角导出卡片布局。如果需要对照已有卡位，在「卡片清单」中另存文字清单。导出的布局包含卡片标识和手选图标记录，文字清单会列出最近预览的名称。它们都不能替 iOS 恢复「打开 App」动作。换签前保留原安装及导出的索引，避免把新的空数据容器当作原有卡片被清空。

## 使用 AltStore Classic（Mac 或 Windows）

1. 按 AltStore Classic 官方指南（[macOS](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos) / [Windows](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows)） 在电脑上设置 AltServer，将 AltStore 安装到自己的 iPhone。
2. 将 IPA 保存到 iPhone 的「文件」。在 AltStore 的 My Apps 点加号，选中 `StackCove.ipa`。若出现扩展选择，请保留 `StackCoveWidget`（Keep App Extensions）。
3. 签名必须为主 App 和扩展授予同一个 App Group。栈湾会读取 AltStore 写入各自 Info.plist 的重映射分组。若签名工具或账号无法提供 App Groups，可改用下面的开发团队描述文件流程。账号条件和可用 App ID 数量以实际工具提示为准。[AltStore 的 App ID 说明](https://faq.altstore.io/altstore-classic/app-ids)
4. 启动栈湾，创建并保存一张卡片，在主屏幕添加相同尺寸的小组件，进入「编辑小组件」检查能否选择这张卡片。若主 App 可以运行但找不到组件，请检查扩展是否保留。若组件看不到已保存的卡片，请检查两边实际签入的分组。iOS 27 或以上可再配置一个「打开 App」位置验证启动。

本开发分支已测试 AltStore 分组重映射逻辑，也用下方重签脚本的解包步骤核对了 IPA。主 App 和小组件的本地签名均通过验证。本轮未使用个人证书重签，未在 iPhone 上实测 AltStore 安装。

## 在 macOS 上用自己的开发描述文件重签

这条路径使用 Xcode 命令行工具和 Python 3。需要钥匙串内的 Apple Development 签名身份（含私钥），以及两个包含目标 iPhone 的有效 iOS 开发描述文件。主 App 和小组件属于同一团队，使用两个显式 App ID，例如 `com.example.mycove` 和 `com.example.mycove.widget`。为两者注册并启用同一个 App Group，例如 `group.com.example.mycove`。请将示例改为你自己可注册的标识。[Apple App Groups 配置说明](https://developer.apple.com/documentation/xcode/configuring-app-groups)

请使用与 IPA 同一版本的源码。在源码目录执行以下命令。

```sh
python3 scripts/sign_ipa.py ~/Downloads/StackCove.ipa \
  --app-profile ~/Downloads/App.mobileprovision \
  --widget-profile ~/Downloads/Widget.mobileprovision \
  --output ~/Downloads/StackCove-personal.ipa
```

脚本从描述文件读取你的两个 Bundle ID 和 App Group，重签扩展和主 App。若两份描述文件授予多个共同分组，请加 `--group group.你的分组`。若匹配多个有效签名身份，请从 `security find-identity -v -p codesigning` 选择证书指纹，通过 `--identity` 指定。输出的个人 IPA 含描述文件，只保存在本机。

在 Xcode 的 Window → Devices and Simulators 选择已连接、解锁并信任 Mac 的 iPhone，将个人 IPA 拖到 Installed Apps；按 iPhone 提示启用开发者模式。安装后用上方第 4 步验证小组件能读取卡片。

## 从源码安装

用 Xcode 打开 `StackCove.xcodeproj`。在项目级 Build Settings 将 `STACKCOVE_BUNDLE_ID` 改为自己的基础标识，`STACKCOVE_APP_GROUP` 设为开发团队已注册的共享分组。两个目标的 Bundle ID 会分别展开为基础标识和基础标识加 `.widget`。在 Signing & Capabilities 中为两个目标选择同一团队并确认 App Groups 配置。选择已信任的 iPhone 和 StackCove scheme 后点击 Run。

如希望自己生成可供重签的 IPA，在仓库根目录运行 `scripts/build_ipa.sh`。输出为 `delivery/StackCove.ipa` 和 `delivery/SHA256SUMS`。
