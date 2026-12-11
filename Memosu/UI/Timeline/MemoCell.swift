import MemosKit
import UIKit

protocol MemoCellDelegate: AnyObject {
    func memoCell(_ cell: MemoCell, didTapTag tag: String)
    func memoCell(_ cell: MemoCell, didToggleTaskAt line: Int, in memo: Memo)
    func memoCell(_ cell: MemoCell, didTapImageAt index: Int, in memo: Memo)
    func memoCell(_ cell: MemoCell, didTapFile attachment: Attachment)
    func memoCell(_ cell: MemoCell, didTapReaction emoji: String, in memo: Memo)
    func memoCellMenu(for memo: Memo) -> UIMenu?
}

/// One memo as an entry in a journal: a time, the text, then attachments and responses.
/// Entries sit directly on the page and are divided by hairlines, not boxed into cards.
final class MemoCell: UITableViewCell, MemoTextViewDelegate {
    static let reuseID = "MemoCell"
    static let collapsedLines = 10

    enum TimeStyle {
        /// Time of day only; the section heading carries the date.
        case time
        /// Date and time, for entries without a day heading (pinned, comments).
        case compact
    }

    weak var delegate: MemoCellDelegate?
    private(set) var memo: Memo?

    /// The text column; also the target for context-menu previews.
    let column = UIView()
    /// Where a popover about this memo (Share) should point: the More button, or the text column without one.
    var popoverAnchor: UIView { moreButton.isHidden ? column : moreButton }
    private let stack = UIStackView()
    private let header = UIStackView()
    private let avatar = AvatarView()
    private let nameLabel = UILabel()
    private let timeLabel = UILabel()
    private let pinIcon = UIImageView()
    private let visibilityIcon = UIImageView()
    private let moreButton = UIButton(type: .system)
    private let textView = MemoTextView()
    private let expandButton = UIButton(type: .system)
    private let imageGrid = ImageGridView()
    private let filesStack = UIStackView()
    private let footer = UIStackView()
    private let reactionsStack = UIStackView()
    private let commentLabel = UILabel()
    private let divider = UIView.hairline()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        contentView.addSubview(column)
        column.pinToColumn(of: contentView)

        stack.axis = .vertical
        stack.spacing = 8
        column.addSubview(stack)
        stack.pinEdges(to: column, insets: UIEdgeInsets(top: 14, left: 0, bottom: 16, right: 0))

        column.addSubview(divider)
        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: column.bottomAnchor),
        ])

        // Header: [avatar name] time · pin · visibility ……… more
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.widthAnchor.constraint(equalToConstant: 22).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 22).isActive = true
        nameLabel.font = Theme.font(.subheadline, weight: .semibold)
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeLabel.font = Theme.tabular(.footnote)
        timeLabel.textColor = Theme.secondaryText
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        pinIcon.image = Icon.pin.image(14, filled: true)
        pinIcon.tintColor = Theme.accent
        visibilityIcon.tintColor = Theme.tertiaryText
        for icon in [pinIcon, visibilityIcon] {
            icon.contentMode = .center
            icon.setContentHuggingPriority(.required, for: .horizontal)
        }
        var moreConfig = UIButton.Configuration.plain()
        moreConfig.image = Icon.more.image(20)
        moreConfig.baseForegroundColor = Theme.tertiaryText
        moreConfig.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 0)
        moreButton.configuration = moreConfig
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.accessibilityLabel = L("More")
        moreButton.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 6
        [avatar, nameLabel, timeLabel, pinIcon, visibilityIcon, spacer, moreButton].forEach(header.addArrangedSubview)
        header.setCustomSpacing(8, after: avatar)
        header.setCustomSpacing(8, after: nameLabel)
        stack.addArrangedSubview(header)
        stack.setCustomSpacing(6, after: header)

        textView.memoDelegate = self
        stack.addArrangedSubview(textView)

        var expand = UIButton.Configuration.plain()
        var expandTitle = AttributedString(L("Show more"))
        expandTitle.font = Theme.font(.subheadline, weight: .medium)
        expand.attributedTitle = expandTitle
        expand.baseForegroundColor = Theme.accent
        expand.contentInsets = .zero
        expandButton.configuration = expand
        expandButton.contentHorizontalAlignment = .leading
        expandButton.isUserInteractionEnabled = false // tapping the entry opens it
        stack.addArrangedSubview(expandButton)
        stack.setCustomSpacing(4, after: textView)

        imageGrid.onTap = { [weak self] index in
            guard let self, let memo else { return }
            delegate?.memoCell(self, didTapImageAt: index, in: memo)
        }
        stack.addArrangedSubview(imageGrid)
        stack.setCustomSpacing(10, after: expandButton)

        filesStack.axis = .vertical
        filesStack.spacing = 6
        stack.addArrangedSubview(filesStack)

        reactionsStack.axis = .horizontal
        reactionsStack.spacing = 6
        commentLabel.font = Theme.tabular(.footnote, weight: .medium)
        commentLabel.textColor = Theme.secondaryText
        footer.axis = .horizontal
        footer.alignment = .center
        footer.spacing = 12
        [reactionsStack, commentLabel, UIView()].forEach(footer.addArrangedSubview)
        stack.addArrangedSubview(footer)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        memo = nil
    }

    /// - Parameters:
    ///   - width: the table view's width, used to size images and decide whether to collapse.
    ///   - collapse: truncate long memos (timeline); pass `false` in the detail view.
    ///   - isLast: hides the divider under the last entry of a section.
    func configure(memo: Memo, width: CGFloat, showCreator: Bool, collapse: Bool, timeStyle: TimeStyle, isLast: Bool = false) {
        self.memo = memo
        let contentWidth = UIView.columnWidth(in: width)
        divider.setHiddenIfNeeded(isLast)

        avatar.setHiddenIfNeeded(!showCreator)
        nameLabel.setHiddenIfNeeded(!showCreator)
        if showCreator {
            let fallback = memo.creator.components(separatedBy: "/").last ?? ""
            let user = AppState.shared.cachedUser(memo.creator)
            avatar.configure(user: user, fallbackName: fallback)
            nameLabel.text = user?.title ?? fallback
            if user == nil {
                Task { [weak self] in
                    let u = await AppState.shared.user(memo.creator)
                    guard let self, self.memo?.name == memo.name, let u else { return }
                    avatar.configure(user: u)
                    nameLabel.text = u.title
                }
            }
        }
        timeLabel.text = switch timeStyle {
        case .time: Formatters.time.string(from: memo.displayDate)
        case .compact: Formatters.compact(memo.displayDate)
        }
        pinIcon.setHiddenIfNeeded(!memo.pinned)
        pinIcon.accessibilityLabel = L("Pinned")
        // Private is the norm; only mark entries that others can see.
        visibilityIcon.setHiddenIfNeeded(memo.visibility == .private || memo.visibility == .unspecified)
        visibilityIcon.image = memo.visibility.icon.image(14)
        visibilityIcon.accessibilityLabel = memo.visibility.title
        moreButton.menu = delegate?.memoCellMenu(for: memo)
        moreButton.setHiddenIfNeeded(moreButton.menu == nil)

        let rendered = MarkdownRenderer.render(memo.content)
        textView.attributedText = rendered
        textView.setHiddenIfNeeded(memo.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        var truncated = false
        if collapse {
            let lineHeight = Theme.bodyFont.lineHeight * 1.3
            let fullHeight = rendered.boundingRect(with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                                                   options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
            truncated = fullHeight > lineHeight * CGFloat(Self.collapsedLines + 2)
        }
        textView.textContainer.maximumNumberOfLines = truncated ? Self.collapsedLines : 0
        textView.invalidateIntrinsicContentSize()
        expandButton.setHiddenIfNeeded(!truncated)

        let client = AppState.shared.client
        let urls = memo.imageAttachments.compactMap { client?.fileURL(for: $0, thumbnail: true) }
        imageGrid.setHiddenIfNeeded(urls.isEmpty)
        imageGrid.configure(urls: urls, width: contentWidth)

        filesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for file in memo.fileAttachments { filesStack.addArrangedSubview(fileRow(file)) }
        filesStack.setHiddenIfNeeded(memo.fileAttachments.isEmpty)

        reactionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let me = AccountStore.shared.current?.userName
        let grouped = Dictionary(grouping: memo.reactions, by: \.reactionType)
        let order = memo.reactions.map(\.reactionType).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for emoji in order.prefix(6) {
            let list = grouped[emoji] ?? []
            let chip = ChipButton(title: "\(emoji) \(list.count)", highlighted: list.contains { $0.creator == me })
            chip.addAction(UIAction { [weak self] _ in
                guard let self, let memo = self.memo else { return }
                delegate?.memoCell(self, didTapReaction: emoji, in: memo)
            }, for: .touchUpInside)
            reactionsStack.addArrangedSubview(chip)
        }
        reactionsStack.setHiddenIfNeeded(order.isEmpty)
        if memo.commentCount > 0 {
            let icon = NSTextAttachment(image: Icon.comment.image(15).withTintColor(Theme.secondaryText, renderingMode: .alwaysOriginal))
            icon.bounds = CGRect(x: 0, y: -3, width: 15, height: 15)
            let s = NSMutableAttributedString(attachment: icon)
            s.append(NSAttributedString(string: " \(memo.commentCount)"))
            commentLabel.attributedText = s
            commentLabel.accessibilityLabel = L("%lld comments", memo.commentCount)
        } else {
            commentLabel.attributedText = nil
        }
        commentLabel.setHiddenIfNeeded(memo.commentCount == 0)
        footer.setHiddenIfNeeded(memo.reactions.isEmpty && memo.commentCount == 0)
    }

    private func fileRow(_ file: Attachment) -> UIView {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .label
        config.image = (file.isVideo ? Icon.video : file.isAudio ? Icon.mic : Icon.document).image(20)
        config.imageColorTransformer = UIConfigurationColorTransformer { _ in Theme.secondaryText }
        config.imagePadding = 10
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        var title = AttributedString(file.filename)
        title.font = Theme.font(.subheadline, weight: .medium)
        config.attributedTitle = title
        var subtitle = AttributedString(file.size > 0 ? ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file) : file.type)
        subtitle.font = Theme.font(.caption1)
        subtitle.foregroundColor = Theme.secondaryText
        config.attributedSubtitle = subtitle
        config.titleAlignment = .leading
        config.titleLineBreakMode = .byTruncatingMiddle
        var bg = UIBackgroundConfiguration.clear()
        bg.strokeColor = .separator
        bg.strokeWidth = 1
        bg.cornerRadius = 10
        config.background = bg
        let button = UIButton(configuration: config)
        button.contentHorizontalAlignment = .leading
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            delegate?.memoCell(self, didTapFile: file)
        }, for: .touchUpInside)
        return button
    }

    func imageView(at index: Int) -> UIImageView? { imageGrid.imageView(at: index) }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        UIView.animate(withDuration: highlighted ? 0 : 0.25) {
            self.contentView.backgroundColor = highlighted ? .systemFill.withAlphaComponent(0.5) : .clear
        }
    }

    // MARK: MemoTextViewDelegate

    func memoTextView(_ view: MemoTextView, didTapTag tag: String) {
        delegate?.memoCell(self, didTapTag: tag)
    }

    func memoTextView(_ view: MemoTextView, didToggleTaskAt line: Int) {
        guard let memo else { return }
        delegate?.memoCell(self, didToggleTaskAt: line, in: memo)
    }
}

/// Day heading in the timeline.
final class DayHeaderView: UITableViewHeaderFooterView {
    static let reuseID = "DayHeader"
    private let label = UILabel()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        var bg = UIBackgroundConfiguration.clear()
        bg.backgroundColor = Theme.background
        backgroundConfiguration = bg
        label.font = Theme.font(.footnote, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityTraits = .header
        let column = UIView()
        contentView.addSubview(column)
        column.pinToColumn(of: contentView)
        column.addSubview(label)
        label.pinEdges(to: column, insets: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, muted: Bool = false) {
        label.text = title
        label.textColor = muted ? Theme.tertiaryText : Theme.secondaryText
    }
}
