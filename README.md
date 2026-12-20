<div align="center">

# ChatGPT 额度

**一个原生 macOS 菜单栏应用。<br>把 ChatGPT 订阅在 Codex 里的 5 小时额度和周额度，放在你眼前。**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-174FB3?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-native-174FB3?style=flat-square)
![第三方依赖](https://img.shields.io/badge/3rd%20party%20deps-none-174FB3?style=flat-square)
[![License](https://img.shields.io/badge/License-MIT-174FB3?style=flat-square)](LICENSE)

**[下载最新版](#下载最新版)　·　[本地构建](#本地构建)　·　[它做什么](#它做什么)　·　[它怎么读额度](#它怎么读额度)　·　[多久查一次](#多久查一次)　·　[隐私与边界](#隐私与边界)**

</div>

---

<div align="center">

<img src="assets/panel.png" width="400" alt="菜单栏面板：两块额度并排，各自显示剩余百分比、重置时间和倒计时">

<sub>两块额度并排。点一下菜单栏的仪表图标，剩余百分比、重置时间和提醒设置都在同一块面板里。</sub>

</div>

## 为什么做这个

**把额度和倒计时放到菜单栏，随时扫一眼。** 不打开浏览器，不记重置时间，不创建对话，不发送提示词。

---

## 它做什么

| 能力 | 说明 |
| --- | --- |
| **菜单栏倒计时** | `5h 54% 2h56m` 依次表示 5 小时额度窗口、剩余额度和距离预计重置的时间。倒计时按分钟自动更新。 |
| **两块额度并排** | 5 小时窗口与周窗口各自显示剩余百分比、重置时间和倒计时。没有 5 小时额度的套餐只显示实际提供的窗口。 |
| **提前通知** | 可选提前 5、10、15 分钟，可多选。每个档位在同一窗口内最多提醒一次；错过多个档位且额度仍未重置时只补一条。 |
| **重置后通知** | 额度真正重置后发一条系统通知。判断依据是 Codex 返回的预计重置时间与实际用量变化，睡眠、断网或关闭应用时可能延后。 |
| **自动刷新** | 通常每分钟一次；接近重置时加快检查，系统唤醒后也会刷新。面板右上角的刷新按钮可手动触发。 |
| **安静地待着** | `LSUIElement` 应用，不占 Dock，不创建对话，不发送提示词。 |

### Tibo 全局重置提醒

独立开关，默认关闭。每两分钟读取 [codex-reset.com](https://codex-reset.com/) 的公开记录。面板显示最近确认的重置，有有效公告时也显示下次重置日期，公告给出具体时间时一并显示。发现新的有效公告会发预计重置通知，同一条公告只通知一次。首次同步会记录最近一次已确认重置，之后确认新重置时会再发通知。

<div align="center">

<img src="assets/panel-tibo.png" width="400" alt="开启 Tibo 全局重置提醒后的面板">

</div>

---

## 它怎么读额度

应用启动本地 Codex `app-server`，通过 stdio 调用 `account/rateLimits/read`，**只读额度数据**。它不创建对话、不发送提示词，也不上传任何本地状态。网络部分由 Codex 自己处理；如果系统为 chatgpt.com 配置了显式 HTTP 代理，应用会沿用该设置。

Codex 可执行文件按顺序查找：ChatGPT.app / Codex.app 内置路径、`/opt/homebrew/bin/codex`、`/usr/local/bin/codex`，以及 `PATH` 中的 `codex`。

## 多久查一次

两套额度各自独立轮询，互不干扰。

| 查询对象 | 周期 | 说明 |
| --- | --- | --- |
| **个人额度** | 通常 **60 秒** | 读取失败时保持 60 秒重试。 |
| | 接近重置 | 贴着重置点查：间隔 = 剩余秒数 + 2 秒，且不超过 60 秒。 |
| | 重置后 5 分钟内 | 缩到 **15 秒**，等 Codex 实际恢复。 |
| | 设了提前通知 | 接近设定时间会加快检查。 |
| **Tibo 全局重置** | **120 秒**（2 分钟） | 独立开关，默认关闭；服务端返回限流时按 `Retry-After` 退避。 |

系统唤醒时两条查询都会立即触发一次；面板右上角的刷新按钮只手动刷新个人额度。

提醒不是实时的：睡眠、断网或应用退出期间可能延迟，恢复后再补。

---

## 下载最新版

**[前往 Releases 下载 →](https://github.com/shaozhengmao/chatgpt-quota-window/releases/latest)**

当前版本提供 `ChatGPTQuota-v1.0.1-macOS-arm64.zip`，**仅支持 Apple Silicon（arm64）**，macOS 14.0 或更高版本。Intel Mac 请走下面的本地构建。

安装包为本地 ad-hoc 签名，未经过 Apple 公证，首次打开可能被 macOS 拦截；[Release 页面](https://github.com/shaozhengmao/chatgpt-quota-window/releases/latest) 附 SHA-256 校验值。使用前提：已登录 ChatGPT 桌面版或 Codex CLI。

---

## 本地构建

要求：macOS 14.0 或更高版本、Xcode 命令行工具（`xcode-select --install`）、已登录 ChatGPT 的桌面版或 Codex CLI。

```bash
git clone https://github.com/shaozhengmao/chatgpt-quota-window.git
cd chatgpt-quota-window
./build.sh
```

产物是 `build/ChatGPTQuota.app`，针对当前 Mac 架构编译并使用本地 ad-hoc 签名。

检查是否能读到两个额度窗口：

```bash
"build/ChatGPTQuota.app/Contents/MacOS/QuotaWindow" --check
```

其他调试参数：`--check-tibo`（检查公开重置记录）、`--show-panel`（启动后展开面板）、`--show-reminders`（展开提醒设置）。

### 分享给朋友

把源码 ZIP 发给有 Xcode 命令行工具的朋友，他们可以在自己的 Mac 上执行 `./build.sh`，得到适配本机架构的版本。接收者需要在自己的 Mac 上登录 ChatGPT 或 Codex。

如果要正式发布二进制：用 Apple Developer ID Application 签名，提交 Apple 公证，给 `.app` 附上公证票据后重新压缩。

---

## 隐私与边界

> 额度来自本地 Codex 进程，不经过本项目自己的服务器。
>
> 提前通知基于 Codex 返回的**预计**重置时间，不是官方保证值；实际恢复以 Codex 为准。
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
