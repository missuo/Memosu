import Foundation

/// A file attached to a memo.
public struct Attachment: Codable, Sendable, Hashable, Identifiable {
    /// Resource name, `attachments/{attachment}`.
    public var name: String
    public var creator: String?
    public var filename: String
    /// MIME type, such as `image/png`.
    public var type: String
    /// Set when the file lives outside the instance's storage.
    public var externalLink: String?
    /// The memo this attachment belongs to (`memos/{memo}`), if any.
    public var memo: String?
    /// Size in bytes.
    public var size: Int64
    public var createTime: Date?

    public var id: String { name }
    public var uid: String { name.resourceID }
    public var isImage: Bool { type.hasPrefix("image/") }
    public var isVideo: Bool { type.hasPrefix("video/") }
    public var isAudio: Bool { type.hasPrefix("audio/") }

    /// Path of the file relative to the instance root: `/file/attachments/{id}/{filename}`.
    ///
    /// Pass `thumbnail: true` for a server-generated JPEG thumbnail of an image.
    /// Use ``MemosClient/fileURL(for:thumbnail:)`` to get an absolute URL; the request still needs
    /// the bearer token unless the memo is public.
    public func filePath(thumbnail: Bool = false) -> String {
        if let externalLink, !externalLink.isEmpty { return externalLink }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        let encoded = filename.addingPercentEncoding(withAllowedCharacters: allowed) ?? filename
        return "/file/\(name)/\(encoded)" + (thumbnail && isImage ? "?thumbnail=true" : "")
    }

    enum CodingKeys: String, CodingKey { case name, creator, filename, type, externalLink, memo, size, createTime }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        creator = try c.decodeIfPresent(String.self, forKey: .creator)
        filename = try c.decodeIfPresent(String.self, forKey: .filename) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        externalLink = try c.decodeIfPresent(String.self, forKey: .externalLink)
        memo = try c.decodeIfPresent(String.self, forKey: .memo)
        size = c.decodeInt64(forKey: .size) ?? 0
        createTime = try c.decodeIfPresent(Date.self, forKey: .createTime)
    }
}

/// The contents of a file to upload.
public struct NewAttachment: Encodable, Sendable {
    public var filename: String
    /// MIME type, such as `image/jpeg`.
    public var type: String
    public var content: Data
    /// Attach directly to an existing memo (`memos/{memo}`).
    public var memo: String?

    public init(filename: String, type: String, content: Data, memo: String? = nil) {
        self.filename = filename
        self.type = type
        self.content = content
        self.memo = memo
    }
    // `Data` encodes as base64, which is how proto3 JSON represents `bytes`.
}
