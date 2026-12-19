# Product Facts · QuotaWindow

> 核验日期：2026-12-19
> 目的：Landing Page 三方向共同的事实底稿。只写已确认或明确标注为推测的内容。

## 已确认（来自本地源码 / 真实截图）

- 项目是一个原生 macOS 菜单栏应用，`LSUIElement = true`，无 Dock 图标。
- Bundle ID：`local.quotawindow.menubar`；可执行名 `QuotaWindow`；显示名「ChatGPT 额度」。
- 最低系统版本：macOS 14.0（`Info.plist` + `swiftc -target ...-macosx14.0`）。
- 额度来源：启动本地 Codex `app-server --listen stdio://`，调用 `account/rateLimits/read`。
  - 只读额度，不创建对话、不发送提示词（`Usage.swift`）。
  - 找 codex 可执行文件：ChatGPT.app / Codex.app 内置路径 → `/opt/homebrew/bin/codex` → `/usr/local/bin/codex` → PATH。
  - 网络：沿用系统为 chatgpt.com 配置的显式 HTTP 代理（`CFNetworkCopySystemProxySettings`）。
- 两个窗口：`windowDurationMins == 300` 为 5 小时；`== 10080` 为周。没有 5 小时额度的套餐只显示实际返回的窗口。
- 提醒：
  - 提前 5 / 10 / 15 分钟，可多选；同一窗口每档最多一条；错过多个档位且未重置只补一条。
  - 「额度恢复时提醒」：检测到 usedPercent 下降 + 重置时间推进才发通知，睡眠/断网/关闭应用时可能延后。
  - 可关闭全部提醒；首次启用走系统通知授权；应用内提供「测试通知」。
- Tibo 全局重置提醒（独立开关）：每 120 秒读 `https://codex-reset.com/api/forecast` 的 `last_reset_at`；首次同步只记录、不通知；之后出现更新的已确认重置才发系统通知；HTTP 429 按 `Retry-After` 退避。
- 刷新：通常每 60 秒；接近重置时最快 15 秒，并会按提醒档位定时唤醒；系统唤醒后立即刷新。
- 构建：`./build.sh` → `build/ChatGPTQuota.app`，`xcrun swiftc -O`，本地 ad-hoc 签名（`codesign --force --sign -`）。
- 自检命令：`"build/ChatGPTQuota.app/Contents/MacOS/QuotaWindow" --check`；另有 `--check-tibo`、`--show-panel`、`--show-reminders`。
- 截图：`assets/panel.png`（436×537）、`assets/panel-tibo.png`（872×1222）为真实应用面板截图，非设计稿。

## 已确认（外部来源）

- codex-reset.com 是真实站点，公开追踪 Codex 全局额度重置记录与预测，页面显示「latest verified global reset」与历史统计（WebFetch 核验 2026-12-19）。
- Raycast（raycast.com）与 Bartender（macbartender.com）是真实存在的 macOS 菜单栏/效率工具官网（WebSearch 核验 2026-12-19）。

## 无法确认 / 不作为事实

- 第三方站点后续可用性、数据准确性：不由本项目保证，页面只写「数据来源：codex-reset.com」。
- 是否有其他用户、下载量、评价：无证据，页面不写任何用户数、星级或推荐语。
- 商标与命名政策：把 ChatGPT 改成 GPT 并不能规避 OpenAI 关联，此条为判断，非法律结论。
