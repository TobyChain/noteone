# 壹识 · NoteOne

> 问渠那得清如许？为有源头活水来。
> —— 朱熹《观书有感》

壹识是一款本机优先、面向 macOS 的开源顺手记工具。数据默认留在本机，AI 负责整理与检索。

- **捕获 → 整理**：随手记下所见所闻，AI 静默打标、摘要、向量化
- **闹闹（Notty）**：核心 Agent，可调度本地终端、定时任务、新知补充等工具
- **新知（NewLore）**：每日扫遍 arXiv / GitHub / 官方博客 / 独立笔耕 / 会议论文 / 微信公众号，生成科技前沿日报
- **高见（FarView）**：汇总多源内容，计算最近 7 天内热度最高的 10 个有效话题
- **MCP**：让 Claude / Cursor 等外部 AI 直连你的笔记库
- **浏览器扩展**：从 Chrome 捕获当前网页、选中文本、图片、视频和链接

[中文](README.md) · [English](README.en.md) · [License](#license)

---

### 核心功能

> 随风潜入夜，润物细无声。
> —— 杜甫《春夜喜雨》

| 模块 | 能力 |
|---|---|
| **顺手捕获** | macOS 全局快捷键悬浮窗 / 拖拽。自动抓取 URL、标题、选中文本、剪贴板图片 |
| **浏览器扩展** | Chrome Manifest V3 扩展通过工具栏、快捷键或右键菜单，把网页、选中文本和媒体写入本机 NoteOne |
| **AI 静默整理** | 异步流水线：抓链接正文 → 生成标题与一句话摘要 → 四维度打标（format/topic/domain/module）→ 向量化入库 |
| **往事（OldEcho，笔记）** | 时间分组列表 + 语义搜索（不可用时全文降级）+ 标签筛选；完整分页加载；一键新建笔记；每条附 AI 摘要、来源、作者、标签 |
| **闹闹（Notty）** | 三层上下文管理 + doom-loop 检测 + 工具调用持久化 + Markdown 渲染。可调本地终端、定时任务、新知补充、联网检索等工具 |
| **新知（NewLore）** | 每日 6 模块并发抓取（arXiv / GitHub / 官方 / 博客 / 会议 / 微信），LLM 筛选翻译，生成带大纲导航的 HTML 日报；闹闹可逐模块编排 |
| **高见（FarView）** | 基于新知数据计算全局共享的最近 7 天话题热度榜；过滤通用噪声词，并展示来源构成和代表内容 |
| **定时任务** | 闹闹通过自然语言创建 cron 任务（如"每天 8 点补充新知"），DB 持久化 + 服务启动自动恢复 |
| **MCP Server** | Claude / Cursor / Codex 等 AI 直连笔记库：检索、读取、创建、更新、软删、恢复 |
| **每日报告** | 闹闹读取当天笔记 → 联网检索 → 生成 4 风格 × 3 深度的 HTML 报告 |
| **数据主权** | ZIP 全量导出（密钥默认排除）· 完整清除本地数据 · 垃圾箱 30 天自动清理 |

### 架构

> 横看成岭侧成峰，远近高低各不同。
> —— 苏轼《题西林壁》

```
                          壹识 NoteOne
  ┌──────────────────────────────────────────────────────────────┐
  │                    macOS 客户端 (SwiftUI)                      │
  │                                                               │
  │  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐     │
  │  │  高见    │  │  新知    │  │  往事    │  │  记一条  │     │
  │  │  热度    │  │  日报    │  │  笔记    │  │  捕获    │     │
  │  └────┬─────┘  └────┬─────┘  └────┬─────┘  └────┬─────┘     │
  │       └─────────────┴─────────────┴─────────────┘            │
  │                  设置 · 报告 · 垃圾箱                          │
  └────────────────────────┬──────────────────────────────────────┘
                           │ 本机 HTTP (JWT)
  ┌────────────────────────┴──────────────────────────────────────┐
  │                   REST API (Express 5 + TypeScript)            │
  │                                                                │
  │  auth · notes · tags · search · chat-sessions · reports        │
  │  uploads · settings · account · export                         │
  │  newlore (reports / config / run-module / merge / status)       │
  │  sidecar (scheduler · local-tools)                             │
  │                                                                │
  │  ┌─────────────────────┐  ┌──────────────────────────────┐    │
  │  │  异步 AI 流水线      │  │  闹闹上下文管理器             │    │
  │  │  抓取 → 打标 → 摘要  │  │  token 裁剪 · 渐进摘要       │    │
  │  │  → 向量化            │  │  doom-loop 检测              │    │
  │  └─────────────────────┘  └──────────────────────────────┘    │
  │                                                                │
  │  PGlite 内嵌 (WASM) / PostgreSQL 16   NewLore TS Pipeline         │
  │  notes · tags · chat · reports        arXiv · GitHub · 博客 ... │
  │  scheduled_tasks · NewLore content tables                       │
  └────────────────────────────────────────────────────────────────┘
                           │ stdio (MCP)
  ┌────────────────────────┴──────────────────────────────────────┐
  │  MCP Servers — Claude / Cursor / Codex 直连笔记库              │
  └────────────────────────────────────────────────────────────────┘
```

详细架构见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

浏览器扩展通过 `http://localhost:3000` 接入同一本机数据空间；外部 AI 通过 MCP 直连笔记库。

### 安装

> 工欲善其事，必先利其器。
> —— 《论语·卫灵公》

#### macOS 客户端（推荐）

**Homebrew 安装（推荐）：**

```bash
brew tap TobyChain/tap https://github.com/TobyChain/homebrew-tap.git
brew install --cask noteone
```

更新到最新版：

```bash
brew update && brew upgrade --cask noteone
```

卸载：

```bash
brew uninstall --cask noteone
```

> 卸载后数据不会自动清理（保留在 `~/Library/Application Support/NoteOne`），如需彻底删除请手动移除该目录。

**DMG 安装：**

从 [Releases](https://github.com/TobyChain/noteone/releases) 下载最新 `NoteOne.dmg`，拖入 Applications 双击即可。App 内嵌 Node 运行时与 PGlite 数据库，无需安装任何外部环境，首次启动自动建库迁移。

> DMG 采用 ad-hoc 签名（个人开源项目，无 Apple Developer 证书）。首次打开若提示“无法验证开发者”，在「系统设置 → 隐私与安全性」中点击“仍要打开”。

**自动更新：**

App 启动后会自动检查 [GitHub Releases](https://github.com/TobyChain/noteone/releases) 的新版本，发现新版本时弹窗提示下载；也可在「设置 → 本地数据 → 检查更新」手动触发。更新只替换应用本体，不影响你的数据。

> 数据存放在 `~/Library/Application Support/NoteOne`（PGlite 数据库，应用包之外），升级/重装不会丢失笔记、标签、对话与日报。

**Homebrew 安装注意事项：**

- **仅支持 Apple Silicon（arm64）**：当前 DMG 只构建了 darwin-arm64 架构，Intel Mac 暂不支持
- **macOS 14+（Sonoma）**：App 使用了 SwiftUI 6 + WKWebView 等系统框架，需要 macOS 14 或更高版本
- **首次启动 Gatekeeper 提示**：DMG 采用 ad-hoc 签名（无 Apple Developer 证书），首次打开可能提示“无法验证开发者”，在「系统设置 → 隐私与安全性」点击“仍要打开”即可
- **Homebrew tap 是独立仓库**：`TobyChain/tap` 指向 `github.com/TobyChain/homebrew-tap`，与 noteone 主仓库分离，更新 Cask 版本时需要同步更新 tap 仓库
- **版本更新**：`brew upgrade` 会自动下载新版 DMG 替换旧版，但不会迁移数据——数据存储在 `~/Library/Application Support/NoteOne`，与 App 二进制分离，升级不影响数据
- **从 DMG 迁移到 Homebrew**：如果之前通过 DMG 安装过，先手动移除 `/Applications/NoteOne.app`，再执行 `brew install --cask noteone`，数据目录不受影响

#### 后端 + 数据库（Docker 推荐）

```bash
git clone https://github.com/TobyChain/noteone.git
cd noteone

cp server/.env.example server/.env
# 至少填 JWT_SECRET（>= 16 位）

POSTGRES_PASSWORD=your-strong-pwd \
JWT_SECRET=$(openssl rand -hex 24) \
docker compose up -d
```

API 监听 `127.0.0.1:3000`，PostgreSQL 仅监听本机。
Docker 内的服务进程监听容器网络，但 Compose 只将端口发布到宿主机回环地址。若自行将
`HOST` 设置为非回环地址，必须同时设置至少 16 位的 `NOTEONE_ACCESS_TOKEN`，并在首次请求
`/auth/local` 时通过 `X-NoteOne-Access-Token` 提供。`/auth/dev-token` 默认关闭，仅在明确设置
`ENABLE_DEV_LOGIN=true` 时启用。

#### 后端本地开发

```bash
cd server
cp .env.example .env       # 填 DATABASE_URL / JWT_SECRET
npm install
npm run db:migrate         # 应用迁移（需先建库 + 启用 pgvector 扩展）
npm run dev                # 默认 :3000
npm test                   # Vitest
```

无需注册或登录账号。App 会先启动本机服务，再通过 `POST /auth/local` 打开唯一的本地数据空间；该接口返回的 JWT 仅用于保护 App 与 localhost 服务之间的内部调用。笔记、标签、对话和设置默认持久化在 `~/Library/Application Support/NoteOne`。

#### macOS 客户端

```bash
# 需先安装 XcodeGen
cd apple && xcodegen generate
open NoteOne.xcodeproj
```

要求 Xcode 16 / macOS 14 / Swift 6。详见 [apple/README.md](apple/README.md)。

- macOS App 固定连接内嵌的 `http://localhost:3000` 服务
- 无账号和登录流程：启动时自动打开本地数据空间
- macOS 全局快捷键无需辅助功能权限；自动复制其他 App 的选中文本时才需要该权限。首次启动会说明用途，系统权限仅按需请求

#### 浏览器扩展

1. 启动 NoteOne macOS App，确认本机服务运行在 `http://localhost:3000`。
2. 打开 Chrome 的 `chrome://extensions`，启用开发者模式。
3. 选择「加载已解压的扩展程序」，载入仓库的 `browser-extension/` 目录。

扩展支持工具栏弹窗、`Command+Shift+O` 和右键菜单捕获；数据写入桌面 App 使用的同一本机数据空间。
扩展清单带有固定身份，服务端仅接受该身份申请本地会话，其他扩展来源会被拒绝。

### 使用

#### 配置 LLM

> 巧妇难为无米之炊。
> —— 《古诗源》

壹识是开源项目，不内置 LLM 服务。所有 AI 功能（打标、摘要、闹闹对话、报告、新知日报）需要你自带 API Key。打开「设置 → AI 模型」：

| 字段 | 示例 |
|---|---|
| API Key | 你的 OpenAI / DashScope / 自部署 vLLM 的 key |
| Base URL | `https://api.openai.com/v1` 或 `https://dashscope.aliyuncs.com/compatible-mode/v1` |
| Model | `qwen-turbo` / `gpt-4o-mini` / 任意 OpenAI 兼容模型 |

> Base URL 填到版本号即可，系统自动拼接 `/chat/completions` 与 `/embeddings` 端点。

未配置时笔记仍可正常保存，AI 步骤自动跳过。

#### 新知配置

「设置 → 新知」配置科技日报参数：ArXiv 分类、GitHub topics、论文数量上限、会议等级、博客源、微信公众号等。点击「运行」或跟闹闹说"补充今日新知"即可触发 pipeline 生成当日日报。

微信公众号抓取已内置于 NoteOne server（`/api/wechat`），在「设置 → 微信公众号」中扫码登录公众平台并搜索添加订阅的公众号即可，无需部署任何外部服务。

#### MCP 接入

> 海内存知己，天涯若比邻。
> —— 王勃《送杜少府之任蜀州》

macOS 设置中可一键写入 Claude Code / Cursor 配置。DMG 版本直接使用 App 内的 `server/node` 与 `server/mcp.mjs`，配置不会复制 `.env` 或 API Key。源码运行的手动配置如下：

```jsonc
{
  "mcpServers": {
    "noteone": {
      "command": "npx",
      "args": ["tsx", "src/mcp.ts"],
      "cwd": "/path/to/noteone/server"
    }
  }
}
```

工具：`list_notes` `get_note` `create_note` `update_note` `delete_note` `restore_note` `search_notes` `list_tags`。`create_note` 接受 `source_app` 入参，会自动打 `#prompt + #{app}` 标签。

### 安全

> 君子以思患而豫防之。
> —— 《周易·既济》

- **本地会话**：无需账号；内嵌服务仅监听 `127.0.0.1`，App 在服务健康后自动创建/复用内部本地数据所有者，并用进程内 JWT 保护 localhost API
- **SSRF 防护**：链接抓取过滤私网 / 回环 / CGNAT / 链路本地 / 云元数据
- **速率限制**：`/auth/*` 20 次/15 分；`/api/*` 300 次/分
- **数据归属**：所有查询按内部 `user_id` 限定；单机 App 默认只使用一个本地数据所有者
- **上传安全**：UUID 命名 + 扩展名白名单 + 路径穿越校验
- **生产硬约束**：弱 `JWT_SECRET` 拒绝启动
- **闹闹本地文件工具**：无 shell 的结构化搜索、列目录和读取文件；真实路径限定在 `~/Documents` `~/Desktop` `~/Downloads`
- **helmet** 加固 HTTP 响应头

### 仓库结构

```
noteone/
├── apple/                      # macOS SwiftUI 客户端
│   ├── NoteOne/Sources/        #   Models · Views · Services · Theme
│   └── README.md               #   构建说明
├── server/                     # REST API + 内嵌 MCP（Express 5 + TS）
│   ├── src/routes/             #   auth · notes · tags · search · chat-sessions · newlore · wechat · reports
│   ├── src/services/           #   notty/ · llm · newlore/pipeline/（按模块组织）· wechat/ · scheduler
│   ├── .newlore/                #   新知配置单一事实源（config.schema.json）+ dev 运行时数据
│   └── README.md               #   后端说明
├── scripts/package-dmg.sh      # dmg 单体分发打包（内嵌 Node + PGlite，双击即用）
├── homebrew/Casks/noteone.rb   # Homebrew Cask 定义（brew tap TobyChain/tap）
├── browser-extension/          # Chrome 扩展（Manifest V3）
├── docs/
│   ├── ARCHITECTURE.md         #   架构权威文档
│   ├── design/                 #   早期设计稿
│   ├── plans/                  #   早期实施计划
│   └── history/                #   历史迭代日志
├── docker-compose.yml
├── README.md                   # 中文
└── README.en.md                # English
```

---

## License

本项目采用 [Apache License 2.0](LICENSE)。
