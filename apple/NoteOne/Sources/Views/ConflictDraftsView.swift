import SwiftUI

struct ConflictDraftsView: View {
    @State private var drafts: [ConflictDraft] = []
    @State private var pendingIds: Set<String> = []
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            if let errorMessage {
                InlineErrorBanner(message: errorMessage, retryTitle: nil, retry: nil)
            }
            if drafts.isEmpty {
                EmptyStateView(
                    icon: "checkmark.icloud",
                    title: L("暂无同步草稿", "No Sync Drafts"),
                    subtitle: L("发生编辑冲突时，本机内容会保存在这里。", "Local edits are saved here when a sync conflict occurs.")
                )
            } else {
                List {
                    Section {
                        Text(L("比较本机与云端内容，再选择要保留的版本。", "Compare the local and cloud content, then choose a version to keep."))
                            .font(.subheadline)
                            .foregroundStyle(Color.inkSecondary)
                    }
                    ForEach(drafts) { draft in
                        draftSection(draft)
                    }
                }
                .listStyle(.inset)
                .refreshable { await loadDrafts() }
            }
        }
        .background(Color.canvas)
        .navigationTitle(L("同步草稿", "Sync Drafts"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await loadDrafts() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(L("刷新同步草稿", "Refresh Sync Drafts"))
            }
        }
        .task { await loadDrafts() }
        .onReceive(NotificationCenter.default.publisher(for: .cloudDataChanged)) { _ in
            Task { await loadDrafts() }
        }
    }

    /// Present both versions in a layout that stacks naturally on narrow screens.
    private func draftSection(_ draft: ConflictDraft) -> some View {
        Section {
            VStack(alignment: .leading, spacing: DG.sp16) {
                HStack(alignment: .firstTextBaseline) {
                    Text(draft.payload["title"]?.stringValue ?? entityName(draft.entity))
                        .font(.headline)
                        .foregroundStyle(Color.ink)
                    Spacer()
                    Text(draft.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(Color.inkTertiary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: DG.sp16) {
                        versionContent(title: L("本机内容", "Local Content"), payload: draft.payload, deleted: draft.operation == "delete", local: true)
                            .frame(minWidth: 260, maxWidth: .infinity, alignment: .topLeading)
                        cloudContent(draft)
                            .frame(minWidth: 260, maxWidth: .infinity, alignment: .topLeading)
                    }
                    VStack(alignment: .leading, spacing: DG.sp16) {
                        versionContent(title: L("本机内容", "Local Content"), payload: draft.payload, deleted: draft.operation == "delete", local: true)
                        cloudContent(draft)
                    }
                }
                if let message = draft.message, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Color.inkSecondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DG.sp12) { resolutionButtons(draft) }
                    VStack(alignment: .leading, spacing: DG.sp8) { resolutionButtons(draft) }
                }
            }
            .padding(.vertical, DG.sp8)
        }
    }

    /// A cloud tombstone remains visible so accepting it clearly communicates deletion.
    @ViewBuilder
    private func cloudContent(_ draft: ConflictDraft) -> some View {
        if let current = draft.current {
            versionContent(title: L("云端内容", "Cloud Content"), payload: current.payload, deleted: current.deleted)
        } else {
            VStack(alignment: .leading, spacing: DG.sp8) {
                Text(L("云端内容", "Cloud Content")).font(.subheadline.bold())
                Text(L("云端内容暂缺。", "Cloud content is unavailable."))
                    .font(.subheadline)
                    .foregroundStyle(Color.inkSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Show user-authored content and the calendar fields needed to compare todo edits.
    private func versionContent(title: String, payload: [String: JSONValue], deleted: Bool, local: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: DG.sp8) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(Color.inkSecondary)
            if deleted {
                Label(local ? L("本机已删除", "Deleted Locally") : L("已云删除", "Deleted in Cloud"), systemImage: "trash")
                    .font(.subheadline)
                    .foregroundStyle(Color.danger)
            } else {
                if let value = payload["title"]?.stringValue, !value.isEmpty {
                    Text(value).font(.body.bold()).textSelection(.enabled)
                }
                if let value = payload["content"]?.stringValue, !value.isEmpty {
                    Text(value).font(.body).textSelection(.enabled)
                }
                if let value = payload["note"]?.stringValue, !value.isEmpty {
                    Text(value).font(.body).textSelection(.enabled)
                }
                if let date = payload["dueDate"]?.stringValue {
                    Text(date + (payload["dueTime"]?.stringValue.map { " " + $0 } ?? ""))
                        .font(.caption)
                        .foregroundStyle(Color.inkSecondary)
                    if let date = payload["endDate"]?.stringValue {
                        Text(L("结束：", "Ends: ") + date + (payload["endTime"]?.stringValue.map { " " + $0 } ?? ""))
                            .font(.caption)
                            .foregroundStyle(Color.inkSecondary)
                    } else if let time = payload["endTime"]?.stringValue {
                        Text(L("结束：", "Ends: ") + time)
                            .font(.caption)
                            .foregroundStyle(Color.inkSecondary)
                    }
                }
                if let value = payload["status"]?.stringValue {
                    Text(TodoStatus(rawValue: value)?.displayName ?? value)
                        .font(.caption)
                        .foregroundStyle(Color.inkSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Each action delegates ownership of the draft and new mutation to the repository.
    @ViewBuilder
    private func resolutionButtons(_ draft: ConflictDraft) -> some View {
        Button(L("保留本机", "Keep Local")) {
            Task { await resolve(draft, keepLocal: true) }
        }
        .buttonStyle(.borderedProminent)
        .disabled(pendingIds.contains(draft.id))
        Button(draft.current?.deleted == true ? L("采用云端删除", "Accept Cloud Deletion") : L("采用云内容", "Use Cloud Content")) {
            Task { await resolve(draft, keepLocal: false) }
        }
        .buttonStyle(.bordered)
        .disabled(pendingIds.contains(draft.id))
        if pendingIds.contains(draft.id) { ProgressView().controlSize(.small) }
    }

    /// Use a product label instead of exposing the sync entity identifier.
    private func entityName(_ entity: String) -> String {
        switch entity {
        case "todo": L("待办草稿", "Todo Draft")
        case "note": L("笔记草稿", "Note Draft")
        default: L("同步草稿", "Sync Draft")
        }
    }

    /// Refresh the account-scoped drafts after sync and resolution.
    private func loadDrafts() async {
        drafts = await CloudRepository.shared.conflicts()
    }

    /// Keep the failed draft visible and show an actionable error if persistence fails.
    private func resolve(_ draft: ConflictDraft, keepLocal: Bool) async {
        guard !pendingIds.contains(draft.id) else { return }
        pendingIds.insert(draft.id)
        defer { pendingIds.remove(draft.id) }
        do {
            try await CloudRepository.shared.resolveConflict(id: draft.id, keepLocal: keepLocal)
            errorMessage = nil
            await loadDrafts()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
