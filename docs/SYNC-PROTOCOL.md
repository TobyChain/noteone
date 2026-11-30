# 云端同步接口契约

协议版本为 `1`。服务入口为 `https://benyg7877.cc`。认证沿用 `POST /auth/login` 与 `POST /auth/register`，返回 `{token,user}`。请求通过 `Authorization: Bearer <token>` 认证。账号归属由服务器确定。

登录与注册可传入 `deviceId`、`deviceName`。响应追加 `refreshToken`、`expiresAt` 和 `session`，原 `token`、`user` 保留。

```json
{"token":"access-token","refreshToken":"refresh-token","expiresAt":"ISO8601","session":{"id":"uuid","deviceId":"device-id","deviceName":"device-name","createdAt":"ISO8601","expiresAt":"ISO8601"},"user":{"id":"uuid","username":"name"}}
```

`POST /auth/refresh` 接收 `{refreshToken}`，返回同形凭证与用户。客户端将轮换凭证保存到系统凭据库。同账号并发请求共享刷新任务，重试编辑保留原操作编号。`POST /auth/logout` 使用 Bearer 凭证，撤销当前设备会话并返回 `204`。离线退出先清理当前设备凭证，待传编辑继续保留在原账号。

## 数据结构

实体信封采用以下格式。

```json
{"entity":"note","entityId":"uuid","version":1,"deleted":false,"payload":{}}
```

实体类型采用 `note`、`todo`、`tag`、`settings`、`chatSession`、`chatMessage`、`dailyReport`、`newloreReport`、`weeklySummary`、`highlight`。`payload` 使用现有云接口的 camelCase 字段。笔记保留 `tags`，日期使用 ISO8601。用户模型密钥仅返回配置状态。`deleted` 代表永久删除；回收站使用笔记的 `status` 和 `deletedAt`。

## 初次同步

`GET /api/sync/bootstrap?limit=200&pageToken=...` 返回初次分页快照。第一页记录起始变更游标；后续页保留该起始游标。分页期间发生的写入通过变化接口补齐。

```json
{"protocolVersion":1,"user":{"id":"uuid","username":"name"},"cursor":"42","entities":[],"nextPage":null}
```

客户端将所有快照页写入本机，再从 `cursor` 拉取变化。合并时保留版本较新的数据与本机待传草稿。

## 拉取变化

`GET /api/sync/changes?cursor=42&limit=200` 返回已提交的账号变更。游标为字符串，按账号提交顺序递增。

```json
{"protocolVersion":1,"cursor":"43","hasMore":false,"changes":[{"sequence":"43","entity":"note","entityId":"uuid","version":2,"deleted":false,"payload":{}}]}
```

所有写入来源均进入变化记录，包括原有网页接口、AI 整理、标签、标注和永久删除。正文文件通过稳定资源编号和版本同步元数据，文件内容经现有认证接口下载。

## 提交编辑

`POST /api/sync/mutations` 接收批次。操作类型为 `create`、`update`、`delete`、`restore`。创建使用 `baseVersion:0` 和稳定客户端实体 ID。

```json
{"mutations":[{"mutationId":"uuid","entity":"note","entityId":"uuid","operation":"update","baseVersion":1,"payload":{"content":"编辑内容"}}]}
```

```json
{"protocolVersion":1,"results":[{"mutationId":"uuid","status":"applied","entity":{"entity":"note","entityId":"uuid","version":2,"deleted":false,"payload":{}}}]}
```

结果状态为 `applied`、`conflict` 或 `rejected`。冲突结果附 `current` 实体信封。拒绝结果附 `code` 和用户可读 `message`。同账号重放同一 `mutationId` 返回原结果，重复编号配合不同请求内容返回拒绝。

同一实体在客户端顺序提交。后续待传编辑使用前一次确认版本。已发送操作保持编号与内容稳定。冲突保留本机草稿，用户解决后创建新操作编号。删除后到达的旧更新保留为草稿。

## 设备与文件

本机缓存、草稿与令牌按服务地址和用户 ID 分区。分享捕获记录当时账号。图片上传与笔记提交分阶段确认，确认前保留本机文件。所有平台复用此契约，苹果与安卓分别实现本机持久化。
