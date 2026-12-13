# NoteOne macOS Client

本机优先的 macOS SwiftUI 客户端，内嵌 NoteOne server 与 PGlite 数据库。

## 要求

- Xcode 16+
- Swift 6（启用 strict concurrency）
- 部署目标：macOS 14+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（用于从 `project.yml` 生成 `.xcodeproj`）或直接用已 commit 的 `NoteOne.xcodeproj`

## 生成工程文件

```bash
cd apple
# 如果安装了 XcodeGen
xcodegen generate

# 否则直接用仓库里已生成的 NoteOne.xcodeproj
open NoteOne.xcodeproj
```

工程文件由 `project.yml` 定义。如果增删了 Swift 文件，需要重新运行 `xcodegen generate`。

## 构建

```bash
xcodebuild -project NoteOne.xcodeproj -scheme NoteOne_macOS -configuration Debug build
```

## 配置

- App 连接内嵌的 `http://localhost:3000` 服务
- 启动时自动打开唯一的本地数据空间，无需注册或登录
- macOS 全局快捷键（默认 Cmd+Shift+O 弹出"顺手记"窗口）本身无需辅助功能权限；自动获取其他 App 的选中文本时才需要该权限

## 工程结构

```
apple/
├── NoteOne/
│   ├── Sources/
│   │   ├── NoteOneApp.swift        # App 入口
│   │   ├── Models/                 # 数据模型（Note/Tag/ChatMessage/NewLoreModels 等）
│   │   ├── Services/               # APIClient/AuthService/SyncQueue 等
│   │   ├── Views/                  # 主视图（MainSplitView/MainSidebar/NottyView/NoteListView/...）
│   │   └── Theme/                  # 配色 + Design Tokens
│   ├── Resources/Assets.xcassets   # 图标资源
│   └── Info.plist
├── project.yml                    # XcodeGen 配置
└── NoteOne.xcodeproj/             # 已生成的 Xcode 工程
```

## 主要视图

| 视图 | 说明 |
|------|------|
| `MainSplitView` | macOS 主壳：NavigationSplitView 三栏（sidebar + center + Notty drawer） |
| `MainSidebar` | macOS 侧边栏：高见（FarView）→ 新知（NewLore）→ 往事（OldEcho）+ 垃圾箱/设置入口 |
| `NoteListView` | 笔记列表 + 工具栏"+"新建按钮 |
| `NoteDetailView` | 笔记详情 + 编辑 + 元信息 |
| `CaptureView` | "顺手记"捕获面板（macOS 悬浮窗） |
| `NottyView` | 闹闹对话主界面 + 工具调用渲染 + 新知补充进度条 |
| `SettingsView` | 设置面板：AI 模型 / 新知配置 / 微信抓取 / 数据导出 |
| `NewLoreReportListView` / `NewLoreReportDetailView` | 新知日报列表 + 详情 |
| `TrashView` | 垃圾箱（30 天自动清理） |
