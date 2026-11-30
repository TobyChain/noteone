# 壹识 · NoteOne

[中文](README.md) · [English](README.en.md) · [License](#许可证)

## TL;DR

**顺手记一次，带出处地被任何 AI 调用。**

NoteOne 是本机优先的个人 AI 上下文库。源码客户端支持 Mac、iPhone、iPad 和安卓手机、平板，通过同一云账号保存和同步文本、链接、图片、待办与标注。资料保留原文、作者、来源和时间，并通过搜索、闹闹和 MCP 继续使用。

客户端默认连接 `https://benyg7877.cc`。苹果客户端按账号保存原子文件快照，安卓客户端使用 Room 本地数据库；编辑和待传操作一起持久保存。云端统一管理账号、文件与 AI 任务。已发布安装包与源码版本的可用状态见 [下载说明](docs/DOWNLOADS.md)。

## 项目简介

笔记工具通常能保存内容，却把整理、回顾和发现关系留给用户；普通 AI 对话又只能看到当前会话中的临时上下文。NoteOne 将两者连成一条本地工作流：低摩擦顺手记、异步整理、带出处检索，再交给任意 AI 继续使用。

产品围绕一条主线组织：

- **顺手记**：从快捷键、系统分享、拖拽或 MCP 接收材料。
- **上下文化**：保存原文和出处，生成摘要、标签和语义索引。
- **检索与引用**：按主题找回材料，复制带出处内容，或交给闹闹和外部 AI。
- **可选信息源**：新知（NewLore）自动采集公开信息，高见（FarView）提供七天趋势视图。

## NoteOne 提供什么

| 能力 | 作用 |
|---|---|
| **顺手记** | 通过 macOS 全局快捷键、iOS Share Extension 和拖拽保存文本、URL、选中文本与剪贴板图片 |
| **AI 静默整理** | 异步抓取正文，生成标题和摘要，按 format/topic/domain/module 四个维度打标并写入向量 |
| **个人上下文库** | 提供今日、资料库、混合检索、处理状态和带出处复制 |
| **上下文助手** | 闹闹先读取原始材料，再完成检索、比较、总结和带引用输出 |
| **新知日报** | 并发运行 5 个信息模块，经 LLM 筛选与翻译后生成带大纲导航的 HTML/Markdown 日报，支持持久加粗、划线和高亮 |
| **高见趋势** | 过滤通用噪声，展示 7 天话题热度、来源构成、代表材料摘要与原文出处，供闹闹和报告按需引用 |
| **MCP Server** | 让 Claude、Cursor、Codex 等外部 AI 检索、读取、创建、更新和管理笔记 |
| **数据主权** | 支持 ZIP 全量导出、密钥默认排除、30 天垃圾箱和完整本地数据清除 |

## 工作原理

```text
             苹果 SwiftUI / 安卓 Compose 客户端
                                  ↕
                    本机缓存、编辑队列与冲突草稿
                                  ↕ HTTPS
                Express 5 + TypeScript 云端服务
       笔记、待办、标签、对话、报告、用户设置、文件
                     │                         │
          异步 AI 整理流水线             NewLore 5 模块流水线
       抓取 → 摘要 → 标签 → 向量化   arXiv · GitHub · 官方 · 博客 · 会议
                     │                         │
                     └──────────┬──────────────┘
                                │
                  PGlite（应用内嵌）/ PostgreSQL 16
```

App 启动后恢复云账号并读取本机缓存。启动、回到前台、恢复网络和主动同步会提交待传编辑并拉取变化。服务端按账号校验实体版本、重放确认结果并传播删除；冲突内容保留为本机草稿。原桌面 PGlite 资料继续保留，可通过 ZIP 备份导入云账号。[云端使用说明](docs/CLOUD.md)介绍账号、离线与资料迁入。

详细设计见 [架构文档](docs/ARCHITECTURE.md)。

## 快速开始

### 各平台下载

| 平台 | 当前状态 | 下载入口 |
|---|---|---|
| macOS | 现有 DMG 使用本机模式，云同步版提供源码 | [现有 DMG](https://github.com/TobyChain/noteone/releases/tag/v0.2.4)、[源码构建](apple/README.md) |
| iPhone、iPad | 云端源码与模拟器运行已实现，公开安装待签名 | 源码构建，TestFlight 入口待发布 |
| 安卓手机、平板 | 云同步签名 APK 可下载，支持 Android 7.0 及以上 | [下载 APK](https://github.com/TobyChain/noteone/releases/download/v0.2.6-preview.1/NoteOne-android.apk) |

安装方法、版本校验与各平台状态见 [下载说明](docs/DOWNLOADS.md)。

### macOS 系统要求

- Apple Silicon Mac
- macOS 14 或更高版本
- 使用源码构建时需要 Xcode 16、Swift 6 和 XcodeGen

### 现有本机版本的 Homebrew 安装

```bash
brew tap TobyChain/tap https://github.com/TobyChain/homebrew-tap.git
brew install --cask noteone
```

点击 `/Applications/NoteOne.app` 即可启动。当前发布流程要求 DMG 使用 Developer ID 签名并通过 Apple 公证；旧版本仍可能使用 ad-hoc 签名。

更新：

```bash
brew update
brew upgrade --cask noteone
```

卸载应用：

```bash
brew uninstall --cask noteone
```

卸载不会自动删除 `~/Library/Application Support/NoteOne` 中的数据。

### 现有本机版本的 DMG 安装

从 [GitHub Releases](https://github.com/TobyChain/noteone/releases) 下载最新 `NoteOne.dmg`，将应用拖入 Applications。更新只替换应用本体，不会覆盖应用外的数据目录。

## 配置与使用

### 配置 LLM

打开“设置 → AI 模型”，填写 OpenAI 兼容接口：

| 字段 | 示例 |
|---|---|
| API Key | OpenAI、DashScope 或自部署服务的 Key |
| Base URL | `https://api.openai.com/v1` |
| Model | `gpt-4o-mini`、`qwen-turbo` 或其他兼容模型 |

Base URL 填到版本前缀即可，NoteOne 会拼接 `/chat/completions` 和 `/embeddings`。未配置 LLM 时，笔记保存和基础管理仍然可用。

### 配置新知

“设置 → 新知”用于选择启用模块并配置 arXiv 分类、GitHub topics、论文上限、会议等级和博客源。点击运行，或让闹闹“补充今日新知”，即可生成当日日报。

日报中选中文字后可以加粗、划线或高亮，重开日报会恢复标注。右键已标片段可复制、快记或取消格式；快记将同一天的摘录合并为一篇有序笔记，并保存日报日期和文章出处。取消标注后，已经快记的文字继续保留。

高见详情展示代表文章的摘要、来源模块和收录日期。闹闹与报告可以按需读取已有趋势证据，再引用原文链接；七天热度按已观察材料计算。

### 接入 MCP

登录云账号后，在 macOS 设置页打开 MCP 安装入口，选择 Claude Code 或 Cursor。应用生成的配置仅保存云服务地址与钥匙串查找信息；每次工具调用从钥匙串读取账号凭据，并访问该账号的云端资料。安装说明见 [云端使用](docs/CLOUD.md)。

MCP 提供 `list_notes`、`get_note`、`create_note`、`update_note`、`delete_note`、`restore_note`、`search_notes` 和 `list_tags`。工具写入也会同步到同一账号的客户端。

## 存储与安全

- 客户端通过 HTTPS 连接云服务，设备凭据由系统凭据库保护。
- 本机缓存、待传编辑与冲突草稿按云服务和用户账号保存，退出登录保留待传内容。
- 链接抓取会拦截私网、回环、CGNAT、链路本地和云元数据地址。
- 上传文件使用 UUID 命名、扩展名白名单和路径穿越检查。
- 闹闹的本地文件工具不提供通用 shell，只能访问 `~/Documents`、`~/Desktop` 和 `~/Downloads`。
- 导出默认移除 API Key；只有显式选择时才会将密钥写入导出包。
- 生产模式拒绝弱 `JWT_SECRET`；`/auth/*` 和 `/api/*` 分别应用独立速率限制。

## 文档

| 文档 | 内容 |
|---|---|
| [架构](docs/ARCHITECTURE.md) | 运行组件、数据模型、安全边界和历史迁移 |
| [Apple 客户端](apple/README.md) | Xcode 工程、平台要求和客户端结构 |
| [后端](server/README.md) | 服务配置、API、新知流水线和数据维护 |
| [设计资料](docs/design/) | 产品目标和早期设计依据 |
| [历史记录](docs/history/) | 已完成迭代的实现记录 |

## 开发

### 后端与数据库

使用 Docker：

```bash
git clone https://github.com/TobyChain/noteone.git
cd noteone
cp server/.env.example server/.env

POSTGRES_PASSWORD=your-strong-pwd \
JWT_SECRET=$(openssl rand -hex 24) \
docker compose up -d
```

本地开发：

```bash
cd server
cp .env.example .env
npm install
npm run db:migrate
npm run dev
npm test
```

### Apple 客户端

```bash
cd apple
xcodegen generate
open NoteOne.xcodeproj
```

### 主要技术栈

| 层 | 技术 |
|---|---|
| 客户端 | SwiftUI、iOS 17、macOS 14、Swift 6 |
| 后端 | Node.js、TypeScript、Express 5、Drizzle ORM |
| 数据库 | PGlite（WASM）或 PostgreSQL 16 + pgvector |
| AI | OpenAI 兼容 Chat/Embedding API |
| Agent 接口 | MCP stdio server |

## 项目状态

NoteOne 是个人开源项目。macOS 正式发布流程要求 Developer ID 签名和 Apple 公证，缺少凭据时会停止发布；当前发布构建面向 Apple Silicon。签名配置见 [macOS 发布说明](docs/RELEASING.md)。问题反馈和改进建议可通过 GitHub Issues 提交。

## 许可证

NoteOne 采用 [Apache License 2.0](LICENSE)。
