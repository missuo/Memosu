import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A client for the Memos REST API (Memos 26.10+, `/api/...` routes).
///
/// ```swift
/// let client = MemosClient(baseURL: URL(string: "https://memos.example.com")!,
///                          token: "memos_pat_...")
/// let me = try await client.currentUser()
/// let page = try await client.listMemos(.timeline())
/// let memo = try await client.createMemo(NewMemo(content: "Hello #memos"))
/// ```
///
/// `MemosClient` is a value type and `Sendable`; create one per account and share it freely.
public struct MemosClient: Sendable {
    /// The instance root, e.g. `https://memos.example.com` (a sub-path such as `/memos` is kept).
    public let baseURL: URL
    /// A personal access token (`memos_pat_...`) or a short-lived access token. `nil` for anonymous access.
    public let token: String?
    public let session: URLSession

    public init(baseURL: URL, token: String? = nil, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    /// Parses user input such as `memos.example.com` or `https://memos.example.com/` into a base URL.
    public static func normalizeBaseURL(_ input: String) -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.host != nil else { return nil }
        return url
    }

    /// A copy of this client that uses another token.
    public func withToken(_ token: String?) -> MemosClient {
        MemosClient(baseURL: baseURL, token: token, session: session)
    }

    // MARK: - URLs

    /// Builds an API URL under the base URL. `path` is relative, e.g. `"api/memos"`.
    public func url(_ path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw MemosError.invalidURL(baseURL.absoluteString)
        }
        var base = comps.percentEncodedPath
        if !base.hasSuffix("/") { base += "/" }
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        comps.percentEncodedPath = base + relative
        if !queryItems.isEmpty {
            comps.queryItems = queryItems
            // `+` would be decoded as a space by the server.
            comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = comps.url else { throw MemosError.invalidURL(path) }
        return url
    }

    /// Resolves a server-relative path (like an avatar URL or ``Attachment/filePath(thumbnail:)``) to an absolute URL.
    public func resolve(_ pathOrURL: String) -> URL? {
        let lower = pathOrURL.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
            return URL(string: pathOrURL)
        }
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: base + (pathOrURL.hasPrefix("/") ? pathOrURL : "/" + pathOrURL))
    }

    /// Absolute URL of an attachment's file (or its thumbnail).
    public func fileURL(for attachment: Attachment, thumbnail: Bool = false) -> URL? {
        resolve(attachment.filePath(thumbnail: thumbnail))
    }

    /// A request for any instance URL (API or file), carrying the bearer token when it targets this instance.
    public func authorizedRequest(for url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        if let token, !token.isEmpty, url.host == baseURL.host {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    // MARK: - Transport

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.dataEncodingStrategy = .base64
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = Timestamp.parse(s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid timestamp \(s)"))
        }
        return d
    }()

    /// Sends a request without a body and decodes the JSON response.
    public func send<Response: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [],
                                          as type: Response.Type = Response.self) async throws -> Response {
        try decode(type, from: try await perform(method, path, query: query, body: nil))
    }

    /// Sends a request with a JSON body and decodes the JSON response.
    public func send<Body: Encodable, Response: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [],
                                                           body: Body, as type: Response.Type = Response.self) async throws -> Response {
        try decode(type, from: try await perform(method, path, query: query, body: try Self.encoder.encode(body)))
    }

    /// Sends a request and returns the raw response body.
    @discardableResult
    public func sendRaw(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        try await perform(method, path, query: query, body: body)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try Self.decoder.decode(T.self, from: data.isEmpty ? Data("{}".utf8) : data)
        } catch {
            throw MemosError.decoding(underlying: error, body: String(data: data.prefix(2048), encoding: .utf8))
        }
    }

    private func perform(_ method: String, _ path: String, query: [URLQueryItem], body: Data?) async throws -> Data {
        var req = authorizedRequest(for: try url(path, queryItems: query))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw MemosError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw Self.error(status: http.statusCode, data: data) }
        return data
    }

    static func error(status: Int, data: Data) -> MemosError {
        let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
        let message = body?.message
        switch status {
        case 401: return .unauthorized(message: message)
        case 403: return .forbidden(message: message)
        case 404: return .notFound(message: message)
        case 410: return .unsupportedServer(message: message)
        default: return .server(status: status, code: body?.code, message: message)
        }
    }
}

/// Parses RFC 3339 timestamps with or without fractional seconds.
enum Timestamp {
    static func parse(_ s: String) -> Date? {
        if let d = try? Date(s, strategy: .iso8601) { return d }
        let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return try? Date(s, strategy: withFraction)
    }
}
