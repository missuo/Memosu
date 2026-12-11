import MemosKit
import QuickLook
import UIKit

/// Memo operations shared by the timeline and detail screens. Changes are broadcast through
/// `NotificationCenter` so every visible list stays in sync.
final class MemoActions: NSObject, QLPreviewControllerDataSource {
    weak var host: UIViewController?
    private var previewURL: URL?

    /// Where popovers for a memo (Share) point on iPad: its cell's More button, or the navigation bar item.
    /// Falls back to the host view's center when nothing better is on screen.
    var anchor: ((Memo) -> (any UIPopoverPresentationControllerSourceItem)?)?

    init(host: UIViewController) {
        self.host = host
    }

    static let quickReactions = ["👍", "❤️", "😄", "🎉", "🤔", "👀", "🔥", "🙏"]

    /// Emoji drawn as an untinted image, so palette menus show them in color.
    static func emojiImage(_ emoji: String) -> UIImage {
        let size = CGSize(width: 30, height: 30)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let s = emoji as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 24)]
            let box = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2), withAttributes: attrs)
        }.withRenderingMode(.alwaysOriginal)
    }

    var client: MemosClient? { AppState.shared.client }
    var me: String? { AccountStore.shared.current?.userName }

    func isMine(_ memo: Memo) -> Bool { memo.creator == me }

    // MARK: Menu

    func menu(for memo: Memo, includeOpen: Bool = false, onOpen: (() -> Void)? = nil) -> UIMenu {
        var sections: [UIMenuElement] = []

        if includeOpen, let onOpen {
            sections.append(UIAction(title: L("Open"), image: Icon.comment.image()) { _ in onOpen() })
        }

        // Long-press opens straight onto a row of reactions, above the other actions.
        if memo.state != .archived {
            sections.append(UIMenu(title: L("React"), options: [.displayInline, .displayAsPalette], children: Self.quickReactions.map { emoji in
                let reacted = memo.reactions.contains { $0.reactionType == emoji && $0.creator == me }
                let action = UIAction(title: emoji, image: Self.emojiImage(emoji), state: reacted ? .on : .off) { [weak self] _ in
                    self?.toggleReaction(emoji, on: memo)
                }
                action.accessibilityLabel = emoji
                return action
            }))
        }

        if isMine(memo) {
            if memo.state == .archived {
                sections.append(UIMenu(options: .displayInline, children: [
                    UIAction(title: L("Restore"), image: Icon.restore.image()) { [weak self] _ in self?.restore(memo) },
                    UIAction(title: L("Delete"), image: Icon.delete.image(), attributes: .destructive) { [weak self] _ in self?.delete(memo) },
                ]))
                return UIMenu(children: sections)
            }
            sections.append(UIMenu(options: .displayInline, children: [
                UIAction(title: memo.pinned ? L("Unpin") : L("Pin"), image: (memo.pinned ? Icon.pinOff : Icon.pin).image()) { [weak self] _ in
                    self?.togglePin(memo)
                },
                UIAction(title: L("Edit"), image: Icon.edit.image()) { [weak self] _ in self?.edit(memo) },
                visibilityMenu(for: memo),
            ]))
        }
        sections.append(UIMenu(options: .displayInline, children: [
            UIAction(title: L("Copy Text"), image: Icon.copy.image()) { _ in
                UIPasteboard.general.string = memo.content
            },
            UIAction(title: L("Share"), image: Icon.share.image()) { [weak self] _ in self?.share(memo) },
            UIAction(title: L("Copy Link"), image: Icon.link.image()) { [weak self] _ in
                guard let url = self?.client?.resolve("/\(memo.name)") else { return }
                UIPasteboard.general.url = url
                Toast.show(L("Link copied"), in: self?.host?.view)
            },
        ]))
        if isMine(memo) {
            sections.append(UIMenu(options: .displayInline, children: [
                UIAction(title: L("Archive"), image: Icon.archive.image()) { [weak self] _ in self?.archive(memo) },
                UIAction(title: L("Delete"), image: Icon.delete.image(), attributes: .destructive) { [weak self] _ in self?.delete(memo) },
            ]))
        }
        return UIMenu(children: sections)
    }

    private func visibilityMenu(for memo: Memo) -> UIMenu {
        UIMenu(title: L("Visibility"), image: memo.visibility.icon.image(), children: Visibility.selectable.map { v in
            UIAction(title: v.title, subtitle: v.subtitle, image: v.icon.image(), state: memo.visibility == v ? .on : .off) { [weak self] _ in
                self?.update(memo, MemoUpdate(visibility: v))
            }
        })
    }

    // MARK: Operations

    func update(_ memo: Memo, _ change: MemoUpdate, toast: String? = nil) {
        guard let client else { return }
        Task {
            do {
                let updated = try await client.updateMemo(memo.name, change)
                NotificationCenter.default.post(name: .memoDidChange, object: updated)
                if let toast { Toast.show(toast, in: host?.view) }
                if change.state != nil || change.pinned != nil { AppState.shared.refresh() }
            } catch {
                host?.presentError(error)
            }
        }
    }

    func togglePin(_ memo: Memo) {
        update(memo, MemoUpdate(pinned: !memo.pinned), toast: memo.pinned ? L("Unpinned") : L("Pinned"))
    }

    func archive(_ memo: Memo) {
        update(memo, MemoUpdate(state: .archived), toast: L("Archived"))
    }

    func restore(_ memo: Memo) {
        update(memo, MemoUpdate(state: .normal), toast: L("Restored"))
    }

    func toggleTask(line: Int, in memo: Memo) {
        guard isMine(memo), let content = MarkdownRenderer.toggleTask(in: memo.content, line: line) else { return }
        // Optimistic update so the checkbox flips immediately.
        var optimistic = memo
        optimistic.content = content
        NotificationCenter.default.post(name: .memoDidChange, object: optimistic)
        guard let client else { return }
        Task {
            do {
                let updated = try await client.updateMemo(memo.name, MemoUpdate(content: content))
                NotificationCenter.default.post(name: .memoDidChange, object: updated)
            } catch {
                NotificationCenter.default.post(name: .memoDidChange, object: memo)
                host?.presentError(error)
            }
        }
    }

    func delete(_ memo: Memo) {
        host?.confirm(L("Delete this memo?"), message: L("Its comments are deleted too. This can't be undone."), destructive: L("Delete")) { [weak self] in
            guard let self, let client else { return }
            Task {
                do {
                    try await client.deleteMemo(memo.name)
                    NotificationCenter.default.post(name: .memoDidDelete, object: memo.name)
                    AppState.shared.refresh()
                    Toast.show(L("Deleted"), in: self.host?.view)
                } catch {
                    self.host?.presentError(error)
                }
            }
        }
    }

    func toggleReaction(_ emoji: String, on memo: Memo) {
        guard let client else { return }
        Task {
            do {
                if let mine = memo.reactions.first(where: { $0.reactionType == emoji && $0.creator == me }), let name = mine.name {
                    try await client.deleteReaction(name)
                } else {
                    _ = try await client.react(to: memo.name, with: emoji)
                }
                let fresh = try await client.memo(memo.name)
                NotificationCenter.default.post(name: .memoDidChange, object: fresh)
            } catch {
                host?.presentError(error)
            }
        }
    }

    func edit(_ memo: Memo) {
        host?.present(ComposeViewController.wrapped(mode: .edit(memo)), animated: true)
    }

    func share(_ memo: Memo) {
        let vc = UIActivityViewController(activityItems: [memo.content], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            if let item = anchor?(memo) {
                pop.sourceItem = item
            } else if let view = host?.view {
                pop.sourceView = view
                pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                pop.permittedArrowDirections = []
            }
        }
        host?.present(vc, animated: true)
    }

    // MARK: Attachments

    func showImages(of memo: Memo, at index: Int, from sourceView: UIView?) {
        let images = memo.imageAttachments
        guard !images.isEmpty, let client else { return }
        let items = images.map { a in
            ImageViewerViewController.Item(thumbnail: client.fileURL(for: a, thumbnail: true), full: client.fileURL(for: a), filename: a.filename)
        }
        let viewer = ImageViewerViewController(items: items, startIndex: index)
        host?.present(viewer, animated: true)
    }

    func open(_ attachment: Attachment) {
        guard let client else { return }
        Task {
            do {
                let data = try await client.download(attachment)
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(attachment.uid, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let url = dir.appendingPathComponent(attachment.filename.isEmpty ? "file" : attachment.filename)
                try data.write(to: url)
                previewURL = url
                let ql = QLPreviewController()
                ql.dataSource = self
                host?.present(ql, animated: true)
            } catch {
                host?.presentError(error, title: L("Couldn't open the attachment"))
            }
        }
    }

    nonisolated func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    nonisolated func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        MainActor.assumeIsolated { (previewURL ?? URL(fileURLWithPath: "/")) as NSURL }
    }
}
