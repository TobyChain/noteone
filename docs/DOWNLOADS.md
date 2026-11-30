# 下载与安装

云同步客户端通过同一账号连接 `https://benyg7877.cc`。Mac、iPhone、iPad 与安卓手机、平板的安装方式如下。

| 平台 | 当前状态 | 系统范围 | 下载方式 |
|---|---|---|---|
| Mac | 现有 DMG 使用旧本机模式；云同步客户端提供源码 | Apple Silicon、macOS 14 及以上 | [现有 DMG](https://github.com/TobyChain/noteone/releases/tag/v0.2.4)、[源码构建](../apple/README.md) |
| iPhone、iPad | 云同步客户端提供源码；公开安装待苹果签名 | iOS 17 及以上 | [Xcode 工程与构建说明](../apple/README.md) |
| 安卓手机、平板 | 云同步签名 APK 可下载 | Android 7.0 及以上 | [下载 APK](https://github.com/TobyChain/noteone/releases/download/v0.2.6-preview.1/NoteOne-android.apk) |

## Mac

DMG 是 Mac 安装镜像。

1. 打开 [最新发布版本](https://github.com/TobyChain/noteone/releases/latest)，下载 `NoteOne.dmg`。
2. 打开镜像，将应用拖入 Applications。
3. 启动应用，按对应版本说明配置使用。

现有 `v0.2.4` 与 `v0.2.5-preview.1` DMG 使用本机模式。云同步客户端使用当前源码，苹果签名与安装说明见 [Mac 发布说明](RELEASING.md)。

[v0.2.4 安装说明](https://github.com/TobyChain/noteone/releases/tag/v0.2.4)的转述：该安装包采用临时签名。首次打开遇到开发者验证提示时，按版本页面完成系统确认。

也可通过 Homebrew 安装。

```bash
brew tap TobyChain/tap https://github.com/TobyChain/homebrew-tap.git
brew install --cask noteone
```

[v0.2.4 安装包](https://github.com/TobyChain/noteone/releases/download/v0.2.4/NoteOne.dmg)的校验文件见 [NoteOne-v0.2.4.sha256](checksums/NoteOne-v0.2.4.sha256)。该文件对应当前发布的 DMG。

下载校验文件后，在同一目录执行：

```bash
shasum -a 256 -c NoteOne-v0.2.4.sha256
```

预览版入口为 [v0.2.5-preview.1](https://github.com/TobyChain/noteone/releases/tag/v0.2.5-preview.1)。该版本采用临时签名。首次打开与权限设置按版本页面说明完成。[预览版校验文件](checksums/NoteOne-v0.2.5-preview.1.sha256)对应 `NoteOne-preview.dmg`。

## iPhone 与 iPad

当前源码支持云账号、笔记与待办同步、离线编辑和系统分享。iPhone、iPad 的公开安装入口暂未提供，苹果开发者签名配置尚未就绪。

通过 Xcode 安装到个人设备时，先配置自己的 Apple 账号、开发团队与设备签名，再构建 iOS 工程。具体方法见 [Apple 客户端说明](../apple/README.md)。模拟器签名仅用于模拟器运行。

TestFlight 是苹果的测试分发服务。公开邀请链接就绪后，GitHub 版本页面会提供安装入口。

## 安卓手机与平板

APK 是安卓安装包。手机和平板使用同一安装包，平板布局支持横屏与分屏。KPad2 通过通用 Android 接口适配，要求系统为 Android 7.0 及以上；该型号的具体硬件与系统版本尚待实机验证。

云同步预览版为 [v0.2.6-preview.1](https://github.com/TobyChain/noteone/releases/tag/v0.2.6-preview.1)，安卓应用版本为 `0.1.0`。

1. 下载本版本的 [签名 APK](https://github.com/TobyChain/noteone/releases/download/v0.2.6-preview.1/NoteOne-android.apk) 与 [校验文件](https://github.com/TobyChain/noteone/releases/download/v0.2.6-preview.1/NoteOne-v0.2.6-preview.1.sha256)。
2. 按系统提示授权安装应用。
3. 安装后登录云账号，首次联网获取资料。

后续覆盖安装沿用同一应用签名。离线编辑随应用重启保留，联网后同步到同一账号的其他设备。

在电脑校验下载文件时，把 APK 与校验文件放在同一目录执行：

```bash
shasum -a 256 -c NoteOne-v0.2.6-preview.1.sha256
```

仓库也保存 [同版本校验文件](checksums/NoteOne-v0.2.6-preview.1.sha256)。源码构建方法见 [安卓客户端说明](../android/README.md)。

## 发布内容

各平台版本页面展示版本号、支持系统、安装步骤与更新内容。已发布安装包同时提供 SHA-256 校验文件。SHA-256 用于校验文件内容。各平台安装包通过对应平台签名发布。
