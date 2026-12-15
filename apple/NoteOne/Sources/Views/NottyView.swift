import SwiftUI
#if os(macOS)
import AppKit
#endif

struct NottyView: View {
    @State private var messages: [ChatMessage] = []
    @State private var input = ""
    @State private var isLoading = false
    @FocusState private var inputFocused: Bool
    @State private var historyLoading = false
    @State private var historyError: String?
    @State private var chatError: String?
    @State private var sessionId: String?
    @State private var sessions: [ChatSession] = []
    @State private var showSessionList = false
    @State private var isInitializing = false
    @State private var conversationToken = UUID()
    @State private var panelToken = UUID()
    @State private var supplement: NewLoreSupplementProgress?
    @State private var supplementTimer: Timer?
    @State private var studyConversation: UUID?
    @State private var supplementDoneFlash = false
    @State private var llmConfigured: Bool? = nil
    @State private var showLLMNotConfiguredAlert = false
    @State private var liveActivities: [ToolActivity] = []
    var onClose: (() -> Void)? = nil

    private let promptSuggestions = [
        L("整理我最近的笔记", "Organize my recent notes"),
        L("帮我补充今日新知", "Update today’s report"),
        L("看看有哪些定时任务", "List my scheduled tasks")
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image("NottyAvatar")
                    .resizable()
                    .frame(width: 28, height: 28)
                    .clipShape(Circle())
                Text(L("闹闹", "Notty"))
                    .font(.headline)

                Spacer()

                Button { startNewSession() } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(Color.inkSecondary)
                }
                .buttonStyle(.plain)
                .help(L("新建对话", "New chat"))
                .accessibilityLabel(L("新建对话", "New chat"))

                Button { showSessionList = true } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(Color.inkSecondary)
                }
                .buttonStyle(.plain)
                .help(L("历史对话", "Chat history"))
                .accessibilityLabel(L("历史对话", "Chat history"))
                .popover(isPresented: $showSessionList) {
                    SessionListPopover(
                        sessions: sessions,
                        loading: historyLoading,
                        error: historyError,
                        currentSessionId: sessionId,
                        onSelect: { loadSession($0) },
                        onNew: { startNewSession() },
                        onDelete: { deleteSession($0) }
                    )
                    .task { await loadHistory() }
                }

                #if os(macOS)
                Button { onClose?() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("关闭闹闹", "Close chat"))
                #endif
            }
            .padding()

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if isInitializing {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text(L("正在打开对话...", "Opening chat..."))
                                    .font(.caption)
                                    .foregroundStyle(Color.inkTertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                        } else if messages.isEmpty && sessionId == nil && !isLoading {
                            welcome
                        }
                        ForEach(messages) { msg in
                            ChatBubble(message: msg) { url in
                                send(L("用 learn-art 深入分析这个链接：", "Analyze this link with learn-art: ") + url)
                            }
                            .equatable()
                            .id(msg.id)
                        }
                        if !liveActivities.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(liveActivities) { activity in
                                    ToolActivityRow(activity: activity)
                                }
                            }
                            .padding(.leading, 12)
                            .id("activities")
                        }
                        if isLoading {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text(L("Notty 思考中...", "Notty is thinking..."))
                                    .font(.caption)
                                    .foregroundStyle(Color.inkTertiary)
                            }
                            .padding(.leading, 12)
                            .id("loading")
                        }
                    }
                    .padding()
                }
                .onChange(of: messages.count) {
                    if let last = messages.last {
                        // No withAnimation: animated scrollTo on a growing
                        // LazyVStack can feed back into layout and spin the main thread.
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
                .onChange(of: liveActivities.count) {
                    if !liveActivities.isEmpty {
                        proxy.scrollTo("activities", anchor: .bottom)
                    }
                }
            }

            Divider()

            if let supp = supplement, supp.isRunning || supplementDoneFlash {
                supplementBanner(supp)
            }

            if let chatError {
                InlineErrorBanner(message: chatError, retryTitle: L("关闭", "Dismiss")) {
                    self.chatError = nil
                }
            }

            HStack(spacing: 8) {
                TextField(L("问闹闹关于你的笔记…", "Ask about your notes…"), text: $input)
                    .focused($inputFocused)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { send() }
                    .disabled(isLoading || isInitializing)

                Button { send() } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                }
                .accessibilityLabel(L("发送消息", "Send message"))
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || isLoading || isInitializing)
                .buttonStyle(.plain)
                .foregroundStyle(input.trimmingCharacters(in: .whitespaces).isEmpty ? Color.inkTertiary : Color.accent)
            }
            .padding()
        }
        .onAppear {
            panelToken = UUID()
            beginNewConversation()
            startSupplementPolling(token: panelToken)
        }
        .task { llmConfigured = try? await APIClient.shared.getSettings().llm.hasApiKey }
        .onDisappear {
            conversationToken = UUID()
            panelToken = UUID()
            isInitializing = false
            isLoading = false
            liveActivities = []
            stopSupplementPolling()
        }
        .alert(L("AI 模型未配置", "AI Model Not Configured"), isPresented: $showLLMNotConfiguredAlert) {
            Button(L("去设置", "Go to Settings")) {
                #if os(macOS)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                #endif
            }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("请先在设置中配置 API Key 后再使用 AI 功能。", "Please configure your API Key in Settings before using AI features."))
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("新对话", "New chat")).font(.title2.bold())
            Text(L("从笔记或今天的新知开始。", "Start with your notes or today’s report."))
                .foregroundStyle(Color.inkSecondary)
            ForEach(promptSuggestions, id: \.self) { suggestion in
                Button {
                    input = suggestion
                    inputFocused = true
                } label: {
                    HStack {
                        Text(suggestion).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.left").foregroundStyle(Color.inkSecondary)
                    }
                    .padding(10)
                    .background(Color.canvasSecondary, in: RoundedRectangle(cornerRadius: DG.r8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!input.isEmpty && !promptSuggestions.contains(input))
            }
            Button { showSessionList = true } label: {
                Label(L("查看历史对话", "View chat history"), systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.link)
            .padding(.top, 4)
        }
        .padding(.top, 16)
    }

    /// Fetch titles only while the history popover is open.
    private func loadHistory() async {
        historyError = nil
        historyLoading = true
        do {
            let history = try await APIClient.shared.listChatSessions()
            guard !Task.isCancelled else { return }
            sessions = history
        } catch {
            guard !Task.isCancelled else { return }
            historyError = error.localizedDescription
        }
        historyLoading = false
    }

    /// Only an explicit selection should restore messages from disk.
    private func loadSession(_ session: ChatSession) {
        showSessionList = false
        let token = beginNewConversation()
        isInitializing = true
        Task {
            do {
                let detail = try await APIClient.shared.getChatSession(id: session.id)
                await MainActor.run {
                    guard token == conversationToken else { return }
                    sessionId = session.id
                    messages = Self.mapHistory(detail.messages)
                    isInitializing = false
                    inputFocused = true
                }
            } catch {
                guard token == conversationToken else { return }
                isInitializing = false
                chatError = error.localizedDescription
            }
        }
    }

    private func startNewSession() {
        showSessionList = false
        _ = beginNewConversation()
    }

    @discardableResult
    private func beginNewConversation() -> UUID {
        conversationToken = UUID()
        chatError = nil
        inputFocused = true
        sessionId = nil
        messages = []
        input = ""
        isInitializing = false
        isLoading = false
        liveActivities = []
        return conversationToken
    }

    /// Rebuilds the chat flow from persisted messages: intermediate assistant tool_calls and
    /// their tool results are folded into ToolActivity rows attached to the next assistant
    /// text bubble, instead of showing up as raw JSON bubbles. Assistant messages that carry
    /// BOTH text and tool_calls ("我先看看…", then tools) render their text as its own bubble.
    static func mapHistory(_ serverMessages: [ServerChatMessage]) -> [ChatMessage] {
        var result: [ChatMessage] = []
        var pending: [ToolActivity] = []
        var pendingIndexByCallId: [String: Int] = [:]

        for msg in serverMessages {
            if msg.role == "assistant", let calls = msg.toolCalls, !calls.isEmpty {
                if !msg.content.isEmpty {
                    // Mid-reply text: flush the previous segment's activities into its bubble.
                    result.append(ChatMessage(role: msg.role, content: msg.content, toolActivities: pending))
                    pending.removeAll()
                    pendingIndexByCallId.removeAll()
                }
                for call in calls {
                    var activity = ToolActivity(name: call.function.name, argsSummary: summarizeArgsJSON(call.function.arguments))
                    activity.isRunning = false
                    pendingIndexByCallId[call.id] = pending.count
                    pending.append(activity)
                }
            } else if msg.role == "tool" {
                if let callId = msg.toolCallId, let idx = pendingIndexByCallId[callId] {
                    pending[idx].resultPreview = String(msg.content.prefix(400))
                }
            } else if msg.role == "assistant", !pending.isEmpty {
                result.append(ChatMessage(role: msg.role, content: msg.content, toolActivities: pending))
                pending.removeAll()
                pendingIndexByCallId.removeAll()
            } else {
                result.append(ChatMessage(role: msg.role, content: msg.content))
            }
        }
        return result
    }

    private static func summarizeArgsJSON(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              !obj.isEmpty else { return nil }
        let parts = obj.prefix(2).map { "\($0.key)=\(String(describing: $0.value))" }
        let joined = parts.joined(separator: ", ")
        return joined.count > 80 ? String(joined.prefix(80)) + "…" : joined
    }

    private func deleteSession(_ session: ChatSession) {
        Task {
            do {
                try await APIClient.shared.deleteChatSession(id: session.id)
                await MainActor.run {
                    sessions.removeAll { $0.id == session.id }
                    if session.id == sessionId { beginNewConversation() }
                }
            } catch {
                historyError = error.localizedDescription
            }
        }
    }

    private func send(_ preset: String? = nil) {
        let text = (preset ?? input).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !isInitializing, !isLoading else { return }

        if let configured = llmConfigured, !configured {
            showLLMNotConfiguredAlert = true
            return
        }

        let userMsg = ChatMessage(role: "user", content: text)
        messages.append(userMsg)
        input = ""
        isLoading = true
        liveActivities = []
        let requestToken = conversationToken

        Task {
            do {
                if sessionId == nil {
                    let session = try await APIClient.shared.createChatSession()
                    guard requestToken == conversationToken else { return }
                    sessionId = session.id
                }
                guard requestToken == conversationToken, let sid = sessionId else { return }
                let stream = await APIClient.shared.streamSessionMessage(sessionId: sid, message: text)
                var gotFinalMessage = false
                for try await event in stream {
                    guard requestToken == conversationToken else { return }
                    switch event {
                    case .toolStart(let name, let argsSummary):
                        liveActivities.append(ToolActivity(name: name, argsSummary: argsSummary))
                    case .toolEnd(let name, let durationMs, let preview):
                        if let idx = liveActivities.lastIndex(where: { $0.name == name && $0.isRunning }) {
                            liveActivities[idx].isRunning = false
                            liveActivities[idx].durationMs = durationMs
                            liveActivities[idx].resultPreview = preview
                        }
                    case .intermediate(let content):
                        // Mid-reply: bubble up the text with the tools run so far,
                        // then keep collecting activities for the next segment.
                        for i in liveActivities.indices { liveActivities[i].isRunning = false }
                        messages.append(ChatMessage(role: "assistant", content: content, toolActivities: liveActivities))
                        liveActivities = []
                    case .message(let response):
                        gotFinalMessage = true
                        for i in liveActivities.indices { liveActivities[i].isRunning = false }
                        messages.append(ChatMessage(role: response.role, content: response.content, toolActivities: liveActivities))
                        liveActivities = []
                        isLoading = false
                    case .failure(let message):
                        throw APIError.serverMessage(statusCode: 500, message: message)
                    }
                }
                guard requestToken == conversationToken else { return }
                if !gotFinalMessage && isLoading {
                    isLoading = false
                    liveActivities = []
                    messages.append(ChatMessage(role: "assistant", content: L("连接中断，未收到完整回复", "Connection lost before the reply completed")))
                }
            } catch {
                guard requestToken == conversationToken else { return }
                messages.append(ChatMessage(role: "assistant", content: L("抱歉，出了点问题：", "Sorry, something went wrong: ") + error.localizedDescription))
                liveActivities = []
                isLoading = false
            }
        }
    }

    // MARK: - Supplement progress

    @ViewBuilder
    private func supplementBanner(_ supp: NewLoreSupplementProgress) -> some View {
        HStack(spacing: DG.sp8) {
            if supp.isRunning {
                ProgressView()
                    .controlSize(.small)
            } else if supp.phase == "done" {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.success)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.danger)
            }

            VStack(alignment: .leading, spacing: 2) {
                if supp.isRunning {
                    Text(L("新知补充", "NewLore Update") + " · \(supp.currentLabel)")
                        .font(.caption)
                        .foregroundStyle(Color.ink)
                    Text("\(supp.doneCount)/\(supp.modules.count)")
                        .font(.caption2)
                        .foregroundStyle(Color.inkTertiary)
                } else if supp.phase == "done" {
                    Text(L("新知补充完成", "NewLore Update Complete"))
                        .font(.caption)
                        .foregroundStyle(Color.success)
                    if !supp.failedModules.isEmpty {
                        let failed = supp.failedModules.map { $0.label }.joined(separator: "、")
                        Text(L("失败：\(failed)", "Failed: \(failed)"))
                            .font(.caption2)
                            .foregroundStyle(Color.danger)
                            .lineLimit(2)
                        if let detail = supp.failedModules.compactMap({ $0.error }).first {
                            Text(detail)
                                .font(.caption2)
                                .foregroundStyle(Color.inkTertiary)
                                .lineLimit(2)
                        }
                    }
                } else {
                    Text(L("新知补充出错", "NewLore Update Error"))
                        .font(.caption)
                        .foregroundStyle(Color.danger)
                    if let err = supp.error {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(Color.inkTertiary)
                            .lineLimit(2)
                    }
                }
            }

            Spacer()

            if supp.isRunning {
                Button {
                    Task { try? await APIClient.shared.abortNewLore() }
                } label: {
                    Image(systemName: "stop.circle")
                        .font(.caption)
                        .foregroundStyle(Color.inkTertiary)
                }
                .buttonStyle(.plain)
                .help(L("打断", "Abort"))
            } else if supp.phase == "failed" || !supp.failedModules.isEmpty {
                Button(L("重试", "Retry")) {
                    Task { try? await APIClient.shared.triggerNewLore(date: supp.date) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, DG.sp4)
        .background(supp.phase == "failed" ? Color.danger.opacity(0.05) : Color.canvasSecondary)
    }

    private func startSupplementPolling(token: UUID) {
        stopSupplementPolling()
        supplementTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { _ in
            Task { @MainActor in
                guard token == panelToken else { return }
                do {
                    let status = try await APIClient.shared.getNewLoreStatus()
                    guard token == panelToken else { return }
                    if let supp = status.supplement {
                        if supp.isRunning && supplement == nil {
                            supplement = supp
                        } else if supp.isRunning {
                            supplement = supp
                        } else if !supp.isRunning && supplement != nil {
                            supplement = supp
                            supplementDoneFlash = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                                supplementDoneFlash = false
                                supplement = nil
                            }
                        }
                    }
                    // An idle server keeps the last report. Never replay it into a new chat.
                    if let report = status.studyReport {
                        if report.isRunning {
                            if studyConversation == nil { studyConversation = conversationToken }
                        } else if let owner = studyConversation {
                            studyConversation = nil
                            if report.phase == "done", report.noteId != nil {
                                NotificationCenter.default.post(name: .noteCreated, object: nil)
                                if owner == conversationToken {
                                    messages.append(ChatMessage(role: "assistant", content:
                                        L("学习报告已生成并保存到往事：", "Study report saved: ") + (report.title ?? "")))
                                }
                            } else if report.phase == "failed", owner == conversationToken {
                                messages.append(ChatMessage(role: "assistant", content:
                                    L("学习报告生成失败：", "Study report failed: ") + (report.error ?? "")))
                            }
                        }
                    }
                } catch {}
            }
        }
    }

    private func stopSupplementPolling() {
        supplementTimer?.invalidate()
        supplementTimer = nil
    }
}

private struct SessionListPopover: View {
    let sessions: [ChatSession]
    let loading: Bool
    let error: String?
    let currentSessionId: String?
    let onSelect: (ChatSession) -> Void
    let onNew: () -> Void
    let onDelete: (ChatSession) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onNew) {
                Label(L("新对话", "New Chat"), systemImage: "plus")
            }
            .buttonStyle(.plain)
            .padding(10)

            Divider()

            if loading {
                ProgressView().controlSize(.small).padding()
            } else if let error {
                Text(error).font(.caption).foregroundStyle(Color.inkSecondary).padding()
            } else if sessions.isEmpty {
                Text(L("暂无历史对话", "No chat history"))
                    .font(.caption)
                    .foregroundStyle(Color.inkTertiary)
                    .padding()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(sessions) { session in
                            HStack(spacing: 8) {
                                Button { onSelect(session) } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(session.title ?? L("未命名对话", "Untitled Chat"))
                                                .font(.subheadline)
                                                .lineLimit(1)
                                            Text(session.updatedAt, style: .relative)
                                                .font(.caption2)
                                                .foregroundStyle(Color.inkTertiary)
                                        }

                                        Spacer()

                                        if session.id == currentSessionId {
                                            Image(systemName: "checkmark")
                                                .font(.caption)
                                                .foregroundStyle(Color.accent)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Button { onDelete(session) } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.red.opacity(0.7))
                                }
                                .buttonStyle(.plain)
                                .help(L("删除历史对话", "Delete chat history"))
                                .accessibilityLabel(L("删除历史对话", "Delete chat history"))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(session.id == currentSessionId ? Color.canvasSecondary : .clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: 300)
            }
        }
        .frame(width: 260)
    }
}

private struct ChatBubble: View, Equatable {
    let message: ChatMessage
    var onLearnArtAnalyze: ((String) -> Void)? = nil

    // Equality on message only (the closure is never comparable). Combined with
    // .equatable() in the ForEach this skips body re-eval — and the synchronous
    // markdown parse below — for unchanged bubbles while SSE events stream in.
    nonisolated static func == (lhs: ChatBubble, rhs: ChatBubble) -> Bool {
        lhs.message == rhs.message
    }

    var isUser: Bool { message.role == "user" }

    private func extractURLs(from text: String) -> [String] {
        let pattern = #"https?://[^\s<>"')\]]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range, in: text) else { return nil }
            return String(text[r])
        }
    }

    @ViewBuilder
    private var messageContextMenu: some View {
        let urls = extractURLs(from: message.content)
        ForEach(urls, id: \.self) { url in
            Button {
                onLearnArtAnalyze?(url)
            } label: {
                Label(L("用 learn-art 深入分析", "Analyze with learn-art"), systemImage: "book.fill")
            }
        }
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message.content, forType: .string)
        } label: {
            Label(L("复制", "Copy"), systemImage: "doc.on.doc")
        }
    }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 60) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                if !isUser {
                    HStack(spacing: 4) {
                        Image("NottyAvatar")
                            .resizable()
                            .frame(width: 16, height: 16)
                            .clipShape(Circle())
                        Text(L("闹闹", "Notty"))
                            .font(.caption2)
                    }
                    .foregroundStyle(Color.inkTertiary)
                }

                if !message.toolActivities.isEmpty {
                    ForEach(message.toolActivities) { activity in
                        ToolActivityRow(activity: activity)
                    }
                }

                if isUser {
                    Text(message.content)
                        .font(.body)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accent)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: DG.r16))
                        .contextMenu { messageContextMenu }
                } else if !message.content.isEmpty {
                    Text(markdownAttributed(message.content))
                        .font(.body)
                        .textSelection(.enabled)
                        .padding(.horizontal, DG.sp12)
                        .padding(.vertical, DG.sp8)
                        .background(Color.canvasSecondary)
                        .foregroundStyle(Color.ink)
                        .clipShape(RoundedRectangle(cornerRadius: DG.r16))
                        .contextMenu { messageContextMenu }
                }
            }

            if !isUser { Spacer(minLength: 60) }
        }
    }

    private func markdownAttributed(_ text: String) -> AttributedString {
        // AttributedString markdown parsing is slow on large/pathological input
        // (heavy inline markers) and runs synchronously on the main thread —
        // skip it for huge payloads so one bad message can't beachball the app.
        guard text.count < 8_000 else { return AttributedString(text) }
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attr = try? AttributedString(markdown: text, options: opts) {
            return attr
        }
        return AttributedString(text)
    }
}
