import SwiftUI
#if os(macOS)
import AppKit

struct MCPInstallView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var localSession: LocalSessionService
    @AppStorage("mcpCloudServerPath") private var serverPath = ""
    @State private var statusMessage: String?
    @State private var isError = false

    /// Finds the independent cloud bridge shipped with a packaged Mac application.
    private var bundledBridge: URL? {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("server"),
              FileManager.default.fileExists(atPath: directory.appendingPathComponent("cloud-mcp.mjs").path),
              FileManager.default.isExecutableFile(atPath: directory.appendingPathComponent("node").path) else { return nil }
        return directory
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accent)
                Text(L("云端 MCP 安装", "Cloud MCP Setup"))
                    .font(.title2.bold())
            }

            Text(L("让外部 AI 读取、搜索和管理当前云账号的笔记。", "Let external AI read, search, and manage notes in your current cloud account."))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text(localSession.user?.username ?? L("请先登录云账号", "Sign in to your cloud account first"))
                    .font(.headline)
                Text(localSession.server)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.canvasSecondary)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            if bundledBridge == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("开发版服务目录", "Development Server Folder"))
                        .font(.headline)
                    HStack {
                        TextField(L("选择项目中的 server 目录", "Select the project's server folder"), text: $serverPath)
                            .textFieldStyle(.roundedBorder)
                        Button(L("选择…", "Choose…")) { pickFolder() }
                    }
                    Text(L("需包含 cloud-mcp 入口和已安装的依赖。", "Requires the cloud MCP entry and installed dependencies."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(spacing: 10) {
                installRow(title: "Claude Code", subtitle: "~/.claude.json", icon: "terminal", buttonLabel: L("安装", "Install"), action: installClaudeCode)
                installRow(title: "Cursor", subtitle: "~/.cursor/mcp.json", icon: "cursorarrow.click", buttonLabel: L("安装", "Install"), action: installCursor)
                installRow(title: L("复制配置 JSON", "Copy JSON Config"), subtitle: L("适用于其他 MCP 客户端", "For other MCP clients"), icon: "doc.on.clipboard", buttonLabel: L("复制", "Copy"), action: copyConfig)
            }
            .disabled(localSession.state != .ready || localSession.user == nil)

            Text(L("凭证保存在 macOS 钥匙串。首次调用需允许钥匙串访问；切换账号后请重新安装。离线时，MCP 会提示恢复网络。", "Credentials stay in macOS Keychain. Allow Keychain access on first use and reinstall after switching accounts. MCP reports network interruptions while offline."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let message = statusMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(isError ? .red : .green)
                    Text(message).font(.callout).textSelection(.enabled)
                }
                .transition(.opacity)
            }

            HStack {
                Spacer()
                Button(L("关闭", "Close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .animation(.easeInOut(duration: 0.2), value: statusMessage)
    }

    /// Presents one explicit install action without editing client files during view initialization.
    private func installRow(title: String, subtitle: String, icon: String, buttonLabel: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: icon).frame(width: 24).foregroundStyle(Color.accent)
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

    /// Selects a source checkout only when this build has no packaged cloud entry.
    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L("选择项目中的 server 目录", "Select the project's server folder")
        if panel.runModal() == .OK, let url = panel.url { serverPath = url.path(percentEncoded: false) }
    }

    /// Builds a cloud-only launch configuration containing routing and Keychain lookup metadata.
    private func buildServerConfig() -> [String: Any]? {
        guard localSession.state == .ready, let user = localSession.user else {
            showStatus(L("请先登录云账号。", "Sign in to your cloud account first."), error: true)
            return nil
        }
        let env = [
            "NOTEONE_CLOUD_URL": localSession.server,
            "NOTEONE_KEYCHAIN_SERVICE": "com.noteone.cloud-session",
            "NOTEONE_KEYCHAIN_ACCOUNT": CloudRepository.partition("\(localSession.server)|\(user.id)"),
        ]
        if let directory = bundledBridge {
            return ["command": directory.appendingPathComponent("node").path,
                    "args": [directory.appendingPathComponent("cloud-mcp.mjs").path], "env": env]
        }

        let directory = URL(fileURLWithPath: NSString(string: serverPath).expandingTildeInPath, isDirectory: true)
        guard !serverPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              FileManager.default.fileExists(atPath: directory.appendingPathComponent("package.json").path) else {
            showStatus(L("请选择项目中的 server 目录。", "Select the project's server folder."), error: true)
            return nil
        }
        guard let node = nodeExecutable() else {
            showStatus(L("开发版需要 Node.js，请先安装后重试。", "The development build requires Node.js. Install it and retry."), error: true)
            return nil
        }
        let compiled = directory.appendingPathComponent("dist/cloud-mcp.js")
        if FileManager.default.fileExists(atPath: compiled.path) {
            return ["command": node, "args": [compiled.path], "cwd": directory.path, "env": env]
        }
        let source = directory.appendingPathComponent("src/cloud-mcp.ts")
        let runner = directory.appendingPathComponent("node_modules/tsx/dist/cli.mjs")
        guard FileManager.default.fileExists(atPath: source.path), FileManager.default.fileExists(atPath: runner.path) else {
            showStatus(L("云 MCP 入口或依赖缺失，请在 server 目录安装依赖并构建。", "The cloud MCP entry or dependencies are missing. Install dependencies and build in the server folder."), error: true)
            return nil
        }
        return ["command": node, "args": [runner.path, source.path], "cwd": directory.path, "env": env]
    }

    /// Locates an installed Node executable without invoking a shell or downloading packages.
    private func nodeExecutable() -> String? {
        let directories = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return (directories + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"])
            .map { ($0 as NSString).appendingPathComponent("node") }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Uses Claude Code's user MCP file and replaces only the previous NoteOne entry.
    private func installClaudeCode() {
        guard let config = buildServerConfig() else { return }
        writeConfig(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json"), config: config)
    }

    /// Uses Cursor's user MCP file while preserving all unrelated settings and servers.
    private func installCursor() {
        guard let config = buildServerConfig() else { return }
        writeConfig(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor/mcp.json"), config: config)
    }

    /// Copies the same cloud launch metadata used by the explicit install actions.
    private func copyConfig() {
        guard let config = buildServerConfig() else { return }
        let wrapper: [String: Any] = ["mcpServers": ["noteone": config]]
        do {
            let data = try JSONSerialization.data(withJSONObject: wrapper, options: [.prettyPrinted, .sortedKeys])
            guard let json = String(data: data, encoding: .utf8) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(json, forType: .string)
            showStatus(L("云端配置已复制。", "Cloud config copied."), error: false)
        } catch { showStatus(error.localizedDescription, error: true) }
    }

    /// Refuses malformed existing JSON and atomically merges only the selected server entry.
    private func writeConfig(at path: URL, config: [String: Any]) {
        do {
            let manager = FileManager.default
            var root: [String: Any] = [:]
            if manager.fileExists(atPath: path.path) {
                let data = try Data(contentsOf: path)
                guard let existing = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      existing["mcpServers"] == nil || existing["mcpServers"] is [String: Any] else {
                    showStatus(L("现有 MCP 配置格式无效，请先修复该文件。", "The existing MCP config is invalid. Repair that file first."), error: true)
                    return
                }
                root = existing
            }
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            servers["noteone"] = config
            root["mcpServers"] = servers
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try manager.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: path, options: .atomic)
            showStatus(L("云端 MCP 已安装，请重启 AI 客户端。", "Cloud MCP installed. Restart your AI client."), error: false)
        } catch { showStatus(error.localizedDescription, error: true) }
    }

    /// Publishes the result of the user's selected action.
    private func showStatus(_ message: String, error: Bool) {
        isError = error
        statusMessage = message
    }
}
#endif
