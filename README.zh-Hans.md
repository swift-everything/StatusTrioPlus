<p align="center">
  <img src="screenshots/plus/center.gif" width="80" alt="切换输入法时，图标短暂显示「中」，随后恢复 Wi-Fi">
</p>

<h1 align="center">Status Trio Plus</h1>

<p align="center">
  专为新版触控屏 Mac 适配的快捷操作、动态状态图标和原生 Clash Verge 面板。<br>
  <a href="README.md">English</a> · 简体中文
</p>

[Status Trio](https://github.com/lingyired/status-trio) 由 **lingyired** 开发，用一个图标在菜单栏或程序坞里显示 Wi-Fi、电量和音量。**SwiftEverything** 独立维护这个增强版，沿用 Swift、AppKit 和 SwiftUI。

## 专为新版触控屏 Mac 适配

打开「设置 → 快捷操作」，勾选常用功能，拖动调整顺序。

| 快捷操作 | 用法 |
| --- | --- |
| **禁用触屏** | 擦屏幕前点一下，擦完用触控板或鼠标再点一下恢复。仅锁定内置的 `Kiwi` 触控屏，触控板、Touch Bar 和外接屏幕仍可使用。 |
| **Logo 灯** | 单击开关顶盖灯，右键调节亮度。调到 100% 时恢复系统自动亮度。 |
| **清洁键盘** | 点击锁定键盘输入，擦完再点一次，或点击浮窗里的「解锁」。没有倒计时。 |

睡眠、切换用户或退出应用时，触屏和键盘都会解锁。清洁键盘需要辅助功能权限，也会拦截外接键盘的普通输入，不记录按键。Logo 灯调光使用 CoreBrightness 私有接口，取决于硬件和 macOS 版本。

## 只在状态变化时提醒

平时让中间图标显示 Wi-Fi。连上耳机，图标短暂变成耳机。切换输入法时，它会显示新的输入法，默认 3 秒后恢复 Wi-Fi。

在「中间图标」设置中，你可以单独开关[八种状态提示](MAC-ACTIONS.md#主图标的临时提示)，将停留时间设为 1–10 秒。使用蓝牙耳机时，底部音量指示可以变为蓝色，也可以自选颜色。打开系统的「减少动态效果」后，图标只做淡入淡出。

## 在菜单栏管理 Clash Verge

<img align="right" src="screenshots/plus/clash.gif" width="246" alt="Clash Verge 面板在策略组、连接管理和分流规则间切换，使用演示数据">

本机运行 [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev) 时，点击系统代理行右侧的仪表盘即可测试当前节点延迟。点击这一行打开原生面板。

- 切换规则、全局和直连模式。
- 选择节点，比较延迟，查看实时网速。
- 搜索连接和分流规则，刷新代理提供者。
- 在「设置 → 状态面板 → Clash Verge」中拖动策略组，限制显示数量。默认只显示「手动选择」。

面板操作作用于正在运行的服务，不改写订阅 YAML。系统代理和 TUN 开关需要辅助功能权限来操作 Verge 菜单。动图使用演示数据。

<br clear="all">

## 本地构建

最低部署目标为 macOS 13，硬件功能按机型提供。源码构建需要完整 Xcode、Swift 6 和 macOS 26 或更新版本的 SDK。构建[移动设备电池组件](docs/legal/third-party-licenses.md#rebuilding-and-replacing-the-bundled-runtime-libraries)时，脚本通过 Homebrew 检查工具版本。请先运行 `brew install autoconf automake libtool pkg-config`。

```sh
git clone -b plus https://github.com/swift-everything/StatusTrioPlus.git
cd StatusTrioPlus
bash scripts/build-mac-actions.sh
open "dist/Status Trio Custom.app"
```

以上命令生成临时签名的开发版，不含特权电源助手。需要助手时，可以使用 **Status Trio Personal** 构建方式，需要 Apple Development 证书、macOS 26.5 命令行工具 SDK 和[原版 1.12.0](https://github.com/lingyired/status-trio/releases/tag/v1.12.0) 的资源。两种构建均关闭上游正式版自动更新。详见[构建与授权指南](MAC-ACTIONS.md)。

## 来源与许可

本项目基于 [lingyired/status-trio 的 fd61659](https://github.com/lingyired/status-trio/tree/fd61659d18796e34def4dfa28608da449c384e50)。原作版权归 lingyired 所有，© 2026。SwiftEverything 在此基础上开发并维护 Status Trio Plus。

[Apache 2.0 许可证](LICENSE) · [版权及修改声明](NOTICE) · [第三方许可](docs/legal/third-party-licenses.md) · [LogoLight 技术记录](https://github.com/Ark0N/LogoLight/blob/main/docs/corebrightnessd.md)

SwiftEverything 为独立开源社区，与 Apple Inc. 无关。
