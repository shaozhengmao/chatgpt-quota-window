# QuotaWindow · Brand Spec

> 采集日期：2026-12-19
> 资产来源：用户本地源码 + 真实运行截图（`assets/`）
> 资产完整度：完整（自有产品）；第三方品牌 logo 未使用，见「禁区」

## 核心资产

### 产品 UI 截图（ Landing Page 的主角 ）

- 主截图：`assets/panel.png` — 436×537，浅色模式，含 5h 95% / 周 78% / 提醒区
- 完整截图：`assets/panel-tibo.png` — 872×1222，含 Tibo 全局重置开关与数据来源链接
- 两张均为真实应用运行截图，非 mockup；单文件 HTML 交付时 base64 内嵌。
- 使用场景：首屏产品主角、功能对应区、构建区收尾。

### Logo

- 自有 logo 文件：无。
- 应用图标为 SF Symbol `gauge.with.needle`，`isTemplate = true`（跟随系统着色）。
- Landing Page 不绘制假 logo；用仪表图标的语义（一个读数）作为视觉母题，不复制 SF Symbol 轮廓。

### 第三方品牌

- 文案中出现 ChatGPT、Codex、codex-reset.com 均为文本提及，不使用其 logo。
- 理由：避免暗示背书；本项目不隶属于 OpenAI。字体、配色不从第三方品牌借用。

## 色板（从 Swift 源码精确 lift，非猜测）

浅色（`Dashboard`）：

| Token | 源码值 | HEX |
|---|---|---|
| canvas | r .98 g .985 b .995 | `#FAFCFE` |
| quotaSurface | white | `#FFFFFF` |
| reminderSurface | r .95 g .966 b .988 | `#F2F6FC` |
| track | r .89 g .92 b .96 | `#E3EBF5` |
| accent | r .09 g .31 b .70 | `#174FB3` |
| selection | r .90 g .94 b 1 | `#E6F0FF` |
| muted | white .33 | `#545454` |
| weekly bar | r .48 g .55 b .66 | `#7A8CA8` |
| low quota | system orange | `#FF9500`（近似） |

深色：

| Token | 源码值 | HEX |
|---|---|---|
| canvas | white .14 | `#242424` |
| quotaSurface | white .16 | `#292929` |
| reminderSurface | r .17 g .19 b .22 | `#2B3038` |
| track | white .27 | `#454545` |
| accent | r .47 g .68 b 1 | `#78ADFF` |
| selection | r .16 g .23 b .36 | `#293B5C` |

用色纪律：accent 只用于「当前读数 / 可点按 / 强调结论」，不铺大背景；橙色只在剩余 ≤15% 的警告语义出现。

## 字型

- 应用本体：Apple 系统字体（`Font.system`），数字用 `.monospacedDigit()`。
- Landing Page 沿用：西文 `Geist` / `Inter`，中文 `Noto Sans SC`，数字 `Geist Mono` / `JetBrains Mono`（`font-variant-numeric: tabular-nums`）。
- 不写付费字体；`font-synthesis: none`。

## 签名细节

- 面板圆角 16px；小控件圆角 5–10px。
- 1px 发丝分隔线（`border.opacity` 0.11–0.16）。
- 数字大、标签小：面板里 35px 数字配 16px 标签；落地页沿用这个反差。
- 两个窗口并排、中间一条竖线——这是产品最有辨识度的版式动作，Landing Page 必须借用。

## 禁区

- 不用第三方 logo 制造背书感。
- 不编造用户数、评价、下载量。
- 不把剩多少额度画成已使用量（产品显示的是 remaining，不是 used）。
- 不用紫渐变、emoji 图标、左彩条圆角卡片。
