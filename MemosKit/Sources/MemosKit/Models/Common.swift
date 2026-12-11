import Foundation

/// Who can read a memo.
public enum Visibility: String, Codable, Sendable, CaseIterable, Hashable {
    case unspecified = "VISIBILITY_UNSPECIFIED"
    /// Only the creator.
    case `private` = "PRIVATE"
    /// Signed-in users of the instance.
    case protected = "PROTECTED"
    /// Everyone, including anonymous visitors when the instance allows it.
    case `public` = "PUBLIC"
    /// Active members of the memo's space.
    case space = "SPACE"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Visibility(rawValue: raw) ?? .unspecified
    }
}

/// The lifecycle state of a memo.
public enum MemoState: String, Codable, Sendable, Hashable {
    case unspecified = "STATE_UNSPECIFIED"
    case normal = "NORMAL"
    case archived = "ARCHIVED"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MemoState(rawValue: raw) ?? .unspecified
    }
}

/// A page of results plus the token for the next page (`nil` when there are no more pages).
public struct Page<Element: Sendable>: Sendable {
    public var items: [Element]
    public var nextPageToken: String?

    public init(items: [Element], nextPageToken: String?) {
        self.items = items
        self.nextPageToken = nextPageToken
    }

    public var hasMore: Bool { nextPageToken != nil }
}

/// The public profile of a Memos instance (no authentication required).
public struct InstanceProfile: Codable, Sendable, Hashable {
    public var version: String?
    public var commit: String?
    public var demo: Bool?
    public var instanceUrl: String?
    public var accessMode: String?
    public var needsSetup: Bool?
}

extension KeyedDecodingContainer {
    /// Proto3 JSON encodes int64 as a string; accept both forms.
    func decodeInt64(forKey key: Key) -> Int64? {
        if let v = try? decodeIfPresent(Int64.self, forKey: key) { return v }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Int64(s) }
        return nil
    }

    func decodeInt(forKey key: Key) -> Int? { decodeInt64(forKey: key).map { Int($0) } }

    func decodeList<T: Decodable>(_ type: [T].Type, forKey key: Key) throws -> [T] {
        try decodeIfPresent(type, forKey: key) ?? []
    }
}

extension String {
    /// The last segment of a resource name, e.g. `"abc"` for `"memos/abc"`.
    var resourceID: String { split(separator: "/").last.map(String.init) ?? self }
}
