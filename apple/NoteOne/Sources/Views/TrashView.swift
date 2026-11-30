import SwiftUI

struct TrashView: View {
    @State private var notes: [Note] = []
    @State private var isLoading = false
    @State private var showEmptyConfirm = false
    @State private var notePendingDeletion: Note?
    @State private var errorMessage: String?
    @State private var accountServer: String?
    @State private var accountUserId: String?

    var body: some View {
        Group {
            if isLoading && notes.isEmpty {
                ProgressView(L("加载中...", "Loading..."))
            } else if let errorMessage {
                ErrorStateView(message: errorMessage, retryTitle: L("重试", "Retry")) {
                    self.errorMessage = nil
                    Task { await loadTrash() }
                }
            } else if notes.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "trash")
                        .font(.largeTitle)
                        .foregroundStyle(Color.inkTertiary)
                    Text(L("垃圾箱为空", "Trash is empty"))
                        .foregroundStyle(Color.inkSecondary)
                }
            } else {
                List {
                    ForEach(notes) { note in
                        TrashRowView(note: note, onRestore: { restore(note) }, onDelete: { notePendingDeletion = note })
                    }
                }
            }
        }
        .navigationTitle(L("垃圾箱", "Trash"))
        .toolbar {
            if !notes.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(L("清空垃圾箱", "Empty Trash"), role: .destructive) {
                        showEmptyConfirm = true
                    }
                    .foregroundStyle(.red)
                }
            }
        }
        .confirmationDialog(L("清空垃圾箱？", "Empty Trash?"), isPresented: $showEmptyConfirm, titleVisibility: .visible) {
            Button(L("全部永久删除", "Delete All Permanently"), role: .destructive) { emptyTrash() }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("此操作不可撤销，所有垃圾箱中的笔记将被永久删除", "This action cannot be undone. All notes in the trash will be permanently deleted."))
        }
        .confirmationDialog(
            L("永久删除这条笔记？", "Delete This Note Permanently?"),
            isPresented: Binding(
                get: { notePendingDeletion != nil },
                set: { if !$0 { notePendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("永久删除", "Delete Permanently"), role: .destructive) {
                if let note = notePendingDeletion { permanentDelete(note) }
                notePendingDeletion = nil
            }
            Button(L("取消", "Cancel"), role: .cancel) { notePendingDeletion = nil }
        } message: {
            Text(L("此操作不可撤销。", "This action cannot be undone."))
        }
        .task {
            let context = await APIClient.shared.activeContext()
            accountServer = context.server; accountUserId = context.userId
            await loadTrash()
        }
        .onReceive(NotificationCenter.default.publisher(for: .cloudDataChanged)) { _ in
            Task { await loadTrash() }
        }
    }

    private func loadTrash() async {
        isLoading = true
        do {
            notes = try await APIClient.shared.listTrash(expectedServer: accountServer, expectedUserId: accountUserId)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func restore(_ note: Note) {
        Task {
            do {
                _ = try await APIClient.shared.restoreNote(id: note.id, expectedServer: accountServer, expectedUserId: accountUserId)
                await MainActor.run {
                    notes.removeAll { $0.id == note.id }
                    NotificationCenter.default.post(name: .noteCreated, object: nil)
                }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private func permanentDelete(_ note: Note) {
        Task {
            do {
                try await APIClient.shared.permanentDeleteNote(id: note.id, expectedServer: accountServer, expectedUserId: accountUserId)
                await MainActor.run {
                    notes.removeAll { $0.id == note.id }
                }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private func emptyTrash() {
        Task {
            do {
                _ = try await APIClient.shared.emptyTrash(expectedServer: accountServer, expectedUserId: accountUserId)
                await MainActor.run { notes.removeAll() }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }
}

private struct TrashRowView: View {
    let note: Note
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(note.title ?? L("无标题", "Untitled"))
                .font(.headline)
                .foregroundStyle(Color.ink)
                .lineLimit(1)

            Text(note.aiSummary ?? String(note.content.prefix(100)))
                .font(.caption)
                .foregroundStyle(Color.inkSecondary)
                .lineLimit(2)

            HStack {
                if let deletedAt = note.deletedAt {
                    let daysLeft = max(0, 30 - Calendar.current.dateComponents([.day], from: deletedAt, to: Date()).day!)
                    Text(L("\(daysLeft) 天后自动清理", "Auto-cleaned in \(daysLeft) day(s)"))
                        .font(.caption2)
                        .foregroundStyle(daysLeft <= 7 ? .red : Color.inkTertiary)
                }

                Spacer()

                Button(L("恢复", "Restore"), action: onRestore)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                Button(L("删除", "Delete"), action: onDelete)
                    .foregroundStyle(.red)
                    .controlSize(.mini)
            }
        }
        .padding(.vertical, 4)
    }
}
