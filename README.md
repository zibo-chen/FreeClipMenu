# FreeClip Menu

FreeClip Menu 是为华为 FreeClip 2 典藏版开发的 macOS 菜单栏工具。点按菜单栏的耳机图标，可以查看左耳、右耳和充电盒电量，切换音效和空间音频，并调整低时延、手势等设备设置。应用支持简体中文、英文和系统浅色／深色外观。

<img src="docs/images/overview.png" width="308" alt="FreeClip Menu 概览演示，显示左右耳和充电盒的电量">

## 兼容性

- 运行需要 macOS 14 或更新版本。从源码构建需要 Xcode 16 或更新版本提供的 Swift 6 工具链。
- FreeClip 2 典藏版（设备型号后缀 `000173`）支持读写已识别的设置。普通 FreeClip 2 可尝试读取，功能视固件回复而定。其他型号尚未验证。
- 耳机控制依赖蓝牙设备名称包含 `FreeClip 2`，并提供 RFCOMM 通道 1。开盖自动弹窗还依赖系统蓝牙名称包含 `典藏版`。识别有问题时，检查系统蓝牙设置中显示的设备名称。

## 下载通用版 DMG

从 GitHub Releases 下载最新版 `FreeClipMenu-<版本>-universal.dmg`。同一个镜像支持 Apple Silicon 和 Intel Mac。打开镜像后，把 `FreeClip Menu` 拖到「应用程序」。[下载最新发行版](https://github.com/zibo-chen/FreeClipMenu/releases/latest)

开发预览可在登录 GitHub 后从 Actions 下载。CI 产物使用临时签名，未经 Apple 公证。[查看构建记录](https://github.com/zibo-chen/FreeClipMenu/actions/workflows/dmg.yml)

也可以在本地运行 `./scripts/build-dmg.sh`，镜像生成在 `dist/FreeClipMenu-universal.dmg`。

## 从源码运行

在项目根目录运行以下命令。

```sh
./scripts/build-app.sh
open "dist/FreeClip Menu.app"
```

脚本使用当前架构构建 `.app`，并执行本地临时签名及校验。通过 GitHub 分发预编译应用时，可使用 Developer ID 签名并提交 Apple 公证，以便首次打开时通过 Gatekeeper 的验证。[Apple 的 macOS 分发文档](https://developer.apple.com/macos/distribution)

## 连接和设置

1. 先在 macOS 系统设置中配对并连接耳机，再点按菜单栏图标。首次使用时，按系统提示允许蓝牙访问。
2. 打开面板后，应用优先读取电量。进入「耳机设置」后，声音、手势和设备三个标签各自读取所需数据。遇到超时，可以用当前页面右上角的刷新按钮重试。
3. 右键点按菜单栏图标，可更改语言、外观、开关「开盖自动弹窗」或退出。自动弹窗默认关闭。开启后，应用通过蓝牙低功耗广播识别典藏版充电盒的开合盖状态。触发效果取决于设备固件和蓝牙连接状态。

所有设备通信通过本机蓝牙完成。应用没有账号、云服务或遥测。界面偏好保存在本机。FreeClip Menu 是独立项目，与华为无隶属或赞助关系。

## 开发和验证

```sh
swift test
open -n "dist/FreeClip Menu.app" --args --demo --show
open -n "dist/FreeClip Menu.app" --args --demo-disconnected --show
open -n "dist/FreeClip Menu.app" --args --read-only --show
```

两种演示模式使用内置数据，适合无耳机时检查界面。`--read-only` 连接真实耳机并禁用写入控件。进行真机验证前请先退出其他实例，避免争用蓝牙控制通道。

`FreeClipCore` 负责协议解析、设备状态和开合盖判定。`FreeClipMenu` 负责菜单栏界面、蓝牙传输和应用偏好。自动化测试使用模拟设备，真机行为仍需对应的硬件和固件验证。排查兼容性时，可在 GitHub Issues 提供 macOS 版本、耳机型号、固件版本和复现步骤。

如需分析开盖、弹窗与首份电量之间的耗时，可在 Instruments 中查看 `local.freeclip.menu` 子系统的 `Performance` signpost。

## 许可证

[MIT](LICENSE)
