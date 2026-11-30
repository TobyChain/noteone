import Foundation

/// Lossless JSON values keep the shared entity protocol independent of each screen.
enum JSONValue: Codable, Sendable, Equatable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { self = .array(try c.decode([JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    var stringValue: String? { if case .string(let value) = self { return value }; return nil }
}

struct SyncEntity: Codable, Sendable {
    let entity: String
    let entityId: String
    let version: Int
    let deleted: Bool
    let payload: [String: JSONValue]
    var key: String { "\(entity):\(entityId)" }
}

struct SyncBootstrap: Decodable, Sendable {
    let protocolVersion: Int
    let cursor: String
    let entities: [SyncEntity]
    let nextPage: String?
}

struct SyncChanges: Decodable, Sendable {
    let protocolVersion: Int
    let cursor: String
    let hasMore: Bool
    let changes: [SyncEntity]
}

struct SyncMutation: Codable, Sendable {
    let mutationId: String
    let entity: String
    let entityId: String
    let operation: String
    let baseVersion: Int
    let payload: [String: JSONValue]
}

struct SyncMutationResponse: Decodable, Sendable {
    let protocolVersion: Int
    let results: [SyncMutationResult]
}

struct SyncMutationResult: Decodable, Sendable {
    let mutationId: String
    let status: String
    let entity: SyncEntity?
    let current: SyncEntity?
    let code: String?
    let message: String?
}

struct ConflictDraft: Codable, Sendable, Identifiable {
    let operation: String
    let id: String
    let entity: String
    let entityId: String
    let payload: [String: JSONValue]
    let current: SyncEntity?
    let message: String?
    let createdAt: Date
}
