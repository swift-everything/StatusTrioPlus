<p align="center">
  <img src="screenshots/plus/center.gif" width="80" alt="The center icon briefly shows the new input source, then returns to Wi-Fi">
</p>

<h1 align="center">Status Trio Plus</h1>

<p align="center">
  Native menu bar controls for touchscreen Macs, animated status changes and Clash Verge.<br>
  English · <a href="README.zh-Hans.md">简体中文</a>
</p>

[Status Trio](https://github.com/lingyired/status-trio) by **lingyired** puts Wi-Fi, battery and volume in one icon in the menu bar or Dock. **SwiftEverything** maintains this independent fork in Swift, AppKit and SwiftUI.

## Made for newer touchscreen Macs

Open **Settings → Quick Actions** to choose and reorder the controls you use.

| Action | How it works |
| --- | --- |
| **Disable touchscreen** | Wipe the display without tapping anything. Click again with the trackpad or mouse to restore touch. Only the built-in `Kiwi` touchscreen is targeted. The trackpad, Touch Bar and external displays stay active. |
| **Logo light** | Click to toggle the lid light. Right-click to adjust brightness. At 100% the system controls brightness automatically. |
| **Clean keyboard** | Lock keyboard input while you clean. Click the tile again or use **Unlock** in the floating window. There is no countdown. |

Touch and keyboard locks release on sleep, user switching or quitting. Keyboard cleaning needs Accessibility permission and can block external keyboards too. It does not record keystrokes. Logo dimming uses a private CoreBrightness interface and depends on the hardware and macOS version.

## See what changed

Keep Wi-Fi in the center. Connect headphones or change input sources and the icon briefly shows the new device or input method. After three seconds it returns to your usual view.

Choose events individually under **Middle Icon**, set the duration from 1 to 10 seconds, or change the Bluetooth audio volume color. The transition respects **Reduce Motion**. [All eight triggers and thresholds](MAC-ACTIONS.md#主图标的临时提示)

## Control Clash Verge from the menu bar

<img align="right" src="screenshots/plus/clash.gif" width="246" alt="Clash Verge panel showing sample policy groups, connections and rules">

With [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev) running locally, click the gauge on the proxy row to test the current node. Click the row to open the native panel.

- Switch between Rule, Global and Direct modes.
- Pick nodes, compare latency and watch live traffic.
- Search connections and rules, or refresh providers.
- Reorder policy groups and limit how many appear in the panel.

The panel talks to the running service. It leaves your subscription YAML untouched. System proxy and TUN switches use Accessibility to operate the Verge menu. The preview uses sample data.

<br clear="all">

## Build locally

The deployment target is macOS 13. Hardware controls depend on the device. For the source build, use full Xcode with Swift 6 and the macOS 26 SDK or later. The [mobile battery helper](docs/legal/third-party-licenses.md#rebuilding-and-replacing-the-bundled-runtime-libraries) checks Homebrew for its build tools. Install them with `brew install autoconf automake libtool pkg-config`.

```sh
git clone -b plus https://github.com/swift-everything/StatusTrioPlus.git
cd StatusTrioPlus
bash scripts/build-mac-actions.sh
open "dist/Status Trio Custom.app"
```

This produces an ad-hoc development build without the privileged power helper. The optional **Status Trio Personal** build uses your Apple Development identity, the macOS 26.5 Command Line Tools SDK and resources from [upstream 1.12.0](https://github.com/lingyired/status-trio/releases/tag/v1.12.0). See the [build and permission guide](MAC-ACTIONS.md). Both builds disable upstream production updates.

## Credits and license

Forked from [lingyired/status-trio at fd61659](https://github.com/lingyired/status-trio/tree/fd61659d18796e34def4dfa28608da449c384e50). Original work © 2026 lingyired. Modified by SwiftEverything for Status Trio Plus.

[Apache License 2.0](LICENSE) · [Notices](NOTICE) · [Third-party licenses](docs/legal/third-party-licenses.md) · [LogoLight research](https://github.com/Ark0N/LogoLight/blob/main/docs/corebrightnessd.md)

SwiftEverything is an independent open-source community and is not affiliated with Apple Inc.
