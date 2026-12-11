import Foundation

/// Builds CEL filter expressions for ``MemosClient/listMemos(_:)``.
///
/// ```swift
/// let filter: MemoFilter = .topLevel && .tag("work") && .contentContains("roadmap")
/// ```
public struct MemoFilter: Sendable, Hashable, CustomStringConvertible, ExpressibleByStringLiteral {
    /// The raw CEL expression.
    public var expression: String

    public init(_ expression: String) { self.expression = expression }
    public init(stringLiteral value: String) { self.expression = value }

    public var description: String { expression }

    /// Quotes a value as a CEL string literal.
    public static func quote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    // MARK: Combinators

    public static func && (lhs: MemoFilter, rhs: MemoFilter) -> MemoFilter {
        MemoFilter("(\(lhs.expression)) && (\(rhs.expression))")
    }

    public static func || (lhs: MemoFilter, rhs: MemoFilter) -> MemoFilter {
        MemoFilter("(\(lhs.expression)) || (\(rhs.expression))")
    }

    public static prefix func ! (f: MemoFilter) -> MemoFilter { MemoFilter("!(\(f.expression))") }

    /// Joins filters with `&&`, skipping `nil`s. Returns `nil` when nothing is left.
    public static func all(_ filters: [MemoFilter?]) -> MemoFilter? {
        let parts = filters.compactMap { $0 }
        guard var result = parts.first else { return nil }
        for f in parts.dropFirst() { result = result && f }
        return result
    }

    // MARK: Fields

    /// Top-level memos only (excludes comments).
    public static let topLevel = MemoFilter("parent == null")
    /// The comments on a memo (`memos/{memo}`).
    public static func comments(of memo: String) -> MemoFilter { MemoFilter("parent == \(quote(memo))") }
    /// Memos by a creator (`users/{user}`).
    public static func creator(_ user: String) -> MemoFilter { MemoFilter("creator == \(quote(user))") }
    public static func tag(_ tag: String) -> MemoFilter { MemoFilter("\(quote(tag)) in tags") }
    public static func contentContains(_ text: String) -> MemoFilter { MemoFilter("content.contains(\(quote(text)))") }
    public static func visibility(_ v: Visibility) -> MemoFilter { MemoFilter("visibility == \(quote(v.rawValue))") }
    public static func visibility(in values: [Visibility]) -> MemoFilter {
        MemoFilter("visibility in [\(values.map { quote($0.rawValue) }.joined(separator: ", "))]")
    }
    public static func pinned(_ value: Bool = true) -> MemoFilter { MemoFilter("pinned == \(value)") }
    public static func hasTaskList(_ value: Bool = true) -> MemoFilter { MemoFilter("has_task_list == \(value)") }
    public static func hasIncompleteTasks(_ value: Bool = true) -> MemoFilter { MemoFilter("has_incomplete_tasks == \(value)") }
    public static func hasLink(_ value: Bool = true) -> MemoFilter { MemoFilter("has_link == \(value)") }
    public static func hasCode(_ value: Bool = true) -> MemoFilter { MemoFilter("has_code == \(value)") }
    public static func hasAttachments(_ value: Bool = true) -> MemoFilter { MemoFilter("has_attachments == \(value)") }
    public static func hasImage(_ value: Bool = true) -> MemoFilter { MemoFilter("has_image == \(value)") }
    /// Memos created at or after `date`.
    public static func createdAfter(_ date: Date) -> MemoFilter { MemoFilter("created_ts >= \(timestamp(date))") }
    /// Memos created before `date`.
    public static func createdBefore(_ date: Date) -> MemoFilter { MemoFilter("created_ts < \(timestamp(date))") }
    /// Memos updated at or after `date`.
    public static func updatedAfter(_ date: Date) -> MemoFilter { MemoFilter("updated_ts >= \(timestamp(date))") }

    /// A CEL timestamp literal, `timestamp("2025-01-01T00:00:00Z")`.
    public static func timestamp(_ date: Date) -> String {
        "timestamp(\(quote(date.formatted(.iso8601))))"
    }
}

/// Parameters for listing memos.
public struct MemoQuery: Sendable, Hashable {
    public var filter: MemoFilter?
    /// `.normal` (default) or `.archived` (the caller's own archived memos).
    public var state: MemoState
    /// AIP-132 order, e.g. `"pinned desc, create_time desc"`. Fields: pinned, create_time, update_time, name.
    public var orderBy: String?
    /// 1...1000; the server defaults to 50.
    public var pageSize: Int?
    public var pageToken: String?

    public init(filter: MemoFilter? = nil, state: MemoState = .normal, orderBy: String? = nil,
                pageSize: Int? = nil, pageToken: String? = nil) {
        self.filter = filter
        self.state = state
        self.orderBy = orderBy
        self.pageSize = pageSize
        self.pageToken = pageToken
    }

    /// Top-level memos, pinned first then newest.
    public static func timeline(filter: MemoFilter? = nil, pageSize: Int = 30) -> MemoQuery {
        MemoQuery(filter: MemoFilter.all([.topLevel, filter]), orderBy: "pinned desc, create_time desc", pageSize: pageSize)
    }

    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let pageSize { items.append(URLQueryItem(name: "pageSize", value: String(pageSize))) }
        if let pageToken, !pageToken.isEmpty { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        if let filter, !filter.expression.isEmpty { items.append(URLQueryItem(name: "filter", value: filter.expression)) }
        if let orderBy { items.append(URLQueryItem(name: "orderBy", value: orderBy)) }
        if state == .archived { items.append(URLQueryItem(name: "state", value: state.rawValue)) }
        return items
    }
}
