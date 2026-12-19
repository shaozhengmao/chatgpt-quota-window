<div align="center">

<img src="assets/panel.png" width="112" alt="QuotaWindow 菜单栏面板">

# ChatGPT 额度

**一个原生 macOS 菜单栏应用。<br>把 ChatGPT 订阅在 Codex 里的 5 小时额度和周额度，放在你眼前。**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-174FB3?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-native-174FB3?style=flat-square)
![第三方依赖](https://img.shields.io/badge/3rd%20party%20deps-none-174FB3?style=flat-square)
[![License](https://img.shields.io/badge/License-MIT-174FB3?style=flat-square)](LICENSE)

**[本地构建](#本地构建)　·　[它做什么](#它做什么)　·　[它怎么读额度](#它怎么读额度)　·　[隐私与边界](#隐私与边界)**

</div>

---

<div align="center">

<img src="assets/panel.png" width="400" alt="菜单栏面板：两块额度并排，各自显示剩余百分比、重置时间和倒计时">

<sub>两块额度并排。点一下菜单栏的仪表图标，剩余百分比、重置时间和提醒设置都在同一块面板里。</sub>

</div>

## 为什么做这个

Codex 的额度不在界面上，重置时间要靠猜。这个应用只做一件事：**把两个额度窗口的剩余量和倒计时，常驻在菜单栏。**

不打开浏览器，不记重置时间，不创建对话，不发送提示词。

---

## 它做什么

| 能力 | 说明 |
| --- | --- |
| **两块额度并排** | 5 小时窗口与周窗口各自显示剩余百分比、重置时间和倒计时。没有 5 小时额度的套餐只显示实际提供的窗口。 |
| **提前提醒** | 可选提前 5、10、15 分钟，可多选。每个档位在同一窗口内最多提醒一次；错过多个档位且额度仍未重置时只补一条。 |
| **恢复时提醒** | 额度真正重置后发一条系统通知。判断依据是 Codex 返回的预计重置时间与实际用量变化，睡眠、断网或关闭应用时可能延后。 |
| **自动刷新** | 通常每分钟一次；接近重置时加快检查，系统唤醒后也会刷新。面板右上角的刷新按钮可手动触发。 |
| **安静地待着** | `LSUIElement` 应用，不占 Dock，不创建对话，不发送提示词。 |

### Tibo 全局重置提醒

独立开关，默认关闭。每两分钟读取 [codex-reset.com](https://codex-reset.com/) 的公开记录；首次同步只记录最近一次已确认重置，之后出现新记录才通知。

<div align="center">

<img src="assets/panel-tibo.png" width="400" alt="开启 Tibo 全局重置提醒后的面板">

</div>

---

## 它怎么读额度

应用启动本地 Codex `app-server`，通过 stdio 调用 `account/rateLimits/read`，**只读额度数据**。它不创建对话、不发送提示词，也不上传任何本地状态。网络部分由 Codex 自己处理；如果系统为 chatgpt.com 配置了显式 HTTP 代理，应用会沿用该设置。

Codex 可执行文件按顺序查找：ChatGPT.app / Codex.app 内置路径、`/opt/homebrew/bin/codex`、`/usr/local/bin/codex`，以及 `PATH` 中的 `codex`。

---

## 本地构建

要求：macOS 14.0 或更高版本、Xcode 命令行工具（`xcode-select --install`）、已登录 ChatGPT 的桌面版或 Codex CLI。

```bash
git clone https://github.com/shaozhengmao/chatgpt-quota-window.git
cd chatgpt-quota-window
./build.sh
```

产物是 `build/ChatGPT 额度.app`，针对当前 Mac 架构编译并使用本地 ad-hoc 签名。

检查是否能读到两个额度窗口：

```bash
"build/ChatGPT 额度.app/Contents/MacOS/QuotaWindow" --check
```

其他调试参数：`--check-tibo`（检查公开重置记录）、`--show-panel`（启动后展开面板）、`--show-reminders`（展开提醒设置）。

### 分享给朋友

把源码 ZIP 发给有 Xcode 命令行工具的朋友，他们可以在自己的 Mac 上执行 `./build.sh`，得到适配本机架构的版本。接收者需要在自己的 Mac 上登录 ChatGPT 或 Codex。

如果要正式发布二进制：用 Apple Developer ID Application 签名，提交 Apple 公证，给 `.app` 附上公证票据后重新压缩。

---

## 隐私与边界

> 额度来自本地 Codex 进程，不经过本项目自己的服务器。
>
> 提前提醒基于 Codex 返回的**预计**重置时间，不是官方保证值；实际恢复以 Codex 为准。
>
> Tibo 全局重置来自第三方公开记录，只作为独立可关闭的提醒来源，不保证准确性或可用性。
>
> 本项目不隶属于 OpenAI，也不使用 OpenAI 的官方标识。

---

## 技术

纯 Swift 应用，只依赖 macOS 系统框架，无第三方依赖：

| 文件 | 职责 |
| --- | --- |
| `main.swift` | 菜单栏、SwiftUI 面板、刷新调度、通知 |
| `Usage.swift` | Codex app-server JSON-RPC 客户端、额度解析 |
| `TiboFeed.swift` | codex-reset.com 公开记录的轮询与退避 |
| `Info.plist` | Bundle 元数据、最低系统版本 |
| `build.sh` | 编译、ad-hoc 签名、验签 |

---

<div align="center">

<sub>QuotaWindow · 本地编译 · 无第三方依赖 · MIT</sub>

</div>

## License

MIT — 见 [LICENSE](LICENSE)。
