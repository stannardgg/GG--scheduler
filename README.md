# GG日程

一款 macOS 原生的**课程表式日程管理应用**，基于 Swift 6 + SwiftUI 构建。以「星期 × 节次」的周网格为核心视图，支持自定义学期周次与节次时间、拖拽调整日程、自然语言 AI Agent 管理日程，以及导出 `.ics` 同步到系统日历。

---

## 功能特性

- **周视图课程表网格**：按学期周次浏览，支持上一周 / 下一周切换、「回到本周」，本周高亮。
- **灵活的日程规则**：每条日程包含标题、地点、备注、颜色、星期、起止节次，以及周次规则（每周 / 单周 / 双周 / 指定周）。
- **拖拽编辑**：在网格中直接拖动日程卡片调整时间与跨度，自动对齐节次并实时预览。
- **冲突检测**：同一时段存在重叠日程时给出提示。
- **撤销与重做**：支持撤销上一步日程变更。
- **菜单栏常驻**：菜单栏实时显示「下一项 / 正在进行」日程，点击可查看今日全部安排并快速打开主窗口。
- **自然语言 Agent 助手**（⌘K）：
  - **本地智能解析引擎**：完全离线运行，无需 API Key，支持中文自然语言对日程进行增、删、改、查及撤销。
  - **大模型 Agent**：兼容 OpenAI 接口格式（内置 DeepSeek / OpenAI / Ollama 预设），支持 Tool Calling 与多轮对话；可配置短期上下文记忆轮数（0–30 轮）。
- **学期与节次配置**：自定义学期名称、第 1 周开始日期（自动对齐周一）、总周数，以及 12 节（可调整）的起止时间。
- **ICS 导出**：将课程表导出为标准 `.ics` 文件，可导入 macOS 日历 / Google Calendar 等。

## 系统要求

- macOS 15.0 及以上
- Swift 6.0 及以上（Xcode 16+ 或对应版本的 Command Line Tools）

## 快速开始

### 从源码运行

```bash
swift run
```

### 运行测试

```bash
swift test
```

测试覆盖自然语言 Agent 的增删改查与撤销、ICS 导出、拖拽定位计算、对话短期记忆、旧版设置兼容解码、学期周次解析等核心逻辑。

### 打包为 `.app`

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh
```

脚本会以 Release 模式构建，并在项目根目录生成 `GG日程.app`（含 `Info.plist` 与图标，使用 ad-hoc 签名）。

> 由于未使用 Apple Developer 证书签名，分发给其他 Mac 时首次打开需右键 →「打开」，或执行 `xattr -cr GG日程.app`。

## 使用说明

| 快捷键 | 功能 |
|---|---|
| ⌘N | 新建日程 |
| ⌘K | 打开 / 收起 Agent 助手 |
| ⌘Z | 撤销上一步日程变更（应用内撤销栈） |

### Agent 配置

在「设置 → AI Agent」中切换解析引擎：

| 模式 | 说明 |
|---|---|
| 本地智能解析（离线免 Key） | 默认模式，无需联网 |
| 大模型 Agent | 填写 Base URL、Model、API Key，支持 DeepSeek / OpenAI / Ollama（本地 Ollama 的 API Key 可随意填写） |

例如输入「周三 3-4 节 高等数学 在 A101，单周」即可创建对应日程。

## 项目结构

```
.
├── Package.swift                     # SwiftPM 清单（macOS 15+，Swift 6）
├── Sources/
│   ├── GGScheduler/                  # 可执行目标：SwiftUI 界面层
│   │   ├── GGSchedulerApp.swift      # 应用入口（主窗口 + 菜单栏）
│   │   ├── Theme/                    # 颜色主题扩展
│   │   └── Views/                    # 周网格、日程编辑、Agent 面板、设置、菜单栏
│   └── GGSchedulerCore/              # 核心库：纯逻辑，便于测试
│       ├── Models/ScheduleModels.swift   # 数据模型与 ScheduleStore（持久化、周次计算、撤销栈）
│       ├── Agent/ScheduleAgent.swift     # 本地 NLU 解析 + OpenAI 兼容 LLM Agent
│       ├── Agent/ConversationMemory.swift# 短期对话记忆
│       └── Services/ICSExporter.swift    # ICS 导出
├── Tests/GGSchedulerTests/           # Swift Testing 单元测试
├── Resources/AppIcon.icns            # 应用图标
├── scripts/build_app.sh              # 一键打包 .app
└── timetable_app_research.md         # 立项时的技术选型与开源项目调研
```

## 数据存储

- **日程数据**：`~/Library/Application Support/GG日程/schedule.json`（首次启动且无数据时会写入示例日程）。
- **Agent 设置**：保存在 `UserDefaults` 中；API Key 仅存储于本机，不会提交到仓库。

## 技术栈

- Swift 6 / SwiftUI / AppKit（`MenuBarExtra`、`NSApplication`）
- Swift Observation（`@Observable`）
- Swift Testing 测试框架
- Swift Package Manager，无第三方依赖

## License

本仓库暂未添加开源协议文件，默认保留所有权利。如需开源请先补充 `LICENSE`。
