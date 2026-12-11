import MemosKit
import UIKit

/// A single memo, its comments, and a comment composer.
final class MemoDetailViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, MemoCellDelegate, UITextFieldDelegate {
    private var memo: Memo
    private var comments: [Memo] = []
    private var commentsLoaded = false
    private lazy var actions = MemoActions(host: self)

    private let tableView = UITableView(frame: .zero, style: .grouped)
    private let inputBar = UIView()
    private let field = UITextField()
    private let sendButton = UIButton(type: .system)

    init(memo: Memo) {
        self.memo = memo
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.groupedBackground
        navigationItem.largeTitleDisplayMode = .never
        updateTitle()

        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 8))
        tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 16))
        tableView.dataSource = self
        tableView.delegate = self
        tableView.trackScrollAnchor()
        tableView.register(MemoCell.self, forCellReuseIdentifier: MemoCell.reuseID)
        tableView.estimatedRowHeight = 160
        tableView.rowHeight = UITableView.automaticDimension
        tableView.keyboardDismissMode = .interactive
        tableView.sectionHeaderTopPadding = 0
        tableView.register(DayHeaderView.self, forHeaderFooterViewReuseIdentifier: DayHeaderView.reuseID)
        view.addSubview(tableView)

        setupInputBar()

        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: inputBar.topAnchor),
        ])

        updateMenu()
        actions.anchor = { [weak self] target in self?.popoverAnchor(for: target) }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(memoChanged(_:)), name: .memoDidChange, object: nil)
        nc.addObserver(self, selector: #selector(memoDeleted(_:)), name: .memoDidDelete, object: nil)

        refreshAll()
    }

    private func updateTitle() {
        title = nil // the entry shows its own date and time
    }

    private func popoverAnchor(for target: Memo) -> (any UIPopoverPresentationControllerSourceItem)? {
        if target.name == memo.name { return navigationItem.rightBarButtonItem }
        guard let row = comments.firstIndex(where: { $0.name == target.name }),
              let cell = tableView.cellForRow(at: IndexPath(row: row, section: 1)) as? MemoCell else { return nil }
        return cell.popoverAnchor
    }

    private func updateMenu() {
        let more = UIBarButtonItem(image: Icon.more.image(22), menu: actions.menu(for: memo))
        more.accessibilityLabel = L("More")
        navigationItem.rightBarButtonItem = more
    }

    private func setupInputBar() {
        // The material extends under the home indicator; the bar's content follows the keyboard.
        view.addSubview(inputBar)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
        view.insertSubview(blur, belowSubview: inputBar)
        blur.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: inputBar.topAnchor),
            blur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blur.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let line = UIView.hairline()
        inputBar.addSubview(line)
        line.translatesAutoresizingMaskIntoConstraints = false

        field.placeholder = L("Add a comment")
        field.font = Theme.font(.callout)
        field.adjustsFontForContentSizeCategory = true
        field.borderStyle = .none
        field.backgroundColor = .tertiarySystemFill
        field.layer.cornerRadius = 18
        field.layer.cornerCurve = .continuous
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.leftViewMode = .always
        field.returnKeyType = .send
        field.delegate = self
        field.addTarget(self, action: #selector(textChanged), for: .editingChanged)

        var config = UIButton.Configuration.filled()
        config.image = Icon.arrowUp.image(18)
        config.cornerStyle = .capsule
        config.baseBackgroundColor = Theme.accent
        sendButton.configuration = config
        sendButton.isEnabled = false
        sendButton.accessibilityLabel = L("Send")
        sendButton.addTarget(self, action: #selector(send), for: .touchUpInside)

        inputBar.addSubview(field)
        inputBar.addSubview(sendButton)
        [inputBar, field, sendButton].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            inputBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            inputBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            inputBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            line.topAnchor.constraint(equalTo: inputBar.topAnchor),
            line.leadingAnchor.constraint(equalTo: inputBar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: inputBar.trailingAnchor),

            field.topAnchor.constraint(equalTo: inputBar.topAnchor, constant: 8),
            field.bottomAnchor.constraint(equalTo: inputBar.bottomAnchor, constant: -8),
            field.heightAnchor.constraint(equalToConstant: 36),
            field.leadingAnchor.constraint(greaterThanOrEqualTo: inputBar.leadingAnchor, constant: 12),
            field.leadingAnchor.constraint(equalTo: inputBar.centerXAnchor, constant: -Theme.readableWidth / 2).withPriority(.defaultHigh),
            sendButton.leadingAnchor.constraint(equalTo: field.trailingAnchor, constant: 8),
            sendButton.trailingAnchor.constraint(lessThanOrEqualTo: inputBar.trailingAnchor, constant: -12),
            sendButton.trailingAnchor.constraint(equalTo: inputBar.centerXAnchor, constant: Theme.readableWidth / 2).withPriority(.defaultHigh),
            sendButton.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            sendButton.widthAnchor.constraint(equalToConstant: 36),
            sendButton.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    // MARK: Data

    private func refreshAll() {
        guard let client = AppState.shared.client else { return }
        Task {
            async let fresh = try? client.memo(memo.name)
            async let page = try? client.comments(on: memo.name)
            if let m = await fresh {
                memo = m
                updateMenu()
            }
            comments = await page?.items ?? comments
            commentsLoaded = true
            tableView.reloadData()
        }
    }

    @objc private func memoChanged(_ note: Notification) {
        guard let changed = note.object as? Memo else { return }
        if changed.name == memo.name {
            memo = changed
            updateMenu()
            UIView.performWithoutAnimation { tableView.reloadSections(IndexSet(integer: 0), with: .none) }
        } else if let idx = comments.firstIndex(where: { $0.name == changed.name }) {
            comments[idx] = changed
            UIView.performWithoutAnimation { tableView.reloadRows(at: [IndexPath(row: idx, section: 1)], with: .none) }
        }
    }

    @objc private func memoDeleted(_ note: Notification) {
        guard let name = note.object as? String else { return }
        if name == memo.name {
            navigationController?.popViewController(animated: true)
        } else if let idx = comments.firstIndex(where: { $0.name == name }) {
            comments.remove(at: idx)
            memo.commentCount = max(memo.commentCount - 1, 0)
            tableView.reloadData()
            NotificationCenter.default.post(name: .memoDidChange, object: memo)
        }
    }

    @objc private func textChanged() {
        sendButton.isEnabled = !(field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        send()
        return false
    }

    @objc private func send() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let client = AppState.shared.client else { return }
        sendButton.isEnabled = false
        sendButton.accessibilityLabel = L("Send")
        field.isEnabled = false
        // Comments inherit the parent's audience (a private comment on a public memo would be invisible to others).
        let visibility: Visibility = memo.visibility == .space ? .private : memo.visibility
        Task {
            defer { field.isEnabled = true }
            do {
                let comment = try await client.createComment(on: memo.name, content: text, visibility: visibility)
                field.text = nil
                comments.append(comment)
                memo.commentCount += 1
                tableView.reloadData()
                tableView.scrollToRow(at: IndexPath(row: comments.count - 1, section: 1), at: .bottom, animated: true)
                NotificationCenter.default.post(name: .memoDidChange, object: memo)
            } catch {
                textChanged()
                presentError(error, title: L("Couldn't post the comment"))
            }
        }
    }

    // MARK: Table

    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : comments.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: MemoCell.reuseID, for: indexPath) as! MemoCell
        cell.delegate = self
        if indexPath.section == 0 {
            let showCreator = memo.creator != AccountStore.shared.current?.userName
            cell.configure(memo: memo, width: tableView.cellContentWidth, showCreator: showCreator, collapse: false,
                           timeStyle: .compact, style: .card, interactive: false)
        } else {
            cell.configure(memo: comments[indexPath.row], width: tableView.cellContentWidth, showCreator: true, collapse: false,
                           timeStyle: .compact, style: .comment, interactive: false)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section == 1 else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: DayHeaderView.reuseID) as! DayHeaderView
        if !commentsLoaded || comments.isEmpty {
            header.configure(title: commentsLoaded ? L("No comments yet") : L("Comments"), muted: true)
        } else {
            header.configure(title: L("%lld comments", comments.count))
        }
        return header
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 1 ? UITableView.automaticDimension : CGFloat.leastNonzeroMagnitude
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? { nil }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section == 0 ? 4 : CGFloat.leastNonzeroMagnitude
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let target = indexPath.section == 0 ? memo : comments[indexPath.row]
        return UIContextMenuConfiguration(identifier: indexPath as NSIndexPath, previewProvider: nil) { [weak self] _ in
            self?.actions.menu(for: target)
        }
    }

    func tableView(_ tableView: UITableView, previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let ip = configuration.identifier as? IndexPath,
              let cell = tableView.cellForRow(at: ip) as? MemoCell else { return nil }
        let params = UIPreviewParameters()
        let radius = ip.section == 0 ? Theme.cardRadius : Theme.commentCardRadius
        params.visiblePath = UIBezierPath(roundedRect: cell.cardView.bounds, cornerRadius: radius)
        params.backgroundColor = .clear
        return UITargetedPreview(view: cell.cardView, parameters: params)
    }

    /// Cells size images and text for the table's width, so any width change (rotation, Stage Manager or
    /// Split View resizing, sidebar show/hide, Duo fold/unfold) re-measures the rows in place.
    private var lastLayoutWidth: CGFloat = 0

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = tableView.cellContentWidth
        guard width > 0, abs(width - lastLayoutWidth) > 0.5 else { return }
        let isFirstLayout = lastLayoutWidth == 0
        lastLayoutWidth = width
        if !isFirstLayout { tableView.reloadDataKeepingVisiblePosition() }
    }

    // MARK: MemoCellDelegate

    func memoCell(_ cell: MemoCell, didTapTag tag: String) {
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
        // The top card uses the navigation bar menu; comments get their own.
        memo.name == self.memo.name ? nil : actions.menu(for: memo)
    }
}
