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

/// One memo presented as a distinct rounded card: header metadata, body, attachments, and responses.
final class MemoCell: UITableViewCell, MemoTextViewDelegate {
    static let reuseID = "MemoCell"
    static let collapsedLines = 10

    enum TimeStyle {
        /// Time of day only; the section heading carries the date.
        case time
        /// Date and time, for entries without a day heading (pinned, comments).
        case compact
    }

    enum Style {
        /// Standard timeline / hero card.
        case card
        /// Slightly more compact card for comments under a memo.
        case comment

        var cornerRadius: CGFloat {
            switch self {
            case .card: Theme.cardRadius
            case .comment: Theme.commentCardRadius
            }
        }

        var contentInsets: UIEdgeInsets {
            switch self {
            case .card: Theme.cardPadding
            case .comment: Theme.commentCardPadding
            }
        }

        var verticalMargin: CGFloat {
            switch self {
            case .card: 5
            case .comment: 4
            }
        }
    }

    weak var delegate: MemoCellDelegate?
    private(set) var memo: Memo?

    /// Outer shadow container aligned to the readable column.
    let column = UIView()
    /// The visible rounded card surface; also the target for context-menu previews.
    let cardView = UIView()
    /// Where a popover about this memo (Share) should point: the More button, or the card without one.
    var popoverAnchor: UIView { moreButton.isHidden ? cardView : moreButton }

    private var cellStyle: Style = .card
    private var highlightsOnTouch = true
    private var showsPinnedBorder = false

    private var columnTop: NSLayoutConstraint!
    private var columnBottom: NSLayoutConstraint!
    private var stackTop: NSLayoutConstraint!
    private var stackLeading: NSLayoutConstraint!
    private var stackBottom: NSLayoutConstraint!
    private var stackTrailing: NSLayoutConstraint!

    private let stack = UIStackView()
    private let header = UIStackView()
    private let authorStack = UIStackView()
    private let metaRow = UIStackView()
    private let avatar = AvatarView()
    private let nameLabel = UILabel()
    private let timeLabel = UILabel()
    private let pinBadge = UIButton(type: .system)
    private let visibilityIcon = UIImageView()
    private let moreButton = UIButton(type: .system)
    private let textView = MemoTextView()
    private let expandButton = UIButton(type: .system)
    private let imageGrid = ImageGridView()
    private let filesStack = UIStackView()
    private let footerDivider = UIView.hairline()
    private let footer = UIStackView()
    private let reactionsStack = UIStackView()
    private let commentLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        contentView.addSubview(column)
        column.translatesAutoresizingMaskIntoConstraints = false
        let leading = column.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.cardMargin)
        leading.priority = .defaultHigh
        let trailing = column.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.cardMargin)
        trailing.priority = .defaultHigh
        columnTop = column.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Style.card.verticalMargin)
        columnBottom = column.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Style.card.verticalMargin)
        NSLayoutConstraint.activate([
            columnTop, columnBottom,
            column.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.readableWidth),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: Theme.cardMargin),
            leading, trailing,
        ])

        column.layer.shadowColor = UIColor.black.cgColor
        column.layer.shadowRadius = 4
        column.layer.shadowOffset = CGSize(width: 0, height: 1)

        cardView.backgroundColor = Theme.cardBackground
        cardView.layer.cornerRadius = Style.card.cornerRadius
        cardView.layer.cornerCurve = .continuous
        cardView.clipsToBounds = true
        column.addSubview(cardView)
        cardView.pinEdges(to: column)

        stack.axis = .vertical
        stack.spacing = 10
        cardView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let insets = Style.card.contentInsets
        stackTop = stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: insets.top)
        stackLeading = stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: insets.left)
        stackBottom = stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -insets.bottom)
        stackTrailing = stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -insets.right)
        NSLayoutConstraint.activate([stackTop, stackLeading, stackBottom, stackTrailing])

        // Header:
        // - With creator (Explore / comments): [avatar] [name / time · pin · visibility] [more]
        // - Without creator (Home / Archive):  [time · pin · visibility]                 [more]
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.widthAnchor.constraint(equalToConstant: 32).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 32).isActive = true
        nameLabel.font = Theme.font(.subheadline, weight: .semibold)
        nameLabel.textColor = .label
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeLabel.font = Theme.tabular(.footnote, weight: .medium)
        timeLabel.textColor = Theme.secondaryText
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        var pinConfig = UIButton.Configuration.filled()
        pinConfig.cornerStyle = .capsule
        pinConfig.image = Icon.pin.image(11, filled: true)
        pinConfig.imagePadding = 3
        var pinTitle = AttributedString(L("Pinned"))
        pinTitle.font = Theme.font(.caption2, weight: .semibold)
        pinConfig.attributedTitle = pinTitle
        pinConfig.baseBackgroundColor = Theme.tagBackground
        pinConfig.baseForegroundColor = Theme.accent
        pinConfig.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 7)
        pinBadge.configuration = pinConfig
        pinBadge.isUserInteractionEnabled = false
        pinBadge.setContentHuggingPriority(.required, for: .horizontal)
        pinBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        visibilityIcon.tintColor = Theme.tertiaryText
        visibilityIcon.contentMode = .center
        visibilityIcon.setContentHuggingPriority(.required, for: .horizontal)

        var moreConfig = UIButton.Configuration.plain()
        moreConfig.image = Icon.more.image(20)
        moreConfig.baseForegroundColor = Theme.tertiaryText
        moreConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 2)
        moreButton.configuration = moreConfig
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.accessibilityLabel = L("More")
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let metaSpacer = UIView()
        metaSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 6
        [timeLabel, pinBadge, visibilityIcon, metaSpacer].forEach(metaRow.addArrangedSubview)

        authorStack.axis = .vertical
        authorStack.alignment = .fill
        authorStack.spacing = 2
        authorStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        [nameLabel, metaRow].forEach(authorStack.addArrangedSubview)

        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 10
        [avatar, authorStack, moreButton].forEach(header.addArrangedSubview)
        stack.addArrangedSubview(header)
        stack.setCustomSpacing(8, after: header)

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
        expandButton.isUserInteractionEnabled = false // tapping the card opens it
        stack.addArrangedSubview(expandButton)

        imageGrid.onTap = { [weak self] index in
            guard let self, let memo else { return }
            delegate?.memoCell(self, didTapImageAt: index, in: memo)
        }
        stack.addArrangedSubview(imageGrid)

        filesStack.axis = .vertical
        filesStack.spacing = 6
        stack.addArrangedSubview(filesStack)

        footerDivider.alpha = 0.55
        stack.addArrangedSubview(footerDivider)

        reactionsStack.axis = .horizontal
        reactionsStack.spacing = 6
        commentLabel.font = Theme.tabular(.footnote, weight: .medium)
        commentLabel.textColor = Theme.secondaryText
        commentLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        footer.axis = .horizontal
        footer.alignment = .center
        footer.spacing = 12
        [reactionsStack, commentLabel, UIView()].forEach(footer.addArrangedSubview)
        stack.addArrangedSubview(footer)

        updateCardChrome()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (cell: MemoCell, _: UITraitCollection) in
            cell.updateCardChrome()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if column.layer.shadowOpacity > 0 {
            column.layer.shadowPath = UIBezierPath(roundedRect: column.bounds, cornerRadius: cellStyle.cornerRadius).cgPath
        } else {
            column.layer.shadowPath = nil
        }
    }

    private func updateCardChrome() {
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : UITraitCollection.current.displayScale
        cardView.layer.borderWidth = 1 / max(scale, 1)
        let border = showsPinnedBorder ? Theme.pinnedCardBorder : Theme.cardBorder
        cardView.layer.borderColor = border.resolvedColor(with: traitCollection).cgColor
        column.layer.shadowOpacity = traitCollection.userInterfaceStyle == .dark ? 0 : 0.035
        setNeedsLayout()
    }

    private func applyStyle(_ style: Style) {
        guard cellStyle != style else { return }
        cellStyle = style
        cardView.layer.cornerRadius = style.cornerRadius
        columnTop.constant = style.verticalMargin
        columnBottom.constant = -style.verticalMargin
        let insets = style.contentInsets
        stackTop.constant = insets.top
        stackLeading.constant = insets.left
        stackBottom.constant = -insets.bottom
        stackTrailing.constant = -insets.right
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        memo = nil
        cardView.backgroundColor = Theme.cardBackground
    }

    /// - Parameters:
    ///   - width: the table view's width, used to size images and decide whether to collapse.
    ///   - collapse: truncate long memos (timeline); pass `false` in the detail view.
    ///   - style: `.card` for timeline/hero entries, `.comment` for compact comment cards.
    ///   - interactive: enables subtle pressed-card highlight on touch (true in timeline, false in detail).
    func configure(memo: Memo, width: CGFloat, showCreator: Bool, collapse: Bool, timeStyle: TimeStyle,
                   style: Style = .card, interactive: Bool = true) {
        self.memo = memo
        self.highlightsOnTouch = interactive
        applyStyle(style)

        let shouldHighlightPin = memo.pinned && style == .card
        if showsPinnedBorder != shouldHighlightPin {
            showsPinnedBorder = shouldHighlightPin
            updateCardChrome()
        }

        let insets = style.contentInsets
        let contentWidth = max(UIView.columnWidth(in: width, margin: Theme.cardMargin) - insets.left - insets.right, 50)

        avatar.setHiddenIfNeeded(!showCreator)
        nameLabel.setHiddenIfNeeded(!showCreator)
        timeLabel.font = showCreator ? Theme.tabular(.caption1) : Theme.tabular(.footnote, weight: .medium)
        stack.setCustomSpacing(showCreator ? 10 : 8, after: header)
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
        pinBadge.setHiddenIfNeeded(!memo.pinned)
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
        stack.setCustomSpacing(truncated ? 4 : 10, after: textView)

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
        for emoji in order.prefix(5) {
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
        let hideFooter = memo.reactions.isEmpty && memo.commentCount == 0
        footerDivider.setHiddenIfNeeded(hideFooter)
        footer.setHiddenIfNeeded(hideFooter)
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
        bg.backgroundColor = .quaternarySystemFill
        bg.strokeColor = .separator.withAlphaComponent(0.5)
        bg.strokeWidth = 1 / max(traitCollection.displayScale, 1)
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
        guard highlightsOnTouch else { return }
        UIView.animate(withDuration: highlighted ? 0.05 : 0.22) {
            self.cardView.backgroundColor = highlighted ? Theme.cardHighlight : Theme.cardBackground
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

/// Section heading in grouped card lists (pinned memos, comments).
final class DayHeaderView: UITableViewHeaderFooterView {
    static let reuseID = "DayHeader"
    private let label = UILabel()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        var bg = UIBackgroundConfiguration.clear()
        bg.backgroundColor = .clear
        backgroundConfiguration = bg
        label.font = Theme.font(.footnote, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityTraits = .header
        let column = UIView()
        contentView.addSubview(column)
        column.pinToColumn(of: contentView, horizontalMargin: Theme.cardMargin + 4)
        column.addSubview(label)
        label.pinEdges(to: column, insets: UIEdgeInsets(top: 14, left: 0, bottom: 6, right: 0))
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, muted: Bool = false) {
        label.text = title
        label.textColor = muted ? Theme.tertiaryText : Theme.secondaryText
    }
}
