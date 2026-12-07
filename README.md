# 字格 (Zige) — macOS 菜单栏 X 纯文字排版台

一款极简、完全离线、原生 Swift 编写的 macOS 菜单栏小工具，专为在 X (Twitter) 上发布高质感纯文字内容与串推（Thread）打造。

无需 Electron，通用二进制（Apple Silicon + Intel）打包体积仅约 **172 KB**（压缩包）。

> **项目官网 & 在线预览**：https://frank721521-bot.github.io/zige-macos/  
> **全屏在线试玩（免下载）**：https://frank721521-bot.github.io/zige-macos/demo.html  
> **直接下载 macOS 版（v1.0.0）**：https://github.com/frank721521-bot/zige-macos/releases/download/v1.0.0/Zige-macOS-Universal.zip

---

## 核心特性

### 排版与防乱码能力
- **X 粘贴防塌陷编码**：一键复制 X 安全纯文本，自动注入空行锚点（`⠀`）、全角缩进（`　`）以及黑白单色变体选择器（VS15），防止 X 吞空行、塌缩进或把几何符号渲染成彩色 Emoji。
- **340px 手机端实时预览**：支持切换「手机 340px / 桌面宽幅」、「深浅 X 主题」与「透视锚点」，发布前一眼看清断行与留白节奏。
- **串推（Thread）自动切分**：输入 `===` 自动拆分为多条推文卡片，自动计算 X 加权字数（支持标准 `280` / 长文 `4000`）并支持逐条复制。
- **纯文字出版物符号库 & 模板**：内置 40+ 克制单色符号、6 套高频推文结构模板、中英加空格、智能拆段、净化隐形字符与本地草稿箱。

### macOS 原生菜单栏体验
- **常驻菜单栏模板图标**：极简黑白网格图标，自动适配深色 / 浅色菜单栏，不占程序坞（`LSUIElement`）。
- **可调大小悬浮窗**：默认 `1120×700`，支持四边拖拽缩放并记忆尺寸、支持拖动顶栏移动、点击外部自动收起。
- **全局快捷键随时呼出**：任意界面按 **`⌥ + ⇧ + X`**（Option + Shift + X）一键呼出 / 隐藏，无需授辅助功能权限。
- **完整快捷键 & 离线持久化**：原生支持 `⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⇧⌘Z` 与 `⌘⇧C` 一键复制 X 安全格式；草稿与正文持久化保存在 `~/Library/Application Support/字格/localStorage.json`。
- **右键状态栏菜单**：支持「打开 / 隐藏排版窗」「开机自启」「退出字格」。

---

## 快捷键一览

| 快捷键 | 功能 |
| --- | --- |
| `⌥ + ⇧ + X` | 全局呼出 / 隐藏字格悬浮窗 |
| `⌘ + ⇧ + C` | 一键复制 X 安全格式 |
| `⌘ + C / V / X / A / Z` | 复制、粘贴、剪切、全选、撤销 |
| `⌘ + W` | 隐藏排版悬浮窗 |

---

## 安装方式

### 方式一：直接下载（Releases）
1. 前往本仓库右侧的 **Releases** 页面下载 `Zige-macOS-Universal.zip`。
2. 解压后将 `字格.app` 拖入 `/Applications`（或 `~/Applications`）即可打开使用。

> **首次打开提示**：本项目为本地自签名开源构建（未经 Apple 付费公证）。如 macOS 提示“无法验证开发者”，请在访达中**右键点击 `字格.app` → 选择「打开」**，或在终端执行：
> ```bash
> xattr -cr /Applications/字格.app
> ```

### 方式二：从源码一键编译（macOS 13+）
只需安装 Xcode Command Line Tools（`xcode-select --install`），无需 Node.js / Electron / CocoaPods：

```bash
git clone https://github.com/frank721521-bot/zige-macos.git
cd zige-macos
chmod +x build.sh
./build.sh
```

编译完成后：
- 应用包位于 `build/字格.app`
- 发布压缩包位于 `build/Zige-macOS-Universal.zip`

直接运行：
```bash
open build/字格.app
```

---

## 项目结构

```text
zige-macos/
├── Sources/
│   └── main.swift            # 原生 Swift 菜单栏应用（AppKit + WKWebView + Carbon 热键）
├── Resources/
│   └── index.html            # 离线单文件「字格 — X 排版台」前端
├── docs/
│   ├── index.html            # GitHub Pages 产品介绍官网（含实时预览）
│   └── demo.html             # 全屏在线可交互体验页
├── scripts/
│   └── generate_icon.swift   # CoreGraphics 自动生成 1024px .icns 应用图标
├── Info.plist                # macOS Bundle 配置（LSUIElement 菜单栏模式）
├── build.sh                  # 一键编译 Universal 二进制并打包 .app 与 .zip
├── LICENSE                   # MIT License
└── README.md
```

---

## License

[MIT](./LICENSE)
