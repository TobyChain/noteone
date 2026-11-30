# NoteOne Apple Client

iOS + macOS SwiftUI 客户端，单工程双平台。

## 要求

- Xcode 16+
- Swift 6（启用 strict concurrency）
- 部署目标：iOS 17+ / macOS 14+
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
# macOS
xcodebuild -project NoteOne.xcodeproj -scheme NoteOne_macOS -configuration Debug build

# iOS
xcodebuild -project NoteOne.xcodeproj -scheme NoteOne_iOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -jobs 2 \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build

# 单元测试
xcodebuild test -project NoteOne.xcodeproj -scheme NoteOne_macOS \
  -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO
xcodebuild test -project NoteOne.xcodeproj -scheme NoteOne_iOS \
  -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO
```

## 配置

### iPhone 与 iPad 真机安装

真机 SDK 的主应用与分享扩展启用自动签名，使用 `Apple Development` 身份。需要有效开发团队及匹配两个应用标识的描述文件，团队需支持项目的 App Groups 能力。

1. 在 Xcode 账户设置完成开发团队配置。
2. 在主应用与分享扩展的 Signing & Capabilities 中选择同一团队。
3. 让目标设备在 Xcode 中显示为可用，按设备提示解锁并信任本机。
4. 在目标设备中开启开发者模式。
5. 将 `NoteOne_iOS` 方案运行到该设备。

自动签名由 Xcode 生成对应证书与描述文件。公开 IPA 与 TestFlight 分发仍需相应苹果分发配置。

### 云端与本机数据

- iOS 模拟器使用本机临时签名，并嵌入模拟器专用应用标识与 Keychain 访问组；苹果真机分发仍需要对应的开发者签名配置。

- 所有构建默认连接 `https://benyg7877.cc`，复用网页云账号登录与注册。登录页的「云服务器」支持 HTTPS 地址及显式 localhost 开发服务。
- 令牌按服务地址与用户 ID 存入 Keychain；账号资料、编辑队列和缓存按同一身份分区。
- 笔记与待办先原子保存到 `Application Support/NoteOne/cloud/<账号哈希>/repository.json`，再通过 [同步契约](../docs/SYNC-PROTOCOL.md) 上传；已发送操作保持编号与内容，冲突进入「同步草稿」。
- macOS 云模式启动时直接打开账号缓存。旧版本本机资料保留在原目录，设置提供目录入口和 ZIP 备份导入。
- iPhone/iPad 应用内嵌系统分享扩展，捕获绑定分享时账号，图片保留到上传与笔记同步分别确认。
- 「清除缓存」保留云端账号，存在待传编辑或草稿时要求先处理；「删除云账号」使用独立确认操作。
- macOS 全局快捷键（默认 Cmd+Shift+O 弹出“记一条”窗口）本身无需辅助功能权限；普通启动不会请求跨 App 数据权限。自动获取其他 App 的选中文本或浏览器页面信息必须由用户在设置中主动开启

## 工程结构

```
apple/
├── NoteOne/
│   ├── Sources/
│   │   ├── NoteOneApp.swift        # App 入口
│   │   ├── Models/                 # 数据模型（Note/Tag/ChatMessage/NewLoreModels 等）
│   │   ├── Services/               # APIClient/AuthService/CloudRepository/SyncQueue 等
│   │   ├── Views/                  # 主视图（MainSplitView/MainSidebar/NottyView/NoteListView/...）
│   │   └── Theme/                  # 配色 + Design Tokens
│   ├── Resources/Assets.xcassets   # 图标资源
│   ├── Info.plist
│   └── NoteOne.entitlements
├── NoteOneShareExtension/         # iOS Share Extension（系统分享菜单捕获）
├── Project.swift                  # Tuist 工程定义
├── project.yml                    # Tuist 配置
└── NoteOne.xcodeproj/             # 已生成的 Xcode 工程
```

## 主要视图

| 视图 | 说明 |
|------|------|
| `MainSplitView` | macOS 主壳：NavigationSplitView 三栏（sidebar + center + Notty drawer） |
| `MainSidebar` | macOS 侧边栏：高见（FarView）→ 新知（NewLore）→ 往事（OldEcho）+ 垃圾箱/设置入口 |
| `NoteListView` | iOS 笔记列表 + 工具栏"+"新建按钮 |
| `NoteDetailView` | 笔记详情 + 编辑 + 元信息 |
| `CaptureView` | "顺手记"捕获面板（macOS 悬浮窗 / iOS sheet） |
| `NottyView` | 闹闹对话主界面 + 工具调用渲染 + 新知补充进度条 |
| `SettingsView` | 设置面板：AI 模型 / 新知配置 / 数据导出 |
| `NewLoreReportListView` / `NewLoreReportDetailView` | 新知日报列表 + 详情 |
| `TrashView` | 垃圾箱（30 天自动清理） |
