# Android 客户端

同一 APK 支持 Android 手机、平板、横屏和分屏，最低系统为 Android 7.0（API 24）。默认连接 `https://benyg7877.cc`，使用已有账号登录或注册。

1. 安装 JDK 17 和 Android SDK 35。
2. 在 `local.properties` 填写 `sdk.dir`。
3. 执行 `./gradlew assembleDebug lintDebug`。
4. 安装 `app/build/outputs/apk/debug/app-debug.apk`。

```bash
export JAVA_HOME=/path/to/jdk17
export ANDROID_HOME=/path/to/android-sdk
./gradlew assembleDebug lintDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

手机采用列表到详情导航；平板和足够宽的横屏采用双栏。系统分享支持文本、链接和图片。界面提供笔记、待办、日报、标注、聊天、设置以及冲突草稿。

本机数据使用 Room 按服务地址和用户 ID 保存。编辑先存本机，再由前台和 WorkManager 共用的同步引擎提交。每个已发送操作保存固定编号和请求内容；同一实体按顺序确认版本。账号退出后保留该账号的本机数据和待传操作，移除当前认证令牌。令牌经 Android Keystore 的 AES-GCM 密钥加密保存，密码不落盘。

图片先复制到账号私有目录，再上传和确认笔记。缓存文件支持离线读取。同步使用 [云端契约](../docs/SYNC-PROTOCOL.md) 的初次分页快照、增量游标、版本冲突、删除传播与冲突草稿。云端模型密钥只通过认证设置接口提交，不写入 Room 或普通编辑队列。

调试构建支持本机 HTTP 服务，供模拟器以 `http://10.0.2.2:<port>` 验证。正式构建要求 HTTPS。官方云域名额外信任公开的 ISRG Root X1 根证书，同时保留系统证书和域名校验，兼容 Android 7 的证书库。

公开安装入口与校验方法见 [下载说明](../docs/DOWNLOADS.md)。自行构建正式 APK 时执行 `./gradlew assembleRelease --no-daemon --max-workers=1`，再使用 Android SDK 的 `apksigner` 和自己的发布密钥签名。后续覆盖安装应沿用同一发布密钥。
