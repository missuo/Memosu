import MemosKit
import UIKit

/// A paginated, searchable timeline, grouped by day like a journal (pinned entries first).
final class MemoListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate,
    UITableViewDataSourcePrefetching, MemoCellDelegate, UISearchResultsUpdating {

    enum Source: Equatable {
        case home
        case explore
        case archived
        case tag(String)

        var title: String {
            switch self {
            case .home: L("Memos")
            case .explore: L("Explore")
            case .archived: L("Archive")
            case let .tag(t): "#\(t)"
            }
        }

        var showsCreator: Bool { self == .explore }
        var groupsPinned: Bool {
            switch self {
            case .home, .tag: true
            default: false
            }
        }
        var allowsCompose: Bool {
            switch self {
            case .home, .tag: true
            default: false
            }
        }
    }

    let source: Source
    private let tableView = UITableView(frame: .zero, style: .grouped)
    private let refresh = UIRefreshControl()
    private let composeButton = UIButton(type: .system)
    private lazy var actions = MemoActions(host: self)

    private var memos: [Memo] = [] { didSet { rebuildSections() } }

    private struct DaySection {
        var title: String
        var memos: [Memo]
        var isPinned: Bool
    }

    private var sections: [DaySection] = []
    private var nextPageToken: String?
    private var isLoading = false
    private var loadedOnce = false
    private var loadError: Error?
    private var searchText = ""
    private var loadTask: Task<Void, Never>?
    private var searchDebounce: Task<Void, Never>?

    init(source: Source) {
        self.source = source
        super.init(nibName: nil, bundle: nil)
        title = source.title
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.groupedBackground
        navigationItem.largeTitleDisplayMode = .always

        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.sectionHeaderTopPadding = 0
        tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 6))
        tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: CGFloat.leastNonzeroMagnitude))
        tableView.register(DayHeaderView.self, forHeaderFooterViewReuseIdentifier: DayHeaderView.reuseID)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.trackScrollAnchor()
        tableView.prefetchDataSource = self
        tableView.register(MemoCell.self, forCellReuseIdentifier: MemoCell.reuseID)
        tableView.estimatedRowHeight = 148
        tableView.rowHeight = UITableView.automaticDimension
        tableView.contentInset.bottom = source.allowsCompose ? 88 : 16
        tableView.keyboardDismissMode = .onDrag
        refresh.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        tableView.refreshControl = refresh
        view.addSubview(tableView)
        tableView.pinEdges(to: view)

        if source != .archived {
            let search = UISearchController(searchResultsController: nil)
            search.searchResultsUpdater = self
            search.obscuresBackgroundDuringPresentation = false
            search.searchBar.placeholder = L("Search")
            navigationItem.searchController = search
            navigationItem.hidesSearchBarWhenScrolling = true
        }

        if source.allowsCompose { setupCompose() }
        actions.anchor = { [weak self] memo in self?.popoverAnchor(for: memo) }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(memoChanged(_:)), name: .memoDidChange, object: nil)
        nc.addObserver(self, selector: #selector(memoDeleted(_:)), name: .memoDidDelete, object: nil)
        nc.addObserver(self, selector: #selector(needsReload), name: .memosNeedReload, object: nil)

        reload()
    }

    private var usesToolbarCompose: Bool {
        if #available(iOS 26, *) { return true }
        return false
    }

    /// iOS 26+: Notes-style bottom toolbar (search field + compose). Earlier: a floating button.
    /// ⌘N comes from the main menu (AppDelegate.buildMenu → MainSplitViewController.newMemo).
    private func setupCompose() {
        if #available(iOS 26, *) {
            if navigationItem.searchController != nil {
                // Integrated, not the default automatic: automatic resolves to the integrated field on
                // regular widths but to the stacked bar under the large title on compact iPad widths, and
                // after a regular → compact resize that stacked bar comes back collapsed (scrolled away),
                // so no search field is visible. Integrated stays a visible field at every width: the
                // navigation bar on iPad, the bottom toolbar next to compose on iPhone.
                navigationItem.preferredSearchBarPlacement = .integrated
                navigationItem.searchBarPlacementAllowsToolbarIntegration = true
            }
            tableView.contentInset.bottom = 12
            updateComposePlacement()
            // Folding/unfolding (iPhone Duo) or iPad multitasking changes the width class live.
            registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (vc: MemoListViewController, _: UITraitCollection) in
                vc.updateComposePlacement()
                // On fold/unfold this page may be moving between the split view's columns; check again
                // once it has landed in its new navigation controller.
                DispatchQueue.main.async { [weak vc] in vc?.updateComposePlacement(animated: false) }
            }
            return
        }
        setupComposeButton()
    }

    private lazy var composeBarItem: UIBarButtonItem = {
        let item: UIBarButtonItem
        if #available(iOS 26, *) {
            item = UIBarButtonItem(image: Icon.compose.image(22), style: .prominent, target: self, action: #selector(compose))
        } else {
            item = UIBarButtonItem(image: Icon.compose.image(22), style: .plain, target: self, action: #selector(compose))
        }
        item.accessibilityLabel = L("New Memo")
        item.tintColor = Theme.accent
        return item
    }()

    /// Compact width: Notes-style bottom toolbar (search + compose). Regular width (iPad, unfolded Duo):
    /// compose in the navigation bar, search at the top.
    private var showsBottomToolbar: Bool {
        source.allowsCompose && usesToolbarCompose && traitCollection.horizontalSizeClass != .regular
    }

    /// Puts compose where the current width wants it (navigation bar when regular, bottom toolbar next to
    /// the search field when compact) and shows or hides the toolbar to match. Called on appearance, on
    /// width-class changes and by the split view after it collapses or expands.
    func updateComposePlacement(animated: Bool = true) {
        if #available(iOS 26, *), source.allowsCompose {
            if traitCollection.horizontalSizeClass == .regular {
                toolbarItems = nil
                if navigationItem.rightBarButtonItem !== composeBarItem { navigationItem.rightBarButtonItem = composeBarItem }
            } else {
                navigationItem.rightBarButtonItem = nil
                var items: [UIBarButtonItem] = []
                if navigationItem.searchController != nil {
                    items.append(navigationItem.searchBarPlacementBarButtonItem)
                    items.append(.fixedSpace(0))
                } else {
                    items.append(.flexibleSpace())
                }
                items.append(composeBarItem)
                setToolbarItems(items, animated: false)
            }
        }
        // Only the page on top of its stack owns the toolbar.
        guard isViewLoaded, view.window != nil, let nav = navigationController, nav.topViewController === self else { return }
        if nav.isToolbarHidden == showsBottomToolbar {
            nav.setToolbarHidden(!showsBottomToolbar, animated: animated)
        }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        // Traits are final here (unlike viewWillAppear), so a page that was folded into the collapsed
        // stack gets its bottom toolbar back.
        updateComposePlacement(animated: animated)
    }

    private func setupComposeButton() {
        var config = UIButton.Configuration.filled()
        config.image = Icon.compose.image(24)
        config.cornerStyle = .capsule
        config.baseBackgroundColor = Theme.accent
        config.baseForegroundColor = .white
        composeButton.configuration = config
        composeButton.layer.shadowColor = UIColor.black.cgColor
        composeButton.layer.shadowOpacity = 0.12
        composeButton.layer.shadowRadius = 10
        composeButton.layer.shadowOffset = CGSize(width: 0, height: 4)
        composeButton.accessibilityLabel = L("New Memo")
        composeButton.addTarget(self, action: #selector(compose), for: .touchUpInside)
        view.addSubview(composeButton)
        composeButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            composeButton.widthAnchor.constraint(equalToConstant: 58),
            composeButton.heightAnchor.constraint(equalToConstant: 58),
            composeButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            composeButton.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -20),
        ])
    }

    // MARK: Loading

    private var baseFilter: MemoFilter? {
        let me = AccountStore.shared.current?.userName ?? ""
        let search = searchText.isEmpty ? nil : MemoFilter.contentContains(searchText)
        switch source {
        case .home: return MemoFilter.all([.topLevel, .creator(me), search])
        case .explore: return MemoFilter.all([.topLevel, .visibility(in: [.public, .protected]), search])
        case .archived: return MemoFilter.all([.creator(me), search])
        case let .tag(t): return MemoFilter.all([.topLevel, .creator(me), .tag(t), search])
        }
    }

    private func query(pageToken: String?) -> MemoQuery {
        MemoQuery(filter: baseFilter,
                  state: source == .archived ? .archived : .normal,
                  orderBy: source == .explore || source == .archived ? "create_time desc" : "pinned desc, create_time desc",
                  pageSize: 30,
                  pageToken: pageToken)
    }

    @objc private func pullToRefresh() {
        AppState.shared.refresh()
        reload()
    }

    @objc private func needsReload() { reload() }

    func reload() {
        loadTask?.cancel()
        isLoading = true
        guard let client = AppState.shared.client else { return }
        let q = query(pageToken: nil)
        loadTask = Task {
            defer {
                isLoading = false
                refresh.endRefreshing()
            }
            do {
                let page = try await client.listMemos(q)
                guard !Task.isCancelled else { return }
                memos = page.items
                nextPageToken = page.nextPageToken
                loadError = nil
            } catch {
                guard !Task.isCancelled else { return }
                if memos.isEmpty { loadError = error } else { presentError(error) }
            }
            loadedOnce = true
            tableView.reloadData()
            setNeedsUpdateContentUnavailableConfiguration()
        }
    }

    private func setLoadingMore(_ loading: Bool) {
        if loading {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            spinner.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 48)
            tableView.tableFooterView = spinner
        } else {
            tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: CGFloat.leastNonzeroMagnitude))
        }
    }

    private func loadMore() {
        guard !isLoading, let token = nextPageToken, let client = AppState.shared.client else { return }
        isLoading = true
        setLoadingMore(true)
        let q = query(pageToken: token)
        loadTask = Task {
            defer {
                isLoading = false
                setLoadingMore(false)
            }
            do {
                let page = try await client.listMemos(q)
                guard !Task.isCancelled else { return }
                let existing = Set(memos.map(\.name))
                let fresh = page.items.filter { !existing.contains($0.name) }
                memos.append(contentsOf: fresh)
                nextPageToken = page.nextPageToken
                tableView.reloadData()
            } catch {
                // Keep the token so scrolling retries.
            }
        }
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard loadedOnce, memos.isEmpty else {
            contentUnavailableConfiguration = loadedOnce || !memos.isEmpty ? nil : UIContentUnavailableConfiguration.loading()
            return
        }
        if let loadError {
            var config = UIContentUnavailableConfiguration.empty()
            config.text = L("Couldn't load memos")
            config.secondaryText = loadError.localizedDescription
            var button = UIButton.Configuration.filled()
            button.title = L("Try Again")
            config.button = button
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.reload() }
            contentUnavailableConfiguration = config
            return
        }
        if !searchText.isEmpty {
            var config = UIContentUnavailableConfiguration.search()
            config.text = L("No results for “%@”", searchText)
            contentUnavailableConfiguration = config
            return
        }
        var config = UIContentUnavailableConfiguration.empty()
        switch source {
        case .home:
            config.text = L("No memos yet")
            config.secondaryText = L("Write down what's on your mind. It stays private unless you share it.")
            var button = UIButton.Configuration.filled()
            button.title = L("New Memo")
            config.button = button
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.compose() }
        case .explore:
            config.text = L("Nothing shared yet")
            config.secondaryText = L("Public and members-only memos on this server appear here.")
        case .archived:
            config.text = L("No archived memos")
            config.secondaryText = L("Memos you archive are kept here, out of your timeline.")
        case .tag:
            config.text = L("No memos with this tag")
        }
        config.textProperties.font = Theme.title(.title3)
        contentUnavailableConfiguration = config
    }

    // MARK: Notifications

    @objc private func memoChanged(_ note: Notification) {
        guard let memo = note.object as? Memo, memo.parent == nil else { return }
        let belongs: Bool = switch source {
        case .archived: memo.state == .archived
        case .explore: memo.state == .normal && memo.visibility != .private
        case .home: memo.state == .normal
        case let .tag(t): memo.state == .normal && memo.tags.contains(t)
        }
        if let idx = memos.firstIndex(where: { $0.name == memo.name }) {
            if !belongs {
                memos.remove(at: idx)
                tableView.reloadData()
            } else if memos[idx].pinned != memo.pinned {
                memos[idx] = memo
                resortAndReload()
            } else {
                memos[idx] = memo
                if let ip = indexPath(of: memo.name) {
                    UIView.performWithoutAnimation { tableView.reloadRows(at: [ip], with: .none) }
                }
            }
        } else if belongs, source == .explore || memo.creator == AccountStore.shared.current?.userName {
            // A new memo, or one restored from / moved to the archive.
            memos.append(memo)
            resortAndReload()
        }
        setNeedsUpdateContentUnavailableConfiguration()
    }

    private func resortAndReload() {
        let pinnedFirst = source.groupsPinned
        memos.sort { a, b in
            if pinnedFirst, a.pinned != b.pinned { return a.pinned }
            return a.displayDate > b.displayDate
        }
        tableView.reloadData()
    }

    @objc private func memoDeleted(_ note: Notification) {
        guard let name = note.object as? String, let idx = memos.firstIndex(where: { $0.name == name }) else { return }
        memos.remove(at: idx)
        tableView.reloadData()
        setNeedsUpdateContentUnavailableConfiguration()
    }

    // MARK: Actions

    @objc private func compose() {
        var initial: String?
        if case let .tag(t) = source { initial = "#\(t) " }
        present(ComposeViewController.wrapped(mode: .create(initialText: initial)), animated: true)
    }

    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard text != searchText else { return }
        searchDebounce?.cancel()
        searchDebounce = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            searchText = text
            reload()
        }
    }

    private func openDetail(_ memo: Memo) {
        let detail = MemoDetailViewController(memo: memo)
        navigationController?.pushViewController(detail, animated: true)
    }

    // MARK: Table

    /// Pinned entries get their own section when mixed with regular memos; otherwise one continuous list.
    private func rebuildSections() {
        guard !memos.isEmpty else { sections = []; return }
        if source.groupsPinned {
            let pinned = memos.filter(\.pinned)
            let regular = memos.filter { !$0.pinned }
            if !pinned.isEmpty && !regular.isEmpty {
                sections = [
                    DaySection(title: L("Pinned"), memos: pinned, isPinned: true),
                    DaySection(title: L("Memos"), memos: regular, isPinned: false),
                ]
                return
            }
        }
        sections = [DaySection(title: "", memos: memos, isPinned: false)]
    }

    private func memo(at indexPath: IndexPath) -> Memo { sections[indexPath.section].memos[indexPath.row] }

    private func indexPath(of name: String) -> IndexPath? {
        for (s, section) in sections.enumerated() {
            if let r = section.memos.firstIndex(where: { $0.name == name }) { return IndexPath(row: r, section: s) }
        }
        return nil
    }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].memos.count }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let title = sections[section].title
        guard !title.isEmpty else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: DayHeaderView.reuseID) as! DayHeaderView
        header.configure(title: title)
        return header
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        sections[section].title.isEmpty ? CGFloat.leastNonzeroMagnitude : UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? { nil }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        sections[section].isPinned ? 6 : CGFloat.leastNonzeroMagnitude
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: MemoCell.reuseID, for: indexPath) as! MemoCell
        cell.delegate = self
        let section = sections[indexPath.section]
        cell.configure(memo: section.memos[indexPath.row], width: tableView.cellContentWidth, showCreator: source.showsCreator,
                       collapse: true, timeStyle: .compact, style: .card, interactive: true)
        return cell
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        let remaining = sections[indexPath.section...].reduce(0) { $0 + $1.memos.count } - indexPath.row
        if remaining <= 6 { loadMore() }
    }

    func tableView(_ tableView: UITableView, prefetchRowsAt indexPaths: [IndexPath]) {
        guard let client = AppState.shared.client else { return }
        for ip in indexPaths where ip.section < sections.count && ip.row < sections[ip.section].memos.count {
            for a in memo(at: ip).imageAttachments.prefix(3) {
                if let url = client.fileURL(for: a, thumbnail: true) { Task { _ = await ImageLoader.shared.image(for: url) } }
            }
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        openDetail(memo(at: indexPath))
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let memo = self.memo(at: indexPath)
        return UIContextMenuConfiguration(identifier: memo.name as NSString, previewProvider: nil) { [weak self] _ in
            self?.actions.menu(for: memo)
        }
    }

    func tableView(_ tableView: UITableView, previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let name = configuration.identifier as? String, let ip = indexPath(of: name),
              let cell = tableView.cellForRow(at: ip) as? MemoCell else { return nil }
        let params = UIPreviewParameters()
        params.visiblePath = UIBezierPath(roundedRect: cell.cardView.bounds, cornerRadius: Theme.cardRadius)
        params.backgroundColor = .clear
        return UITargetedPreview(view: cell.cardView, parameters: params)
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let memo = self.memo(at: indexPath)
        guard actions.isMine(memo) else { return nil }
        if memo.state == .archived {
            let restore = UIContextualAction(style: .normal, title: L("Restore")) { [weak self] _, _, done in
                self?.actions.restore(memo); done(true)
            }
            restore.backgroundColor = Theme.accent
            restore.image = Icon.restore.image(22)
            return UISwipeActionsConfiguration(actions: [restore])
        }
        let archive = UIContextualAction(style: .normal, title: L("Archive")) { [weak self] _, _, done in
            self?.actions.archive(memo); done(true)
        }
        archive.image = Icon.archive.image(22)
        archive.backgroundColor = .systemGray
        return UISwipeActionsConfiguration(actions: [archive])
    }

    func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let memo = self.memo(at: indexPath)
        guard actions.isMine(memo), memo.state == .normal else { return nil }
        let pin = UIContextualAction(style: .normal, title: memo.pinned ? L("Unpin") : L("Pin")) { [weak self] _, _, done in
            self?.actions.togglePin(memo); done(true)
        }
        pin.image = (memo.pinned ? Icon.pinOff : Icon.pin).image(22)
        pin.backgroundColor = Theme.accent
        return UISwipeActionsConfiguration(actions: [pin])
    }

    /// Cells size images and decide truncation from the table's width, so any width change (rotation,
    /// Stage Manager or Split View resizing, sidebar show/hide, Duo fold/unfold) re-measures the rows,
    /// keeping the memo at the top of the screen where it was.
    private var lastLayoutWidth: CGFloat = 0

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = tableView.cellContentWidth
        guard width > 0, abs(width - lastLayoutWidth) > 0.5 else { return }
        let isFirstLayout = lastLayoutWidth == 0
        lastLayoutWidth = width
        if !isFirstLayout, !sections.isEmpty { tableView.reloadDataKeepingVisiblePosition() }
    }

    private func popoverAnchor(for memo: Memo) -> (any UIPopoverPresentationControllerSourceItem)? {
        guard let ip = indexPath(of: memo.name), let cell = tableView.cellForRow(at: ip) as? MemoCell else { return nil }
        return cell.popoverAnchor
    }

    // MARK: MemoCellDelegate

    func memoCell(_ cell: MemoCell, didTapTag tag: String) {
        if case let .tag(current) = source, current == tag { return }
        navigationController?.pushViewController(MemoListViewController(source: .tag(tag)), animated: true)
    }

    func memoCell(_ cell: MemoCell, didToggleTaskAt line: Int, in memo: Memo) {
        actions.toggleTask(line: line, in: memo)
    }

    func memoCell(_ cell: MemoCell, didTapImageAt index: Int, in memo: Memo) {
        actions.showImages(of: memo, at: index, from: cell.imageView(at: index))
    }

    func memoCell(_ cell: MemoCell, didTapFile attachment: Attachment) {
        actions.open(attachment)
    }

    func memoCell(_ cell: MemoCell, didTapReaction emoji: String, in memo: Memo) {
        actions.toggleReaction(emoji, on: memo)
    }

    func memoCellMenu(for memo: Memo) -> UIMenu? {
        actions.menu(for: memo)
    }
}
