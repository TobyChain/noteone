import SwiftUI
#if os(macOS)
import AppKit
#endif

enum SidebarSelection: Hashable {
    case note(String)
    case trash
    case newloreReports
    case newloreReport(String)
    case newloreConfig
    case farView
    case empty
}

struct MainSidebar: View {
    @Binding var selection: SidebarSelection
    @Binding var notes: [Note]
    @Binding var newloreReports: [NewLoreReportMeta]

    var onCreateNote: () -> Void
    var onRefresh: () async -> Void
    var onDeleteNote: (Note) -> Void
    var onSearch: (String, ContentType?) async -> Void
    var onLoadMore: () async -> Void
    var hasMoreNotes: Bool
    var isLoadingMore: Bool
    var isLoadingNotes: Bool
    var notesError: String?
    var onRetrySearch: () async -> Void
    var onShowTrash: () -> Void
    var onShowConfig: () -> Void
    var onDeleteNewLoreReport: (String) -> Void

    @State private var searchText = ""
    @State private var filterType: ContentType?
    @State private var isNotesExpanded = true
    @State private var isNewLoreExpanded = true
    @State private var reportListHeight: CGFloat = 300
    @State private var collapsedDateGroups: Set<String> = ["本月", "更早"]
    @State private var collapsedSearchGroups: Set<String> = []
    @State private var collapsedNewLoreGroups: Set<String> = ["更早"]
    @State private var groupedNotes: [(String, [Note])] = []
    @State private var groupedNewLoreReports: [(String, [NewLoreReportMeta])] = []
    @State private var isNewLoreRunning = false
    @State private var newloreRunningStatus: String?
    @State private var newloreTimer: Timer?

    private var normalizedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Group on data changes, independently of edits to the search field.
    private func rebuildNewLoreGroups() {
        let cal = Calendar.current
        let now = Date()
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.timeZone = .current
        var groups: [String: [NewLoreReportMeta]] = [:]
        let order = ["今日", "昨日", "本月", "更早"]

        for r in newloreReports {
            guard let d = f.date(from: r.date) else { continue }
            let key: String
            if cal.isDateInToday(d) { key = "今日" }
            else if cal.isDateInYesterday(d) { key = "昨日" }
            else if let monthAgo = cal.date(byAdding: .month, value: -1, to: now), d >= monthAgo { key = "本月" }
            else { key = "更早" }
            groups[key, default: []].append(r)
        }
        groupedNewLoreReports = order.compactMap { key in
            guard let rs = groups[key], !rs.isEmpty else { return nil }
            return (key, rs)
        }
    }

    /// Recompute groups when content, filter or calendar day changes.
    private func rebuildNoteGroups() {
        let calendar = Calendar.current
        let now = Date()
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now)
        let monthAgo = calendar.date(byAdding: .month, value: -1, to: now)
        let visibleNotes = filterType.map { type in notes.filter { $0.contentType == type } } ?? notes
        var groups: [String: [Note]] = [:]
        let order = ["今日", "昨日", "本周", "本月", "更早"]

        for note in visibleNotes {
            let key: String
            if calendar.isDateInToday(note.createdAt) {
                key = "今日"
            } else if calendar.isDateInYesterday(note.createdAt) {
                key = "昨日"
            } else if let weekAgo, note.createdAt >= weekAgo {
                key = "本周"
            } else if let monthAgo, note.createdAt >= monthAgo {
                key = "本月"
            } else {
                key = "更早"
            }
            groups[key, default: []].append(note)
        }
        groupedNotes = order.compactMap { key in
            guard let notes = groups[key], !notes.isEmpty else { return nil }
            return (key, notes)
        }
    }

    @ViewBuilder
    private var oldEchoSection: some View {
        moduleHeader(
            title: L("往事", "OldEcho"),
            icon: "note.text",
            isExpanded: $isNotesExpanded,
            action: { selection = groupedNotes.first?.1.first.map { .note($0.id) } ?? .empty }
        ) {
            Button(action: onCreateNote) { Image(systemName: "plus.circle") }
                .buttonStyle(.plain)
                .help(L("新建笔记", "New Note"))
            Menu {
                Button { filterType = nil } label: {
                    if filterType == nil { Label(L("全部类型", "All Types"), systemImage: "checkmark") }
                    else { Text(L("全部类型", "All Types")) }
                }
                Divider()
                ForEach(ContentType.allCases, id: \.rawValue) { type in
                    Button { filterType = type } label: {
                        if filterType == type { Label(type.displayName, systemImage: "checkmark") }
                        else { Text(type.displayName) }
                    }
                }
            } label: {
                Image(systemName: filterType == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L("按类型筛选", "Filter by Type"))
            Button(action: { Task { await onRefresh() } }) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain)
                .help(L("刷新笔记列表", "Refresh Notes"))
        }

        if isNotesExpanded {
            if let notesError {
                ErrorStateView(
                    message: notesError,
                    retryTitle: normalizedSearchText.isEmpty
                        ? L("重试", "Retry")
                        : L("重试搜索", "Retry Search"),
                    retry: { Task { await onRetrySearch() } }
                )
            } else if isLoadingNotes && (notes.isEmpty || !normalizedSearchText.isEmpty) {
                VStack(spacing: DG.sp8) {
                    ProgressView().controlSize(.small)
                    Text(normalizedSearchText.isEmpty
                         ? L("正在加载笔记…", "Loading notes…")
                         : L("正在搜索…", "Searching…"))
                        .font(.caption)
                        .foregroundStyle(Color.inkSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 100)
            } else if !normalizedSearchText.isEmpty && groupedNotes.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: L("没有找到笔记", "No Notes Found"),
                    subtitle: L("尝试修改搜索词或筛选条件。", "Try another search or filter."),
                    actionTitle: L("清空搜索", "Clear Search"),
                    action: { searchText = "" }
                )
            } else if groupedNotes.isEmpty {
                EmptyStateView(
                    icon: filterType == nil ? "note.text" : "line.3.horizontal.decrease.circle",
                    title: filterType == nil ? L("还没有笔记", "No Notes Yet") : L("没有匹配的笔记", "No Matching Notes"),
                    subtitle: filterType == nil
                        ? L("使用全局快捷键或拖拽内容到窗口来捕获第一条笔记。", "Use the global hotkey or drag content to your first note.")
                        : L("尝试切换类型筛选。", "Try another type filter."),
                    actionTitle: filterType == nil ? L("记一条", "Capture") : L("清除筛选", "Clear Filter"),
                    action: filterType == nil ? onCreateNote : { filterType = nil }
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groupedNotes, id: \.0) { title, sectionNotes in
                            dateGroupHeader(title, count: sectionNotes.count)
                            if !activeCollapsedGroups.wrappedValue.contains(title) {
                                ForEach(sectionNotes) { note in
                                    Button { selection = .note(note.id) } label: {
                                        NoteRowView(note: note, query: normalizedSearchText)
                                            .padding(.horizontal, DG.sp8)
                                            .padding(.vertical, 2)
                                            .background(selection == .note(note.id) ? Color.accent.opacity(0.1) : Color.clear)
                                            .cornerRadius(DG.r6)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button(role: .destructive) { onDeleteNote(note) } label: {
                                            Label(L("移到垃圾箱", "Move to Trash"), systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                        if hasMoreNotes && normalizedSearchText.isEmpty {
                            HStack {
                                Spacer()
                                if isLoadingMore { ProgressView().controlSize(.small) }
                                else { Text(L("加载更多", "Load More")).font(.caption2).foregroundStyle(.secondary) }
                                Spacer()
                            }
                            .padding(.vertical, DG.sp8)
                            .onAppear { Task { await onLoadMore() } }
                        }
                    }
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button { selection = .farView } label: {
                Label(L("高见", "FarView"), systemImage: "chart.line.uptrend.xyaxis")
                    .font(.subheadline.bold())
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DG.sp12)
                    .padding(.vertical, DG.sp8)
                    .background(selection == .farView ? Color.accent.opacity(0.1) : Color.canvasSecondary.opacity(0.5))
            }
            .buttonStyle(.plain)

            Divider()

            // 新知
            HStack(spacing: 0) {
                Button { withAnimation { isNewLoreExpanded.toggle() } } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .rotationEffect(.degrees(isNewLoreExpanded ? 90 : 0))
                        .foregroundStyle(Color.inkTertiary)
                        .padding(.trailing, DG.sp4)
                }
                .buttonStyle(.plain)
                Button { selection = .newloreReports } label: {
                    HStack {
                    Label(L("新知", "NewLore"), systemImage: "globe")
                        .font(.subheadline.bold())
                        .foregroundStyle(Color.ink)
                    Spacer()
                    if isNewLoreRunning {
                        ProgressView()
                            .controlSize(.small)
                    }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, DG.sp12)
            .padding(.vertical, DG.sp8)
            .background(selection == .newloreReports ? Color.accent.opacity(0.1) : Color.canvasSecondary.opacity(0.5))

            if isNewLoreRunning, let status = newloreRunningStatus {
                Text(status)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.inkTertiary)
                    .lineLimit(2)
                    .padding(.horizontal, DG.sp16)
                    .padding(.bottom, DG.sp4)
            }

            if isNewLoreExpanded && !groupedNewLoreReports.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groupedNewLoreReports, id: \.0) { (title, reports) in
                            let isCollapsed = collapsedNewLoreGroups.contains(title)
                            Button {
                                withAnimation {
                                    if isCollapsed {
                                        collapsedNewLoreGroups.remove(title)
                                    } else {
                                        collapsedNewLoreGroups.insert(title)
                                    }
                                }
                            } label: {
                                HStack(spacing: DG.sp4) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8))
                                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                                    Text(LDateGroup(title))
                                        .font(.caption2)
                                    if isCollapsed {
                                        Text("\(reports.count)")
                                            .font(.system(size: 9))
                                            .foregroundStyle(Color.inkTertiary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, DG.sp12)
                                .padding(.top, DG.sp4)
                                .padding(.bottom, 2)
                            }
                            .buttonStyle(.plain)

                            if !isCollapsed {
                                ForEach(reports) { report in
                                    NewLoreReportRow(
                                        report: report,
                                        isSelected: {
                                            if case .newloreReport(let d) = selection { return d == report.date }
                                            return false
                                        }(),
                                        onTap: { selection = .newloreReport(report.date) },
                                        onDelete: { onDeleteNewLoreReport(report.date) }
                                    )
                                }
                            }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        reportListHeight = height
                    }
                }
                .frame(maxHeight: isNotesExpanded ? min(300, reportListHeight) : .infinity)
            }

            Divider()

            oldEchoSection
        }
        .background(Color.canvas)
        .onAppear {
            rebuildNoteGroups()
            rebuildNewLoreGroups()
            startNewLorePolling()
        }
        .onChange(of: normalizedSearchText) { _, text in
            collapsedSearchGroups.removeAll()
            if !text.isEmpty { isNotesExpanded = true }
        }
        .onChange(of: notes) { _, _ in rebuildNoteGroups() }
        .onChange(of: filterType) { _, _ in rebuildNoteGroups() }
        .onChange(of: newloreReports) { _, _ in rebuildNewLoreGroups() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            rebuildNoteGroups()
            rebuildNewLoreGroups()
        }
        .modifier(OldEchoSearchModifier(
            isEnabled: isOldEchoSelection,
            searchText: $searchText,
            filterType: $filterType,
            onSearch: onSearch
        ))
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 0) {
                Button(action: onShowTrash) {
                    Label(L("垃圾箱", "Trash"), systemImage: "trash")
                        .font(.subheadline)
                        .foregroundStyle(Color.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider().frame(height: 20)

                Button(action: onShowConfig) {
                    Label(L("设置", "Settings"), systemImage: "gearshape")
                        .font(.subheadline)
                        .foregroundStyle(Color.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color.canvasSecondary)
        }
    }

    private var isOldEchoSelection: Bool {
        if case .note = selection { return true }
        return selection == .empty
    }

    // MARK: - Module Header

    @ViewBuilder
    private func moduleHeader(title: String, icon: String, isExpanded: Binding<Bool>, action: @escaping () -> Void, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 0) {
            Button { withAnimation { isExpanded.wrappedValue.toggle() } } label: {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .foregroundStyle(Color.inkTertiary)
                    .padding(.trailing, DG.sp4)
            }
            .buttonStyle(.plain)
            Button(action: action) {
                HStack {
                    Label(title, systemImage: icon)
                        .font(.subheadline.bold())
                        .foregroundStyle(Color.ink)
                    Spacer(minLength: DG.sp8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            trailing()
        }
        .padding(.horizontal, DG.sp12)
        .padding(.vertical, DG.sp8)
        .background(Color.canvasSecondary.opacity(0.5))
    }

    // MARK: - Date Group Header

    private var activeCollapsedGroups: Binding<Set<String>> {
        normalizedSearchText.isEmpty ? $collapsedDateGroups : $collapsedSearchGroups
    }

    @ViewBuilder
    private func dateGroupHeader(_ title: String, count: Int) -> some View {
        let isCollapsed = activeCollapsedGroups.wrappedValue.contains(title)
        Button {
            withAnimation {
                if isCollapsed {
                    activeCollapsedGroups.wrappedValue.remove(title)
                } else {
                    activeCollapsedGroups.wrappedValue.insert(title)
                }
            }
        } label: {
            HStack(spacing: DG.sp4) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                Text(LDateGroup(title))
                    .font(.caption2)
                if isCollapsed {
                    Text("\(count)")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.inkTertiary)
                }
                Spacer()
            }
            .padding(.horizontal, DG.sp12)
            .padding(.top, DG.sp4)
            .padding(.bottom, 2)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func startNewLorePolling() {
        stopNewLorePolling()
        newloreTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { _ in
            Task { @MainActor in
                do {
                    let status = try await APIClient.shared.getNewLoreStatus()
                    isNewLoreRunning = status.isRunning
                    newloreRunningStatus = status.recentLog ?? (status.isRunning ? L("运行中…", "Running…") : nil)
                    if !status.isRunning {
                        newloreRunningStatus = nil
                        await onRefresh()
                    }
                } catch {}
            }
        }
    }

    private func stopNewLorePolling() {
        newloreTimer?.invalidate()
        newloreTimer = nil
    }
}

private struct OldEchoSearchModifier: ViewModifier {
    let isEnabled: Bool
    @Binding var searchText: String
    @Binding var filterType: ContentType?
    let onSearch: (String, ContentType?) async -> Void

    private struct SearchRequest: Equatable {
        let query: String
        let type: ContentType?
    }

    @State private var searchTask: Task<Void, Never>?
    @State private var submitted: SearchRequest?

    private var request: SearchRequest {
        SearchRequest(query: searchText.trimmingCharacters(in: .whitespacesAndNewlines), type: filterType)
    }

    func body(content: Content) -> some View {
        Group {
            if isEnabled {
                content
                    .searchable(text: $searchText, prompt: L("搜索往事...", "Search OldEcho..."))
                    .onSubmit(of: .search) { search(immediate: true) }
                    .onExitCommand { searchText = "" }
            } else {
                content
            }
        }
        .onChange(of: searchText) { _, _ in search(immediate: request.query.isEmpty) }
        .onChange(of: filterType) { _, _ in
            if !request.query.isEmpty { search(immediate: true) }
        }
        .onDisappear { searchTask?.cancel(); submitted = nil }
    }

    /// Return skips the delay without duplicating a request already in flight.
    private func search(immediate: Bool) {
        let next = request
        guard submitted != next else { return }
        searchTask?.cancel()
        submitted = nil
        searchTask = Task { @MainActor in
            if !immediate { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            submitted = next
            await onSearch(next.query, next.type)
            if !Task.isCancelled { submitted = nil }
        }
    }
}

private struct NewLoreReportRow: View {
    let report: NewLoreReportMeta
    let isSelected: Bool
    let onTap: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(report.formattedDate)
                    .font(.subheadline)
                    .foregroundStyle(Color.ink)
                if !report.summary.isEmpty {
                    Text(report.summary)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.inkTertiary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DG.sp8)
            .padding(.vertical, 3)
            .background(isSelected ? Color.accent.opacity(0.1) : Color.clear)
            .cornerRadius(DG.r6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, DG.sp4)
        .contextMenu {
            #if os(macOS)
            Button {
                Task {
                    do {
                        let path = try await APIClient.shared.getNewLoreReportPath(date: report.date)
                        let url = URL(fileURLWithPath: path)
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } catch {}
                }
            } label: {
                Label(L("在 Finder 中显示", "Show in Finder"), systemImage: "folder")
            }
            #endif
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label(L("删除", "Delete"), systemImage: "trash")
            }
        }
    }
}
