import SwiftUI

@main
struct NoteOneApp: App {
    @StateObject private var localSession = LocalSessionService()
    @State private var didStartBootstrap = false
    @State private var syncStatus: SyncStatus?
    @AppStorage("appTheme") private var selectedTheme: String = AppTheme.system.rawValue
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @StateObject private var hotkeyManager = HotkeyManager.shared
    @State private var updateInfo: UpdateInfo?
    @State private var showUpdateAlert = false
    #endif

    private var theme: AppTheme {
        AppTheme(rawValue: selectedTheme) ?? .system
    }

    /// Moves captured drafts into the outbox, syncs it, and releases confirmed captures.
    private func syncPending() async {
        guard localSession.state == .ready, let userId = localSession.user?.id else { return }
        let sessionID = localSession.sessionID
        await SyncQueue.shared.activate(server: localSession.server, userId: userId)
        guard localSession.state == .ready, localSession.sessionID == sessionID else { return }
        await SyncQueue.shared.warmUp()
        _ = await SyncQueue.shared.flush()
        guard localSession.state == .ready, localSession.sessionID == sessionID else { return }
        let editsSynced = await CloudRepository.shared.synchronize()
        guard localSession.state == .ready, localSession.sessionID == sessionID else { return }
        let capturesSynced = await SyncQueue.shared.flush()
        let status = await localSession.currentSyncStatus()
        guard localSession.state == .ready, localSession.sessionID == sessionID else { return }
        syncStatus = status
        if editsSynced + capturesSynced > 0 {
            await MainActor.run {
                NotificationCenter.default.post(name: .noteCreated, object: nil)
            }
        }
    }

    #if os(macOS)
    /// Check GitHub Releases once at launch; only surface the alert when a newer build exists.
    private func checkForAppUpdate() async {
        // Let the initial account cache open before displaying update information.
        try? await Task.sleep(for: .seconds(10))
        if let info = try? await UpdateChecker.shared.checkForUpdate() {
            await MainActor.run {
                updateInfo = info
                showUpdateAlert = true
            }
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                switch localSession.state {
                case .ready:
                    ContentView()
                        .environmentObject(localSession)
                        .id(localSession.sessionID)
                case .signedOut:
                    CloudLoginView()
                        .environmentObject(localSession)
                case .starting:
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(L("正在恢复云账号…", "Restoring your cloud account…"))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    ContentUnavailableView {
                        Label(L("无法打开账号缓存", "Account Cache Unavailable"), systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button(L("重试", "Retry")) {
                            Task { await bootstrap() }
                        }
                        .buttonStyle(.borderedProminent)
                        Button(L("重新登录", "Sign In Again")) {
                            Task { await localSession.signOut() }
                        }
                    }
                }
                if localSession.state == .ready, let syncStatus,
                   syncStatus.pendingCount > 0 || syncStatus.lastError != nil {
                    HStack(spacing: 8) {
                        Image(systemName: syncStatus.lastError == nil ? "arrow.triangle.2.circlepath" : "wifi.exclamationmark")
                            .foregroundStyle(Color.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            if syncStatus.pendingCount > 0 {
                                Text(L("待同步 \(syncStatus.pendingCount) 条", "\(syncStatus.pendingCount) pending sync"))
                            }
                            if let error = syncStatus.lastError {
                                Text(error)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .font(.caption)
                        Spacer()
                        Button(L("立即同步", "Sync Now")) {
                            Task { await syncPending() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.accent.opacity(0.08))
                }
            }
            .applyTheme(theme)
            .environment(\.openURL, OpenURLAction { url in
                #if os(macOS)
                NSWorkspace.shared.open(url)
                return .handled
                #else
                return .systemAction
                #endif
            })
            .task {
                guard !didStartBootstrap else { return }
                didStartBootstrap = true
                await bootstrap()
            }
            .task(id: localSession.sessionID) {
                guard localSession.state == .ready else { return }
                #if os(macOS)
                hotkeyManager.register()
                #endif
                await syncPending()
                while !Task.isCancelled, localSession.state == .ready {
                    do { try await Task.sleep(for: .seconds(30)) }
                    catch { return }
                    await syncPending()
                }
            }
            .onChange(of: localSession.state) { _, state in
                guard state != .ready else { return }
                syncStatus = nil
                #if os(macOS)
                hotkeyManager.unregister()
                for window in NSApplication.shared.windows where window is FloatingCaptureWindow {
                    window.close()
                }
                #endif
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await syncPending() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .cloudDataChanged)) { notification in
                Task {
                    let sessionID = localSession.sessionID
                    let status = await localSession.currentSyncStatus()
                    guard localSession.state == .ready, localSession.sessionID == sessionID else { return }
                    syncStatus = status
                    await localSession.restoreCachedPreferences()
                    if notification.userInfo?["sessionRefreshed"] as? Bool == true {
                        await syncPending()
                    }
                }
            }
            #if os(macOS)
            .alert("发现新版本", isPresented: $showUpdateAlert, presenting: updateInfo) { info in
                Button("下载安装包") {
                    if let url = URL(string: info.downloadURL) { NSWorkspace.shared.open(url) }
                }
                Button("查看发布页") {
                    if let url = URL(string: info.releasePage) { NSWorkspace.shared.open(url) }
                }
                Button("稍后提醒", role: .cancel) {}
            } message: { info in
                Text("已发布 v\(info.version)。下载后拖入 Applications 覆盖即可，你的笔记和数据不受影响。\n\n\(info.releaseNotes.prefix(300))")
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                hotkeyManager.unregister()
            }
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 900, height: 600)
        .commands {
            CommandGroup(replacing: .textFormatting) {}
            CommandGroup(after: .newItem) {
                Button("顺手记一条") {
                    hotkeyManager.togglePanel()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(localSession.state != .ready)
            }
        }
        #endif

        #if os(macOS)
        Settings {
            UnifiedSettingsView()
                .environmentObject(localSession)
        }
        #endif
    }

    @MainActor
    /// Restores the saved cloud identity while leaving the legacy local server stopped.
    private func bootstrap() async {
        await localSession.prepareLocalSession()
        #if os(macOS)
        Task { await checkForAppUpdate() }
        #endif
    }
}
