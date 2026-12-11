import MemosKit
import UIKit

final class SidebarViewController: UIViewController, UICollectionViewDelegate {
    nonisolated enum Item: Hashable, Sendable {
        case memos, explore, resources, archived
        case tag(String)

        var title: String {
            switch self {
            case .memos: L("Memos")
            case .explore: L("Explore")
            case .resources: L("Attachments")
            case .archived: L("Archive")
            case let .tag(t): t
            }
        }

        var icon: Icon {
            switch self {
            case .memos: .memos
            case .explore: .explore
            case .resources: .attach
            case .archived: .archive
            case .tag: .tag
            }
        }
    }

    nonisolated enum Section: Int, Hashable, Sendable { case profile, main, tags }

    nonisolated enum Row: Hashable, Sendable {
        case profile
        case tagsHeader
        case item(Item)
    }

    var onSelect: ((Item) -> Void)?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Row>!
    private var selected: Item = .memos
    /// The last item the user picked (the timeline until they pick another).
    var selectedItem: Item { selected }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Memosu"
        navigationItem.largeTitleDisplayMode = .always

        let settings = UIBarButtonItem(image: Icon.settings.image(22), primaryAction: UIAction { [weak self] _ in
            self?.openSettings()
        })
        settings.accessibilityLabel = L("Settings")
        navigationItem.rightBarButtonItem = settings

        let layout = UICollectionViewCompositionalLayout { section, env in
            var config = UICollectionLayoutListConfiguration(appearance: section == Section.profile.rawValue ? .sidebarPlain : .sidebar)
            config.headerMode = section == Section.tags.rawValue ? .firstItemInSection : .none
            config.showsSeparators = false
            config.backgroundColor = .clear
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: env)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        view.addSubview(collectionView)
        collectionView.pinEdges(to: view)
        view.backgroundColor = Theme.background

        let profileReg = UICollectionView.CellRegistration<ProfileCell, Row> { cell, _, _ in cell.update() }
        let itemReg = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            var content = cell.defaultContentConfiguration()
            content.text = item.title
            content.image = item.icon.image(22)
            if case let .tag(t) = item, let count = AppState.shared.stats?.tagCounts[t] {
                content.secondaryText = "\(count)"
                content.secondaryTextProperties.font = Theme.tabular(.subheadline)
                content.secondaryTextProperties.color = Theme.tertiaryText
                content.prefersSideBySideTextAndSecondaryText = true
            }
            cell.contentConfiguration = content
        }
        let headerReg = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, _, title in
            var content = UIListContentConfiguration.sidebarHeader()
            content.text = title
            cell.contentConfiguration = content
            cell.accessories = [.outlineDisclosure()]
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, row in
            switch row {
            case .profile:
                return cv.dequeueConfiguredReusableCell(using: profileReg, for: indexPath, item: row)
            case .tagsHeader:
                return cv.dequeueConfiguredReusableCell(using: headerReg, for: indexPath, item: L("Tags"))
            case let .item(item):
                return cv.dequeueConfiguredReusableCell(using: itemReg, for: indexPath, item: item)
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(statsChanged), name: .statsDidChange, object: nil)
        applySnapshot()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
        if splitViewController?.isCollapsed == true {
            collectionView.indexPathsForSelectedItems?.forEach { collectionView.deselectItem(at: $0, animated: animated) }
        } else {
            syncSelection()
        }
    }

    @objc private func statsChanged() { applySnapshot() }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Row>()
        snapshot.appendSections([.profile, .main])
        snapshot.appendItems([.profile], toSection: .profile)
        snapshot.appendItems([Item.memos, .explore, .resources, .archived].map(Row.item), toSection: .main)
        snapshot.reconfigureItems([.profile])
        dataSource.apply(snapshot, animatingDifferences: false)

        let tags = AppState.shared.tags
        if !tags.isEmpty {
            var section = NSDiffableDataSourceSectionSnapshot<Row>()
            let header = Row.tagsHeader
            section.append([header])
            section.append(tags.map { .item(.tag($0.name)) }, to: header)
            section.expand([header])
            var snap = dataSource.snapshot()
            if !snap.sectionIdentifiers.contains(.tags) { snap.appendSections([.tags]) }
            dataSource.apply(snap, animatingDifferences: false)
            dataSource.apply(section, to: .tags, animatingDifferences: false)
            var reconfigure = dataSource.snapshot()
            reconfigure.reconfigureItems(reconfigure.itemIdentifiers(inSection: .tags))
            dataSource.apply(reconfigure, animatingDifferences: false)
        }
        syncSelection()
    }

    func syncSelection() {
        guard splitViewController?.isCollapsed == false, let ip = dataSource?.indexPath(for: .item(selected)) else { return }
        collectionView.selectItem(at: ip, animated: false, scrollPosition: [])
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return false }
        if case .item = row { return true }
        return false
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard case let .item(item)? = dataSource.itemIdentifier(for: indexPath) else { return }
        selected = item
        onSelect?(item)
    }

    private func openSettings() {
        let nav = UINavigationController(rootViewController: SettingsViewController())
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }
}

/// Avatar, name, counts and the activity heatmap.
private final class ProfileCell: UICollectionViewListCell {
    private let avatar = AvatarView()
    private let nameLabel = UILabel()
    private let hostLabel = UILabel()
    private let statsStack = UIStackView()
    private let heatmap = HeatmapView()
    private var built = false

    func update() {
        if !built { build() }
        let account = AccountStore.shared.current
        let user = AppState.shared.user
        avatar.configure(url: AppState.shared.avatarURL(for: user) ?? account?.avatarUrl.flatMap { AppState.shared.client?.resolve($0) },
                         name: user?.title ?? account?.displayName ?? "")
        nameLabel.text = user?.title ?? account?.displayName
        hostLabel.text = account?.hostLabel

        let stats = AppState.shared.stats
        let days: Int = {
            guard let created = user?.createTime else { return 0 }
            return max(Calendar.current.dateComponents([.day], from: created, to: Date()).day ?? 0, 0) + 1
        }()
        let values = [
            (stats.map { "\($0.totalMemoCount)" } ?? "–", L(stats?.totalMemoCount == 1 ? "memo" : "memos")),
            (stats.map { "\($0.tagCounts.count)" } ?? "–", L(stats?.tagCounts.count == 1 ? "tag" : "tags")),
            (user?.createTime != nil ? "\(days)" : "–", L(days == 1 ? "day" : "days")),
        ]
        for (i, view) in statsStack.arrangedSubviews.enumerated() {
            guard let s = view as? UIStackView, let v = s.arrangedSubviews[0] as? UILabel, let l = s.arrangedSubviews[1] as? UILabel else { continue }
            v.text = values[i].0
            l.text = values[i].1
        }
        heatmap.update(timestamps: stats?.memoCreatedTimestamps ?? [])
    }

    private func build() {
        built = true
        var bg = UIBackgroundConfiguration.clear()
        bg.backgroundColor = .clear
        backgroundConfiguration = bg

        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.widthAnchor.constraint(equalToConstant: 44).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 44).isActive = true
        nameLabel.font = Theme.title(.title3, weight: .semibold)
        hostLabel.font = Theme.font(.footnote)
        hostLabel.textColor = Theme.secondaryText
        let names = UIStackView(arrangedSubviews: [nameLabel, hostLabel])
        names.axis = .vertical
        names.spacing = 2
        let top = UIStackView(arrangedSubviews: [avatar, names])
        top.spacing = 12
        top.alignment = .center

        statsStack.axis = .horizontal
        statsStack.distribution = .fillEqually
        for _ in 0..<3 {
            let v = UILabel()
            v.font = Theme.tabular(.title3, weight: .semibold)
            let l = UILabel()
            l.font = Theme.font(.caption1)
            l.textColor = Theme.secondaryText
            let s = UIStackView(arrangedSubviews: [v, l])
            s.axis = .vertical
            s.spacing = 0
            statsStack.addArrangedSubview(s)
        }

        let heatmapBox = UIView()
        heatmapBox.backgroundColor = .quaternarySystemFill
        heatmapBox.layer.cornerRadius = 12
        heatmapBox.layer.cornerCurve = .continuous
        heatmapBox.addSubview(heatmap)
        heatmap.pinEdges(to: heatmapBox, insets: UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
        heatmap.heightAnchor.constraint(equalToConstant: 7 * 11 + 6 * 3).isActive = true

        let stack = UIStackView(arrangedSubviews: [top, statsStack, heatmapBox])
        stack.axis = .vertical
        stack.spacing = 16
        contentView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
        ])
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        // Never show a selection highlight for the profile header.
    }
}
