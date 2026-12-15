import SwiftUI
#if os(macOS)
import AppKit
#endif

#if os(macOS)
/// macOS main shell: NavigationSplitView with three panes.
///   - sidebar: MainSidebar (notes list with search/filter)
///   - center : NoteDetailView, TrashView, NewLore views, or empty placeholder
///   - inspector: collapsible Notty drawer
struct MainSplitView: View {
    @EnvironmentObject var localSession: LocalSessionService

    @State private var selection: SidebarSelection = .farView
    @State private var notes: [Note] = []
    @State private var newloreReports: [NewLoreReportMeta] = []
    @State private var reportRevision = 0

    // Right drawer
    @State private var drawerVisible = false
    @State private var drawerWidth: CGFloat = {
        let stored = UserDefaults.standard.object(forKey: "nottyDrawerWidth") as? CGFloat
        return stored ?? 360
    }()
    @State private var isHoveringDivider: Bool = false
    @State private var isDraggingDrawer: Bool = false
    @State private var dragStartWidth: CGFloat = 360
    private var showsResizeCursor: Bool { isHoveringDivider || isDraggingDrawer }
    @State private var showMCPInstall = false
    @State private var showCreateNote = false
    @State private var searchQuery = ""
    @State private var searchType: ContentType?
    @State private var listRevision = 0
    @State private var newloreRunStatus: NewLoreRunStatus?
    @State private var newlorePollTimer: Timer?
    @State private var newloreJustFinished = false
    @State private var mainError: String?
    @State private var isLoadingNotes = false
    @State private var notesError: String?
    @State private var hasMoreNotes = true
    @State private var isLoadingMoreNotes = false
    @State private var nextNotesCursor: String?
    private let notePageSize = 50

    var body: some View {
        NavigationSplitView {
            MainSidebar(
                selection: $selection,
                notes: $notes,
                newloreReports: $newloreReports,
                onCreateNote: { showCreateNote = true },
                onRefresh: {
                    reportRevision += 1
                    await refreshNotes()
                    await loadNewLoreReports()
                },
                onDeleteNote: deleteNote,
                onSearch: { query, type in
                    searchQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    searchType = type
                    await refreshNotes()
                },
                onLoadMore: { await loadMoreNotes() },
                hasMoreNotes: hasMoreNotes,
                isLoadingMore: isLoadingMoreNotes,
                isLoadingNotes: isLoadingNotes,
                notesError: notesError,
                onRetrySearch: { await refreshNotes() },
                onShowTrash: { selection = .trash },
                onShowConfig: { selection = .newloreConfig },
                onDeleteNewLoreReport: { date in Task { await deleteNewLoreReport(date) } }
            )
            .frame(minWidth: 240)
        } detail: {
            GeometryReader { area in
                let compact = area.size.width < 720
                let maximum = min(640, max(0, area.size.width - (compact ? 6 : 426)))
                let width = min(max(drawerWidth, 300), maximum)
                centerPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.trailing, drawerVisible && !compact ? width + 6 : 0)
                    .overlay(alignment: .trailing) {
                        if drawerVisible {
                            HStack(spacing: 0) {
                                drawerDivider(width: width, maximum: maximum)
                                drawer.frame(width: width)
                            }
                            .background(Color.canvas)
                        }
                    }
            }
        }
        .toolbar { toolbarContent }
        .task { await initialLoad() }
        .task(id: pendingIDs) { await pollPendingNotes() }
        .onChange(of: selection) { _, newSelection in handleSelectionChange(newSelection) }
        .onReceive(NotificationCenter.default.publisher(for: .noteCreated)) { _ in
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                await refreshNotes()
            }
        }
        .sheet(isPresented: $showMCPInstall) {
            MCPInstallView()
                .environmentObject(localSession)
        }
        .sheet(isPresented: $showCreateNote) {
            CaptureView(onDismiss: { showCreateNote = false })
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                drawerVisible.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: drawerVisible ? "bubble.left.fill" : "bubble.left")
                    Text(L("闹闹", "Notty"))
                }
            }
            .keyboardShortcut("j", modifiers: [.command, .shift])
            .accessibilityLabel(drawerVisible ? L("收起闹闹", "Hide Notty") : L("打开闹闹", "Open Notty"))
            .help(drawerVisible ? L("收起闹闹", "Hide Notty") : L("打开闹闹，开始新对话", "Open Notty in a new chat"))
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showMCPInstall = true } label: {
                Image(systemName: "puzzlepiece.extension")
            }
            .help(L("MCP 一键安装", "MCP Quick Install"))
        }
    }

    // MARK: - Center pane

    @ViewBuilder
    private var centerPane: some View {
        VStack(spacing: 0) {
            if let mainError {
                InlineErrorBanner(message: mainError, retryTitle: L("重试", "Retry")) {
                    self.mainError = nil
                    Task { await initialLoad() }
                }
            }
            if showsNewLoreBanner {
                newloreProgressBanner
            }
            centerContent
        }
    }

    private var showsNewLoreBanner: Bool {
        switch selection {
        case .newloreReports, .newloreReport, .newloreConfig: return true
        default: return false
        }
    }

    @State private var newloreHadError = false
    @State private var newloreLastError: String?

    @ViewBuilder
    private var newloreProgressBanner: some View {
        let isRunning = newloreRunStatus?.isRunning == true
        if isRunning || newloreJustFinished || newloreHadError {
            VStack(spacing: 0) {
                HStack(spacing: DG.sp8) {
                    if isRunning {
                        ProgressView()
                            .controlSize(.small)

                        let supplement = newloreRunStatus?.supplement
                        let moduleLabel = moduleDisplayName(supplement?.currentLabel)
                        let doneCount = supplement?.doneCount ?? 0
                        let totalCount = supplement?.modules.count ?? 0
                        let progressText = totalCount > 0
                            ? L("正在运行 \(moduleLabel)… (\(doneCount)/\(totalCount))",
                               "Running \(moduleLabel)… (\(doneCount)/\(totalCount))")
                            : (newloreRunStatus?.recentLog ?? L("正在运行 \(moduleLabel)…", "Running \(moduleLabel)…"))

                        Text(progressText)
                            .font(.caption)
                            .foregroundStyle(Color.inkSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button(L("打断", "Abort")) { Task { await abortNewLore() } }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(Color.danger)
                    } else if newloreJustFinished {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.success)
                        Text(L("新知补充完成", "NewLore Update Complete"))
                            .font(.caption)
                            .foregroundStyle(Color.inkSecondary)
                        Spacer()
                    } else if newloreHadError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.danger)
                        Text(newloreLastError ?? L("运行出错", "Error"))
                            .font(.caption)
                            .foregroundStyle(Color.inkSecondary)
                            .lineLimit(2)
                        Spacer()
                        Button(L("续跑", "Resume")) { Task { await triggerNewLore() } }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, DG.sp16)
                .padding(.vertical, DG.sp8)
                .background(newloreHadError ? Color.danger.opacity(0.05) : Color.canvasSecondary)

                if newloreHadError, let logs = newloreRunStatus?.recentLogs, !logs.isEmpty {
                    Text(logs.suffix(2).joined(separator: "\n"))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.danger)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DG.sp16)
                        .padding(.bottom, DG.sp4)
                        .background(Color.danger.opacity(0.05))
                }

                // Progress bar
                if isRunning, let supplement = newloreRunStatus?.supplement, !supplement.modules.isEmpty {
                    let doneCount = supplement.doneCount
                    let totalCount = supplement.modules.count
                    let progress = totalCount > 0 ? Double(doneCount) / Double(totalCount) : 0
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(Color.accent)
                        .padding(.horizontal, DG.sp16)
                        .padding(.bottom, DG.sp4)
                }

                if isRunning, let logs = newloreRunStatus?.recentLogs, !logs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DG.sp12) {
                            ForEach(Array(logs.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(line.contains("失败") || line.contains("error") ? Color.danger : Color.inkTertiary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, DG.sp16)
                        .padding(.bottom, DG.sp4)
                    }
                    .frame(height: 20)
                }
                Divider()
            }
        }
    }

    /// Translates server-side Chinese module labels to English when needed.
    private func moduleDisplayName(_ label: String?) -> String {
        guard let label else { return L("准备中", "Preparing") }
        let lang = UserDefaults.standard.string(forKey: "appLanguage") ?? "zh"
        guard lang == "en" else { return label }
        switch label {
        case "合并日报": return "Merging Report"
        case "准备中": return "Preparing"
        case "ArXiv": return "ArXiv"
        case "GitHub": return "GitHub"
        case "博客": return "Blog"
        case "会议论文": return "Conference Papers"
        case "微信公众号": return "WeChat"
        case "官方文档": return "Official Docs"
        default: return label
        }
    }

    @ViewBuilder
    private var centerContent: some View {
        switch selection {
        case .note(let id):
            NoteDetailView(noteId: id, initialNote: notes.first { $0.id == id })
                .id(id) // Isolate pending saves and transient editor state by note.
        case .trash:
            TrashView()
        case .newloreReports:
            VStack(spacing: DG.sp12) {
                Image(systemName: "globe")
                    .font(.system(size: 42))
                    .foregroundStyle(Color.inkTertiary)
                Text(L("新知", "NewLore"))
                    .font(.headline)
                    .foregroundStyle(Color.inkSecondary)
                Text(L("从左侧选择一份日报查看", "Select a report from the left to view"))
                    .font(.subheadline)
                    .foregroundStyle(Color.inkTertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .newloreReport(let date):
            NewLoreReader(date: date, revision: reportRevision) {
                selection = .newloreReports
            }
            .id(date)
        case .newloreConfig:
            UnifiedSettingsView()
        case .farView:
            FarViewView()
        case .empty:
            emptyPlaceholder(L("从左侧选择笔记", "Select a note from the left"))
        }
    }

    private func emptyPlaceholder(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.text")
                .font(.system(size: 42))
                .foregroundStyle(Color.inkTertiary)
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Right drawer (Notty)

    /// Clamp the visible width without overwriting the preference on narrow screens.
    private func drawerDivider(width: CGFloat, maximum: CGFloat) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 6)
            .overlay(Rectangle().fill(Color.hairline).frame(width: 1))
            .contentShape(Rectangle())
            .onHover { isHoveringDivider = $0 }
            .onChange(of: showsResizeCursor) { _, show in
                (show ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
            }
            .onDisappear {
                if showsResizeCursor { NSCursor.arrow.set() }
                isHoveringDivider = false
                isDraggingDrawer = false
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    if !isDraggingDrawer {
                        isDraggingDrawer = true
                        dragStartWidth = width
                    }
                    drawerWidth = min(max(dragStartWidth - value.translation.width, 300), maximum)
                }
                .onEnded { _ in
                    isDraggingDrawer = false
                    if maximum >= 300 { UserDefaults.standard.set(drawerWidth, forKey: "nottyDrawerWidth") }
                })
    }

    @ViewBuilder
    private var drawer: some View {
        NottyView(onClose: { drawerVisible = false })
    }

    // MARK: - Selection handling

    private func handleSelectionChange(_ newSelection: SidebarSelection) {
        // No writer state to flush anymore — selection switches are immediate.
    }

    // MARK: - Initial load + refresh

    private func initialLoad() async {
        await seedExampleContent()
        async let n: () = refreshNotes()
        async let a: () = loadNewLoreReports()
        _ = await (n, a)
        do {
            let status = try await APIClient.shared.getNewLoreStatus()
            newloreRunStatus = status
            if status.isRunning { startNewLorePolling() }
        } catch {}
    }

    /// Seed a note only for an empty store and persist the decision without probing user folders.
    private func seedExampleContent() async {
        let seedNoteCreatedKey = "seedExampleNoteCreated"
        guard !UserDefaults.standard.bool(forKey: seedNoteCreatedKey) else { return }

        do {
            let stats = try await APIClient.shared.getStats()
            if stats.totalNotes == 0 {
                _ = try await APIClient.shared.createNote(
                    CreateNoteRequest(content: "这是壹识的往事模块，用于收藏和管理你的笔记。\n\n你可以通过全局快捷键（默认 Cmd+Shift+O）、拖拽或浏览器扩展随手记录所见所闻，闹闹会自动为你打标、摘要和向量化。\n\n\"问渠那得清如许？为有源头活水来。\"")
                )
            }
            UserDefaults.standard.set(true, forKey: seedNoteCreatedKey)
        } catch {
            // Leave the flag unset so a transient local-server failure can retry next launch.
        }
    }

    private func loadNewLoreReports() async {
        do {
            newloreReports = try await APIClient.shared.listNewLoreReports()
        } catch {
            mainError = error.localizedDescription
        }
    }

    private func triggerNewLore() async {
        do {
            _ = try await APIClient.shared.triggerNewLore(date: nil)
            newloreJustFinished = false
            newloreHadError = false
            newloreLastError = nil
            startNewLorePolling()
        } catch {
            mainError = error.localizedDescription
        }
    }

    private func abortNewLore() async {
        do {
            _ = try await APIClient.shared.abortNewLore()
            newloreRunStatus = nil
            newloreJustFinished = false
            newloreHadError = false
            newloreLastError = nil
            stopNewLorePolling()
        } catch {
            mainError = error.localizedDescription
        }
    }

    private func startNewLorePolling() {
        stopNewLorePolling()
        newlorePollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
            Task { @MainActor in
                do {
                    let status = try await APIClient.shared.getNewLoreStatus()
                    newloreRunStatus = status
                    if !status.isRunning {
                        stopNewLorePolling()
                        let logs = status.recentLogs
                        let hasError = logs.last?.contains("失败") == true
                            || logs.last?.contains("error") == true
                            || logs.last?.contains("Error") == true
                            || (status.recentLog?.contains("失败") == true)
                        if hasError {
                            newloreHadError = true
                            newloreLastError = status.recentLog ?? logs.last
                        } else {
                            newloreJustFinished = true
                        }
                        let dateStr = newloreTodayString()
                        if !hasError, selection == .newloreReport(dateStr) { reportRevision += 1 }
                        _ = try? await APIClient.shared.summarizeNewLore(date: dateStr)
                        await loadNewLoreReports()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                            newloreJustFinished = false
                        }
                    }
                } catch {}
            }
        }
    }

    private func newloreTodayString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.timeZone = .current
        return f.string(from: Date())
    }

    private func stopNewLorePolling() {
        newlorePollTimer?.invalidate()
        newlorePollTimer = nil
    }

    /// Manual and post-save refreshes retain the last submitted search.
    private func refreshNotes() async {
        listRevision += 1
        let revision = listRevision
        isLoadingNotes = true
        isLoadingMoreNotes = false
        hasMoreNotes = false
        nextNotesCursor = nil
        notesError = nil
        defer {
            if revision == listRevision {
                isLoadingNotes = false
            }
        }

        do {
            if searchQuery.isEmpty {
                let page = try await APIClient.shared.listNotesPage(limit: notePageSize)
                guard revision == listRevision, !Task.isCancelled else { return }
                notes = page.notes
                nextNotesCursor = page.nextCursor
                hasMoreNotes = page.nextCursor != nil
                return
            }
            let results = try await APIClient.shared.searchNotes(query: searchQuery, contentType: searchType?.rawValue)
            guard revision == listRevision, !Task.isCancelled else { return }
            notes = results.map { r in
                Note(
                    id: r.id,
                    contentType: ContentType(rawValue: r.contentType) ?? .text,
                    title: r.title,
                    content: r.content,
                    sourceUrl: r.sourceUrl,
                    sourceApp: r.sourceApp,
                    author: r.author,
                    authorOrg: r.authorOrg,
                    aiSummary: r.aiSummary,
                    status: .active,
                    deletedAt: nil,
                    tags: nil,
                    createdAt: r.createdAt,
                    updatedAt: r.updatedAt
                )
            }
        } catch {
            guard revision == listRevision, !Task.isCancelled else { return }
            notesError = error.localizedDescription
        }
    }

    private var pendingIDs: [String] {
        notes.compactMap { $0.status == .pendingAi ? $0.id : nil }
    }

    /// Wait for each batch to finish before scheduling the next one.
    private func pollPendingNotes() async {
        let ids = pendingIDs
        guard !ids.isEmpty else { return }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(3))
                let revision = listRevision
                let updated = try await APIClient.shared.getNoteStatuses(ids: ids)
                guard !Task.isCancelled else { return }
                guard revision == listRevision else { continue }
                let byID = Dictionary(updated.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
                notes = notes.map { $0.status == .pendingAi ? (byID[$0.id] ?? $0) : $0 }
            } catch {
                if Task.isCancelled { return }
            }
        }
    }

    /// Discard pages belonging to an earlier search or refresh.
    private func loadMoreNotes() async {
        guard searchQuery.isEmpty, hasMoreNotes, !isLoadingMoreNotes, let cursor = nextNotesCursor else { return }
        let revision = listRevision
        isLoadingMoreNotes = true
        defer { if revision == listRevision { isLoadingMoreNotes = false } }
        do {
            let page = try await APIClient.shared.listNotesPage(limit: notePageSize, cursor: cursor)
            guard revision == listRevision, !Task.isCancelled else { return }
            notes = NotePagination.appending(page.notes, to: notes)
            nextNotesCursor = page.nextCursor
            hasMoreNotes = page.nextCursor != nil
        } catch {
            guard revision == listRevision, !Task.isCancelled else { return }
            mainError = error.localizedDescription
        }
    }

    // MARK: - Note actions

    private func deleteNote(_ note: Note) {
        Task {
            do {
                try await APIClient.shared.deleteNote(id: note.id)
                notes.removeAll { $0.id == note.id }
                if case .note(let id) = selection, id == note.id {
                    selection = .empty
                }
            } catch {
                mainError = error.localizedDescription
            }
        }
    }

    private func deleteNewLoreReport(_ date: String) async {
        do {
            _ = try await APIClient.shared.deleteNewLoreReport(date: date)
            newloreReports.removeAll { $0.date == date }
            if case .newloreReport(let d) = selection, d == date {
                selection = .newloreReports
            }
            await loadNewLoreReports()
        } catch {
            mainError = error.localizedDescription
        }
    }
}
#endif
