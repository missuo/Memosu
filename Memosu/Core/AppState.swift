import Foundation
import MemosKit

extension Notification.Name {
    static let statsDidChange = Notification.Name("Memosu.statsDidChange")
}

/// Per-session state shared across screens: the signed-in user, their stats and a small user cache.
final class AppState {
    static let shared = AppState()

    private(set) var user: User?
    private(set) var stats: UserStats?
    private(set) var profile: InstanceProfile?
    private var users: [String: User] = [:]
    private var userTasks: [String: Task<User?, Never>] = [:]
    private var statsTask: Task<Void, Never>?

    var client: MemosClient? { AccountStore.shared.client }

    /// Tags sorted by usage, then name.
    var tags: [(name: String, count: Int)] {
        (stats?.tagCounts ?? [:])
            .map { (name: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func reset() {
        statsTask?.cancel()
        user = nil
        stats = nil
        profile = nil
        users = [:]
        userTasks = [:]
        NotificationCenter.default.post(name: .statsDidChange, object: nil)
    }

    /// Reloads the current user, instance profile and stats.
    func refresh() {
        statsTask?.cancel()
        guard let client, let account = AccountStore.shared.current else { return }
        statsTask = Task {
            async let me = try? client.currentUser()
            async let profile = try? client.instanceProfile()
            async let stats = try? client.userStats(account.userName)
            let (u, p, s) = await (me, profile, stats)
            guard !Task.isCancelled else { return }
            if let u {
                user = u
                users[u.name] = u
                var updated = account
                updated.displayName = u.title
                updated.avatarUrl = u.avatarUrl
                if updated != account { AccountStore.shared.update(updated) }
            }
            if let p { self.profile = p }
            if let s { self.stats = s }
            NotificationCenter.default.post(name: .statsDidChange, object: nil)
        }
    }

    func cachedUser(_ name: String) -> User? { users[name] }

    /// Fetches (and caches) another user, used to show creators in Explore.
    func user(_ name: String) async -> User? {
        if let u = users[name] { return u }
        if let t = userTasks[name] { return await t.value }
        guard let client else { return nil }
        let task = Task<User?, Never> { try? await client.user(name) }
        userTasks[name] = task
        let u = await task.value
        users[name] = u
        userTasks[name] = nil
        return u
    }

    func avatarURL(for user: User?) -> URL? {
        guard let path = user?.avatarUrl, !path.isEmpty else { return nil }
        return client?.resolve(path)
    }
}
