import Foundation

enum TodoStatus: String, Codable, CaseIterable, Sendable {
    case open, done, cancelled

    var displayName: String {
        switch self {
        case .open: L("待完成", "Open")
        case .done: L("已完成", "Done")
        case .cancelled: L("已取消", "Cancelled")
        }
    }
}

/// Calendar dates and times use the server's local YYYY-MM-DD and HH:mm strings.
struct TodoItem: Codable, Identifiable, Sendable {
    let id: String
    var userId: String?
    var title: String
    var note: String?
    var dueDate: String
    var dueTime: String?
    var status: TodoStatus
    var source: String
    var allDay: Bool
    var endDate: String?
    var endTime: String?
    var createdAt: Date
    var updatedAt: Date

    /// New local items retain their UUID when the repository queues their creation.
    init(
        id: String = UUID().uuidString.lowercased(),
        userId: String? = nil,
        title: String,
        note: String? = nil,
        dueDate: String,
        dueTime: String? = nil,
        status: TodoStatus = .open,
        source: String = "manual",
        allDay: Bool = true,
        endDate: String? = nil,
        endTime: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userId = userId
        self.title = title
        self.note = note
        self.dueDate = dueDate
        self.dueTime = dueTime
        self.status = status
        self.source = source
        self.allDay = allDay
        self.endDate = endDate
        self.endTime = endTime
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, userId, title, note, dueDate, dueTime, status, source
        case allDay, endDate, endTime, createdAt, updatedAt
    }

    /// Older todo rows derive their all-day flag from the absence of a start time.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        userId = try values.decodeIfPresent(String.self, forKey: .userId)
        title = try values.decode(String.self, forKey: .title)
        note = try values.decodeIfPresent(String.self, forKey: .note)
        dueDate = try values.decode(String.self, forKey: .dueDate)
        dueTime = try values.decodeIfPresent(String.self, forKey: .dueTime)
        status = try values.decode(TodoStatus.self, forKey: .status)
        source = try values.decode(String.self, forKey: .source)
        allDay = try values.decodeIfPresent(Bool.self, forKey: .allDay) ?? (dueTime == nil)
        endDate = try values.decodeIfPresent(String.self, forKey: .endDate)
        endTime = try values.decodeIfPresent(String.self, forKey: .endTime)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        updatedAt = try values.decode(Date.self, forKey: .updatedAt)
    }

    /// Nullable calendar fields are explicit so partial mutations can clear existing values.
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encodeIfPresent(userId, forKey: .userId)
        try values.encode(title, forKey: .title)
        try values.encode(note, forKey: .note)
        try values.encode(dueDate, forKey: .dueDate)
        try values.encode(dueTime, forKey: .dueTime)
        try values.encode(status, forKey: .status)
        try values.encode(source, forKey: .source)
        try values.encode(allDay, forKey: .allDay)
        try values.encode(endDate, forKey: .endDate)
        try values.encode(endTime, forKey: .endTime)
        try values.encode(createdAt, forKey: .createdAt)
        try values.encode(updatedAt, forKey: .updatedAt)
    }
}
