import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";

const apiBase = (process.env.NOTEONE_API_URL || "http://127.0.0.1:3000").replace(/\/+$/, "");
let bearerToken = "";

type ApiTag = {
  id: string;
  name: string;
  dimension: string;
};

type ApiNote = {
  id: string;
  title?: string | null;
  content: string;
  aiSummary?: string | null;
  sourceUrl?: string | null;
  sourceApp?: string | null;
  author?: string | null;
  authorOrg?: string | null;
  status?: string;
  createdAt?: string;
  tags?: ApiTag[];
};

type SearchResult = {
  id: string;
  title?: string | null;
  content?: string;
  ai_summary?: string | null;
  similarity?: number | null;
};

async function openLocalSession(): Promise<void> {
  const response = await fetch(`${apiBase}/auth/local`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: "{}",
  });
  const body = await response.json().catch(() => ({})) as { token?: string; error?: unknown };
  if (!response.ok || !body.token) {
    throw new Error(`Local session failed (${response.status}): ${formatApiError(body.error)}`);
  }
  bearerToken = body.token;
}

async function apiRequest<T>(path: string, init: RequestInit = {}, retry = true): Promise<T> {
  const headers = new Headers(init.headers);
  headers.set("Authorization", `Bearer ${bearerToken}`);
  if (init.body !== undefined) headers.set("Content-Type", "application/json");

  const response = await fetch(`${apiBase}${path}`, { ...init, headers });
  if (response.status === 401 && retry) {
    await openLocalSession();
    return apiRequest<T>(path, init, false);
  }

  const body = await response.json().catch(() => ({})) as T & { error?: unknown };
  if (!response.ok) {
    throw new Error(`API request failed (${response.status}): ${formatApiError(body.error)}`);
  }
  return body;
}

function formatApiError(value: unknown): string {
  if (typeof value === "string") return value;
  if (value === undefined) return "unknown error";
  return JSON.stringify(value);
}

function toolResult(action: () => Promise<string>) {
  return action()
    .then((text) => ({ content: [{ type: "text" as const, text }] }))
    .catch((error: unknown) => ({
      isError: true,
      content: [{
        type: "text" as const,
        text: error instanceof Error ? error.message : String(error),
      }],
    }));
}

function noteTags(note: ApiNote): string {
  return (note.tags || []).map((tag) => `#${tag.name}`).join(" ");
}

function formatNote(note: ApiNote): string {
  const citation = [
    note.author ? `作者: ${note.author}` : null,
    note.authorOrg ? `单位/来源: ${note.authorOrg}` : null,
    note.sourceUrl ? `链接: ${note.sourceUrl}` : null,
    note.createdAt ? `日期: ${note.createdAt.slice(0, 10)}` : null,
  ].filter(Boolean).join(" | ");
  return `标题: ${note.title || "无标题"}
状态: ${note.status || "未知"}
摘要: ${note.aiSummary || "无"}
标签: ${noteTags(note) || "无"}
来源: ${note.sourceUrl || "无"}
作者: ${note.author || "无"}
单位/来源: ${note.authorOrg || "无"}
创建: ${note.createdAt || "未知"}

引用信息: ${citation || "无"}

---
${note.content}`;
}

function normalizeSourceApp(raw: string): string | null {
  const cleaned = raw.trim().toLowerCase()
    .replace(/\s+/g, "-")
    .replace(/[^a-z0-9_\-.]/g, "")
    .slice(0, 32);
  return cleaned || null;
}

async function attachPromptTags(noteId: string, sourceApp: string): Promise<string[]> {
  const labels = ["prompt"];
  const normalized = normalizeSourceApp(sourceApp);
  if (normalized && normalized !== "prompt") labels.push(normalized);

  const response = await apiRequest<{ tags: ApiTag[] }>("/api/tags?dimension=format");
  const tagsByName = new Map(response.tags.map((tag) => [tag.name, tag]));
  for (const label of labels) {
    let tag = tagsByName.get(label);
    if (!tag) {
      const created = await apiRequest<{ tag: ApiTag }>("/api/tags", {
        method: "POST",
        body: JSON.stringify({ name: label, dimension: "format" }),
      });
      tag = created.tag;
      tagsByName.set(label, tag);
    }
    await apiRequest(`/api/notes/${encodeURIComponent(noteId)}/tags`, {
      method: "POST",
      body: JSON.stringify({ tagId: tag.id }),
    });
  }
  return labels;
}

const server = new McpServer({ name: "noteone", version: "0.1.0" });

server.tool(
  "list_notes",
  "列出用户的笔记，支持分页",
  { limit: z.number().optional(), offset: z.number().optional() },
  ({ limit = 20, offset = 0 }) => toolResult(async () => {
    const safeLimit = Math.min(Math.max(Math.trunc(limit), 1), 50);
    const safeOffset = Math.max(Math.trunc(offset), 0);
    const { notes } = await apiRequest<{ notes: ApiNote[] }>(
      `/api/notes?limit=${safeLimit}&offset=${safeOffset}`,
    );
    return notes.map((note) =>
      `[${note.id}] ${note.title || "无标题"} | ${(note.aiSummary || note.content).slice(0, 80)} | ${note.status || "未知"} | ${note.createdAt?.slice(0, 10) || "未知"} | ${noteTags(note)}`,
    ).join("\n") || "暂无笔记";
  }),
);

server.tool(
  "get_note",
  "获取笔记的完整内容",
  { id: z.string() },
  ({ id }) => toolResult(async () => {
    const { note } = await apiRequest<{ note: ApiNote }>(`/api/notes/${encodeURIComponent(id)}`);
    return formatNote(note);
  }),
);

server.tool(
  "create_note",
  "创建新笔记，可用 source_app 记录调用方并添加 prompt 标签",
  {
    content: z.string(),
    source_url: z.string().optional(),
    title: z.string().optional(),
    source_app: z.string().max(64).optional(),
  },
  ({ content, source_url, title, source_app }) => toolResult(async () => {
    const { note } = await apiRequest<{ note: ApiNote }>("/api/notes", {
      method: "POST",
      body: JSON.stringify({
        content,
        contentType: "text",
        sourceUrl: source_url,
        title,
        sourceApp: source_app,
      }),
    });
    const tagged = source_app ? await attachPromptTags(note.id, source_app) : [];
    return `笔记已创建: ${note.id}${tagged.length ? `\n已添加 ${tagged.map((tag) => `#${tag}`).join(" + ")} 标签。` : ""}`;
  }),
);

server.tool(
  "update_note",
  "更新笔记内容或标题",
  { id: z.string(), title: z.string().optional(), content: z.string().optional() },
  ({ id, title, content }) => toolResult(async () => {
    const { note } = await apiRequest<{ note: ApiNote }>(`/api/notes/${encodeURIComponent(id)}`, {
      method: "PATCH",
      body: JSON.stringify({ title, content }),
    });
    return `已更新: ${note.title || note.id}`;
  }),
);

server.tool(
  "delete_note",
  "删除笔记并移入垃圾箱",
  { id: z.string() },
  ({ id }) => toolResult(async () => {
    await apiRequest(`/api/notes/${encodeURIComponent(id)}`, { method: "DELETE" });
    return `已移入垃圾箱: ${id}`;
  }),
);

server.tool(
  "restore_note",
  "从垃圾箱恢复笔记",
  { id: z.string() },
  ({ id }) => toolResult(async () => {
    const { note } = await apiRequest<{ note: ApiNote }>(
      `/api/notes/${encodeURIComponent(id)}/restore`,
      { method: "POST" },
    );
    return `已恢复: ${note.title || note.id}`;
  }),
);

server.tool(
  "search_notes",
  "搜索笔记",
  { query: z.string(), limit: z.number().optional() },
  ({ query, limit = 10 }) => toolResult(async () => {
    const safeLimit = Math.min(Math.max(Math.trunc(limit), 1), 50);
    const { results } = await apiRequest<{ results: SearchResult[] }>("/api/search", {
      method: "POST",
      body: JSON.stringify({ query, limit: safeLimit }),
    });
    return results.map((note, index) =>
      `${index + 1}. [${note.id}] ${note.title || "无标题"}${note.similarity == null ? "" : ` (相似度: ${(note.similarity * 100).toFixed(1)}%)`}\n   ${note.ai_summary || note.content?.slice(0, 80) || ""}`,
    ).join("\n\n") || "未找到相关笔记";
  }),
);

server.tool(
  "list_tags",
  "列出所有标签，按维度分组",
  { dimension: z.enum(["format", "topic", "domain", "module"]).optional() },
  ({ dimension }) => toolResult(async () => {
    const query = dimension ? `?dimension=${encodeURIComponent(dimension)}` : "";
    const { tags } = await apiRequest<{ tags: ApiTag[] }>(`/api/tags${query}`);
    const grouped = new Map<string, string[]>();
    for (const tag of tags) {
      const names = grouped.get(tag.dimension) || [];
      names.push(tag.name);
      grouped.set(tag.dimension, names);
    }
    return [...grouped].map(([group, names]) => `${group}: ${names.join(", ")}`).join("\n") || "暂无标签";
  }),
);

async function main() {
  await openLocalSession();
  await server.connect(new StdioServerTransport());
}

main().catch((error) => {
  console.error("[mcp-api] startup failed:", error);
  process.exitCode = 1;
});
