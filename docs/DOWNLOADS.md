# 下载与安装

Mac 已提供安装包。iPhone、iPad 与安卓公开安装仍在规划中。完整多端云同步属于后续版本目标。

| 平台 | 当前状态 | 系统范围 | 下载方式 |
|---|---|---|---|
| Mac | 已有安装包 | Apple Silicon、macOS 14 及以上 | GitHub Releases 的 DMG |
| iPhone、iPad | 公开安装规划中 | 当前工程要求 iOS 17 及以上 | 发布后提供 TestFlight 公开链接 |
| 安卓手机、平板 | 通用适配规划中 | 兼容目标为 Android 7.0 及以上 | 发布后提供通用签名 APK |

## Mac

DMG 是 Mac 安装镜像。

1. 打开 [最新发布版本](https://github.com/TobyChain/noteone/releases/latest)，下载 `NoteOne.dmg`。
2. 打开镜像，将应用拖入 Applications。
3. 启动应用，按应用提示配置使用。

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

TestFlight 提供 iOS 测试安装。公开安装链接就绪后，在首页与版本页面展示。

发布后按以下方式安装。

1. 在设备上安装 TestFlight。
2. 打开 GitHub 版本页面中的公开邀请链接。
3. 接受邀请并安装应用。

当前仓库已有 iOS 工程。源码构建方法见 [Apple 客户端说明](../apple/README.md)。IPA 安装受苹果签名与设备授权约束。

## 安卓手机与平板

APK 是安卓安装包。安卓客户端按通用系统接口开发。手机和平板使用同一安装包。平板布局支持横屏与分屏。KPad2 纳入通用平板适配目标。

发布后按以下方式安装。

1. 打开 GitHub Releases，下载签名 APK 与同版本校验文件。
2. 按系统提示授权安装应用。
3. 安装后登录云账号，首次联网获取资料。

后续覆盖安装沿用同一应用签名。离线编辑随应用重启保留。联网后同步到同一账号的其他设备。

## 发布内容

各平台版本页面展示版本号、支持系统、安装步骤与更新内容。已发布安装包同时提供 SHA-256 校验文件。SHA-256 用于校验文件内容。各平台安装包通过对应平台签名发布。
