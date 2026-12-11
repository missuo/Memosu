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
        // Two columns whenever the width is regular, including the ~669 pt portrait inner display of a
        // foldable: 260 + a ~400 pt timeline fits there. Compact widths (iPhone, Slide Over, narrow
        // Split View) still collapse to one stack.
        preferredPrimaryColumnWidthFraction = 0.3
        minimumPrimaryColumnWidth = 260
        maximumPrimaryColumnWidth = 340
        if #available(iOS 26, *) {
            minimumSecondaryColumnWidth = 320
        }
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

    private func content(for item: SidebarViewController.Item) -> UIViewController {
        switch item {
        case .memos: MemoListViewController(source: .home)
        case .explore: MemoListViewController(source: .explore)
        case .resources: ResourcesViewController()
        case .archived: MemoListViewController(source: .archived)
        case let .tag(t): MemoListViewController(source: .tag(t))
        }
    }

    private func show(_ item: SidebarViewController.Item) {
        let vc = content(for: item)
        if isCollapsed {
            primaryNav?.pushViewController(vc, animated: true)
        } else {
            setViewController(makeNav(vc), for: .secondary)
            show(.secondary)
        }
    }

    private var primaryNav: UINavigationController? { viewController(for: .primary) as? UINavigationController }
    private var secondaryNav: UINavigationController? { viewController(for: .secondary) as? UINavigationController }

    // MARK: New memo (⌘N from the main menu, wherever focus is)

    /// Opens the plain composer (with the account's saved draft), like the timeline's compose button.
    @objc func newMemo(_ sender: Any?) {
        guard canCompose else { return }
        present(ComposeViewController.wrapped(mode: .create(initialText: nil)), animated: true)
    }

    /// False while something is already presented (the composer itself, Settings, a viewer).
    var canCompose: Bool {
        AccountStore.shared.current != nil && presentedViewController == nil
            && view.window?.rootViewController?.presentedViewController == nil
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(newMemo(_:)) { return canCompose }
        return super.canPerformAction(action, withSender: sender)
    }

    // MARK: Collapse / expand (iPhone rotation, iPad multitasking, foldables)

    // Show the timeline (not the sidebar) on top when collapsing to a single column; pages pushed in the
    // content column (a memo, a tag) stay on top of it.
    func splitViewController(_ svc: UISplitViewController, topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column) -> UISplitViewController.Column {
        .secondary
    }

    // Unfolding / widening always comes back as sidebar + content side by side.
    func splitViewController(_ svc: UISplitViewController, displayModeForExpandingToProposedDisplayMode proposedDisplayMode: UISplitViewController.DisplayMode) -> UISplitViewController.DisplayMode {
        .oneBesideSecondary
    }

    func splitViewControllerDidCollapse(_ svc: UISplitViewController) {
        DispatchQueue.main.async { [weak self] in self?.refreshToolbars() }
    }

    func splitViewControllerDidExpand(_ svc: UISplitViewController) {
        ensureSecondaryContent()
        sidebar.syncSelection()
        // UIKit finishes redistributing the stacks after this callback; check again once it has.
        DispatchQueue.main.async { [weak self] in
            self?.ensureSecondaryContent()
            self?.refreshToolbars()
        }
    }

    /// The content column must never be blank after expanding. Pages left on the sidebar's stack (pushed
    /// while collapsed) move to the content column; if it is still empty (the user had gone back to the
    /// sidebar), it shows the selected sidebar item, by default the timeline.
    private func ensureSecondaryContent() {
        guard !isCollapsed, let primary = primaryNav else { return }
        let stranded = Array(primary.viewControllers.dropFirst())
        if primary.viewControllers.first === sidebar, !stranded.isEmpty {
            primary.setViewControllers([sidebar], animated: false)
            if let secondary = secondaryNav {
                secondary.setViewControllers(stranded, animated: false)
            } else {
                let nav = makeNav(stranded[0])
                nav.setViewControllers(stranded, animated: false)
                setViewController(nav, for: .secondary)
            }
        }
        if secondaryNav?.viewControllers.isEmpty ?? true {
            setViewController(makeNav(content(for: sidebar.selectedItem)), for: .secondary)
        }
    }

    /// After the stacks move between columns, each visible page decides again whether the bottom
    /// toolbar (search + compose on compact widths) is shown.
    private func refreshToolbars() {
        for nav in [primaryNav, secondaryNav].compactMap({ $0 }) {
            guard let top = nav.topViewController else { continue }
            if let list = top as? MemoListViewController {
                list.updateComposePlacement(animated: false)
            } else {
                nav.setToolbarHidden(top.toolbarItems?.isEmpty ?? true, animated: false)
            }
        }
    }
}
