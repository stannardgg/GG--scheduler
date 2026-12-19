# macOS 课程表式日程软件 · 开源参考与选型方案

> [!NOTE]
> Star 数是搜索得到的近似值，会随时间变化，仅用来比较热度。可以在 GitHub 上搜索仓库名核对。

## 一、GitHub 高星开源项目参考

### 1. 日历 / 日程类应用（看产品思路）

| 项目 | Star（约） | 技术栈 | 可借鉴点 |
|---|---|---|---|
| **cal.com/cal.com** | 30k+ | Next.js + Prisma + Tailwind | 周视图时间网格、时区处理、拖拽改时间 |
| **johannesjo/super-productivity** | 24k | Angular + Electron | 本地优先、时间块（Time-blocking）、桌面端打包流程 |
| **leits/MeetingBar** | 5.4k | Swift / SwiftUI + AppKit | 菜单栏常驻、“下一项日程”提醒、EventKit 读系统日历 |
| **sfsam/Itsycal** | 4.1k | Objective-C / AppKit | 体积极小的菜单栏日历，原生体验做得很好 |
| **YZune/WakeUpSchedule**（WakeUp 课程表） | 高（国内最火） | Kotlin / Android | **课程表交互的标杆**：节次 × 星期网格、单双周、色块、背景图、透明度 |
| **shuakami/timetable**（嘎嘎课程表） | 中 | React + Capacitor | 用 Web 技术写课程表，界面可以直接参考 |
| **Potato-DiGua/Timetable**（小轻课程表） | 中 | Flutter | 极简、秒开 |

### 2. 日历 UI 组件库（Web 方案可直接用）

| 组件库 | Star（约） | 特点 |
|---|---|---|
| **fullcalendar/fullcalendar** | 19k+ | 功能最全，支持 timeGrid 周视图、拖拽、缩放 |
| **nhn/tui.calendar** | 12.7k | 日/周/月视图，偏向任务日程 |
| **jquense/react-big-calendar** | 8.8k | 类似 Google Calendar 的 React 组件 |
| **schedule-x/schedule-x** | 2.6k | 较新、轻量，支持 React/Vue/Svelte |

> [!TIP]
> “课程表”其实就是一个**固定行（节次/时段）× 7 列（星期）**的网格，自己用 CSS Grid 写通常比套日历库更好控制。日历库更适合“按真实时间排列、可以拖拽”的日程形态。

---

## 二、产品核心思路（各项目的共同点）

```mermaid
flowchart LR
  A["数据层: 课程/日程 + 时间段模板 + 学期周次"] --> B["视图层: 周网格 / 日视图 / 菜单栏今日"]
  B --> C["交互: 点击格子新建、拖拽调整、色块分类"]
  A --> D["系统集成: 通知提醒、导入导出 ICS/JSON、开机自启"]
```

**建议的最小数据模型：**
- `TimeSlot`：第 n 节、开始时间、结束时间（相当于课程表的行，可以自定义）
- `Item`：标题、地点、备注、颜色、星期几、起止节次、周次规则（每周/单周/双周/指定周）
- `Term`：学期开始日期、总周数（用来算“当前第几周”）

**能明显加分的功能（WakeUp / MeetingBar 的经验）：** 当前时间红线、今日高亮、菜单栏显示“下一节”、上课前 N 分钟通知、自定义背景和透明度、深色模式、导出 `.ics` 同步到系统日历。

---

## 三、技术选型（4 种）

### 方案 A：SwiftUI 原生 ⭐ 最像 Mac 应用

- **技术**：Swift 6 + SwiftUI + SwiftData（本地存储）+ UserNotifications + 可选 EventKit / WidgetKit
- **体积 / 内存**：5–20 MB / 约 30 MB
- **参考项目**：MeetingBar、Itsycal
- **推荐样式：「macOS 原生风」**：毛玻璃侧边栏（`.ultraThinMaterial`）、SF Pro 字体、系统强调色、圆角色块，自动跟随深浅色模式。界面风格接近系统自带的“日历”App。
- ✅ 启动最快、体验最原生，能做菜单栏、桌面小组件（Widget）
- ❌ 只能运行在 Apple 平台；需要 Xcode，要学 Swift

### 方案 B：Tauri 2 + Web 前端 ⭐ 轻量且好看（综合推荐）

- **技术**：Tauri 2（Rust 外壳）+ React/Vue/Svelte + Tailwind CSS + SQLite（`tauri-plugin-sql`）+ 通知插件
- **体积 / 内存**：10–25 MB / 约 60 MB
- **参考项目**：嘎嘎课程表（UI）、FullCalendar / Schedule-X（组件）
- **推荐样式：「现代卡片风 / 马卡龙色块」**：类似 WakeUp 的彩色圆角卡片、柔和渐变背景，可换背景图；或者 Notion 风的极简黑白灰。CSS 实现起来非常灵活。
- ✅ 包体小，样式自由度最高，以后可以扩展到 Windows / 移动端
- ❌ 涉及系统能力时要写少量 Rust；WKWebView 在个别情况下表现和 Chrome 不一致

### 方案 C：Electron + Web 前端 · 生态最成熟

- **技术**：Electron + React/Vue + electron-builder（打包成 dmg）+ better-sqlite3 / lowdb
- **体积 / 内存**：150 MB 以上 / 150–300 MB
- **参考项目**：Super Productivity
- **推荐样式：「Google Calendar / 信息密集风」**：细分隔线、时间轴刻度、当前时间红线，直接用 FullCalendar 的 timeGrid 实现。
- ✅ 全部用 JS，资料最多，几乎不会卡在问题上
- ❌ 体积大、内存占用高，对课程表这类小工具来说太重

### 方案 D：Python + PyQt6 / PySide6 · 上手最快（适合自己用）

- **技术**：PySide6 + QSS 样式 + SQLite，用 PyInstaller 或 Briefcase 打包成 `.app`
- **体积**：60–120 MB
- **参考项目**：Ricraft/wakeup-schedule（PyQt6 版 WakeUp）
- **推荐样式：「扁平 / 学术简洁风」**：QSS 定制表格网格，偏工具风格。
- ✅ 会 Python 就能做，开发最快
- ❌ 界面很难做到精致，打包签名比较折腾

### 对比汇总

| 维度 | A SwiftUI | B Tauri | C Electron | D PyQt |
|---|---|---|---|---|
| 包体积 | ★★★★★ | ★★★★☆ | ★★ | ★★★ |
| 原生体验 | ★★★★★ | ★★★★ | ★★★ | ★★★ |
| 样式自由度 | ★★★ | ★★★★★ | ★★★★★ | ★★ |
| 上手难度（越多越易） | ★★★ | ★★★ | ★★★★ | ★★★★★ |
| 跨平台 | ✗ | ✓ | ✓ | ✓ |
| 菜单栏 / Widget | 最好 | 支持托盘，不支持 Widget | 支持托盘 | 支持托盘 |

---

## 四、“点击即运行”的打包说明

- 所有方案都能产出 `.app`，再打包成 `.dmg`，双击就能打开。
  - SwiftUI：Xcode → Product → Archive
  - Tauri：`npm run tauri build`
  - Electron：`electron-builder --mac`
  - PyQt：`pyinstaller --windowed`
- 支持 Apple Silicon 和 Intel：Tauri / Electron 可以构建 `universal` 包，Xcode 默认就是通用架构。

> [!WARNING]
> 没有签名的应用在别人的 Mac 上会被 Gatekeeper 拦截。只是自己用的话，第一次打开时“右键 → 打开”即可，或者执行 `xattr -cr App.app`。如果要分发给别人，需要 Apple Developer 账号（每年 99 美元）完成签名和公证（notarize）。

---

## 五、我的建议

- **只在 Mac 上用、追求原生质感和菜单栏 / 小组件** → **方案 A：SwiftUI**
- **想要好看、可高度定制的课程表界面，以后可能做跨平台** → **方案 B：Tauri + React/Vue + Tailwind**（综合最平衡）
- **熟悉 Python、想快速做出能用的版本** → **方案 D**

选定方案和样式之后，我可以直接在 `AlphaPre` 目录里搭好项目骨架，并做出第一版周视图课程表。
