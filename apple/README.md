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

## 查找与编辑

- 在往事搜索框中输入后，停顿 400 毫秒即发起查询。回车立即搜索，清空后恢复列表。搜索结果的日期折叠状态与普通列表分开保存。
- 快速记录使用 Command + 回车保存。编辑已有笔记使用 Command + S 保存。
- 「设置 → 外观与阅读 → 阅读主题与排版」可调整新知日报、Markdown 阅读和编辑预览。选中主题即可预览，点击「应用」保存；「取消」放弃本次修改。Aa 菜单可直接切换主题，或打开「排版与预览」。默认跟随应用，另有深色、墨水黑、森林夜、深海蓝、明亮白、暖白纸、暖灰纸七套配色。「保留原稿」停用自定义排版。外部 HTML 笔记保持原样。
- 新窗口使用屏幕可用宽高的 84%，最大为 1440 × 920。首次升级仅尝试放大原先的 900 × 600 默认窗口。闹闹默认收起，点击顶部「闹闹」或按 Command + Shift + J 开合。每次打开从新对话开始，点击历史按钮可继续以前的对话。切换笔记保留当前打开的对话。
- Markdown 正文由随应用打包的 Marked 15.0.12 在本机解析。解析器与许可位于 `NoteOne/Resources/Marked/`。笔记引用的远程图片仍需网络。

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
