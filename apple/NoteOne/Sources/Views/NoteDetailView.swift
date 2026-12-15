import SwiftUI

struct NoteDetailView: View {
    let noteId: String
    @State private var note: Note?
    @State private var isEditing = false
    @State private var editTitle = ""
    @State private var editContent = ""
    @State private var mdPreviewMode = false
    @State private var showDeleteConfirm = false
    @State private var isDeleted = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(noteId: String, initialNote: Note? = nil) {
        self.noteId = noteId
        _note = State(initialValue: initialNote)
    }

    var body: some View {
        Group {
            if isDeleted {
                VStack(spacing: 12) {
                    Image(systemName: "trash")
                        .font(.largeTitle)
                        .foregroundStyle(Color.inkTertiary)
                    Text(L("已移入垃圾箱", "Moved to Trash"))
                        .foregroundStyle(Color.inkSecondary)
                    Text(L("30 天后自动清理", "Auto-cleaned in 30 days"))
                        .font(.caption)
                        .foregroundStyle(Color.inkTertiary)
                }
            } else if let note = note {
                switch note.contentType {
                case .html:
                    htmlNoteView(note)
                case .md:
                    mdNoteView(note)
                default:
                    textNoteView(note)
                }
            } else if let errorMessage {
                ErrorStateView(message: errorMessage, retryTitle: L("重试", "Retry")) {
                    self.errorMessage = nil
                    Task { await loadNote() }
                }
            } else {
                ProgressView(L("加载中...", "Loading..."))
            }
        }
        .disabled(isSaving)
        .safeAreaInset(edge: .top) {
            if note != nil, let errorMessage {
                InlineErrorBanner(message: errorMessage, retryTitle: L("关闭", "Dismiss")) {
                    self.errorMessage = nil
                }
            }
        }
        .toolbar {
            if let note, !isDeleted {
                ToolbarItemGroup(placement: .primaryAction) {
                    if note.contentType == .md && (!isEditing || mdPreviewMode) {
                        ReadingThemeMenu()
                    }
                    if note.status == .trashed {
                        Button { restoreNote() } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .help(L("恢复", "Restore"))
                    } else if isEditing {
                        if note.contentType == .md {
                            Toggle(L("预览", "Preview"), isOn: $mdPreviewMode)
                                .toggleStyle(.button)
                        }
                        Button(L("取消", "Cancel")) { isEditing = false; errorMessage = nil }
                            .disabled(isSaving)
                        Button(isSaving ? L("保存中…", "Saving…") : L("保存", "Save")) { saveEdit() }
                            .keyboardShortcut("s", modifiers: .command)
                            .buttonStyle(.borderedProminent)
                            .disabled(isSaving)
                    } else if note.contentType != .html {
                        Button { startEditing() } label: {
                            Image(systemName: "pencil")
                        }
                        .help(L("编辑", "Edit"))
                        Button { showDeleteConfirm = true } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(Color.danger)
                        }
                        .help(L("移入垃圾箱", "Move to Trash"))
                    } else {
                        Button { showDeleteConfirm = true } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(Color.danger)
                        }
                        .help(L("移入垃圾箱", "Move to Trash"))
                    }
                }
            }
        }
        .confirmationDialog(L("移入垃圾箱？", "Move to Trash?"), isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button(L("移入垃圾箱", "Move to Trash"), role: .destructive) { deleteNote() }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("笔记将在 30 天后自动清理，期间可随时恢复", "The note will be auto-cleaned in 30 days. You can restore it anytime during this period."))
        }
        .task { await loadNote() }
        .task(id: shouldPoll) {
            while shouldPoll && !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(2))
                    let updated = try await APIClient.shared.getNote(id: noteId)
                    guard !Task.isCancelled, shouldPoll else { return }
                    note = updated
                } catch {
                    if Task.isCancelled { return }
                }
            }
        }
    }

    // MARK: - HTML note view (read-only WKWebView)

    @ViewBuilder
    private func htmlNoteView(_ note: Note) -> some View {
        VStack(spacing: 0) {
            if note.status == .trashed {
                TrashedBanner(onRestore: restoreNote, onPermanentDelete: permanentDeleteNote)
                    .padding()
            }
            HStack {
                Text(note.title ?? L("无标题", "Untitled"))
                    .font(.title2)
                    .foregroundStyle(Color.ink)
                Spacer()
            }
            .padding()
            Divider()
            NewLoreWebView(htmlContent: note.content, format: .externalHTML)
            Divider()
            MetaSection(note: note)
                .padding()
        }
    }

    // MARK: - MD note view (editable + preview)

    @ViewBuilder
    private func mdNoteView(_ note: Note) -> some View {
        VStack(spacing: 0) {
            if note.status == .trashed {
                TrashedBanner(onRestore: restoreNote, onPermanentDelete: permanentDeleteNote)
                    .padding()
            }
            if isEditing {
                HStack {
                    TextField(L("标题", "Title"), text: $editTitle)
                        .font(.title)
                        .textFieldStyle(.plain)
                    Spacer()
                }
                .padding()
                Divider()
                if mdPreviewMode {
                    GeometryReader { bounds in
                        NewLoreWebView(htmlContent: editContent, format: .markdown)
                            .frame(width: bounds.size.width, height: bounds.size.height)
                    }
                } else {
                    TextEditor(text: $editContent)
                        .font(.body)
                        .frame(minHeight: 400)
                        .scrollContentBackground(.hidden)
                        .padding()
                }
            } else {
                if let title = note.title, !title.isEmpty,
                   !note.content.hasPrefix("# " + title + "\n"), !note.content.hasPrefix("## " + title + "\n") {
                    Text(title)
                        .font(.title2)
                        .foregroundStyle(Color.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    Divider()
                }
                GeometryReader { bounds in
                    NewLoreWebView(htmlContent: note.content, format: .markdown)
                        .frame(width: bounds.size.width, height: bounds.size.height)
                }
                Divider()
                MetaSection(note: note)
                    .padding()
            }
        }
    }

    // MARK: - Text note view (existing rendering)

    @ViewBuilder
    private func textNoteView(_ note: Note) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if note.status == .trashed {
                    TrashedBanner(onRestore: restoreNote, onPermanentDelete: permanentDeleteNote)
                } else if note.status == .pendingAi {
                    AIProcessingBanner()
                } else if note.status == .failed {
                    FailedBanner(onRetry: retryNote)
                }

                if isEditing {
                    TextField(L("标题", "Title"), text: $editTitle)
                        .font(.title)
                        .textFieldStyle(.plain)
                        .foregroundStyle(Color.ink)
                        .padding(.bottom, 8)

                    Divider()

                    TextEditor(text: $editContent)
                        .font(.body)
                        .frame(minHeight: 400)
                        .scrollContentBackground(.hidden)
                        .padding(.top, 4)
                } else {
                    noteHeader(note)
                        .padding(.bottom, 8)

                    Divider()

                    ForEach(contentChunks(note.content)) { chunk in
                        Text(chunk.text)
                            .font(.body)
                            .foregroundStyle(Color.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Divider()
                        .padding(.top, 8)

                    MetaSection(note: note)
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private func noteHeader(_ note: Note) -> some View {
        Text(note.title ?? L("无标题", "Untitled"))
            .font(.title)
            .foregroundStyle(Color.ink)
            .textSelection(.enabled)

        if let summary = note.aiSummary {
            Text(summary)
                .font(.subheadline)
                .foregroundStyle(Color.inkSecondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle(padding: DG.sp12)
        }

        if let tags = note.tags, !tags.isEmpty {
            FlowTagsView(tags: tags)
        }

        if (note.contentType == .image || note.contentType == .mixed), let urlString = note.sourceUrl, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    Label(L("图片加载失败", "Image load failed"), systemImage: "photo")
                        .foregroundStyle(Color.inkTertiary)
                case .empty:
                    ProgressView()
                @unknown default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: DG.r8))
        }
    }

    private struct ContentChunk: Identifiable {
        let id: Int
        let text: String
    }

    /// Splits note content into paragraph-level chunks (split on blank lines, i.e. `\n\n`+)
    /// so only real paragraph breaks get the LazyVStack spacing. Single `\n` is preserved
    /// within each chunk and rendered by Text as a normal line break.
    private func contentChunks(_ content: String, maxLen: Int = 800) -> [ContentChunk] {
        // Collapse 3+ consecutive newlines into exactly 2 (one paragraph break).
        let normalized = content.replacingOccurrences(
            of: "\\n{3,}", with: "\n\n", options: .regularExpression
        )
        let paragraphs = normalized.components(separatedBy: "\n\n")
        var chunks: [ContentChunk] = []
        var idx = 0
        for paragraph in paragraphs {
            let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            var remainder = Substring(trimmed)
            // Walk only the next chunk. Counting the entire suffix each time was quadratic.
            while let limit = remainder.index(remainder.startIndex, offsetBy: maxLen, limitedBy: remainder.endIndex),
                  limit < remainder.endIndex {
                let splitAt = remainder[..<limit].lastIndex(of: " ")
                    ?? remainder[..<limit].lastIndex(of: "\n")
                    ?? limit
                chunks.append(ContentChunk(id: idx, text: String(remainder[..<splitAt]))); idx += 1
                remainder = remainder[splitAt...].drop(while: { $0 == " " || $0 == "\n" })
            }
            if !remainder.isEmpty {
                chunks.append(ContentChunk(id: idx, text: String(remainder))); idx += 1
            }
        }
        return chunks
    }

    private func startEditing() {
        guard let note else { return }
        editTitle = note.title ?? ""
        editContent = note.content
        mdPreviewMode = false
        isEditing = true
    }

    /// Save a single immutable draft even if selection changes during the request.
    private func saveEdit() {
        guard let note, !isSaving else { return }
        isSaving = true
        errorMessage = nil
        let newTitle = editTitle.isEmpty ? nil : editTitle
        let newContent = editContent
        Task { @MainActor in
            defer { isSaving = false }
            do {
                let updated = try await APIClient.shared.updateNote(
                    id: note.id, title: newTitle, content: newContent
                )
                await MainActor.run {
                    self.note = updated
                    isEditing = false
                    // Refresh the list so its cached copy (used as initialNote on re-selection)
                    // reflects the edit.
                    NotificationCenter.default.post(name: .noteCreated, object: nil)
                }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private func deleteNote() {
        Task {
            do {
                try await APIClient.shared.deleteNote(id: noteId)
                await MainActor.run {
                    isDeleted = true
                    NotificationCenter.default.post(name: .noteCreated, object: nil)
                }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private func restoreNote() {
        Task {
            do {
                let restored = try await APIClient.shared.restoreNote(id: noteId)
                await MainActor.run {
                    note = restored
                    NotificationCenter.default.post(name: .noteCreated, object: nil)
                }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private func retryNote() {
        Task {
            do {
                let retried = try await APIClient.shared.retryNote(id: noteId)
                await MainActor.run {
                    note = retried
                    NotificationCenter.default.post(name: .noteCreated, object: nil)
                }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private func permanentDeleteNote() {
        Task {
            do {
                try await APIClient.shared.permanentDeleteNote(id: noteId)
                await MainActor.run {
                    isDeleted = true
                    NotificationCenter.default.post(name: .noteCreated, object: nil)
                }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private var shouldPoll: Bool {
        note?.status == .pendingAi && !isDeleted && !isEditing
    }

    /// The list already supplies the full note for normal selections.
    private func loadNote() async {
        guard note == nil else { return }
        do {
            let loaded = try await APIClient.shared.getNote(id: noteId)
            if !Task.isCancelled { note = loaded }
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}

private struct AIProcessingBanner: View {
    var body: some View {
        HStack(spacing: DG.sp8) {
            Image(systemName: "sparkles")
                .foregroundStyle(Color.accent)
                .symbolEffect(.pulse, options: .repeating)
            Text(L("Notty 正在细品...", "Notty is processing..."))
                .font(.subheadline)
                .foregroundStyle(Color.inkSecondary)
            Spacer()
        }
        .bannerStyle(tint: Color.accent)
    }
}

private struct FailedBanner: View {
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: DG.sp8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.danger)
            Text(L("生成失败", "Generation Failed"))
                .font(.subheadline)
                .foregroundStyle(Color.inkSecondary)
            Spacer()
            Button(L("重试", "Retry"), action: onRetry)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .bannerStyle(tint: Color.danger)
    }
}

private struct TrashedBanner: View {
    let onRestore: () -> Void
    let onPermanentDelete: () -> Void
    @State private var showPermanentConfirm = false

    var body: some View {
        HStack(spacing: DG.sp8) {
            Image(systemName: "trash")
                .foregroundStyle(Color.danger)
            Text(L("此笔记在垃圾箱中", "This note is in the Trash"))
                .font(.subheadline)
                .foregroundStyle(Color.inkSecondary)
            Spacer()
            Button(L("恢复", "Restore"), action: onRestore)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button(L("永久删除", "Delete Permanently")) { showPermanentConfirm = true }
                .foregroundStyle(Color.danger)
                .controlSize(.small)
        }
        .bannerStyle(tint: Color.danger)
        .confirmationDialog(L("永久删除？", "Delete Permanently?"), isPresented: $showPermanentConfirm, titleVisibility: .visible) {
            Button(L("永久删除", "Delete Permanently"), role: .destructive, action: onPermanentDelete)
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("此操作不可撤销", "This action cannot be undone"))
        }
    }
}

private struct FlowTagsView: View {
    let tags: [NoteTag]

    var body: some View {
        HStack(spacing: 0) {
            let wrapped = wrappedTags()
            VStack(alignment: .leading, spacing: DG.sp4) {
                ForEach(wrapped.indices, id: \.self) { rowIdx in
                    HStack(spacing: DG.sp4) {
                        ForEach(wrapped[rowIdx], id: \.tagId) { tag in
                            TagPill(text: "#\(tag.name)", color: colorForDimension(tag.dimension))
                        }
                    }
                }
            }
            Spacer()
        }
    }

    private func wrappedTags() -> [[NoteTag]] {
        var rows: [[NoteTag]] = [[]]
        for tag in tags {
            rows[rows.count - 1].append(tag)
            if rows[rows.count - 1].count >= 5 {
                rows.append([])
            }
        }
        return rows.filter { !$0.isEmpty }
    }

    private func colorForDimension(_ dimension: String) -> Color {
        switch dimension {
        case "format": return .tagFormat
        case "topic": return .tagTopic
        case "domain": return .tagDomain
        case "module": return .tagModule
        default: return Color.inkSecondary
        }
    }
}

private struct MetaSection: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let url = note.sourceUrl {
                Label(url, systemImage: "link")
            }
            if let app = note.sourceApp {
                Label(L("来自 ", "From ") + app, systemImage: "app")
            }
            if let author = note.author {
                Label(author, systemImage: "person")
            }
            if let org = note.authorOrg {
                Label(org, systemImage: "building.2")
            }
            Label(note.createdAt.formatted(), systemImage: "calendar")
            if note.updatedAt.timeIntervalSince(note.createdAt) > 60 {
                Label(L("编辑于 ", "Edited at ") + note.updatedAt.formatted(), systemImage: "pencil.circle")
            }
        }
        .font(.caption)
        .foregroundStyle(Color.inkSecondary)
        .textSelection(.enabled)
    }
}
