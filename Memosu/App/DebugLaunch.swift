#if DEBUG
import MemosKit
import UIKit

/// Debug-only hooks for simulator testing, driven by environment variables
/// (pass them with `SIMCTL_CHILD_` prefixes to `xcrun simctl launch`):
///
/// - `MEMOSU_DEBUG_HOST` + `MEMOSU_DEBUG_TOKEN`: sign in without the login UI.
/// - `MEMOSU_DEBUG_SCREEN`: open `compose`, `detail`, `settings`, `resources`, `explore`, `archived` or `sidebar`.
/// - `MEMOSU_DEBUG_RESET=1`: remove all accounts first.
/// - `MEMOSU_DEBUG_COMPOSE_TEXT`: text the `compose` screen starts with.
/// - `MEMOSU_DEBUG_LANG`: `zh-Hans`, `en`, … saves the app language; it applies from the next launch,
///   so launch twice. `MEMOSU_DEBUG_LANG=system` goes back to the device language.
enum DebugLaunch {
    static let env = ProcessInfo.processInfo.environment

    static func applyLanguage() {
        guard let lang = env["MEMOSU_DEBUG_LANG"] else { return }
        let defaults = UserDefaults.standard
        if lang == "system" {
            defaults.removeObject(forKey: "AppleLanguages")
            defaults.removeObject(forKey: "AppleLocale")
        } else {
            defaults.set([lang], forKey: "AppleLanguages")
            defaults.set(lang.hasPrefix("zh") ? "zh_CN" : lang.replacingOccurrences(of: "-", with: "_"), forKey: "AppleLocale")
        }
    }

    static func run() async {
        if env["MEMOSU_DEBUG_RESET"] == "1" {
            for a in AccountStore.shared.accounts { AccountStore.shared.remove(a) }
        }
        if AccountStore.shared.current == nil,
           let host = env["MEMOSU_DEBUG_HOST"], let token = env["MEMOSU_DEBUG_TOKEN"],
           let url = MemosClient.normalizeBaseURL(host) {
            let client = MemosClient(baseURL: url, token: token, session: AccountStore.session)
            if let user = try? await client.currentUser() {
                AccountStore.shared.add(Account(host: url.absoluteString, token: token, username: user.username,
                                                userName: user.name, displayName: user.title, avatarUrl: user.avatarUrl))
            }
        }
        guard let screen = env["MEMOSU_DEBUG_SCREEN"] else { return }
        try? await Task.sleep(for: .seconds(2.5))
        guard let root = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first,
              let split = root.children.first as? UISplitViewController else { return }
        let nav = split.isCollapsed
            ? split.viewController(for: .primary) as? UINavigationController
            : split.viewController(for: .secondary) as? UINavigationController
        switch screen {
        case "compose":
            root.present(ComposeViewController.wrapped(mode: .create(initialText: env["MEMOSU_DEBUG_COMPOSE_TEXT"])), animated: false)
        case "settings":
            root.present(UINavigationController(rootViewController: SettingsViewController()), animated: false)
        case "resources":
            nav?.pushViewController(ResourcesViewController(), animated: false)
        case "explore":
            nav?.pushViewController(MemoListViewController(source: .explore), animated: false)
        case "archived":
            nav?.pushViewController(MemoListViewController(source: .archived), animated: false)
        case "sidebar":
            if split.isCollapsed { nav?.popToRootViewController(animated: false) } else { split.show(.primary) }
        case "detail":
            guard let client = AppState.shared.client,
                  let memo = try? await client.listMemos(.timeline(filter: .hasAttachments(), pageSize: 1)).items.first
            else { return }
            nav?.pushViewController(MemoDetailViewController(memo: memo), animated: false)
        default: break
        }
    }
}
#endif
