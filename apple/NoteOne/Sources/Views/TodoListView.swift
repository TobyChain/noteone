import SwiftUI

struct TodoListView: View {
    @State private var todos: [TodoItem] = []
    @State private var searchText = ""
    @State private var statusFilter: TodoStatus? = .open
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var editingTodo: TodoItem?
    @State private var isCreating = false
    @State private var deletingTodo: TodoItem?
    @State private var pendingIds: Set<String> = []
    @State private var accountContext: (server: String, userId: String?)?

    private var filteredTodos: [TodoItem] {
        todos.filter { todo in
            (statusFilter == nil || todo.status == statusFilter)
                && (searchText.isEmpty || todo.title.localizedCaseInsensitiveContains(searchText)
                    || (todo.note?.localizedCaseInsensitiveContains(searchText) == true))
        }.sorted {
            if $0.dueDate != $1.dueDate { return $0.dueDate < $1.dueDate }
            if $0.dueTime != $1.dueTime { return ($0.dueTime ?? "") < ($1.dueTime ?? "") }
            return $0.createdAt < $1.createdAt
        }
    }

    private var groupedTodos: [(String, [TodoItem])] {
        let groups = Dictionary(grouping: filteredTodos, by: \.dueDate)
        return groups.keys.sorted().map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let errorMessage {
                InlineErrorBanner(message: errorMessage, retryTitle: L("重试", "Retry")) {
                    Task { await loadTodos() }
                }
            }
            Picker(L("状态", "Status"), selection: $statusFilter) {
                Text(L("全部", "All")).tag(Optional<TodoStatus>.none)
                ForEach(TodoStatus.allCases, id: \.self) { status in
                    Text(status.displayName).tag(Optional(status))
                }
            }
            .pickerStyle(.segmented)
            .padding(DG.sp12)

            if isLoading && todos.isEmpty {
                ProgressView(L("加载待办…", "Loading todos…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredTodos.isEmpty {
                EmptyStateView(
                    icon: "checklist",
                    title: L("暂无待办", "No Todos"),
                    subtitle: L("记录接下来要完成的事情。", "Keep track of what comes next."),
                    actionTitle: L("新建待办", "New Todo"),
                    action: createTodo
                )
            } else {
                List {
                    ForEach(groupedTodos, id: \.0) { date, items in
                        Section(TodoDateFormat.date(date).formatted(date: .abbreviated, time: .omitted)) {
                            ForEach(items) { todo in
                                todoRow(todo)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .refreshable { await refreshTodos() }
            }
        }
        .background(Color.canvas)
        .navigationTitle(L("待办", "Todos"))
        .searchable(text: $searchText, prompt: L("搜索待办", "Search Todos"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: createTodo) { Image(systemName: "plus") }
                    .help(L("新建待办", "New Todo"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await refreshTodos() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
                .help(L("刷新待办", "Refresh Todos"))
            }
        }
        .task { await loadTodos() }
        .onReceive(NotificationCenter.default.publisher(for: .cloudDataChanged)) { _ in
            Task { await loadTodos() }
        }
        .sheet(item: $editingTodo) { todo in
            if let context = accountContext, let userId = context.userId {
                TodoEditorView(todo: todo, creating: isCreating, server: context.server, userId: userId) {
                    Task { await loadTodos() }
                }
            }
        }
        .confirmationDialog(
            L("删除此待办？", "Delete this todo?"),
            isPresented: Binding(get: { deletingTodo != nil }, set: { if !$0 { deletingTodo = nil } }),
            titleVisibility: .visible,
            presenting: deletingTodo
        ) { todo in
            Button(L("删除", "Delete"), role: .destructive) {
                Task { await deleteTodo(todo) }
            }
        } message: { _ in
            Text(L("此操作将同步到其他设备。", "This change will sync to your other devices."))
        }
    }

    /// Rows separate completion from editing so either action is directly accessible.
    private func todoRow(_ todo: TodoItem) -> some View {
        HStack(alignment: .top, spacing: DG.sp12) {
            Button { Task { await toggleTodo(todo) } } label: {
                Image(systemName: todo.status == .done ? "checkmark.circle.fill" : todo.status == .cancelled ? "minus.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(todo.status == .done ? Color.success : Color.inkTertiary)
            }
            .buttonStyle(.plain)
            .disabled(pendingIds.contains(todo.id))
            .accessibilityLabel(todo.status == .done ? L("标记为待完成", "Mark Open") : L("标记为已完成", "Mark Done"))

            Button {
                isCreating = false
                editingTodo = todo
            } label: {
                VStack(alignment: .leading, spacing: DG.sp4) {
                    Text(todo.title)
                        .font(.body)
                        .foregroundStyle(Color.ink)
                        .strikethrough(todo.status == .done)
                    Text(scheduleText(todo))
                        .font(.caption)
                        .foregroundStyle(todo.status == .open && (todo.endDate ?? todo.dueDate) < TodoDateFormat.day(Date()) ? Color.danger : Color.inkSecondary)
                    if let note = todo.note, !note.isEmpty {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(Color.inkTertiary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(pendingIds.contains(todo.id))
            if pendingIds.contains(todo.id) { ProgressView().controlSize(.small) }
        }
        .padding(.vertical, DG.sp4)
        .contextMenu {
            Button(L("编辑", "Edit")) { isCreating = false; editingTodo = todo }
            Button(L("删除", "Delete"), role: .destructive) { deletingTodo = todo }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { deletingTodo = todo } label: {
                Label(L("删除", "Delete"), systemImage: "trash")
            }
        }
    }

    /// Display the same optional interval fields that the calendar API persists.
    private func scheduleText(_ todo: TodoItem) -> String {
        var text = todo.allDay ? L("全天", "All Day") : (todo.dueTime ?? "")
        if let endDate = todo.endDate, endDate != todo.dueDate { text += " - " + endDate }
        if let endTime = todo.endTime { text += " - " + endTime }
        if todo.status == .cancelled { text += " / " + todo.status.displayName }
        return text
    }

    /// Start a draft without writing to the repository until Save is selected.
    private func createTodo() {
        Task {
            let context = await APIClient.shared.activeContext()
            guard let userId = context.userId else { return }
            accountContext = context
            isCreating = true
            editingTodo = TodoItem(userId: userId, title: "", dueDate: TodoDateFormat.day(Date()))
        }
    }

    /// Read the repository after refreshes and synchronization notifications.
    private func loadTodos() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let context = await APIClient.shared.activeContext()
            let loaded = try await CloudRepository.shared.listTodos()
            let current = await APIClient.shared.activeContext()
            guard current.server == context.server, current.userId == context.userId else { return }
            accountContext = context
            todos = loaded
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// A user-requested refresh exchanges pending edits and changes before reading the cache.
    private func refreshTodos() async {
        _ = await CloudRepository.shared.synchronize()
        await loadTodos()
        let status = await CloudRepository.shared.status()
        if let message = status.lastError { errorMessage = message }
    }

    /// Queue completion through the repository and retain visible errors on failure.
    private func toggleTodo(_ todo: TodoItem) async {
        guard !pendingIds.contains(todo.id), let context = accountContext, let userId = context.userId else { return }
        pendingIds.insert(todo.id)
        defer { pendingIds.remove(todo.id) }
        var updated = todo
        updated.status = todo.status == .done ? .open : .done
        updated.updatedAt = Date()
        do {
            try await CloudRepository.shared.saveTodo(updated, expectedServer: context.server, expectedUserId: userId)
            await loadTodos()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Remove only the todo selected in the confirmation dialog.
    private func deleteTodo(_ todo: TodoItem) async {
        guard !pendingIds.contains(todo.id), let context = accountContext, let userId = context.userId else { return }
        pendingIds.insert(todo.id)
        defer { pendingIds.remove(todo.id) }
        do {
            try await CloudRepository.shared.deleteTodo(id: todo.id, expectedServer: context.server, expectedUserId: userId)
            await loadTodos()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TodoEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let todo: TodoItem
    let creating: Bool
    let server: String
    let userId: String
    let onSaved: () -> Void
    @State private var title: String
    @State private var note: String
    @State private var dueDate: Date
    @State private var dueTime: Date
    @State private var allDay: Bool
    @State private var hasEndDate: Bool
    @State private var endDate: Date
    @State private var hasEndTime: Bool
    @State private var endTime: Date
    @State private var status: TodoStatus
    @State private var isSaving = false
    @State private var errorMessage: String?

    /// Preserve optional calendar fields when editing an existing todo.
    init(todo: TodoItem, creating: Bool, server: String, userId: String, onSaved: @escaping () -> Void) {
        self.todo = todo
        self.creating = creating
        self.server = server
        self.userId = userId
        self.onSaved = onSaved
        _title = State(initialValue: todo.title)
        _note = State(initialValue: todo.note ?? "")
        _dueDate = State(initialValue: TodoDateFormat.date(todo.dueDate))
        _dueTime = State(initialValue: TodoDateFormat.timeDate(todo.dueTime))
        _allDay = State(initialValue: todo.allDay)
        _hasEndDate = State(initialValue: todo.endDate != nil)
        _endDate = State(initialValue: TodoDateFormat.date(todo.endDate ?? todo.dueDate))
        _hasEndTime = State(initialValue: todo.endTime != nil)
        _endTime = State(initialValue: TodoDateFormat.timeDate(todo.endTime ?? todo.dueTime))
        _status = State(initialValue: todo.status)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("待办标题", "Todo Title"), text: $title)
                    TextField(L("备注", "Note"), text: $note, axis: .vertical)
                        .lineLimit(3...8)
                }
                Section(L("时间", "Schedule")) {
                    DatePicker(L("开始日期", "Start Date"), selection: $dueDate, displayedComponents: .date)
                    Toggle(L("全天", "All Day"), isOn: $allDay)
                    if !allDay {
                        DatePicker(L("开始时间", "Start Time"), selection: $dueTime, displayedComponents: .hourAndMinute)
                    }
                    Toggle(L("设置结束日期", "Set End Date"), isOn: $hasEndDate)
                    if hasEndDate {
                        DatePicker(L("结束日期", "End Date"), selection: $endDate, displayedComponents: .date)
                    }
                    if !allDay {
                        Toggle(L("设置结束时间", "Set End Time"), isOn: $hasEndTime)
                        if hasEndTime {
                            DatePicker(L("结束时间", "End Time"), selection: $endTime, displayedComponents: .hourAndMinute)
                        }
                    }
                }
                Section {
                    Picker(L("状态", "Status"), selection: $status) {
                        ForEach(TodoStatus.allCases, id: \.self) { status in
                            Text(status.displayName).tag(status)
                        }
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Color.danger)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(creating ? L("新建待办", "New Todo") : L("编辑待办", "Edit Todo"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消", "Cancel")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存", "Save")) { Task { await save() } }
                        .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(isSaving)
            .overlay { if isSaving { ProgressView() } }
        }
        #if os(macOS)
        .frame(width: 520, height: 620)
        #endif
    }

    /// Validate the resulting interval with the same limits as the server before queuing it.
    private func save() async {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, cleanTitle.utf16.count <= 80 else {
            errorMessage = L("标题需为 1 至 80 字。", "Use a title with 1 to 80 characters.")
            return
        }
        guard cleanNote.utf16.count <= 2000 else {
            errorMessage = L("备注最多 2000 字。", "Notes can contain up to 2,000 characters.")
            return
        }
        let startDay = TodoDateFormat.day(dueDate)
        let finishDay = hasEndDate ? TodoDateFormat.day(endDate) : nil
        let startTime = allDay ? nil : TodoDateFormat.time(dueTime)
        let finishTime = allDay || !hasEndTime ? nil : TodoDateFormat.time(endTime)
        if let finishDay, finishDay < startDay {
            errorMessage = L("结束日期应晚于或等于开始日期。", "The end date must be on or after the start date.")
            return
        }
        if let finishTime, let startTime, (finishDay ?? startDay) == startDay, finishTime < startTime {
            errorMessage = L("结束时间应晚于或等于开始时间。", "The end time must be at or after the start time.")
            return
        }
        var updated = todo
        updated.title = cleanTitle
        updated.note = cleanNote.isEmpty ? nil : cleanNote
        updated.dueDate = startDay
        updated.dueTime = startTime
        updated.allDay = allDay
        updated.endDate = finishDay
        updated.endTime = finishTime
        updated.status = status
        updated.updatedAt = Date()
        isSaving = true
        defer { isSaving = false }
        do {
            let context = await APIClient.shared.activeContext()
            guard context.server == server, context.userId == userId else { throw CloudStoreError.accountChanged }
            try await CloudRepository.shared.saveTodo(updated, creating: creating, expectedServer: server, expectedUserId: userId)
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private enum TodoDateFormat {
    /// Keep date-only values in the user's calendar without UTC conversion.
    static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter
    }

    /// Encode the calendar API's date-only field.
    static func day(_ date: Date) -> String { formatter("yyyy-MM-dd").string(from: date) }

    /// Encode the calendar API's minute-resolution time field.
    static func time(_ date: Date) -> String { formatter("HH:mm").string(from: date) }

    /// Decode a validated calendar day for native date pickers.
    static func date(_ value: String) -> Date { formatter("yyyy-MM-dd").date(from: value) ?? Date() }

    /// Combine a stored time with today's date for a native time picker.
    static func timeDate(_ value: String?) -> Date {
        guard let value else { return Date() }
        return formatter("yyyy-MM-dd HH:mm").date(from: day(Date()) + " " + value) ?? Date()
    }
}
