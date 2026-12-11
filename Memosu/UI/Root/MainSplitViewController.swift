import MemosKit
import UIKit

/// Sidebar + content. On iPhone the split view collapses into a single navigation stack with the
/// timeline on top and the sidebar one step back (like MoeMemos); on iPad the sidebar stays visible.
final class MainSplitViewController: UISplitViewController, UISplitViewControllerDelegate {
    private let sidebar = SidebarViewController()

    init() {
        super.init(style: .doubleColumn)
        preferredDisplayMode = .oneBesideSecondary
        preferredSplitBehavior = .tile
        presentsWithGesture = true
        primaryBackgroundStyle = .sidebar
        preferredPrimaryColumnWidthFraction = 0.3
        minimumPrimaryColumnWidth = 280
        maximumPrimaryColumnWidth = 340
        delegate = self

        sidebar.onSelect = { [weak self] item in self?.show(item) }
        let primary = UINavigationController(rootViewController: sidebar)
        primary.navigationBar.prefersLargeTitles = true
        setViewController(primary, for: .primary)
        setViewController(makeNav(MemoListViewController(source: .home)), for: .secondary)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func makeNav(_ root: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: root)
        nav.navigationBar.prefersLargeTitles = true
        return nav
    }

    private func show(_ item: SidebarViewController.Item) {
        let vc: UIViewController = switch item {
        case .memos: MemoListViewController(source: .home)
        case .explore: MemoListViewController(source: .explore)
        case .resources: ResourcesViewController()
        case .archived: MemoListViewController(source: .archived)
        case let .tag(t): MemoListViewController(source: .tag(t))
        }
        if isCollapsed {
            (viewController(for: .primary) as? UINavigationController)?.pushViewController(vc, animated: true)
        } else {
            setViewController(makeNav(vc), for: .secondary)
            show(.secondary)
        }
    }

    // Show the timeline (not the sidebar) on top when collapsing to a single column.
    func splitViewController(_ svc: UISplitViewController, topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column) -> UISplitViewController.Column {
        .secondary
    }

    func splitViewControllerDidExpand(_ svc: UISplitViewController) {
        sidebar.syncSelection()
    }
}
