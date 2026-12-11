import Foundation

/// Errors thrown by ``MemosClient``.
public enum MemosError: Error, LocalizedError, Sendable {
    /// The base URL or a path could not form a valid URL.
    case invalidURL(String)
    /// The token is missing, invalid, or expired (HTTP 401).
    case unauthorized(message: String?)
    /// The caller may not perform this action (HTTP 403).
    case forbidden(message: String?)
    /// The resource does not exist (HTTP 404).
    case notFound(message: String?)
    /// The server only speaks the removed `/api/v1` API (Memos older than 26.10), or the
    /// server rejected a legacy route with `410 Gone`.
    case unsupportedServer(message: String?)
    /// Any other non-2xx response. `code` is the gRPC status code from the body, when present.
    case server(status: Int, code: Int?, message: String?)
    /// The response could not be decoded.
    case decoding(underlying: Error, body: String?)
    /// The response was not HTTP.
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case let .invalidURL(s): "Invalid URL: \(s)"
        case let .unauthorized(m): m ?? "Unauthorized: the access token is invalid or expired."
        case let .forbidden(m): m ?? "Permission denied."
        case let .notFound(m): m ?? "Not found."
        case let .unsupportedServer(m): m ?? "This Memos server version is not supported. MemosKit requires Memos 26.10 or newer."
        case let .server(status, _, m): m.map { "\($0) (HTTP \(status))" } ?? "Request failed (HTTP \(status))."
        case let .decoding(e, _): "Could not decode the server response: \(e)"
        case .invalidResponse: "The server returned an invalid response."
        }
    }

    /// The HTTP status code, when the error came from a response.
    public var statusCode: Int? {
        switch self {
        case .unauthorized: 401
        case .forbidden: 403
        case .notFound: 404
        case .unsupportedServer: 410
        case let .server(status, _, _): status
        default: nil
        }
    }
}

struct ErrorBody: Decodable {
    var code: Int?
    var message: String?
}
