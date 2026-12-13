import SwiftUI
#if os(macOS)
import AppKit
import Darwin
#endif

#if os(macOS)
struct MCPInstallView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mcpServerPath") private var serverPath = ""
    @State private var statusMessage: String?
    @State private var isError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accent)
                Text("MCP 一键安装")
                    .font(.title2.bold())
            }

            Text("将 NoteOne 笔记能力暴露为 MCP 工具，供 Claude Code、Cursor 等 AI Agent 直接读写你的笔记。")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if hasEmbeddedServer {
                VStack(alignment: .leading, spacing: 6) {
                    Label("使用应用内置 MCP", systemImage: "checkmark.shield.fill")
                        .font(.headline)
                    Text("配置只包含应用资源与本地数据路径，不复制 API Key。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("源码 Server 路径")
                        .font(.headline)
                    HStack {
                        TextField("/path/to/noteone/server", text: $serverPath)
                            .textFieldStyle(.roundedBorder)
                        #if os(macOS)
                        Button("选择…") { pickFolder() }
                        #endif
                    }
                }
            }

            Divider()

            VStack(spacing: 12) {
                installRow(
                    title: "Claude Code",
                    subtitle: "写入 ~/.claude.json",
                    icon: "terminal",
                    buttonLabel: "安装",
                    action: installClaudeCode
                )
                installRow(
                    title: "Cursor",
                    subtitle: "写入 ~/.cursor/mcp.json",
                    icon: "cursorarrow.click",
                    buttonLabel: "安装",
                    action: installCursor
                )
                installRow(
                    title: "复制配置 JSON",
                    subtitle: "适用于 VS Code、Gemini CLI 等",
                    icon: "doc.on.clipboard",
                    buttonLabel: "复制",
                    action: copyConfig
                )
            }

            if let msg = statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(isError ? .red : .green)
                    Text(msg)
                        .font(.callout)
                }
                .transition(.opacity)
            }

            Spacer()

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 480, height: 440)
        .animation(.easeInOut(duration: 0.2), value: statusMessage)
    }

    @ViewBuilder
    private func installRow(title: String, subtitle: String, icon: String, buttonLabel: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(Color.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.bold())
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(buttonLabel, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(10)
        .background(Color.canvasSecondary)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Actions

    #if os(macOS)
    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "选择 NoteOne Server 目录（包含 src/mcp.ts）"
        if panel.runModal() == .OK, let url = panel.url {
            serverPath = url.path(percentEncoded: false)
        }
    }
    #endif

    private var hasEmbeddedServer: Bool {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("server") else { return false }
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("server.mjs").path)
    }

    private func buildServerConfig() -> [String: Any]? {
        if hasEmbeddedServer {
            return buildEmbeddedServerConfig()
        }

        guard !serverPath.isEmpty else {
            showStatus("请先选择 Server 路径", error: true)
            return nil
        }

        let sourcePath = (serverPath as NSString).appendingPathComponent("src/mcp.ts")
        guard FileManager.default.fileExists(atPath: sourcePath) else {
            showStatus("未找到 src/mcp.ts，请确认路径正确", error: true)
            return nil
        }

        return [
            "command": "npx",
            "args": ["tsx", "src/mcp.ts"],
            "cwd": serverPath,
        ]
    }

    private func buildEmbeddedServerConfig() -> [String: Any]? {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("server") else {
            showStatus("无法定位应用内置资源", error: true)
            return nil
        }

        let fm = FileManager.default
        let node = dir.appendingPathComponent("node")
        let mcp = dir.appendingPathComponent("mcp.mjs")
        guard fm.isExecutableFile(atPath: node.path), fm.fileExists(atPath: mcp.path) else {
            showStatus("应用内置 MCP 资源不完整，请重新安装 NoteOne", error: true)
            return nil
        }

        return [
            "command": node.path,
            "args": [mcp.path],
            "cwd": dir.path,
            "env": [
                "NOTEONE_API_URL": "http://127.0.0.1:3000",
            ],
        ]
    }

    private func installClaudeCode() {
        guard let config = buildServerConfig() else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = home + "/.claude.json"
        writeConfig(at: path, rootKey: "mcpServers", serverName: "noteone", config: config, ensureDir: home)
    }

    private func installCursor() {
        guard let config = buildServerConfig() else { return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.path + "/.cursor"
        let path = dir + "/mcp.json"
        writeConfig(at: path, rootKey: "mcpServers", serverName: "noteone", config: config, ensureDir: dir)
    }

    private func copyConfig() {
        guard let config = buildServerConfig() else { return }
        let wrapper: [String: Any] = ["mcpServers": ["noteone": config]]
        guard let data = try? JSONSerialization.data(withJSONObject: wrapper, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            showStatus("JSON 序列化失败", error: true)
            return
        }
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(json, forType: .string)
        #endif
        showStatus("配置已复制到剪贴板", error: false)
    }

    // MARK: - Helpers

    private func writeConfig(at path: String, rootKey: String, serverName: String, config: [String: Any], ensureDir: String) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: ensureDir, withIntermediateDirectories: true)
        } catch {
            showStatus("无法创建目录: \(error.localizedDescription)", error: true)
            return
        }

        var root: [String: Any] = [:]
        if fm.fileExists(atPath: path) {
            guard let existingData = fm.contents(atPath: path) else {
                showStatus("无法读取现有配置，已停止写入", error: true)
                return
            }
            do {
                guard let existing = try JSONSerialization.jsonObject(with: existingData) as? [String: Any] else {
                    showStatus("现有配置不是 JSON 对象，已停止写入", error: true)
                    return
                }
                root = existing
            } catch {
                showStatus("现有配置 JSON 已损坏，已停止写入", error: true)
                return
            }
        }

        var servers = root[rootKey] as? [String: Any] ?? [:]
        servers[serverName] = config
        root[rootKey] = servers

        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else {
            showStatus("JSON 序列化失败", error: true)
            return
        }

        do {
            try writeAtomically(data, to: path)
            showStatus("已安装到 \(path)", error: false)
        } catch {
            showStatus("写入失败: \(error.localizedDescription)", error: true)
        }
    }

    private func writeAtomically(_ data: Data, to path: String) throws {
        let fm = FileManager.default
        let destination = URL(fileURLWithPath: path)
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        guard fm.createFile(
            atPath: temp.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError)
        }

        defer { try? fm.removeItem(at: temp) }
        let handle = try FileHandle(forWritingTo: temp)
        try handle.synchronize()
        try handle.close()

        let renameResult = temp.path.withCString { source in
            path.withCString { destination in
                Darwin.rename(source, destination)
            }
        }
        guard renameResult == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        let attributes = try fm.attributesOfItem(atPath: path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
        guard permissions == 0o600 else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        }
    }

    private func showStatus(_ message: String, error: Bool) {
        isError = error
        statusMessage = message
    }
}

#endif
