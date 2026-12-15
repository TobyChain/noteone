import Foundation

enum ContentType: String, Codable, CaseIterable, Sendable {
    case text, image, video, link, mixed, html, md
}

enum NoteStatus: String, Codable, Sendable {
    case pendingAi = "pending_ai"
    case active
    case archived
    case trashed
    case failed
}

struct Note: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var contentType: ContentType
    var title: String?
    var content: String
    var sourceUrl: String?
    var sourceApp: String?
    var author: String?
    var authorOrg: String?
    var aiSummary: String?
    var status: NoteStatus
    var deletedAt: Date?
    var tags: [NoteTag]?
    var createdAt: Date
    var updatedAt: Date
}

struct NoteTag: Codable, Equatable, Sendable {
    let tagId: String
    let name: String
    let dimension: String
    let confidence: Double?
    let isManual: Bool
}

struct CreateNoteRequest: Codable, Sendable {
    var clientRequestId: String = UUID().uuidString
    let content: String
    var contentType: String = "text"
    var title: String?
    var sourceUrl: String?
    var sourceApp: String?
    var author: String?
    var authorOrg: String?
}
