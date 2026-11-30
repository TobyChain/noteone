import Foundation

struct CloudAuthResponse: Codable, Sendable {
    let token: String
    let user: CloudUser
    let refreshToken: String?
    let expiresAt: String?

    /// Supports access-token-only servers alongside newer device-session credentials.
    init(token: String, user: CloudUser, refreshToken: String? = nil, expiresAt: String? = nil) {
        self.token = token
        self.user = user
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

struct CloudUser: Codable, Sendable, Equatable {
    let id: String
    let username: String
    let name: String?
    let email: String?
}

struct LocalSessionResponse: Codable, Sendable {
    let token: String
    let user: LocalDataOwner
}

/// Retained for reading the legacy local server response during migration.
struct LocalDataOwner: Codable, Sendable {
    let id: String
    let name: String?
    let email: String?
}
