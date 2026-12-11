import MemosKit
import UIKit

/// All of the user's attachments: an image grid, then other files.
final class ResourcesViewController: UIViewController, UICollectionViewDelegate {
    nonisolated enum Section: Int, CaseIterable, Hashable, Sendable { case images, files }

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, String>!
    private var attachments: [String: Attachment] = [:]
    private var order: [String] = []
    private var nextPageToken: String?
    private var isLoading = false
    private var loaded = false
    private lazy var actions = MemoActions(host: self)

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L("Attachments")
        view.backgroundColor = Theme.background
        navigationItem.largeTitleDisplayMode = .always

        let layout = UICollectionViewCompositionalLayout { section, env in
            if section == Section.images.rawValue {
                let columns = max(3, Int(env.container.effectiveContentSize.width / 130))
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .fractionalWidth(1 / CGFloat(columns))))
                item.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 2)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalWidth(1 / CGFloat(columns))), subitems: [item])
                let s = NSCollectionLayoutSection(group: group)
                s.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 16, trailing: 14)
                return s
            }
            var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            config.backgroundColor = .clear
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: env)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.refreshControl = UIRefreshControl(frame: .zero, primaryAction: UIAction { [weak self] _ in self?.reload() })
        view.addSubview(collectionView)
        collectionView.pinEdges(to: view)

        let imageReg = UICollectionView.CellRegistration<ImageTileCell, String> { [weak self] cell, _, name in
            guard let a = self?.attachments[name] else { return }
            cell.configure(url: AppState.shared.client?.fileURL(for: a, thumbnail: true))
        }
        let fileReg = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, name in
            guard let a = self?.attachments[name] else { return }
            var content = cell.defaultContentConfiguration()
            content.text = a.filename
            content.secondaryText = ByteCountFormatter.string(fromByteCount: a.size, countStyle: .file)
            content.secondaryTextProperties.color = Theme.secondaryText
            content.image = (a.isVideo ? Icon.video : a.isAudio ? Icon.mic : Icon.document).image(22)
            content.imageProperties.tintColor = Theme.secondaryText
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, name in
            ip.section == Section.images.rawValue
                ? cv.dequeueConfiguredReusableCell(using: imageReg, for: ip, item: name)
                : cv.dequeueConfiguredReusableCell(using: fileReg, for: ip, item: name)
        }
        reload()
    }

    private func reload() {
        guard let client = AppState.shared.client else { return }
        isLoading = true
        Task {
            defer {
                isLoading = false
                collectionView.refreshControl?.endRefreshing()
            }
            do {
                let page = try await client.listAttachments(pageSize: 100)
                attachments = [:]
                order = []
                append(page.items)
                nextPageToken = page.nextPageToken
            } catch {
                presentError(error)
            }
            loaded = true
            apply()
        }
    }

    private func loadMore() {
        guard !isLoading, let token = nextPageToken, let client = AppState.shared.client else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            guard let page = try? await client.listAttachments(pageSize: 100, pageToken: token) else { return }
            append(page.items)
            nextPageToken = page.nextPageToken
            apply()
        }
    }

    private func append(_ items: [Attachment]) {
        for a in items where attachments[a.name] == nil {
            attachments[a.name] = a
            order.append(a.name)
        }
    }

    private var imageNames: [String] { order.filter { attachments[$0]?.isImage == true } }

    private func apply() {
        var snap = NSDiffableDataSourceSnapshot<Section, String>()
        snap.appendSections(Section.allCases)
        snap.appendItems(imageNames, toSection: .images)
        snap.appendItems(order.filter { attachments[$0]?.isImage == false }, toSection: .files)
        dataSource.apply(snap, animatingDifferences: false)

        if loaded, order.isEmpty {
            var config = UIContentUnavailableConfiguration.empty()
            config.text = L("No attachments yet")
            config.secondaryText = L("Images and files you add to memos appear here.")
            config.textProperties.font = Theme.title(.title3)
            contentUnavailableConfiguration = config
        } else {
            contentUnavailableConfiguration = loaded ? nil : UIContentUnavailableConfiguration.loading()
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        let count = collectionView.numberOfItems(inSection: indexPath.section)
        if indexPath.item >= count - 6 { loadMore() }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let name = dataSource.itemIdentifier(for: indexPath), let a = attachments[name], let client = AppState.shared.client else { return }
        if a.isImage {
            let images = imageNames.compactMap { attachments[$0] }
            let items = images.map { ImageViewerViewController.Item(thumbnail: client.fileURL(for: $0, thumbnail: true), full: client.fileURL(for: $0), filename: $0.filename) }
            present(ImageViewerViewController(items: items, startIndex: images.firstIndex { $0.name == name } ?? 0), animated: true)
        } else {
            actions.open(a)
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let name = dataSource.itemIdentifier(for: ip), let a = attachments[name] else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var items: [UIMenuElement] = []
            if let memo = a.memo {
                items.append(UIAction(title: L("Open Memo"), image: Icon.memos.image()) { _ in self?.openMemo(memo) })
            }
            items.append(UIAction(title: L("Delete"), image: Icon.delete.image(), attributes: .destructive) { _ in self?.delete(a) })
            return UIMenu(children: items)
        }
    }

    private func openMemo(_ name: String) {
        guard let client = AppState.shared.client else { return }
        Task {
            do {
                let memo = try await client.memo(name)
                navigationController?.pushViewController(MemoDetailViewController(memo: memo), animated: true)
            } catch {
                presentError(error)
            }
        }
    }

    private func delete(_ a: Attachment) {
        confirm(L("Delete “%@”?", a.filename), message: a.memo != nil ? L("It's also removed from its memo.") : nil, destructive: L("Delete")) { [weak self] in
            guard let self, let client = AppState.shared.client else { return }
            Task {
                do {
                    try await client.deleteAttachment(a.name)
                    self.attachments[a.name] = nil
                    self.order.removeAll { $0 == a.name }
                    self.apply()
                    if let memo = a.memo, let fresh = try? await client.memo(memo) {
                        NotificationCenter.default.post(name: .memoDidChange, object: fresh)
                    }
                } catch {
                    self.presentError(error)
                }
            }
        }
    }
}

private final class ImageTileCell: UICollectionViewCell {
    private let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .tertiarySystemFill
        imageView.layer.cornerRadius = 8
        imageView.layer.cornerCurve = .continuous
        contentView.addSubview(imageView)
        imageView.pinEdges(to: contentView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(url: URL?) { imageView.setImage(url: url) }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageView.cancelImageLoad()
        imageView.image = nil
    }
}
