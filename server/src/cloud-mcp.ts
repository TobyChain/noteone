import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { promisify } from "node:util";
import { z } from "zod";

const runFile = promisify(execFile);
const keychainService = "com.noteone.cloud-session";
const defaultServer = "https://benyg7877.cc";

type CloudState = "offline" | "authentication_required" | "account_mismatch" | "invalid_configuration" | "cloud_error" | "cancelled";
type CloudConfig = { server: string; account: string; keychainPath?: string };
type CloudNote = { id: string; title?: string | null; content: string; [key: string]: unknown };
type CloudTag = { id: string; name: string; dimension: string };

/** Carries user-readable failures without retaining request headers or credentials. */
class CloudMCPError extends Error {
  constructor(readonly state: CloudState, message: string) { super(message); }
}

/** Reads only routing metadata; the Apple session token stays in Keychain. */
function configuration(): CloudConfig {
  let url: URL;
  try { url = new URL(process.env.NOTEONE_CLOUD_URL || defaultServer); }
  catch { throw new CloudMCPError("invalid_configuration", "云服务地址无效，请重新安装 MCP 配置。"); }
  const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
  if ((url.protocol !== "https:" && !(url.protocol === "http:" && loopback)) || url.username || url.password || url.search || url.hash) {
    throw new CloudMCPError("invalid_configuration", "云服务地址需使用 HTTPS；本机开发服务可使用 HTTP。");
  }
  const service = process.env.NOTEONE_KEYCHAIN_SERVICE || keychainService;
  const account = process.env.NOTEONE_KEYCHAIN_ACCOUNT || "";
  if (service !== keychainService || !/^[a-f0-9]{64}$/.test(account)) {
    throw new CloudMCPError("invalid_configuration", "当前账号的钥匙串查找信息缺失，请在应用中重新安装 MCP。");
  }
  const keychainPath = process.env.NOTEONE_KEYCHAIN_PATH;
  if (keychainPath && !keychainPath.startsWith("/")) {
    throw new CloudMCPError("invalid_configuration", "钥匙串文件路径需使用绝对路径。");
  }
  return { server: url.toString().replace(/\/+$/, ""), account, keychainPath };
}

/** Captures the credential in this process's memory and never forwards security output. */
async function readToken(config: CloudConfig): Promise<string> {
  if (process.platform !== "darwin") {
    throw new CloudMCPError("authentication_required", "此云 MCP 入口使用 macOS 钥匙串，请从 Mac 应用安装并运行。");
  }
  try {
    const args = ["find-generic-password", "-s", keychainService, "-a", config.account, "-w"];
    if (config.keychainPath) args.push(config.keychainPath);
    const { stdout } = await runFile("/usr/bin/security", args, { timeout: 15_000, maxBuffer: 128 * 1024 });
    const token = stdout.trim();
    if (!token) throw new Error("empty credential");
    return token;
  } catch {
    throw new CloudMCPError("authentication_required", "无法读取云账号凭证。请打开应用登录，并允许 macOS 钥匙串访问。");
  }
}

/** Performs authenticated cloud HTTP requests without redirects or automatic mutation retries. */
class CloudAPI {
  constructor(readonly config: CloudConfig, private readonly token: string, private readonly signal?: AbortSignal) {}

  /** Classifies the actual network boundary and returns the existing cloud JSON payload. */
  async request<T>(path: string, method = "GET", body?: unknown): Promise<T> {
    const timeout = AbortSignal.timeout(30_000);
    const signal = this.signal ? AbortSignal.any([this.signal, timeout]) : timeout;
    let response: Response;
    try {
      response = await fetch(this.config.server + path, {
        method, redirect: "error", signal,
        headers: { Authorization: `Bearer ${this.token}`, Accept: "application/json", ...(body === undefined ? {} : { "Content-Type": "application/json" }) },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
    } catch {
      if (this.signal?.aborted) throw new CloudMCPError("cancelled", "云端请求已取消。");
      const detail = timeout.aborted ? "云服务响应超时。" : "网络连接失败。";
      const outcome = method === "GET" ? "请恢复网络后重试。" : "云端确认状态未知，请先查询笔记再决定是否重试。";
      throw new CloudMCPError("offline", detail + outcome);
    }
    if (!response.ok) {
      const messages: Record<number, string> = {
        400: "云端拒绝了请求参数，请检查输入。",
        401: "云账号登录已失效，请打开应用重新登录。",
        403: "当前云账号无权执行此操作。",
        404: "云端资料不存在，或当前账号无权访问。",
        409: "云端资料已变化，请重新读取后再编辑。",
        429: "云服务请求过于频繁，请稍后重试。",
      };
      throw new CloudMCPError(response.status === 401 ? "authentication_required" : "cloud_error",
        messages[response.status] || `云服务暂时无法完成请求（HTTP ${response.status}）。`);
    }
    try { return await response.json() as T; }
    catch { throw new CloudMCPError("cloud_error", "云服务返回了无效的数据，请稍后重试。"); }
  }

  /** Confirms the token's server-issued user against the installed Keychain partition. */
  async verifyAccount(): Promise<void> {
    const { user } = await this.request<{ user: { id: string } }>("/auth/me");
    if (!user || typeof user.id !== "string" || createHash("sha256").update(`${this.config.server}|${user.id}`).digest("hex") !== this.config.account) {
      throw new CloudMCPError("account_mismatch", "云账号与安装配置不一致，请在当前账号下重新安装 MCP。");
    }
  }

  /** Preserves prompt capture labels using the existing account-scoped tag endpoints. */
  async attachPromptTags(noteId: string, sourceApp: string): Promise<void> {
    const normalized = sourceApp.trim().toLowerCase().replace(/\s+/g, "-").replace(/[^a-z0-9_\-.]/g, "").slice(0, 32);
    const labels = normalized && normalized !== "prompt" ? ["prompt", normalized] : ["prompt"];
    const { tags } = await this.request<{ tags: CloudTag[] }>("/api/tags?dimension=format");
    for (const name of labels) {
      let tag = tags.find(tag => tag.name === name && tag.dimension === "format");
      if (!tag) {
        const result = await this.request<{ tag: CloudTag }>("/api/tags", "POST", { name, dimension: "format" });
        tag = result.tag;
        tags.push(tag);
      }
      await this.request(`/api/notes/${noteId}/tags`, "POST", { tagId: tag.id, isManual: true });
    }
  }
}

/** Serializes cloud data as MCP text, keeping existing API field names and citation metadata. */
function result(value: unknown) {
  return { content: [{ type: "text" as const, text: JSON.stringify(value, null, 2) }] };
}

/** Creates the cloud tools without importing or opening any local database. */
export function createCloudMCPServer(): McpServer {
  const server = new McpServer({ name: "noteone-cloud", version: "1.0.0" }, {
    instructions: "此入口读写安装时绑定的云账号。每次调用使用应用钥匙串中的当前凭证。离线请求返回网络状态；写入确认未知时，先读取核实再重试。",
  });

  /** Refreshes credentials for each call so app sign-out and token rotation take effect. */
  async function withCloud(action: (api: CloudAPI) => Promise<unknown>, signal?: AbortSignal) {
    try {
      const config = configuration();
      const api = new CloudAPI(config, await readToken(config), signal);
      await api.verifyAccount();
      return result(await action(api));
    } catch (error) {
      const failure = error instanceof CloudMCPError ? error : new CloudMCPError("cloud_error", "云端操作未完成，请重新查询后重试。");
      return { ...result({ status: failure.state, message: failure.message }), isError: true };
    }
  }

  server.tool("list_notes", "列出当前云账号的笔记，支持分页、归档与回收站筛选。", {
    limit: z.number().int().min(1).max(100).optional(), offset: z.number().int().min(0).optional(),
    cursor: z.string().optional(), status: z.enum(["current", "archived", "trashed"]).optional(),
  }, ({ limit = 20, offset = 0, cursor, status = "current" }, extra) => withCloud(async api => {
    if (status === "trashed") {
      const response = await api.request<{ notes: CloudNote[] }>("/api/notes/trash");
      return { notes: response.notes.slice(offset, offset + limit), total: response.notes.length, limit, offset };
    }
    const params = new URLSearchParams({ limit: String(limit), offset: String(offset) });
    if (cursor) params.set("cursor", cursor);
    return api.request(`/api/notes${status === "archived" ? "/archive" : ""}?${params}`);
  }, extra.signal));

  server.tool("get_note", "读取当前云账号笔记的完整正文、标签和来源。", { id: z.string().uuid() },
    ({ id }, extra) => withCloud(api => api.request(`/api/notes/${id}`), extra.signal));

  server.tool("create_note", "在当前云账号创建笔记。source_app 用于捕获 prompt，并添加 prompt 和应用 format 标签。", {
    content: z.string().min(1), title: z.string().optional(), source_url: z.string().optional(),
    source_app: z.string().min(1).max(64).optional(), author: z.string().optional(), author_org: z.string().optional(),
  }, ({ content, title, source_url, source_app, author, author_org }, extra) => withCloud(async api => {
    const { note } = await api.request<{ note: CloudNote }>("/api/notes", "POST", {
      content, contentType: "text", title, sourceUrl: source_url, sourceApp: source_app, author, authorOrg: author_org,
    });
    if (source_app) {
      try { await api.attachPromptTags(note.id, source_app); }
      catch (error) {
        const detail = error instanceof CloudMCPError ? error.message : "标签添加未完成。";
        return { note, status: "created", warning: `笔记已在云端创建。${detail}请保留此笔记编号，避免重复创建。` };
      }
    }
    return { note, status: "created" };
  }, extra.signal));

  server.tool("update_note", "更新当前云账号笔记的正文、标题或来源。", {
    id: z.string().uuid(), title: z.string().optional(), content: z.string().min(1).optional(),
    source_url: z.string().optional(), author: z.string().optional(), author_org: z.string().optional(),
  }, ({ id, title, content, source_url, author, author_org }, extra) => withCloud(async api => {
    const updates = { title, content, sourceUrl: source_url, author, authorOrg: author_org };
    if (Object.values(updates).every(value => value === undefined)) {
      throw new CloudMCPError("cloud_error", "请提供至少一个需要更新的字段。");
    }
    return api.request(`/api/notes/${id}`, "PATCH", updates);
  }, extra.signal));

  server.tool("delete_note", "将当前云账号的笔记移入回收站。", { id: z.string().uuid() },
    ({ id }, extra) => withCloud(api => api.request(`/api/notes/${id}`, "DELETE"), extra.signal));

  server.tool("restore_note", "恢复当前云账号回收站或归档中的笔记。", { id: z.string().uuid() },
    ({ id }, extra) => withCloud(api => api.request(`/api/notes/${id}/restore`, "POST", {}), extra.signal));

  server.tool("search_notes", "搜索当前云账号的笔记，云服务使用语义搜索或文本搜索并返回实际模式。", {
    query: z.string().min(1), limit: z.number().int().min(1).max(100).optional(),
    content_type: z.enum(["text", "image", "video", "link", "mixed"]).optional(),
  }, ({ query, limit = 10, content_type }, extra) => withCloud(api => api.request("/api/search", "POST", {
    query, limit, contentType: content_type,
  }), extra.signal));

  server.tool("list_tags", "列出当前云账号的标签，可按维度筛选。", {
    dimension: z.enum(["format", "topic", "domain", "module"]).optional(),
  }, ({ dimension }, extra) => withCloud(api => api.request(`/api/tags${dimension ? `?dimension=${dimension}` : ""}`), extra.signal));

  return server;
}

/** Starts stdio only for the executable cloud entry; stdout carries MCP messages exclusively. */
async function main(): Promise<void> {
  await createCloudMCPServer().connect(new StdioServerTransport());
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  main().catch(() => { process.stderr.write("云 MCP 启动失败，请检查安装配置。\n"); process.exitCode = 1; });
}
