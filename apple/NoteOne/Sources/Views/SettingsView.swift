import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct LLMPreset: Identifiable {
    let id: String
    let name: String
    let baseUrl: String
    let model: String
}

let llmPresets: [LLMPreset] = [
    LLMPreset(id: "custom", name: "自定义", baseUrl: "", model: ""),
    LLMPreset(id: "openai", name: "OpenAI", baseUrl: "https://api.openai.com/v1", model: "gpt-4o-mini"),
    LLMPreset(id: "dashscope", name: "通义千问 (DashScope)", baseUrl: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: "qwen-turbo"),
    LLMPreset(id: "deepseek", name: "DeepSeek", baseUrl: "https://api.deepseek.com/v1", model: "deepseek-chat"),
    LLMPreset(id: "glm", name: "智谱 GLM", baseUrl: "https://open.bigmodel.cn/api/paas/v4", model: "glm-4-flash"),
    LLMPreset(id: "moonshot", name: "Moonshot (Kimi)", baseUrl: "https://api.moonshot.cn/v1", model: "moonshot-v1-8k"),
    LLMPreset(id: "gemini", name: "Google Gemini", baseUrl: "https://generativelanguage.googleapis.com/v1beta/openai", model: "gemini-2.0-flash"),
    LLMPreset(id: "anthropic", name: "Anthropic Claude", baseUrl: "https://api.anthropic.com/v1", model: "claude-3-5-sonnet-20241022"),
    LLMPreset(id: "volcengine", name: "火山引擎 (Doubao)", baseUrl: "https://ark.cn-beijing.volces.com/api/v3", model: "doubao-pro-32k"),
    LLMPreset(id: "ollama", name: "Ollama (本地)", baseUrl: "http://localhost:11434/v1", model: "llama3.2"),
]

struct SettingsView: View {
    @EnvironmentObject var localSession: LocalSessionService
    @AppStorage("appTheme") private var selectedTheme: String = AppTheme.system.rawValue
    @AppStorage("appLanguage") private var appLanguage = "zh"
    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false
    @State private var stats: StatsResponse?

    @State private var llmApiKey = ""
    @State private var llmBaseUrl = ""
    @State private var llmModel = ""
    @State private var selectedPreset: String = "custom"
    @State private var llmHasApiKey = false
    @State private var llmSaving = false
    @State private var llmSaved = false
    @State private var llmTesting = false
    @State private var llmTestResult: String?
    @State private var llmTestError = false

    @State private var showNewLoreConfig = false
    #if os(macOS)
    @State private var showMCPInstall = false
    #endif

    @State private var isExporting = false
    @State private var exportIncludesSecrets = false
    @State private var exportError: String?
    @State private var isImporting = false
    @State private var importError: String?
    @State private var importSummary: String?
    @State private var showImportPicker = false
    @State private var showClearConfirm = false
    @State private var isClearingLocalData = false
    @State private var clearError: String?
    @State private var settingsError: String?
    @State private var isCheckingUpdate = false
    @State private var updateMessage: String?
    @State private var updateInfo: UpdateInfo?
    @State private var showUpdateAlert = false
    @State private var syncStatus: SyncStatus?
    @State private var isSyncing = false
    @State private var showDeleteAccountConfirm = false
    @State private var isDeletingAccount = false
    @State private var accountError: String?
    @State private var isLoadingPreferences = true
    #if !os(macOS)
    @State private var exportedFileURL: URL?
    @State private var showShareSheet = false
    @State private var reportEnabled = UserDefaults.standard.reportEnabled
    @State private var reportTime: Date = {
        var comps = DateComponents()
        comps.hour = UserDefaults.standard.reportHour
        comps.minute = UserDefaults.standard.reportMinute
        return Calendar.current.date(from: comps) ?? Date()
    }()
    #endif

    private var theme: AppTheme {
        AppTheme(rawValue: selectedTheme) ?? .system
    }

    var body: some View {
        Form {
            accountSection
            if !llmHasApiKey {
                Section {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(L("AI 模型未配置，AI 功能将不可用", "AI model not configured, AI features will be unavailable"))
                            .font(.caption)
                    }
                }
            }
            onboardingSection
            languageSection
            appearanceSection
            localDataSection
            if let settingsError {
                Section {
                    ErrorStateView(message: settingsError, retryTitle: L("关闭", "Dismiss")) { self.settingsError = nil }
                        .frame(minHeight: 120)
                }
            }

            #if os(macOS)
            Section {
                PermissionSettingsView()
            } header: {
                Label(L("快捷键与权限", "Hotkey and Permissions"), systemImage: "hand.raised")
                    .sectionHeaderStyle()
            } footer: {
                Text(L(
                    "全局快捷键无需辅助功能权限。辅助功能仅用于模拟复制并读取其他 App 中的选中文本；拒绝后壹识不会在每次启动时重复请求。",
                    "The global hotkey does not need Accessibility access. Accessibility is used only to copy selected text from another app; NoteOne does not ask again on every launch after a denial."
                ))
            }
            #endif

            llmSection

            #if !os(macOS)
            reportSection
            #endif

            integrationsSection
            statsSections
        }
        .formStyle(.grouped)
        .navigationTitle(L("设置", "Settings"))
        .confirmationDialog(L("清除当前账号的本机缓存？", "Clear This Account's Device Cache?"), isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button(L("清除缓存", "Clear Cache"), role: .destructive) { performClearLocalData() }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("云端资料会保留，并可重新下载。待同步草稿需先上传，才能清除缓存。旧版本的本机资料继续保留在原目录中。", "Cloud data remains available to download again. Upload pending drafts before clearing the cache. Legacy local data stays in its original folder."))
        }
        .confirmationDialog(L("永久删除云账号？", "Permanently Delete Cloud Account?"), isPresented: $showDeleteAccountConfirm, titleVisibility: .visible) {
            Button(L("删除云账号及资料", "Delete Cloud Account and Data"), role: .destructive) { deleteAccount() }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("此操作永久删除当前账号的云端笔记、标签、对话及设置，并退出登录。删除后无法恢复。", "This permanently deletes this account's cloud notes, tags, chats, and settings, then signs you out. Deleted data cannot be recovered."))
        }
        .alert(L("发现新版本", "New Version Available"), isPresented: $showUpdateAlert, presenting: updateInfo) { info in
            Button(L("下载安装包", "Download")) {
                if let url = URL(string: info.downloadURL) {
                    #if os(macOS)
                    NSWorkspace.shared.open(url)
                    #else
                    UIApplication.shared.open(url)
                    #endif
                }
            }
            Button(L("查看发布页", "Release Page")) {
                if let url = URL(string: info.releasePage) {
                    #if os(macOS)
                    NSWorkspace.shared.open(url)
                    #else
                    UIApplication.shared.open(url)
                    #endif
                }
            }
            Button(L("稍后提醒", "Later"), role: .cancel) {}
        } message: { info in
            Text(L("已发布 v", "Released v") + info.version + L("。下载后拖入 Applications 覆盖即可，你的数据不受影响。", ". Drag into Applications to install; your data is unaffected."))
        }
        .fileImporter(
            isPresented: $showImportPicker,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            handleImportPick(result)
        }
        .sheet(isPresented: $showNewLoreConfig) {
            NewLoreConfigSheet()
        }
        #if os(macOS)
        .sheet(isPresented: $showMCPInstall) {
            MCPInstallView()
                .environmentObject(localSession)
        }
        #endif
        #if !os(macOS)
        .sheet(isPresented: $showShareSheet) {
            if let url = exportedFileURL {
                ShareSheet(items: [url])
            }
        }
        #endif
        .task {
            let sessionID = localSession.sessionID
            syncStatus = await localSession.currentSyncStatus()
            do { stats = try await APIClient.shared.getStats() } catch { settingsError = error.localizedDescription }
            do {
                let settings = try await APIClient.shared.getSettings()
                guard localSession.sessionID == sessionID else { return }
                LocalSessionService.applyPreferences(settings)
                llmBaseUrl = settings.llm.baseUrl ?? ""
                llmModel = settings.llm.model ?? ""
                llmHasApiKey = settings.llm.hasApiKey
                if let match = llmPresets.first(where: { $0.baseUrl == llmBaseUrl }) {
                    selectedPreset = match.id
                } else {
                    selectedPreset = "custom"
                }
            } catch { settingsError = error.localizedDescription }
            isLoadingPreferences = false
            #if !os(macOS)
            // Schedule report notification on first load if enabled
            if reportEnabled {
                await ReportScheduler.shared.schedule(hour: reportHour, minute: reportMinute)
            }
            #endif
        }
        .onChange(of: llmHasApiKey) { _, configured in
            if configured && !hasSeenOnboarding {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    withAnimation { hasSeenOnboarding = true }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cloudDataChanged)) { _ in
            Task {
                let sessionID = localSession.sessionID
                let status = await localSession.currentSyncStatus()
                guard localSession.state == .ready, localSession.sessionID == sessionID else { return }
                syncStatus = status
            }
        }
    }

    // MARK: - Sections

    private var accountSection: some View {
        Section {
            if let user = localSession.user {
                LabeledContent(L("用户名", "Username"), value: user.username)
                if let name = user.name, !name.isEmpty {
                    LabeledContent(L("名称", "Name"), value: name)
                }
            }
            LabeledContent(L("云服务器", "Cloud Server"), value: localSession.server)
            if let syncStatus {
                LabeledContent(L("待同步草稿", "Pending Drafts"), value: "\(syncStatus.pendingCount)")
                if let date = syncStatus.lastSyncedAt {
                    LabeledContent(L("上次同步", "Last Synced"), value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let error = syncStatus.lastError {
                    Text(error).font(.caption).foregroundStyle(Color.danger)
                }
            }
            Button {
                synchronizeAccount()
            } label: {
                if isSyncing {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L("正在同步…", "Syncing…"))
                    }
                } else {
                    Label(L("立即同步", "Sync Now"), systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(isSyncing || isDeletingAccount)
            Button(L("退出登录", "Sign Out")) {
                Task { await localSession.signOut() }
            }
            .disabled(isDeletingAccount || isClearingLocalData)
            Button(L("切换账号或服务器", "Switch Account or Server")) {
                Task { await localSession.signOut() }
            }
            .disabled(isDeletingAccount || isClearingLocalData)
            Button(role: .destructive) {
                showDeleteAccountConfirm = true
            } label: {
                if isDeletingAccount {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L("正在删除账号…", "Deleting account…"))
                    }
                } else {
                    Label(L("删除云账号", "Delete Cloud Account"), systemImage: "person.crop.circle.badge.minus")
                }
            }
            .disabled(isDeletingAccount || isClearingLocalData)
            if let accountError {
                Text(accountError).font(.caption).foregroundStyle(Color.danger)
            }
        } header: {
            Label(L("云账号与同步", "Cloud Account and Sync"), systemImage: "person.crop.circle")
                .sectionHeaderStyle()
        } footer: {
            Text(L("退出后，本机待同步草稿按账号保留，重新登录原账号可继续同步。", "Pending drafts stay with their account on this device. Sign in to that account again to resume syncing."))
        }
    }

    @ViewBuilder
    private var onboardingSection: some View {
        if !hasSeenOnboarding {
            Section {
                // Step 1: Language
                HStack(spacing: DG.sp8) {
                    Image(systemName: "1.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accent)
                    Text(L("选择语言", "Select language"))
                        .font(.subheadline)
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.success)
                        .font(.caption)
                }

                // Step 2: LLM
                HStack(spacing: DG.sp8) {
                    Image(systemName: llmHasApiKey ? "2.circle.fill" : "2.circle")
                        .font(.title3)
                        .foregroundStyle(llmHasApiKey ? Color.success : Color.accent)
                    Text(L("配置 AI 模型", "Configure AI model"))
                        .font(.subheadline)
                    Spacer()
                    if llmHasApiKey {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.success)
                            .font(.caption)
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                // Step 3: NewLore (optional)
                Button {
                    showNewLoreConfig = true
                } label: {
                    HStack(spacing: DG.sp8) {
                        Image(systemName: "3.circle")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                        Text(L("配置新知（可选）", "Configure NewLore (optional)"))
                            .font(.subheadline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

            } header: {
                Label(L("快速入门", "Quick Start"), systemImage: "lightbulb")
                    .sectionHeaderStyle()
            } footer: {
                Text(L("完成前两步即可开始使用。配置 AI 模型后此引导将自动关闭。", "Complete the first two steps to get started. This guide will auto-dismiss after configuring an AI model."))
            }
        }
    }

    private var languageSection: some View {
        Section {
            Picker(L("语言", "Language"), selection: Binding(
                get: { appLanguage },
                set: { value in
                    appLanguage = value
                    UserDefaults.standard.set([value], forKey: "AppleLanguages")
                    savePreferences(language: value)
                }
            )) {
                Text("中文").tag("zh")
                Text("English").tag("en")
            }
            .pickerStyle(.segmented)
            .disabled(isLoadingPreferences)
        } header: {
            Label(L("语言", "Language"), systemImage: "globe")
                .sectionHeaderStyle()
        }
    }

    private var appearanceSection: some View {
        Section {
            Picker(L("主题", "Theme"), selection: Binding(
                get: { selectedTheme },
                set: { value in
                    selectedTheme = value
                    savePreferences(theme: value)
                }
            )) {
                ForEach(AppTheme.allCases, id: \.rawValue) { t in
                    Text(t.label).tag(t.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isLoadingPreferences)
        } header: {
            Label(L("外观", "Appearance"), systemImage: "paintbrush")
                .sectionHeaderStyle()
        }
    }

    private var localDataSection: some View {
        Section {
            Text(L("云端资料归当前账号所有。本机缓存用于离线阅读与保存草稿。", "Cloud data belongs to the current account. This device caches notes for offline reading and draft storage."))
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                exportMyData()
            } label: {
                HStack {
                    if isExporting {
                        ProgressView().controlSize(.small)
                        Text(L("正在生成导出…", "Generating export…"))
                    } else {
                        Label(L("导出云端数据", "Export Cloud Data"), systemImage: "square.and.arrow.up")
                    }
                }
            }
            .disabled(isExporting)
            Toggle(
                L("包含 API Key 与访问令牌", "Include API keys and access tokens"),
                isOn: $exportIncludesSecrets
            )
            .tint(.orange)
            if exportIncludesSecrets {
                Text(L(
                    "导出文件将包含可直接使用的密钥。请勿通过不可信渠道分享。",
                    "The export will contain usable secrets. Do not share it through untrusted channels."
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
            if let exportError = exportError {
                Text(exportError).font(.caption).foregroundStyle(Color.danger)
            }

            Button {
                showImportPicker = true
            } label: {
                HStack {
                    if isImporting {
                        ProgressView().controlSize(.small)
                        Text(L("正在导入…", "Importing…"))
                    } else {
                        Label(L("导入本机 ZIP 备份", "Import Local ZIP Backup"), systemImage: "square.and.arrow.down")
                    }
                }
            }
            .disabled(isImporting)
            if let importSummary {
                Text(importSummary).font(.caption).foregroundStyle(Color.success)
            }
            if let importError {
                Text(importError).font(.caption).foregroundStyle(Color.danger)
            }

            #if os(macOS)
            Button {
                openLegacyDataDirectory()
            } label: {
                Label(L("打开旧版本本机目录", "Open Legacy Local Data Folder"), systemImage: "folder")
            }
            Text(legacyDataDirectory.path)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(L("旧版本资料保持在此目录中。选择已有 ZIP 备份，即可导入当前云账号。", "Legacy data remains in this folder. Select an existing ZIP backup to import it into the current cloud account."))
                .font(.caption)
                .foregroundStyle(.secondary)
            #endif

            Button {
                Task { await checkForUpdate() }
            } label: {
                HStack {
                    if isCheckingUpdate {
                        ProgressView().controlSize(.small)
                        Text(L("正在检查…", "Checking…"))
                    } else {
                        Label(L("检查更新", "Check for Updates"), systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
            .disabled(isCheckingUpdate)
            if let updateMessage {
                Text(updateMessage).font(.caption).foregroundStyle(Color.inkSecondary)
            }

            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                if isClearingLocalData {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L("正在清除…", "Clearing…"))
                    }
                } else {
                    Label(L("清除当前账号缓存", "Clear Current Account Cache"), systemImage: "externaldrive.badge.xmark")
                }
            }
            .disabled(isClearingLocalData)
            if let clearError {
                Text(clearError).font(.caption).foregroundStyle(Color.danger)
            }
        } header: {
            Label(L("数据与缓存", "Data and Cache"), systemImage: "externaldrive")
                .sectionHeaderStyle()
        }
    }

    private var llmSection: some View {
        Section {
            Picker(L("服务商", "Provider"), selection: $selectedPreset) {
                ForEach(llmPresets) { preset in
                    Text(preset.name).tag(preset.id)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: selectedPreset) { _, newValue in
                if newValue != "custom",
                   let preset = llmPresets.first(where: { $0.id == newValue }) {
                    llmBaseUrl = preset.baseUrl
                    llmModel = preset.model
                }
            }

            SecureField(llmHasApiKey ? L("API Key（已设置，输入可替换）", "API Key (set, type to replace)") : L("API Key", "API Key"), text: $llmApiKey)
            TextField(L("Base URL（如 https://api.openai.com/v1）", "Base URL (e.g. https://api.openai.com/v1)"), text: $llmBaseUrl)
            TextField(L("模型名", "Model Name"), text: $llmModel)
            HStack {
                if llmSaved {
                    Label(L("已保存", "Saved"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.success)
                        .font(.caption)
                }
                Spacer()
                Button(action: testLLM) {
                    if llmTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(L("测试", "Test"))
                    }
                }
                .disabled(llmTesting || llmSaving)
                Button(action: saveLLMSettings) {
                    if llmSaving { ProgressView().controlSize(.small) } else { Text(L("保存模型设置", "Save Model Settings")) }
                }
                .disabled(llmSaving || llmTesting)
            }
            if let result = llmTestResult {
                HStack(spacing: 6) {
                    Image(systemName: llmTestError ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(llmTestError ? Color.danger : Color.success)
                    Text(result)
                        .font(.caption)
                        .foregroundStyle(llmTestError ? Color.danger : Color.inkSecondary)
                }
            }
        } header: {
            Label(L("AI 模型（自带 API Key）", "AI Model (BYOK)"), systemImage: "cpu")
                .sectionHeaderStyle()
        }
    }

    #if !os(macOS)
    private var reportSection: some View {
        Section {
            Toggle(L("启用每日报告", "Enable Daily Report"), isOn: $reportEnabled)
            if reportEnabled {
                DatePicker(L("推送时间", "Push Time"), selection: $reportTime, displayedComponents: .hourAndMinute)
                    .onChange(of: reportTime) { _, _ in saveReportSchedule() }
            }
        } header: {
            Label(L("每日报告", "Daily Report"), systemImage: "chart.bar.doc.horizontal")
                .sectionHeaderStyle()
        } footer: {
            Text(L("Notty 会在指定时间提醒你生成今日灵感报告。报告风格和深度可在报告页面调整。", "Notty will remind you to generate today's inspiration report at the specified time. Report style and depth can be adjusted on the Reports page."))
        }
        .onChange(of: reportEnabled) { _, newValue in
            UserDefaults.standard.reportEnabled = newValue
            if newValue {
                Task { await ReportScheduler.shared.schedule(hour: reportHour, minute: reportMinute) }
            } else {
                Task { await ReportScheduler.shared.cancel() }
            }
        }
    }
    #endif

    private var integrationsSection: some View {
        Section {
            Button {
                showNewLoreConfig = true
            } label: {
                HStack {
                    Label(L("新知配置", "NewLore Config"), systemImage: "antenna.radiowaves.left.and.right")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            #if os(macOS)
            Button {
                showMCPInstall = true
            } label: {
                HStack {
                    Label(L("云端 MCP 安装", "Cloud MCP Setup"), systemImage: "puzzlepiece.extension")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            #endif

        } header: {
            Label(L("新知与集成", "NewLore & Integrations"), systemImage: "sparkles")
                .sectionHeaderStyle()
        }
    }

    @ViewBuilder
    private var statsSections: some View {
        if let stats = stats {
            Section {
                LabeledContent(L("总笔记数", "Total Notes"), value: "\(stats.totalNotes)")
                ForEach(stats.byContentType, id: \.contentType) { item in
                    LabeledContent(item.contentType, value: "\(item.count)")
                }
            } header: {
                Label(L("统计", "Statistics"), systemImage: "chart.pie")
                    .sectionHeaderStyle()
            }

            Section {
                ForEach(stats.topTags.prefix(10), id: \.name) { tag in
                    LabeledContent(tag.name, value: "\(tag.count)")
                }
            } header: {
                Label(L("热门标签", "Popular Tags"), systemImage: "tag")
                    .sectionHeaderStyle()
            }
        }
    }

    // MARK: - Actions

    /// Persists only user-driven preference changes to the active account's durable outbox.
    private func savePreferences(language: String? = nil, theme: String? = nil) {
        guard !isLoadingPreferences, let userId = localSession.user?.id else { return }
        let server = localSession.server
        Task {
            do {
                try await APIClient.shared.updatePreferences(
                    language: language, theme: theme, expectedServer: server, expectedUserId: userId
                )
            } catch {
                settingsError = error.localizedDescription
            }
        }
    }

    /// Refreshes the account cache and displays the repository's measured sync status.
    private func synchronizeAccount() {
        isSyncing = true
        let sessionID = localSession.sessionID
        Task {
            await SyncQueue.shared.warmUp()
            _ = await SyncQueue.shared.flush()
            guard localSession.sessionID == sessionID else { return }
            _ = await CloudRepository.shared.synchronize()
            guard localSession.sessionID == sessionID else { return }
            _ = await SyncQueue.shared.flush()
            let status = await localSession.currentSyncStatus()
            guard localSession.sessionID == sessionID else { return }
            syncStatus = status
            isSyncing = false
        }
    }

    /// Executes the cloud account deletion selected in the confirmation dialog.
    private func deleteAccount() {
        isDeletingAccount = true
        accountError = nil
        Task {
            do {
                try await localSession.deleteCloudAccount()
            } catch {
                accountError = error.localizedDescription
            }
            isDeletingAccount = false
        }
    }

    #if os(macOS)
    private var legacyDataDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NoteOne", isDirectory: true)
    }

    /// Opens the existing local data directory without starting its legacy server.
    private func openLegacyDataDirectory() {
        if !NSWorkspace.shared.open(legacyDataDirectory) {
            settingsError = L("本机资料目录尚未创建。", "The local data folder has not been created.")
        }
    }
    #endif

    private func saveLLMSettings() {
        guard let userId = localSession.user?.id else { return }
        let server = localSession.server
        let baseUrl = llmBaseUrl
        let model = llmModel
        llmSaving = true
        // Only send apiKey when the user typed one (avoids overwriting with empty/masked).
        let key = llmApiKey.isEmpty ? nil : llmApiKey
        Task {
            do {
                let updated = try await APIClient.shared.updateLLMSettings(
                    apiKey: key, baseUrl: baseUrl, model: model,
                    expectedServer: server, expectedUserId: userId
                )
                await MainActor.run {
                    llmHasApiKey = updated.llm.hasApiKey
                    llmApiKey = ""
                    llmSaving = false
                    llmSaved = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { llmSaved = false }
                }
            } catch {
                await MainActor.run { llmSaving = false; settingsError = error.localizedDescription }
            }
        }
    }

    private func testLLM() {
        guard let userId = localSession.user?.id else { return }
        let server = localSession.server
        let baseUrl = llmBaseUrl
        let model = llmModel
        llmTesting = true
        llmTestResult = nil
        // Send fields from the UI; empty apiKey means "use saved key".
        let key = llmApiKey.isEmpty ? nil : llmApiKey
        Task {
            do {
                let result = try await APIClient.shared.testLLM(
                    apiKey: key, baseUrl: baseUrl, model: model,
                    expectedServer: server, expectedUserId: userId
                )
                await MainActor.run {
                    llmTesting = false
                    if result.ok {
                        llmTestError = false
                        llmTestResult = L("测试成功：", "Test OK: ") + (result.response ?? "")
                    } else {
                        llmTestError = true
                        llmTestResult = L("测试失败：", "Test failed: ") + (result.error ?? "未知错误")
                    }
                }
            } catch {
                await MainActor.run {
                    llmTesting = false
                    llmTestError = true
                    llmTestResult = L("测试失败：", "Test failed: ") + error.localizedDescription
                    settingsError = error.localizedDescription
                }
            }
        }
    }

    private func checkForUpdate() async {
        isCheckingUpdate = true
        updateMessage = nil
        do {
            let info = try await UpdateChecker.shared.checkForUpdate()
            await MainActor.run {
                isCheckingUpdate = false
                updateInfo = info
                showUpdateAlert = true
            }
        } catch {
            await MainActor.run {
                isCheckingUpdate = false
                if case UpdateError.noNewerVersion = error {
                    updateMessage = L("当前已是最新版本 v", "You're on the latest version v") + UpdateChecker.shared.currentVersion
                } else {
                    updateMessage = L("检查更新失败，请稍后重试", "Update check failed, try again later")
                }
            }
        }
    }

    private func exportMyData() {
        guard let userId = localSession.user?.id else { return }
        let server = localSession.server
        let includeSecrets = exportIncludesSecrets
        isExporting = true
        exportError = nil
        Task {
            do {
                let url = try await APIClient.shared.exportData(
                    includeSecrets: includeSecrets, expectedServer: server, expectedUserId: userId
                )
                await MainActor.run {
                    isExporting = false
                    #if os(macOS)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    #else
                    exportedFileURL = url
                    showShareSheet = true
                    #endif
                }
            } catch {
                await MainActor.run {
                    isExporting = false
                    exportError = L("导出失败: ", "Export failed: ") + error.localizedDescription
                }
            }
        }
    }

    private func handleImportPick(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importMyData(from: url)
        case .failure(let error):
            importError = error.localizedDescription
        }
    }

    private func importMyData(from url: URL) {
        guard let userId = localSession.user?.id else { return }
        let server = localSession.server
        isImporting = true
        importError = nil
        importSummary = nil
        Task {
            // On iOS the picked URL is security-scoped; on macOS it's directly accessible.
            let needsScope = url.startAccessingSecurityScopedResource()
            defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
            do {
                let result = try await APIClient.shared.importData(
                    fileURL: url, expectedServer: server, expectedUserId: userId
                )
                await MainActor.run {
                    isImporting = false
                    if result.ok, let c = result.imported {
                        var parts = [L(
                            "\(c.notes) 条笔记、\(c.tags) 个标签、\(c.chatSessions) 个对话",
                            "\(c.notes) notes, \(c.tags) tags, \(c.chatSessions) chats"
                        )]
                        if let reports = c.dailyReports, reports > 0 {
                            parts.append(L("\(reports) 份每日报告", "\(reports) daily reports"))
                        }
                        if let tasks = c.scheduledTasks, tasks > 0 {
                            parts.append(L("\(tasks) 个定时任务", "\(tasks) scheduled tasks"))
                        }
                        if result.configRestored == true {
                            parts.append(L("新知配置已迁移", "NewLore config migrated"))
                        }
                        if result.settingsRestored == true {
                            parts.append(L("LLM 配置已迁移", "LLM config migrated"))
                        }
                        importSummary = L("已导入 ", "Imported ") + parts.joined(separator: "、")
                        NotificationCenter.default.post(name: .noteCreated, object: nil)
                    } else {
                        importError = result.error ?? L("导入失败", "Import failed")
                    }
                }
            } catch {
                await MainActor.run {
                    isImporting = false
                    importError = L("导入失败: ", "Import failed: ") + error.localizedDescription
                    settingsError = error.localizedDescription
                }
            }
        }
    }

    /// Clears only the active account cache; the repository protects pending drafts.
    private func performClearLocalData() {
        isClearingLocalData = true
        clearError = nil
        let sessionID = localSession.sessionID
        let server = localSession.server
        let userId = localSession.user?.id
        Task {
            do {
                guard let userId else { throw CloudStoreError.signedOut }
                let captures = await SyncQueue.shared.status()
                guard captures.pendingCount == 0 else { throw CloudStoreError.pendingEdits }
                guard localSession.sessionID == sessionID else { throw CloudStoreError.accountChanged }
                try await CloudRepository.shared.clearCache(expectedServer: server, expectedUserId: userId)
                try await AuthenticatedImageCache.shared.clear(server: server, userId: userId)
                syncStatus = await localSession.currentSyncStatus()
                await MainActor.run {
                    isClearingLocalData = false
                }
            } catch {
                await MainActor.run {
                    isClearingLocalData = false
                    clearError = L("清除失败：", "Clear failed: ") + error.localizedDescription
                }
            }
        }
    }

    #if !os(macOS)
    private var reportHour: Int {
        Calendar.current.component(.hour, from: reportTime)
    }

    private var reportMinute: Int {
        Calendar.current.component(.minute, from: reportTime)
    }

    private func saveReportSchedule() {
        UserDefaults.standard.reportHour = reportHour
        UserDefaults.standard.reportMinute = reportMinute
        Task {
            await ReportScheduler.shared.schedule(hour: reportHour, minute: reportMinute)
        }
    }
    #endif
}
