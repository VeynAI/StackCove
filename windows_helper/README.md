# StackCove Windows

Windows 11 x64 的栈湾 USB 图标助手。索引包含 App 标识、名称、别名和设备提供的图标，在本机生成。

## 使用

1. 在 Windows 打开 Apple 的「Apple 设备」，用数据线连接 iPhone，解锁并在两端完成信任。确认「Apple 设备」能看到手机。
2. 将整个 ZIP 解压到本机。双击 `StackCove Windows.exe`，选择 iPhone，点「导出图标索引…」并选择保存位置。桌面窗口使用系统的 Microsoft Edge WebView2 运行时。更换手机后点「刷新」，核对设备名和标识末六位，再选中要读取的 iPhone。原手机断开后，助手会等你手动选中替换设备。
3. 导出时可以点「停止导出」。助手会先写入临时文件，完成后才替换目标文件。导出完成后核对检测数、图标数和缺图数。展开缺少图标的列表，可按 App 名称或 Bundle ID 搜索。助手合并安装清单和可读取的开发者服务清单。设备只提供基础清单时，结果会提示部分系统 App 可能未列出。
4. 在「Apple 设备 → 文件」中把 `.stackcoveindex` 拖到 StackCove，然后在 iPhone 栈湾的图标入口选「导入图标索引」（旧版显示「导入 Mac 图标索引」），选刚传入的文件。这个入口也能读取 Windows 格式相同的索引。导入会替换先前的索引，已有卡片会重新匹配。可保留原文件以便切回。

[Apple 的 Windows 文件共享指南](https://support.apple.com/zh-cn/120402)

## 开发与验证

在 Windows 上从仓库根目录准备 Node.js 22.12+、npm、Python 3.13 和 uv。构建会将 Windows x64 的 CPython、锁定版本的依赖、共享的离线界面和源文件放入便携包，并用 Windows 自带的 .NET Framework C# 编译器编译 Windows GUI 启动器。Windows 用户只需解压成品。

```sh
uv run --isolated --no-project --python 3.13 python windows_helper/build.py
uv run --isolated --no-project --python 3.13 --with pymobiledevice3==11.61.2 --with pillow==13.0.0 python -B -m unittest discover -s windows_helper
```

也可在其他系统用 `--launcher` 指向从同一版 `Launcher.cs` 在 Windows 编译的启动器，组装同一套 Windows 运行时。

输出位于 `delivery/StackCove-Windows-x64.zip`。Windows 上可用解压包中的 `runtime\python.exe -B app\windows_helper\test_windows.py` 离线验证导出逻辑。程序及源代码位于 `app`，CPython 和依赖的许可文件分别随运行时及各包的 dist-info 分发。Windows 图标由栈湾的 CoveMark 生成。

USB 通信使用 [pymobiledevice3](https://github.com/doronz88/pymobiledevice3)。助手不会自动更改 iPhone 开发者设置或挂载开发者镜像。若设备上的服务已可用，程序会在同一台 iPhone 上补取基础清单遗漏的条目及图标。中断或取得零张图时保留之前的导出文件。

Windows 助手会用两个随机生成的未安装标识向同一台 iPhone 取样。若两次都返回像素完全相同的通用占位图，助手会识别并排除这种图片。不同 App 共同使用一张真图时，两条记录均保留。
