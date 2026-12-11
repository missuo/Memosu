import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Instance & authentication

extension MemosClient {
    /// The instance profile (version, access mode). Works without a token.
    public func instanceProfile() async throws -> InstanceProfile {
        do {
            return try await send("GET", "api/instance/profile")
        } catch MemosError.notFound {
            // Servers older than 26.10 only serve /api/v1.
            throw MemosError.unsupportedServer(message: nil)
        }
    }

    /// The user the token belongs to.
    public func currentUser() async throws -> User {
        struct Response: Decodable { var user: User }
        let res: Response = try await send("GET", "api/auth/me")
        return res.user
    }

    /// Signs in with a username and password and returns a short-lived access token.
    ///
    /// For long-lived clients, follow with ``createPersonalAccessToken(for:description:expiresInDays:)``
    /// using a client built from ``SignInResult/accessToken``, and store the personal access token instead.
    public func signIn(username: String, password: String) async throws -> SignInResult {
        struct Body: Encodable {
            struct Credentials: Encodable { var username: String; var password: String }
            var passwordCredentials: Credentials
        }
        return try await send("POST", "api/auth/signin",
                              body: Body(passwordCredentials: .init(username: username, password: password)))
    }

    /// Signs in with a password and exchanges the session for a personal access token.
    /// Returns a client authorized with the new token, and the signed-in user.
    public func signInForPersonalAccessToken(username: String, password: String,
                                             tokenDescription: String = "MemosKit") async throws -> (client: MemosClient, user: User) {
        let session = try await signIn(username: username, password: password)
        let shortLived = withToken(session.accessToken)
        let created = try await shortLived.createPersonalAccessToken(for: session.user.name, description: tokenDescription)
        return (withToken(created.token), session.user)
    }
}

// MARK: - Users

extension MemosClient {
    /// Fetches a user by resource name (`users/{username}`).
    public func user(_ name: String) async throws -> User {
        try await send("GET", "api/\(name)")
    }

    /// Memo statistics for a user: counts, tags, and timestamps for a heatmap.
    public func userStats(_ user: String) async throws -> UserStats {
        try await send("GET", "api/\(user):getStats")
    }

    public func personalAccessTokens(for user: String) async throws -> [PersonalAccessToken] {
        struct Response: Decodable { var personalAccessTokens: [PersonalAccessToken]? }
        let res: Response = try await send("GET", "api/\(user)/personalAccessTokens")
        return res.personalAccessTokens ?? []
    }

    /// Creates a personal access token. `expiresInDays == 0` means it never expires.
    public func createPersonalAccessToken(for user: String, description: String,
                                          expiresInDays: Int = 0) async throws -> CreatedAccessToken {
        struct Body: Encodable { var description: String; var expiresInDays: Int }
        return try await send("POST", "api/\(user)/personalAccessTokens",
                              body: Body(description: description, expiresInDays: expiresInDays))
    }

    /// Deletes a personal access token (`users/{user}/personalAccessTokens/{id}`).
    public func deletePersonalAccessToken(_ name: String) async throws {
        try await sendRaw("DELETE", "api/\(name)")
    }
}

// MARK: - Memos

extension MemosClient {
    /// Lists one page of memos.
    public func listMemos(_ query: MemoQuery = MemoQuery()) async throws -> Page<Memo> {
        struct Response: Decodable { var memos: [Memo]?; var nextPageToken: String? }
        let res: Response = try await send("GET", "api/memos", query: query.queryItems)
        let token = res.nextPageToken.flatMap { $0.isEmpty ? nil : $0 }
        return Page(items: res.memos ?? [], nextPageToken: token)
    }

    /// Streams every memo matching `query`, fetching pages as needed.
    public func allMemos(_ query: MemoQuery = MemoQuery()) -> AsyncThrowingStream<Memo, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var q = query
                do {
                    repeat {
                        let page = try await listMemos(q)
                        for memo in page.items { continuation.yield(memo) }
                        q.pageToken = page.nextPageToken
                    } while q.pageToken != nil && !Task.isCancelled
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Fetches one memo by resource name (`memos/{memo}`).
    public func memo(_ name: String) async throws -> Memo {
        try await send("GET", "api/\(name)")
    }

    /// Creates a memo, or a comment when ``NewMemo/parent`` is set.
    /// - Parameter id: Optional custom UID (`[a-zA-Z0-9-]`, up to 36 characters).
    public func createMemo(_ memo: NewMemo, id: String? = nil) async throws -> Memo {
        let query = id.map { [URLQueryItem(name: "memoId", value: $0)] } ?? []
        return try await send("POST", "api/memos", query: query, body: memo)
    }

    /// Applies a partial update. Only fields set on `update` change.
    public func updateMemo(_ name: String, _ update: MemoUpdate) async throws -> Memo {
        guard !update.isEmpty else { return try await memo(name) }
        let query = [URLQueryItem(name: "updateMask", value: update.updateMask.joined(separator: ","))]
        return try await send("PATCH", "api/\(name)", query: query, body: MemoUpdate.Body(name: name, update: update))
    }

    /// Deletes a memo and its comments.
    public func deleteMemo(_ name: String) async throws {
        try await sendRaw("DELETE", "api/\(name)")
    }

    public func setPinned(_ name: String, _ pinned: Bool) async throws -> Memo {
        try await updateMemo(name, MemoUpdate(pinned: pinned))
    }

    public func archive(_ name: String) async throws -> Memo {
        try await updateMemo(name, MemoUpdate(state: .archived))
    }

    public func restore(_ name: String) async throws -> Memo {
        try await updateMemo(name, MemoUpdate(state: .normal))
    }

    // MARK: Comments

    /// Lists the comments on a memo, oldest first.
    public func comments(on memo: String, pageSize: Int = 100, pageToken: String? = nil) async throws -> Page<Memo> {
        try await listMemos(MemoQuery(filter: .comments(of: memo), orderBy: "create_time asc",
                                      pageSize: pageSize, pageToken: pageToken))
    }

    /// Adds a comment to a memo.
    public func createComment(on memo: String, content: String, visibility: Visibility = .private,
                              attachments: [String] = []) async throws -> Memo {
        try await createMemo(NewMemo(content: content, visibility: visibility, attachments: attachments, parent: memo))
    }

    // MARK: Reactions

    /// Adds an emoji reaction (or returns the existing one).
    public func react(to memo: String, with emoji: String) async throws -> Reaction {
        struct Body: Encodable { struct R: Encodable { var reactionType: String }; var reaction: R }
        return try await send("POST", "api/\(memo)/reactions", body: Body(reaction: .init(reactionType: emoji)))
    }

    /// Removes a reaction (`memos/{memo}/reactions/{reaction}`).
    public func deleteReaction(_ name: String) async throws {
        try await sendRaw("DELETE", "api/\(name)")
    }

    // MARK: Attachments on a memo

    /// Replaces the full set of attachments on a memo.
    public func setAttachments(_ attachments: [String], on memo: String) async throws {
        struct Body: Encodable { var name: String; var attachments: [ResourceRef] }
        try await sendRaw("PATCH", "api/\(memo)/attachments",
                          body: try Self.encoder.encode(Body(name: memo, attachments: attachments.map(ResourceRef.init))))
    }
}

// MARK: - Attachments

extension MemosClient {
    /// Uploads a file. Attach it to a memo by passing its ``Attachment/name`` in ``NewMemo/attachments``.
    public func createAttachment(_ attachment: NewAttachment) async throws -> Attachment {
        try await send("POST", "api/attachments", body: attachment)
    }

    /// Lists the caller's attachments, newest first.
    public func listAttachments(pageSize: Int = 50, pageToken: String? = nil, filter: String? = nil) async throws -> Page<Attachment> {
        struct Response: Decodable { var attachments: [Attachment]?; var nextPageToken: String? }
        var q = [URLQueryItem(name: "pageSize", value: String(pageSize))]
        if let pageToken, !pageToken.isEmpty { q.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        if let filter, !filter.isEmpty { q.append(URLQueryItem(name: "filter", value: filter)) }
        let res: Response = try await send("GET", "api/attachments", query: q)
        let token = res.nextPageToken.flatMap { $0.isEmpty ? nil : $0 }
        return Page(items: res.attachments ?? [], nextPageToken: token)
    }

    public func attachment(_ name: String) async throws -> Attachment {
        try await send("GET", "api/\(name)")
    }

    public func deleteAttachment(_ name: String) async throws {
        try await sendRaw("DELETE", "api/\(name)")
    }

    /// Downloads an attachment's file (or thumbnail) with this client's credentials.
    public func download(_ attachment: Attachment, thumbnail: Bool = false) async throws -> Data {
        guard let url = fileURL(for: attachment, thumbnail: thumbnail) else {
            throw MemosError.invalidURL(attachment.filePath(thumbnail: thumbnail))
        }
        let (data, response) = try await session.data(for: authorizedRequest(for: url))
        guard let http = response as? HTTPURLResponse else { throw MemosError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw Self.error(status: http.statusCode, data: data) }
        return data
    }
}
