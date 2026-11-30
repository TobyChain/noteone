import SwiftUI
import Security

extension Notification.Name {
    static let cloudSessionChanged = Notification.Name("cloudSessionChanged")
}

enum LocalSessionState: Equatable {
    case starting
    case ready
    case signedOut
    case failed(String)
}

/// Keeps the active cloud identity separate from each account's cached data.
@MainActor
final class LocalSessionService: ObservableObject {
    static let defaultServer = "https://benyg7877.cc"
    private static let userKey = "cloudUser"
    private static let serverKey = "cloudServer"
    private static let appGroup = "group.com.noteone.app"

    @Published private(set) var state: LocalSessionState = .starting
    @Published private(set) var user: CloudUser?
    @Published private(set) var server: String
    @Published private(set) var sessionID = UUID()
    @Published private(set) var isAuthenticating = false
    @Published private(set) var authenticationError: String?
    private var operationID = UUID()

    /// Restores metadata immediately; the token is read exclusively from Keychain.
    init() {
        server = UserDefaults.standard.string(forKey: Self.serverKey) ?? Self.defaultServer
        UserDefaults.standard.removeObject(forKey: "jwt_token")
        NotificationCenter.default.addObserver(
            forName: .unauthorized, object: nil, queue: .main
        ) { [weak self] notification in
            guard let server = notification.userInfo?["server"] as? String,
                  let userId = notification.userInfo?["userId"] as? String,
                  let generation = notification.userInfo?["generation"] as? String else { return }
            Task { @MainActor in
                guard let self, self.state == .ready, !self.isAuthenticating,
                      self.server == server, self.user?.id == userId else { return }
                let operation = self.operationID
                let matches = await APIClient.shared.matchesAuthorization(server: server, userId: userId, generation: generation)
                guard matches, self.operationID == operation, self.state == .ready else { return }
                await self.signOut()
                self.authenticationError = L("登录已失效，请重新登录。", "Your session expired. Please sign in again.")
            }
        }
    }

    /// Restores an existing account without requiring a successful network request.
    func prepareLocalSession() async {
        let operation = UUID()
        operationID = operation
        state = .starting
        authenticationError = nil
        publishSharedAccount(nil)
        do {
            guard let data = UserDefaults.standard.data(forKey: Self.userKey),
                  let savedUser = try? JSONDecoder().decode(CloudUser.self, from: data),
                  let token = try CloudTokenKeychain.read(server: server, userId: savedUser.id), !token.isEmpty else {
                await signOut()
                return
            }
            let refreshToken = try CloudTokenKeychain.readRefreshToken(server: server, userId: savedUser.id)
            try await APIClient.shared.configure(baseURL: server, token: token, userId: savedUser.id, refreshToken: refreshToken)
            try await CloudRepository.shared.activate(server: server, userId: savedUser.id)
            await SyncQueue.shared.activate(server: server, userId: savedUser.id)
            await SyncQueue.shared.warmUp()
            guard operationID == operation else { return }
            await restoreCachedPreferences(resetWhenMissing: true, expectedServer: server, expectedUserId: savedUser.id)
            guard operationID == operation else { return }
            user = savedUser
            sessionID = UUID()
            publishSharedAccount(savedUser)
            state = .ready
            NotificationCenter.default.post(name: .cloudSessionChanged, object: nil)
        } catch {
            guard operationID == operation else { return }
            await APIClient.shared.setToken(nil)
            await CloudRepository.shared.deactivate()
            await SyncQueue.shared.deactivate()
            state = .failed(error.localizedDescription)
        }
    }

    /// Exchanges the typed password for a server-issued token and activates its account cache.
    func authenticate(server inputServer: String, username: String, password: String, registering: Bool) async {
        guard !isAuthenticating else { return }
        let operation = UUID()
        operationID = operation
        isAuthenticating = true
        authenticationError = nil
        defer { if operationID == operation { isAuthenticating = false } }
        do {
            let selectedServer = try Self.normalizedServer(inputServer)
            let selectedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !selectedUsername.isEmpty, !password.isEmpty else {
                throw CloudAuthError.invalidCredentials
            }
            try await APIClient.shared.configure(baseURL: selectedServer, token: nil, userId: nil)
            let response: CloudAuthResponse
            if registering {
                response = try await APIClient.shared.register(username: selectedUsername, password: password)
            } else {
                response = try await APIClient.shared.login(username: selectedUsername, password: password)
            }
            guard operationID == operation else { return }
            guard !response.token.isEmpty, !response.user.id.isEmpty, !response.user.username.isEmpty else {
                throw CloudAuthError.invalidResponse
            }
            try await APIClient.shared.configure(
                baseURL: selectedServer, token: response.token, userId: response.user.id, refreshToken: response.refreshToken
            )
            try await CloudRepository.shared.activate(server: selectedServer, userId: response.user.id)
            await SyncQueue.shared.activate(server: selectedServer, userId: response.user.id)
            await SyncQueue.shared.warmUp()
            guard operationID == operation else { return }
            await restoreCachedPreferences(resetWhenMissing: true, expectedServer: selectedServer, expectedUserId: response.user.id)
            guard operationID == operation else { return }
            let userData = try JSONEncoder().encode(response.user)
            try CloudTokenKeychain.save(response.token, server: selectedServer, userId: response.user.id)
            try CloudTokenKeychain.saveRefreshToken(response.refreshToken, server: selectedServer, userId: response.user.id)
            UserDefaults.standard.set(userData, forKey: Self.userKey)
            UserDefaults.standard.set(selectedServer, forKey: Self.serverKey)
            server = selectedServer
            user = response.user
            sessionID = UUID()
            publishSharedAccount(response.user)
            state = .ready
            NotificationCenter.default.post(name: .cloudSessionChanged, object: nil)
        } catch {
            guard operationID == operation else { return }
            await APIClient.shared.setToken(nil)
            await CloudRepository.shared.deactivate()
            await SyncQueue.shared.deactivate()
            authenticationError = error.localizedDescription
            state = .signedOut
        }
    }

    /// Immediately removes visible and shared account state while preserving offline drafts.
    func signOut() async {
        let operation = UUID()
        operationID = operation
        isAuthenticating = true
        defer { if operationID == operation { isAuthenticating = false } }
        let previousUser = user ?? UserDefaults.standard.data(forKey: Self.userKey).flatMap {
            try? JSONDecoder().decode(CloudUser.self, from: $0)
        }
        let previousServer = server
        if let previousUser {
            try? await APIClient.shared.beginLogoutSession(expectedServer: previousServer, expectedUserId: previousUser.id)
        }
        user = nil
        sessionID = UUID()
        state = .signedOut
        publishSharedAccount(nil)
        UserDefaults.standard.removeObject(forKey: Self.userKey)
        do {
            if let previousUser { try CloudTokenKeychain.delete(server: previousServer, userId: previousUser.id) }
        }
        catch { authenticationError = error.localizedDescription }
        NotificationCenter.default.post(name: .cloudSessionChanged, object: nil)
        do { try await APIClient.shared.configure(baseURL: previousServer, token: nil, userId: nil) }
        catch {
            await APIClient.shared.setToken(nil)
            authenticationError = error.localizedDescription
        }
        await CloudRepository.shared.deactivate()
        await SyncQueue.shared.deactivate()
        _ = await DropPayloadStore.shared.consume()
    }

    /// Deletes the authenticated cloud account after the caller's confirmation dialog.
    func deleteCloudAccount() async throws {
        try await APIClient.shared.deleteCloudAccount()
        await signOut()
    }

    /// Combines the durable edit outbox and capture queue status for the current account.
    func currentSyncStatus() async -> SyncStatus {
        let repository = await CloudRepository.shared.status()
        let captures = await SyncQueue.shared.status()
        let latest = [repository.lastSyncedAt, captures.lastSyncedAt].compactMap { $0 }.max()
        return SyncStatus(
            pendingCount: repository.pendingCount + captures.pendingCount,
            lastError: repository.lastError ?? captures.lastError,
            lastSyncedAt: latest
        )
    }

    /// Restores this account's cached preferences without making a network request.
    func restoreCachedPreferences(resetWhenMissing: Bool = false, expectedServer: String? = nil, expectedUserId: String? = nil) async {
        let operation = operationID
        let preferenceServer = expectedServer ?? server
        guard let preferenceUserId = expectedUserId ?? user?.id else { return }
        do {
            let settings = try await CloudRepository.shared.decodedEntities(SettingsResponse.self, kind: "settings", expectedServer: preferenceServer, expectedUserId: preferenceUserId).first
            guard operationID == operation else { return }
            if settings != nil || resetWhenMissing { Self.applyPreferences(settings) }
        } catch {
            guard operationID == operation else { return }
            if resetWhenMissing { Self.applyPreferences(nil) }
            authenticationError = error.localizedDescription
        }
    }

    /// Applies the cloud preferences to the native language and color scheme selectors.
    static func applyPreferences(_ settings: SettingsResponse?) {
        let language = settings?.language == "en" ? "en" : "zh"
        UserDefaults.standard.set(language, forKey: "appLanguage")
        UserDefaults.standard.set([language], forKey: "AppleLanguages")
        UserDefaults.standard.set(normalizedTheme(settings?.theme), forKey: "appTheme")
    }

    /// Maps cloud theme names to the three native color scheme choices.
    static func normalizedTheme(_ theme: String?) -> String {
        switch theme {
        case "light", "default-light": return AppTheme.light.rawValue
        case "dark", "default-dark": return AppTheme.dark.rawValue
        default: return AppTheme.system.rawValue
        }
    }

    /// Reports a recoverable startup failure to the app's retry view.
    func reportStartupFailure(_ message: String) {
        state = .failed(message)
    }

    /// Validates a server address before any credentials are sent to it.
    static func normalizedServer(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host)) else {
            throw CloudAuthError.invalidServer
        }
        components.scheme = scheme
        components.host = host.lowercased()
        while components.path.hasSuffix("/") { components.path.removeLast() }
        guard let url = components.url else { throw CloudAuthError.invalidServer }
        return url.absoluteString
    }

    /// Shares account routing metadata with the extension, without publishing credentials.
    private func publishSharedAccount(_ account: CloudUser?) {
        guard let defaults = UserDefaults(suiteName: Self.appGroup) else { return }
        if let account {
            defaults.set(server, forKey: "cloudActiveServer")
            defaults.set(account.id, forKey: "cloudActiveUserID")
        } else {
            defaults.removeObject(forKey: "cloudActiveServer")
            defaults.removeObject(forKey: "cloudActiveUserID")
        }
    }
}

private enum CloudAuthError: LocalizedError {
    case invalidServer
    case invalidCredentials
    case invalidResponse
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidServer:
            return L("请填写有效的 HTTPS 服务器地址。", "Enter a valid HTTPS server address.")
        case .invalidCredentials:
            return L("请填写用户名和密码。", "Enter your username and password.")
        case .invalidResponse:
            return L("服务器返回的账号凭证不完整。", "The server returned incomplete account credentials.")
        case .keychain(let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
            return L("钥匙串访问失败：", "Keychain access failed: ") + detail
        }
    }
}

/// Stores credentials in separate server and user partitions with device-bound protection.
enum CloudTokenKeychain {
    /// Names one credential partition without exposing the user's identity in its item name.
    private static func query(server: String, userId: String, suffix: String = "") -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.noteone.cloud-session",
         kSecAttrAccount as String: CloudRepository.partition("\(server)|\(userId)") + suffix]
    }

    /// Reads the token while allowing a missing session on first launch.
    static func read(server: String, userId: String) throws -> String? {
        try readValue(server: server, userId: userId)
    }

    /// Reads the separately stored refresh secret, including installations with access tokens only.
    static func readRefreshToken(server: String, userId: String) throws -> String? {
        try readValue(server: server, userId: userId, suffix: ":refresh")
    }

    /// Reads a raw Keychain value so existing token consumers retain their format.
    private static func readValue(server: String, userId: String, suffix: String = "") throws -> String? {
        var request = query(server: server, userId: userId, suffix: suffix)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw CloudAuthError.keychain(status) }
        guard let token = String(data: data, encoding: .utf8) else { throw CloudAuthError.invalidResponse }
        return token
    }

    /// Replaces an existing token atomically, or creates the first session item.
    static func save(_ token: String, server: String, userId: String) throws {
        try saveValue(token, server: server, userId: userId)
    }

    /// Replaces the refresh secret, removing it when a legacy server provides only an access token.
    static func saveRefreshToken(_ refreshToken: String?, server: String, userId: String) throws {
        if let refreshToken {
            try saveValue(refreshToken, server: server, userId: userId, suffix: ":refresh")
        } else {
            try deleteValue(server: server, userId: userId, suffix: ":refresh")
        }
    }

    /// Replaces one secret while preserving the raw access-token format used by MCP.
    private static func saveValue(_ token: String, server: String, userId: String, suffix: String = "") throws {
        let query = query(server: server, userId: userId, suffix: suffix)
        let data = Data(token.utf8)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CloudAuthError.keychain(status) }
    }

    /// Removes credentials when the account signs out or is deleted.
    static func delete(server: String, userId: String) throws {
        try deleteValue(server: server, userId: userId)
        try deleteValue(server: server, userId: userId, suffix: ":refresh")
    }

    /// Deletes one secret while accepting an absent legacy refresh credential.
    private static func deleteValue(server: String, userId: String, suffix: String = "") throws {
        let status = SecItemDelete(query(server: server, userId: userId, suffix: suffix) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CloudAuthError.keychain(status) }
    }
}
