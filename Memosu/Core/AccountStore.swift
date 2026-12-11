import Foundation
import MemosKit
import Security

struct Account: Codable, Hashable, Sendable {
    var id: String { "\(host)|\(username)" }
    var host: String
    var token: String
    var username: String
    var userName: String // resource name, users/{username}
    var displayName: String
    var avatarUrl: String?

    var baseURL: URL? { URL(string: host) }
    var client: MemosClient? { baseURL.map { MemosClient(baseURL: $0, token: token, session: AccountStore.session) } }
    var hostLabel: String { baseURL?.host() ?? host }
}

extension Notification.Name {
    static let accountDidChange = Notification.Name("Memosu.accountDidChange")
    static let memoDidChange = Notification.Name("Memosu.memoDidChange")
    static let memoDidDelete = Notification.Name("Memosu.memoDidDelete")
    static let memosNeedReload = Notification.Name("Memosu.memosNeedReload")
    /// The account list changed (added, removed, or synced from another device) without switching accounts.
    static let accountsDidChange = Notification.Name("Memosu.accountsDidChange")
}

/// Persists signed-in accounts in the Keychain (tokens never touch UserDefaults).
///
/// With iCloud sync on, the list is one synchronizable Keychain item, so it travels through
/// iCloud Keychain (end-to-end encrypted) to the user's other devices. With it off, the item stays
/// on this device. Which account is active is always per device.
final class AccountStore {
    static let shared = AccountStore()

    /// Cookie-less session: password sign-in sets refresh cookies we never want to replay.
    nonisolated static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    private let service = "me.missuo.Memosu.accounts"
    private let currentKey = "Memosu.currentAccountID"

    private(set) var accounts: [Account] = []
    private(set) var current: Account?

    private init() {
        accounts = loadAccounts()
        let id = UserDefaults.standard.string(forKey: currentKey)
        current = accounts.first { $0.id == id } ?? accounts.first
    }

    var client: MemosClient? { current?.client }

    func add(_ account: Account) {
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        save()
        switchTo(account)
    }

    func update(_ account: Account) {
        guard let idx = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[idx] = account
        if current?.id == account.id { current = account }
        save()
    }

    func switchTo(_ account: Account) {
        current = account
        UserDefaults.standard.set(account.id, forKey: currentKey)
        NotificationCenter.default.post(name: .accountDidChange, object: nil)
    }

    func remove(_ account: Account) {
        accounts.removeAll { $0.id == account.id }
        save()
        NotificationCenter.default.post(name: .accountsDidChange, object: nil)
        if current?.id == account.id {
            current = accounts.first
            UserDefaults.standard.set(current?.id, forKey: currentKey)
            NotificationCenter.default.post(name: .accountDidChange, object: nil)
        }
    }

    // MARK: Keychain

    // MARK: iCloud

    var syncsWithICloud: Bool { Preferences.syncAccountsWithICloud }

    func setSyncsWithICloud(_ on: Bool) {
        Preferences.syncAccountsWithICloud = on
        if on {
            // Merge what other devices already put in iCloud, then move this device's list there.
            accounts = Self.merge(read(synced: true) ?? [], accounts)
            if write(accounts, synced: true) { deleteItem(synced: false) }
        } else {
            // Keep a copy here; the iCloud copy stays for the user's other devices.
            write(accounts, synced: false)
        }
        NotificationCenter.default.post(name: .accountsDidChange, object: nil)
    }

    /// Picks up accounts added or removed on other devices. Called when the app comes to the foreground.
    func reloadFromKeychain() {
        let fresh = loadAccounts()
        guard fresh != accounts else { return }
        accounts = fresh
        if let current, let updated = fresh.first(where: { $0.id == current.id }) {
            self.current = updated
            NotificationCenter.default.post(name: .accountsDidChange, object: nil)
        } else {
            current = fresh.first
            UserDefaults.standard.set(current?.id, forKey: currentKey)
            NotificationCenter.default.post(name: .accountDidChange, object: nil)
        }
    }

    // MARK: Keychain

    private func save() {
        if syncsWithICloud, write(accounts, synced: true) {
            deleteItem(synced: false)
        } else {
            write(accounts, synced: false)
        }
    }

    private func loadAccounts() -> [Account] {
        let local = read(synced: false)
        guard syncsWithICloud else { return local ?? read(synced: true) ?? [] }
        let synced = read(synced: true) ?? []
        guard let local, !local.isEmpty else { return synced }
        // First launch with sync on (or after turning it back on): fold local accounts into iCloud.
        let merged = Self.merge(synced, local)
        if write(merged, synced: true) { deleteItem(synced: false) }
        return merged
    }

    private static func merge(_ base: [Account], _ extra: [Account]) -> [Account] {
        var result = base
        for a in extra where !result.contains(where: { $0.id == a.id }) { result.append(a) }
        return result
    }

    private func baseQuery(synced: Bool) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "accounts",
            kSecAttrSynchronizable as String: synced ? kCFBooleanTrue! : kCFBooleanFalse!,
        ]
    }

    @discardableResult
    private func write(_ list: [Account], synced: Bool) -> Bool {
        guard let data = try? JSONEncoder().encode(list) else { return false }
        let query = baseQuery(synced: synced)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    private func read(synced: Bool) -> [Account]? {
        var query = baseQuery(synced: synced)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode([Account].self, from: data)
    }

    private func deleteItem(synced: Bool) {
        SecItemDelete(baseQuery(synced: synced) as CFDictionary)
    }
}

/// Small per-account preferences and drafts.
enum Preferences {
    static var syncAccountsWithICloud: Bool {
        get { UserDefaults.standard.object(forKey: "Memosu.syncAccounts") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "Memosu.syncAccounts") }
    }

    static var defaultVisibility: Visibility {
        get { Visibility(rawValue: UserDefaults.standard.string(forKey: "Memosu.defaultVisibility") ?? "") ?? .private }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "Memosu.defaultVisibility") }
    }

    private static func draftKey() -> String { "Memosu.draft.\(AccountStore.shared.current?.id ?? "-")" }

    static var draft: String? {
        get { UserDefaults.standard.string(forKey: draftKey()) }
        set {
            if let newValue, !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                UserDefaults.standard.set(newValue, forKey: draftKey())
            } else {
                UserDefaults.standard.removeObject(forKey: draftKey())
            }
        }
    }
}
