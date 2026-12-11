import Foundation
import Testing
@testable import MemosKit

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

// MARK: - Decoding

@Suite struct DecodingTests {
    @Test func decodesMemoList() throws {
        struct Response: Decodable { var memos: [Memo]; var nextPageToken: String? }
        let res = try MemosClient.decoder.decode(Response.self, from: fixture("list_memos"))
        #expect(res.memos.count == 2)
        #expect(res.nextPageToken == "CAMQAw==")

        let memo = res.memos[0]
        #expect(memo.uid == "abc123")
        #expect(memo.pinned)
        #expect(memo.tags == ["inbox"])
        #expect(memo.commentCount == 2)
        #expect(memo.property?.hasIncompleteTasks == true)
        #expect(memo.attachments.first?.size == 222_445) // int64 encoded as a string
        #expect(memo.attachments.first?.isImage == true)
        #expect(memo.reactions.first?.reactionType == "👍")
        #expect(memo.reactions.first?.createTime != nil) // fractional seconds
        #expect(memo.createTime == Date(timeIntervalSince1970: 1_784_115_978))

        let comment = res.memos[1]
        #expect(comment.visibility == .unspecified) // unknown enum values do not fail decoding
        #expect(comment.isComment)
        #expect(comment.attachments.isEmpty)
        #expect(comment.createTime != nil)
    }

    @Test func decodesUserStats() throws {
        let stats = try MemosClient.decoder.decode(UserStats.self, from: fixture("user_stats"))
        #expect(stats.totalMemoCount == 4)
        #expect(stats.tagCounts["inbox"] == 2)
        #expect(stats.memoTypeStats?.todoCount == 3)
        #expect(stats.attachmentStorageBytes == 222_445)
        #expect(stats.memoCreatedTimestamps.count == 2)
    }
}

// MARK: - Requests

@Suite struct RequestTests {
    let client = MemosClient(baseURL: URL(string: "https://example.com/memos")!, token: "t")

    @Test func keepsBaseSubpath() throws {
        let url = try client.url("api/memos/abc")
        #expect(url.absoluteString == "https://example.com/memos/api/memos/abc")
    }

    @Test func encodesQuery() throws {
        let q = MemoQuery.timeline(filter: .tag("c++"), pageSize: 10)
        let url = try client.url("api/memos", queryItems: q.queryItems)
        let s = url.absoluteString
        #expect(s.contains("pageSize=10"))
        #expect(s.contains("c%2B%2B")) // `+` must not become a space
        #expect(s.contains("orderBy=pinned%20desc,%20create_time%20desc") || s.contains("orderBy=pinned%20desc%2C%20create_time%20desc"))
        #expect(!s.contains("state=")) // NORMAL is the default and is omitted
    }

    @Test func resolvesRelativePaths() {
        #expect(client.resolve("/file/users/alice/avatar")?.absoluteString == "https://example.com/memos/file/users/alice/avatar")
        #expect(client.resolve("https://cdn.example.org/a.png")?.absoluteString == "https://cdn.example.org/a.png")
    }

    @Test func normalizesUserInput() {
        #expect(MemosClient.normalizeBaseURL(" memos.example.com/ ")?.absoluteString == "https://memos.example.com")
        #expect(MemosClient.normalizeBaseURL("http://10.0.0.2:5230")?.absoluteString == "http://10.0.0.2:5230")
        #expect(MemosClient.normalizeBaseURL("") == nil)
    }

    @Test func onlySendsTokenToOwnHost() {
        let own = client.authorizedRequest(for: URL(string: "https://example.com/memos/file/x")!)
        let other = client.authorizedRequest(for: URL(string: "https://evil.example.net/x")!)
        #expect(own.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        #expect(other.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func attachmentPathsAreEscaped() throws {
        struct Response: Decodable { var memos: [Memo] }
        let memo = try MemosClient.decoder.decode(Response.self, from: fixture("list_memos")).memos[0]
        let attachment = try #require(memo.attachments.first)
        #expect(attachment.filePath() == "/file/attachments/img1/photo%201.png")
        #expect(attachment.filePath(thumbnail: true) == "/file/attachments/img1/photo%201.png?thumbnail=true")
    }

    @Test func buildsUpdateMaskAndBody() throws {
        let update = MemoUpdate(content: "x", pinned: true, attachments: ["attachments/a"])
        #expect(update.updateMask == ["content", "pinned", "attachments"])
        let json = try JSONSerialization.jsonObject(with: MemosClient.encoder.encode(MemoUpdate.Body(name: "memos/1", update: update))) as? [String: Any]
        #expect(json?["name"] as? String == "memos/1")
        #expect(json?["pinned"] as? Bool == true)
        #expect(json?["visibility"] == nil)
        #expect((json?["attachments"] as? [[String: String]])?.first?["name"] == "attachments/a")
    }

    @Test func encodesNewMemoAndAttachment() throws {
        let memo = try JSONSerialization.jsonObject(with: MemosClient.encoder.encode(
            NewMemo(content: "hi", visibility: .public, parent: "memos/p"))) as? [String: Any]
        #expect(memo?["visibility"] as? String == "PUBLIC")
        #expect(memo?["parent"] as? String == "memos/p")
        #expect(memo?["attachments"] == nil)

        let file = try JSONSerialization.jsonObject(with: MemosClient.encoder.encode(
            NewAttachment(filename: "a.txt", type: "text/plain", content: Data("hey".utf8)))) as? [String: Any]
        #expect(file?["content"] as? String == "aGV5") // bytes are base64
    }
}

// MARK: - Filters

@Suite struct FilterTests {
    @Test func quotesValues() {
        #expect(MemoFilter.contentContains(#"say "hi" \ bye"#).expression == #"content.contains("say \"hi\" \\ bye")"#)
    }

    @Test func combines() {
        let f: MemoFilter = .topLevel && (.tag("work") || .pinned())
        #expect(f.expression == #"(parent == null) && (("work" in tags) || (pinned == true))"#)
        #expect(MemoFilter.all([nil, .topLevel, nil])?.expression == "parent == null")
        #expect(MemoFilter.all([nil]) == nil)
    }

    @Test func visibilityList() {
        #expect(MemoFilter.visibility(in: [.public, .protected]).expression == #"visibility in ["PUBLIC", "PROTECTED"]"#)
    }
}

// MARK: - Errors (stubbed transport)

final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized) struct ErrorTests {
    func stubbedClient(status: Int, body: String) -> MemosClient {
        StubProtocol.handler = { _ in (status, Data(body.utf8)) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return MemosClient(baseURL: URL(string: "https://example.com")!, token: "t", session: URLSession(configuration: config))
    }

    @Test func mapsUnauthorized() async {
        let client = stubbedClient(status: 401, body: #"{"code":16,"message":"token expired"}"#)
        await #expect {
            _ = try await client.currentUser()
        } throws: { error in
            guard case let MemosError.unauthorized(message) = error else { return false }
            return message == "token expired"
        }
    }

    @Test func legacyServerIsReported() async {
        let client = stubbedClient(status: 404, body: "404 page not found")
        await #expect {
            _ = try await client.instanceProfile()
        } throws: { error in
            if case MemosError.unsupportedServer = error { return true }
            return false
        }
    }

    @Test func decodesEmptyBodies() async throws {
        let client = stubbedClient(status: 200, body: "")
        try await client.deleteMemo("memos/x")
    }
}

// MARK: - Live (opt-in)

/// Read-only checks against a real server. Run with:
/// `MEMOS_URL=https://... MEMOS_TOKEN=memos_pat_... swift test --filter LiveTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MEMOS_TOKEN"] != nil))
struct LiveTests {
    var client: MemosClient {
        let env = ProcessInfo.processInfo.environment
        return MemosClient(baseURL: URL(string: env["MEMOS_URL"]!)!, token: env["MEMOS_TOKEN"])
    }

    @Test func readsProfileUserAndMemos() async throws {
        let profile = try await client.instanceProfile()
        #expect(profile.version != nil)
        let me = try await client.currentUser()
        #expect(me.name.hasPrefix("users/"))
        _ = try await client.userStats(me.name)
        let page = try await client.listMemos(.timeline(pageSize: 5))
        #expect(page.items.allSatisfy { $0.parent == nil })
        _ = try await client.listAttachments(pageSize: 5)
        if let memo = page.items.first {
            let fetched = try await client.memo(memo.name)
            #expect(fetched.name == memo.name)
            _ = try await client.comments(on: memo.name)
        }
    }
}

@Suite struct TimestampFilterTests {
    @Test func usesCELTimestampLiterals() {
        let f = MemoFilter.createdAfter(Date(timeIntervalSince1970: 1_735_689_600))
        #expect(f.expression == #"created_ts >= timestamp("2025-01-01T00:00:00Z")"#)
    }
}
