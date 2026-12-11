import Foundation

public struct User: Codable, Sendable, Hashable, Identifiable {
    /// Resource name, `users/{username}`.
    public var name: String
    public var username: String
    public var displayName: String?
    public var email: String?
    /// Usually a server-relative path such as `/file/users/{username}/avatar`.
    public var avatarUrl: String?
    public var description: String?
    public var role: Role?
    public var state: MemoState?
    public var createTime: Date?
    public var updateTime: Date?

    public var id: String { name }
    /// The display name, falling back to the username.
    public var title: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return username
    }

    public enum Role: String, Codable, Sendable, Hashable {
        case unspecified = "ROLE_UNSPECIFIED"
        case admin = "ADMIN"
        case user = "USER"

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Role(rawValue: raw) ?? .unspecified
        }
    }
}

/// Aggregate statistics about a user's memos.
public struct UserStats: Codable, Sendable, Hashable {
    /// Resource name, `users/{user}/stats`.
    public var name: String?
    public var totalMemoCount: Int
    public var memoTypeStats: MemoTypeStats?
    /// Tag → memo count.
    public var tagCounts: [String: Int]
    /// Resource names of pinned memos.
    public var pinnedMemos: [String]
    /// Creation time of every memo, for activity heatmaps.
    public var memoCreatedTimestamps: [Date]
    public var memoUpdatedTimestamps: [Date]
    public var attachmentStorageBytes: Int64?

    public struct MemoTypeStats: Codable, Sendable, Hashable {
        public var linkCount: Int
        public var codeCount: Int
        public var todoCount: Int
        public var undoCount: Int

        enum CodingKeys: String, CodingKey { case linkCount, codeCount, todoCount, undoCount }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            linkCount = c.decodeInt(forKey: .linkCount) ?? 0
            codeCount = c.decodeInt(forKey: .codeCount) ?? 0
            todoCount = c.decodeInt(forKey: .todoCount) ?? 0
            undoCount = c.decodeInt(forKey: .undoCount) ?? 0
        }
    }

    enum CodingKeys: String, CodingKey {
        case name, totalMemoCount, memoTypeStats, tagCounts, pinnedMemos, memoCreatedTimestamps, memoUpdatedTimestamps,
             attachmentStorageBytes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        totalMemoCount = c.decodeInt(forKey: .totalMemoCount) ?? 0
        memoTypeStats = try c.decodeIfPresent(MemoTypeStats.self, forKey: .memoTypeStats)
        tagCounts = try c.decodeIfPresent([String: Int].self, forKey: .tagCounts) ?? [:]
        pinnedMemos = try c.decodeList([String].self, forKey: .pinnedMemos)
        memoCreatedTimestamps = try c.decodeList([Date].self, forKey: .memoCreatedTimestamps)
        memoUpdatedTimestamps = try c.decodeList([Date].self, forKey: .memoUpdatedTimestamps)
        attachmentStorageBytes = c.decodeInt64(forKey: .attachmentStorageBytes)
    }
}

/// Returned by password sign-in.
public struct SignInResult: Decodable, Sendable {
    public var user: User
    /// A short-lived access token. Exchange it for a personal access token for long-lived clients.
    public var accessToken: String
    public var accessTokenExpireTime: Date?
}

/// A personal access token's metadata (the secret is only returned once, on creation).
public struct PersonalAccessToken: Decodable, Sendable, Hashable {
    public var name: String
    public var description: String?
    public var createTime: Date?
    public var expireTime: Date?
    public var lastUseTime: Date?
}

/// A newly created personal access token, including its secret.
public struct CreatedAccessToken: Decodable, Sendable {
    public var personalAccessToken: PersonalAccessToken?
    /// The secret. Store it securely; the server never returns it again.
    public var token: String
}
