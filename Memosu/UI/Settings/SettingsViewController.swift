import MemosKit
import UIKit

final class SettingsViewController: UITableViewController {
    enum Section: Int, CaseIterable { case accounts, sync, preferences, about, openSource, signOut }

    private struct Link {
        let title: String
        let value: String?
        let url: String?
        var detail: String? = nil
    }

    static let sourceURL = "https://github.com/missuo/Memosu"

    init() { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError() }

    private var accounts: [Account] { AccountStore.shared.accounts }

    private var aboutRows: [Link] {
        [
            Link(title: L("Version"),
                 value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, url: nil),
            Link(title: L("Server Version"),
                 value: AppState.shared.profile?.version.map { "v\($0)" } ?? "–", url: nil),
            Link(title: L("Memos Documentation"), value: nil, url: "https://usememos.com/docs"),
        ]
    }

    /// The app's own source, then what it's built on.
    private var openSourceRows: [Link] {
        [
            Link(title: "Memosu", value: nil, url: Self.sourceURL,
                 detail: L("PolyForm Noncommercial License")),
            Link(title: "MemosKit", value: nil, url: Self.sourceURL + "/tree/main/MemosKit",
                 detail: L("Swift SDK for the Memos API, MIT License")),
            Link(title: "Fluent UI System Icons", value: nil, url: "https://github.com/microsoft/fluentui-system-icons",
                 detail: L("Icons by Microsoft, MIT License")),
        ]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L("Settings")
        tableView.register(MadeWithAirBuildFooter.self, forHeaderFooterViewReuseIdentifier: MadeWithAirBuildFooter.reuseIdentifier)
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(reload), name: .accountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(reload), name: .accountsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(reload), name: .statsDidChange, object: nil)
    }

    @objc private func reload() { tableView.reloadData() }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard Section(rawValue: section) == .signOut else { return nil }
        return tableView.dequeueReusableHeaderFooterView(withIdentifier: MadeWithAirBuildFooter.reuseIdentifier)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .accounts: accounts.count + 1
        case .sync, .preferences, .signOut: 1
        case .about: aboutRows.count
        case .openSource: openSourceRows.count
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .accounts: L("Accounts")
        case .preferences: L("Writing")
        case .about: L("About")
        case .openSource: L("Source Code")
        case .sync, .signOut: nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .accounts:
            L("Tap an account to switch to it. Swipe left to remove it.")
        case .sync:
            AccountStore.shared.syncsWithICloud
                ? L("Accounts and their access tokens are kept in iCloud Keychain, end-to-end encrypted, and appear on your other devices. Removing an account removes it everywhere.")
                : L("Accounts stay on this device only.")
        case .preferences:
            L("New memos start with this visibility. You can change it for each memo.")
        default:
            nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.imageProperties.tintColor = Theme.secondaryText
        switch Section(rawValue: indexPath.section)! {
        case .accounts:
            if indexPath.row < accounts.count {
                let a = accounts[indexPath.row]
                content.text = a.displayName.isEmpty ? a.username : a.displayName
                content.secondaryText = L("%@ on %@", a.username, a.hostLabel)
                content.secondaryTextProperties.color = Theme.secondaryText
                // The account's own avatar, from the image cache.
                let avatarURL = a.avatarUrl.flatMap { $0.isEmpty ? nil : a.client?.resolve($0) }
                content.image = avatarURL.flatMap { ImageLoader.shared.cachedSync($0) } ?? Icon.person.image(22)
                content.imageProperties.reservedLayoutSize = CGSize(width: 32, height: 32)
                content.imageProperties.maximumSize = CGSize(width: 32, height: 32)
                content.imageProperties.cornerRadius = 16
                if let avatarURL, ImageLoader.shared.cached(avatarURL) == nil {
                    Task { [weak self] in
                        guard await ImageLoader.shared.image(for: avatarURL) != nil else { return }
                        self?.tableView.reloadRows(at: [indexPath], with: .none)
                    }
                }
                cell.accessoryType = a.id == AccountStore.shared.current?.id ? .checkmark : .none
            } else {
                content.text = L("Add Account")
                content.textProperties.color = Theme.accent
            }
        case .sync:
            content.text = L("Sync Accounts with iCloud")
            let toggle = UISwitch()
            toggle.isOn = AccountStore.shared.syncsWithICloud
            toggle.onTintColor = Theme.accent
            toggle.addAction(UIAction { [weak self] action in
                guard let toggle = action.sender as? UISwitch else { return }
                AccountStore.shared.setSyncsWithICloud(toggle.isOn)
                self?.tableView.reloadSections(IndexSet(integer: Section.sync.rawValue), with: .none)
            }, for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        case .preferences:
            content.text = L("Default Visibility")
            var config = UIButton.Configuration.plain()
            config.title = Preferences.defaultVisibility.title
            config.image = Icon.chevronDown.image(14)
            config.imagePlacement = .trailing
            config.imagePadding = 4
            config.baseForegroundColor = Theme.secondaryText
            let button = UIButton(configuration: config)
            button.menu = UIMenu(children: Visibility.selectable.map { v in
                UIAction(title: v.title, subtitle: v.subtitle, image: v.icon.image(), state: v == Preferences.defaultVisibility ? .on : .off) { [weak self] _ in
                    Preferences.defaultVisibility = v
                    self?.tableView.reloadData()
                }
            })
            button.showsMenuAsPrimaryAction = true
            button.sizeToFit()
            cell.accessoryView = button
            cell.selectionStyle = .none
        case .about:
            let row = aboutRows[indexPath.row]
            content.text = row.title
            if let value = row.value {
                let label = UILabel()
                label.text = value
                label.textColor = Theme.secondaryText
                label.font = Theme.tabular(.body)
                label.sizeToFit()
                cell.accessoryView = label
                cell.selectionStyle = .none
            } else {
                cell.accessoryType = .disclosureIndicator
            }
        case .openSource:
            let row = openSourceRows[indexPath.row]
            content = UIListContentConfiguration.subtitleCell()
            content.text = row.title
            content.secondaryText = row.detail
            content.secondaryTextProperties.color = Theme.secondaryText
            content.textToSecondaryTextVerticalPadding = 2
            cell.accessoryType = .disclosureIndicator
        case .signOut:
            content.text = L("Sign Out")
            content.textProperties.color = .systemRed
            content.textProperties.alignment = .center
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section)! {
        case .accounts:
            if indexPath.row < accounts.count {
                let a = accounts[indexPath.row]
                guard a.id != AccountStore.shared.current?.id else { return }
                dismiss(animated: true) { AccountStore.shared.switchTo(a) }
            } else {
                let nav = UINavigationController(rootViewController: LoginViewController(mode: .addAccount))
                present(nav, animated: true)
            }
        case .about:
            if let s = aboutRows[indexPath.row].url, let url = URL(string: s) { UIApplication.shared.open(url) }
        case .openSource:
            if let s = openSourceRows[indexPath.row].url, let url = URL(string: s) { UIApplication.shared.open(url) }
        case .signOut:
            guard let current = AccountStore.shared.current else { return }
            let message = AccountStore.shared.syncsWithICloud
                ? L("The account is removed from this device and your other devices.")
                : L("The account is removed from this device.")
            confirm(L("Sign out of %@?", current.username), message: message, destructive: L("Sign Out")) { [weak self] in
                self?.dismiss(animated: true) { AccountStore.shared.remove(current) }
            }
        case .sync, .preferences:
            break
        }
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard Section(rawValue: indexPath.section) == .accounts, indexPath.row < accounts.count else { return nil }
        let account = accounts[indexPath.row]
        let remove = UIContextualAction(style: .destructive, title: L("Remove")) { [weak self] _, _, done in
            if account.id == AccountStore.shared.current?.id {
                self?.dismiss(animated: true) { AccountStore.shared.remove(account) }
            } else {
                AccountStore.shared.remove(account)
            }
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [remove])
    }
}
