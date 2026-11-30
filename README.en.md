# NoteOne · 壹识

[中文](README.md) · [English](README.en.md) · [License](#license)

## TL;DR

**Capture once. Reuse it from any AI, with provenance intact.**

NoteOne is a local-first personal context library for AI. The source clients support Mac, iPhone, iPad, and Android phones and tablets through a shared cloud account. They preserve original material and provenance, support offline edits, and make notes available through search, the in-app assistant, and MCP.

Clients connect to `https://benyg7877.cc` by default. Apple clients save atomic snapshots per account; Android uses Room. Local edits and pending operations are persisted together. The cloud service manages accounts, files, and AI jobs. See [Download instructions](docs/DOWNLOADS.md) for availability of published installers and the source version.

## Introduction

Most note-taking tools preserve information but leave organization, review, and rediscovery to the user. Ordinary AI chats only see temporary conversation context. NoteOne connects both sides in one local workflow: low-friction capture, asynchronous organization, retrieval with provenance, and reuse from any AI.

The product follows one primary workflow:

- **Capture:** receive material through shortcuts, system sharing, drag-and-drop, or MCP.
- **Contextualize:** preserve originals and provenance, then create summaries, tags, and semantic indexes.
- **Retrieve and cite:** find material by topic, copy it with provenance, or continue with Notty and external AI clients.
- **Optional sources:** NewLore collects public information, while FarView provides a seven-day trend view.

## What NoteOne Adds

| Area | What it does |
|---|---|
| **Capture** | Saves text, URLs, selections, and clipboard images through a macOS global shortcut, iOS Share Extension, and drag-and-drop |
| **Quiet AI organization** | Fetches source content, creates titles and summaries, applies format/topic/domain/module tags, and writes embeddings asynchronously |
| **Personal context library** | Provides Today, Library, hybrid search, processing states, and copy-with-citation actions |
| **Context assistant** | Notty reads the source material before retrieving, comparing, summarizing, and producing cited output |
| **NewLore daily** | Runs five information modules concurrently and produces TOC-navigated HTML and Markdown reports after LLM filtering and translation |
| **FarView trends** | Removes generic noise and shows seven-day topic heat, source composition, and representative items |
| **MCP server** | Lets Claude, Cursor, Codex, and other clients search, read, create, update, and manage notes |
| **Data control** | Offers complete ZIP export, secret exclusion by default, a 30-day trash, and full local-data deletion |

## How It Works

```text
                 Apple SwiftUI / Android Compose clients
                                  ↕
                   Local cache, outbox, and conflict drafts
                                  ↕ HTTPS
                    Express 5 + TypeScript cloud service
              Notes, todos, tags, chat, reports, settings, files
                     │                         │
          Async AI organization          NewLore five-module pipeline
       fetch → summarize → tag → embed   arXiv · GitHub · official · blog · conference
                     │                         │
                     └──────────┬──────────────┘
                                │
                  PGlite (embedded) / PostgreSQL 16
```

The app restores the cloud account and reads its local cache on startup. Startup, foreground activation, network recovery, and manual sync submit pending edits and pull changes. The server checks entity versions, replays operation results, and propagates deletions. Conflicts retain a local draft. Existing desktop PGlite data remains available for ZIP import into a cloud account. See [Cloud usage](docs/CLOUD.md).

See [Architecture](docs/ARCHITECTURE.md) for the detailed design.

## Getting Started

### Platform Downloads

| Platform | Current status | Download |
|---|---|---|
| macOS | Existing DMGs use local mode; the cloud client is available as source | [Existing DMG](https://github.com/TobyChain/noteone/releases/tag/v0.2.4), [Source build](apple/README.md) |
| iPhone and iPad | Cloud source and simulator support implemented; public installation requires signing | Source build; TestFlight link pending |
| Android phones and tablets | Signed cloud APK available for Android 7.0 and later | [Download APK](https://github.com/TobyChain/noteone/releases/download/v0.2.6-preview.1/NoteOne-android.apk) |

See [Download instructions](docs/DOWNLOADS.md) for installation, checksums, and platform availability.

### macOS Requirements

- Apple Silicon Mac
- macOS 14 or newer
- Xcode 16, Swift 6, and XcodeGen when building from source

### Install the Existing Local Version with Homebrew

```bash
brew tap TobyChain/tap https://github.com/TobyChain/homebrew-tap.git
brew install --cask noteone
```

Open `/Applications/NoteOne.app`. The current release pipeline requires Developer ID signing and Apple notarization; older releases may still use ad-hoc signatures.

Update:

```bash
brew update
brew upgrade --cask noteone
```

Uninstall the app:

```bash
brew uninstall --cask noteone
```

Uninstalling does not remove data from `~/Library/Application Support/NoteOne`.

### Install the Existing Local Version from DMG

Download the latest `NoteOne.dmg` from [GitHub Releases](https://github.com/TobyChain/noteone/releases) and drag the app into Applications. Updating replaces only the app bundle; it does not overwrite the external data directory.

## Configure and Use

### Configure an LLM

Open **Settings → AI Model** and enter an OpenAI-compatible endpoint:

| Field | Example |
|---|---|
| API Key | An OpenAI, DashScope, or self-hosted service key |
| Base URL | `https://api.openai.com/v1` |
| Model | `gpt-4o-mini`, `qwen-turbo`, or another compatible model |

Provide the version-level Base URL; NoteOne appends `/chat/completions` and `/embeddings`. Without an LLM, capture and basic note management remain available.

### Configure NewLore

Use **Settings → NewLore** to choose enabled modules and configure arXiv categories, GitHub topics, paper limits, conference ranks, and blog sources. Start it in the UI or ask Notty to supplement today's NewLore.

### Connect through MCP

After signing in to a cloud account, open the MCP installation page in macOS settings and choose Claude Code or Cursor. The generated configuration contains the cloud server address and Keychain lookup metadata. Each tool call reads the account credentials from Keychain and accesses that account's cloud data. See [Cloud usage](docs/CLOUD.md).

The server exposes `list_notes`, `get_note`, `create_note`, `update_note`, `delete_note`, `restore_note`, `search_notes`, and `list_tags`. Tool changes also sync to clients signed in to the same account.

## Storage and Security

- Clients connect to the cloud service over HTTPS, with device credentials protected by the system credential store.
- Local caches, pending edits, and conflict drafts are partitioned by server and account. Signing out preserves pending edits.
- Link fetching blocks private, loopback, CGNAT, link-local, and cloud-metadata addresses.
- Uploads use UUID filenames, an extension allowlist, and path-traversal checks.
- Notty exposes structured local file operations rather than a general shell, with resolved paths restricted to `~/Documents`, `~/Desktop`, and `~/Downloads`.
- Exports omit API keys by default and include them only after explicit selection.
- Production rejects a weak `JWT_SECRET`; authentication and API routes use separate rate limits.

## Documentation

| Document | Purpose |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | Runtime components, data model, security boundaries, and migrations |
| [Apple client](apple/README.md) | Xcode project, platform requirements, and client structure |
| [Backend](server/README.md) | Service configuration, API, NewLore pipeline, and data maintenance |
| [Design](docs/design/) | Product goals and early design rationale |
| [History](docs/history/) | Implementation records from completed iterations |

## Development

### Backend and database

Run with Docker:

```bash
git clone https://github.com/TobyChain/noteone.git
cd noteone
cp server/.env.example server/.env

POSTGRES_PASSWORD=your-strong-pwd \
JWT_SECRET=$(openssl rand -hex 24) \
docker compose up -d
```

Run locally:

```bash
cd server
cp .env.example .env
npm install
npm run db:migrate
npm run dev
npm test
```

### Apple client

```bash
cd apple
xcodegen generate
open NoteOne.xcodeproj
```

### Technology

| Layer | Technology |
|---|---|
| Client | SwiftUI, iOS 17, macOS 14, Swift 6 |
| Backend | Node.js, TypeScript, Express 5, Drizzle ORM |
| Database | PGlite (WASM) or PostgreSQL 16 + pgvector |
| AI | OpenAI-compatible chat and embedding APIs |
| Agent interface | MCP stdio server |

## Project Status

NoteOne is a personal open-source project. Formal macOS releases require Developer ID signing and Apple notarization, and publishing stops when credentials are missing. Current release builds target Apple Silicon. See the [macOS release guide](docs/RELEASING.md) for signing setup. Report bugs and improvement requests through GitHub Issues.

## License

NoteOne is licensed under the [Apache License 2.0](LICENSE).
