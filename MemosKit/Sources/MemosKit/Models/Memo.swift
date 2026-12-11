import Foundation

/// A Markdown note.
public struct Memo: Codable, Sendable, Hashable, Identifiable {
    /// Resource name, `memos/{memo}`.
    public var name: String
    /// Creator resource name, `users/{user}`.
    public var creator: String
    public var content: String
    public var visibility: Visibility
    public var state: MemoState
    public var pinned: Bool
    public var attachments: [Attachment]
    public var relations: [MemoRelation]
    public var reactions: [Reaction]
    /// Tags extracted from the content by the server.
    public var tags: [String]
    public var property: Property?
    /// A plain-text snippet of the content.
    public var snippet: String
    /// The memo this one comments on (`memos/{memo}`), or `nil` for a top-level memo.
    public var parent: String?
    /// The space the memo is placed in (`spaces/{space}`), if any.
    public var space: String?
    public var location: Location?
    public var createTime: Date?
    public var updateTime: Date?
    /// Number of comments the caller can read.
    public var commentCount: Int

    public var id: String { name }
    /// The memo's UID (last segment of ``name``).
    public var uid: String { name.resourceID }
    public var isComment: Bool { parent != nil }

    /// Properties computed by the server from the content.
    public struct Property: Codable, Sendable, Hashable {
        public var title: String?
        public var hasLink: Bool?
        public var hasCode: Bool?
        public var hasTaskList: Bool?
        public var hasIncompleteTasks: Bool?
        public var hasInlineImage: Bool?
    }

    public struct Location: Codable, Sendable, Hashable {
        public var placeholder: String?
        public var latitude: Double?
        public var longitude: Double?

        public init(placeholder: String? = nil, latitude: Double? = nil, longitude: Double? = nil) {
            self.placeholder = placeholder
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    enum CodingKeys: String, CodingKey {
        case name, creator, content, visibility, state, pinned, attachments, relations, reactions, tags, property,
             snippet, parent, space, location, createTime, updateTime, commentCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        creator = try c.decodeIfPresent(String.self, forKey: .creator) ?? ""
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        visibility = try c.decodeIfPresent(Visibility.self, forKey: .visibility) ?? .private
        state = try c.decodeIfPresent(MemoState.self, forKey: .state) ?? .normal
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        attachments = try c.decodeList([Attachment].self, forKey: .attachments)
        relations = try c.decodeList([MemoRelation].self, forKey: .relations)
        reactions = try c.decodeList([Reaction].self, forKey: .reactions)
        tags = try c.decodeList([String].self, forKey: .tags)
        property = try c.decodeIfPresent(Property.self, forKey: .property)
        snippet = try c.decodeIfPresent(String.self, forKey: .snippet) ?? ""
        parent = try c.decodeIfPresent(String.self, forKey: .parent)
        space = try c.decodeIfPresent(String.self, forKey: .space)
        location = try c.decodeIfPresent(Location.self, forKey: .location)
        createTime = try c.decodeIfPresent(Date.self, forKey: .createTime)
        updateTime = try c.decodeIfPresent(Date.self, forKey: .updateTime)
        commentCount = c.decodeInt(forKey: .commentCount) ?? 0
    }
}

/// A directed link from one memo to another.
public struct MemoRelation: Codable, Sendable, Hashable {
    public var memo: MemoRef
    public var relatedMemo: MemoRef
    public var type: String?

    public struct MemoRef: Codable, Sendable, Hashable {
        public var name: String
        public var snippet: String?
    }
}

/// An emoji reaction on a memo.
public struct Reaction: Codable, Sendable, Hashable {
    /// Resource name, `memos/{memo}/reactions/{reaction}`.
    public var name: String?
    /// Creator resource name, `users/{user}`.
    public var creator: String
    /// The reaction, such as `"👍"`.
    public var reactionType: String
    public var createTime: Date?
}

// MARK: - Requests

/// The fields of a new memo.
public struct NewMemo: Encodable, Sendable {
    public var content: String
    public var visibility: Visibility
    /// Attachment resource names (`attachments/{id}`) to attach.
    public var attachments: [String]
    /// Set to create a comment on another memo (`memos/{memo}`).
    public var parent: String?
    public var location: Memo.Location?
    public var createTime: Date?

    public init(content: String, visibility: Visibility = .private, attachments: [String] = [],
                parent: String? = nil, location: Memo.Location? = nil, createTime: Date? = nil) {
        self.content = content
        self.visibility = visibility
        self.attachments = attachments
        self.parent = parent
        self.location = location
        self.createTime = createTime
    }

    enum CodingKeys: String, CodingKey { case content, visibility, attachments, parent, location, createTime }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(content, forKey: .content)
        try c.encode(visibility, forKey: .visibility)
        if !attachments.isEmpty { try c.encode(attachments.map(ResourceRef.init), forKey: .attachments) }
        try c.encodeIfPresent(parent, forKey: .parent)
        try c.encodeIfPresent(location, forKey: .location)
        try c.encodeIfPresent(createTime, forKey: .createTime)
    }
}

/// A partial update to a memo. Only the fields you set are sent, and the update mask is built for you.
///
/// ```swift
/// var update = MemoUpdate()
/// update.pinned = true
/// let memo = try await client.updateMemo("memos/abc", update)
/// ```
public struct MemoUpdate: Sendable {
    public var content: String?
    public var visibility: Visibility?
    public var pinned: Bool?
    public var state: MemoState?
    /// Attachment resource names. Replaces the memo's full set.
    public var attachments: [String]?
    public var location: Memo.Location?
    public var createTime: Date?

    public init(content: String? = nil, visibility: Visibility? = nil, pinned: Bool? = nil, state: MemoState? = nil,
                attachments: [String]? = nil, location: Memo.Location? = nil, createTime: Date? = nil) {
        self.content = content
        self.visibility = visibility
        self.pinned = pinned
        self.state = state
        self.attachments = attachments
        self.location = location
        self.createTime = createTime
    }

    /// Proto field paths for the `updateMask` query parameter.
    public var updateMask: [String] {
        var mask: [String] = []
        if content != nil { mask.append("content") }
        if visibility != nil { mask.append("visibility") }
        if pinned != nil { mask.append("pinned") }
        if state != nil { mask.append("state") }
        if attachments != nil { mask.append("attachments") }
        if location != nil { mask.append("location") }
        if createTime != nil { mask.append("create_time") }
        return mask
    }

    var isEmpty: Bool { updateMask.isEmpty }

    struct Body: Encodable {
        let name: String
        let update: MemoUpdate

        enum CodingKeys: String, CodingKey { case name, content, visibility, pinned, state, attachments, location, createTime }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(update.content, forKey: .content)
            try c.encodeIfPresent(update.visibility, forKey: .visibility)
            try c.encodeIfPresent(update.pinned, forKey: .pinned)
            try c.encodeIfPresent(update.state, forKey: .state)
            try c.encodeIfPresent(update.attachments?.map(ResourceRef.init), forKey: .attachments)
            try c.encodeIfPresent(update.location, forKey: .location)
            try c.encodeIfPresent(update.createTime, forKey: .createTime)
        }
    }
}

struct ResourceRef: Encodable { let name: String }
