import MemosKit
import UIKit

// MARK: - Avatar

final class AvatarView: UIView {
    private let imageView = UIImageView()
    private let initials = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.tagBackground
        clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        initials.textAlignment = .center
        initials.textColor = Theme.accent
        addSubview(initials)
        addSubview(imageView)
        initials.pinEdges(to: self)
        imageView.pinEdges(to: self)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
        initials.font = .systemFont(ofSize: bounds.width * 0.42, weight: .semibold)
    }

    func configure(user: User?, fallbackName: String = "") {
        let name = user?.title ?? fallbackName
        initials.text = name.first.map { String($0).uppercased() } ?? "?"
        imageView.image = nil
        imageView.setImage(url: AppState.shared.avatarURL(for: user))
    }

    func configure(url: URL?, name: String) {
        initials.text = name.first.map { String($0).uppercased() } ?? "?"
        imageView.image = nil
        imageView.setImage(url: url)
    }
}

// MARK: - Heatmap

/// GitHub-style activity grid of memos created per day. Shows as many weeks as fit the width.
final class HeatmapView: UIView {
    private var counts: [Date: Int] = [:]
    private var maxCount = 1
    private let gap: CGFloat = 3

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: HeatmapView, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(timestamps: [Date]) {
        let cal = Calendar.current
        var c: [Date: Int] = [:]
        for t in timestamps { c[cal.startOfDay(for: t), default: 0] += 1 }
        counts = c
        maxCount = max(c.values.max() ?? 1, 1)
        setNeedsDisplay()
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 7 * 12 + 6 * 3) }

    override func draw(_ rect: CGRect) {
        let cal = Calendar.current
        let cell = (bounds.height - gap * 6) / 7
        guard cell > 0 else { return }
        let columns = max(Int((bounds.width + gap) / (cell + gap)), 1)
        let totalWidth = cell * CGFloat(columns) + gap * CGFloat(columns - 1)
        let originX = (bounds.width - totalWidth) / 2

        let today = cal.startOfDay(for: Date())
        let weekday = (cal.component(.weekday, from: today) - cal.firstWeekday + 7) % 7 // 0 = first day of week
        let accent = Theme.accent.resolvedColor(with: traitCollection)
        let empty = UIColor.tertiarySystemFill.resolvedColor(with: traitCollection)

        for col in 0..<columns {
            for row in 0..<7 {
                let offset = (columns - 1 - col) * 7 + (weekday - row)
                guard let day = cal.date(byAdding: .day, value: -offset, to: today), offset >= 0 else { continue }
                let count = counts[day] ?? 0
                let color: UIColor
                if count == 0 {
                    color = empty
                } else {
                    let level = 0.35 + 0.65 * min(Double(count) / Double(min(maxCount, 4)), 1)
                    color = accent.withAlphaComponent(level)
                }
                let r = CGRect(x: originX + CGFloat(col) * (cell + gap), y: CGFloat(row) * (cell + gap), width: cell, height: cell)
                color.setFill()
                UIBezierPath(roundedRect: r, cornerRadius: cell * 0.25).fill()
            }
        }
    }

}

// MARK: - Markdown text view

protocol MemoTextViewDelegate: AnyObject {
    func memoTextView(_ view: MemoTextView, didTapTag tag: String)
    func memoTextView(_ view: MemoTextView, didToggleTaskAt line: Int)
}

/// Non-editable text view that renders Markdown and routes tag/task taps.
final class MemoTextView: UITextView, UITextViewDelegate {
    weak var memoDelegate: MemoTextViewDelegate?

    init() {
        super.init(frame: .zero, textContainer: nil)
        isEditable = false
        isScrollEnabled = false
        isSelectable = true
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        textContainer.lineBreakMode = .byTruncatingTail
        linkTextAttributes = [:]
        dataDetectorTypes = []
        delegate = self
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Lets taps outside links fall through to the cell (so tapping a card opens it).
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard super.hitTest(point, with: event) != nil else { return nil }
        if selectedRange.length > 0 { return self }
        guard let pos = closestPosition(to: point) else { return nil }
        let offset = self.offset(from: beginningOfDocument, to: pos)
        guard offset >= 0, offset <= attributedText.length else { return nil }
        // Check the character at and before the touch (closestPosition snaps to boundaries).
        for i in [offset, offset - 1] where i >= 0 && i < attributedText.length {
            if attributedText.attribute(.link, at: i, effectiveRange: nil) != nil {
                if let range = textRange(from: position(from: beginningOfDocument, offset: i)!,
                                         to: position(from: beginningOfDocument, offset: i + 1)!) {
                    let rect = firstRect(for: range).insetBy(dx: -6, dy: -6)
                    if rect.contains(point) { return self }
                }
            }
        }
        return nil
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content else { return defaultAction }
        switch MarkdownRenderer.action(for: url) {
        case let .tag(tag):
            return UIAction { [weak self] _ in
                guard let self else { return }
                memoDelegate?.memoTextView(self, didTapTag: tag)
            }
        case let .toggleTask(line):
            return UIAction { [weak self] _ in
                guard let self else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                memoDelegate?.memoTextView(self, didToggleTaskAt: line)
            }
        case .open:
            return defaultAction
        }
    }

    func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
        if case let .link(url) = textItem.content, url.scheme == MarkdownRenderer.scheme { return nil }
        return UITextItem.MenuConfiguration(menu: defaultMenu)
    }
}

// MARK: - Image grid

/// 1 image: wide; 2 images: 2-column; 4 images: 2×2; 3/5+: 3-column grid (capped at 9 tiles with a +N badge).
final class ImageGridView: UIView {
    static let maxVisible = 9

    var onTap: ((Int) -> Void)?
    private var imageViews: [UIImageView] = []
    private let overflowLabel = UILabel()
    private var heightConstraint: NSLayoutConstraint!
    private var urls: [URL] = []
    private let spacing: CGFloat = 5

    override init(frame: CGRect) {
        super.init(frame: frame)
        heightConstraint = heightAnchor.constraint(equalToConstant: 0)
        heightConstraint.priority = .init(999)
        heightConstraint.isActive = true

        overflowLabel.font = Theme.tabular(.headline, weight: .semibold)
        overflowLabel.textColor = .white
        overflowLabel.textAlignment = .center
        overflowLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        overflowLabel.isHidden = true
        overflowLabel.isUserInteractionEnabled = false

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (view: ImageGridView, _: UITraitCollection) in
            view.updateTileBorders()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(urls: [URL], width: CGFloat) {
        self.urls = urls
        let visibleCount = min(urls.count, Self.maxVisible)
        let cornerRadius: CGFloat = visibleCount == 1 ? 10 : 8
        while imageViews.count < visibleCount {
            let iv = UIImageView()
            iv.contentMode = .scaleAspectFill
            iv.clipsToBounds = true
            iv.layer.cornerCurve = .continuous
            iv.backgroundColor = .tertiarySystemFill
            iv.isUserInteractionEnabled = true
            iv.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
            addSubview(iv)
            imageViews.append(iv)
        }
        for (i, iv) in imageViews.enumerated() {
            iv.isHidden = i >= visibleCount
            iv.tag = i
            iv.layer.cornerRadius = cornerRadius
            if i < visibleCount { iv.setImage(url: urls[i]) } else { iv.cancelImageLoad(); iv.image = nil }
        }
        let extra = urls.count - Self.maxVisible
        if extra > 0, let last = imageViews.indices.contains(Self.maxVisible - 1) ? imageViews[Self.maxVisible - 1] : nil {
            overflowLabel.text = "+\(extra)"
            overflowLabel.isHidden = false
            if overflowLabel.superview !== last { last.addSubview(overflowLabel) }
        } else {
            overflowLabel.isHidden = true
        }
        updateTileBorders()
        heightConstraint.constant = Self.height(count: urls.count, width: width)
        setNeedsLayout()
    }

    private func updateTileBorders() {
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : UITraitCollection.current.displayScale
        let borderWidth = 1 / max(scale, 1)
        let borderColor = UIColor.separator.withAlphaComponent(0.35).resolvedColor(with: traitCollection).cgColor
        for iv in imageViews {
            iv.layer.borderWidth = borderWidth
            iv.layer.borderColor = borderColor
        }
    }

    static func height(count: Int, width: CGFloat) -> CGFloat {
        let visible = min(count, maxVisible)
        guard visible > 0, width > 0 else { return 0 }
        let spacing: CGFloat = 5
        switch visible {
        case 1:
            return min(width * 0.62, 280)
        case 2:
            return min((width - spacing) / 2, 220)
        case 4:
            let side = min((width - spacing) / 2, 200)
            return side * 2 + spacing
        default:
            let side = (width - spacing * 2) / 3
            let rows = CGFloat((visible + 2) / 3)
            return rows * side + (rows - 1) * spacing
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let visible = min(urls.count, Self.maxVisible)
        guard visible > 0, w > 0 else { return }
        switch visible {
        case 1:
            imageViews.first?.frame = CGRect(x: 0, y: 0, width: w, height: bounds.height)
        case 2:
            let side = min((w - spacing) / 2, 220)
            for i in 0..<2 {
                imageViews[i].frame = CGRect(x: CGFloat(i) * (side + spacing), y: 0, width: side, height: side)
            }
        case 4:
            let side = min((w - spacing) / 2, 200)
            for i in 0..<4 {
                let r = i / 2, c = i % 2
                imageViews[i].frame = CGRect(x: CGFloat(c) * (side + spacing), y: CGFloat(r) * (side + spacing), width: side, height: side)
            }
        default:
            let side = (w - spacing * 2) / 3
            for i in 0..<visible {
                let r = i / 3, c = i % 3
                imageViews[i].frame = CGRect(x: CGFloat(c) * (side + spacing), y: CGFloat(r) * (side + spacing), width: side, height: side)
            }
        }
        if !overflowLabel.isHidden, let parent = overflowLabel.superview {
            overflowLabel.frame = parent.bounds
        }
    }

    func imageView(at index: Int) -> UIImageView? { imageViews.indices.contains(index) ? imageViews[index] : nil }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let v = g.view else { return }
        onTap?(v.tag)
    }
}

// MARK: - Chips

final class ChipButton: UIButton {
    convenience init(title: String, highlighted: Bool = false) {
        self.init(type: .system)
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 9, bottom: 4, trailing: 9)
        config.baseBackgroundColor = highlighted ? Theme.tagBackground : .quaternarySystemFill
        config.baseForegroundColor = highlighted ? Theme.accent : .label
        var attr = AttributedString(title)
        attr.font = Theme.font(.footnote, weight: .medium)
        config.attributedTitle = attr
        configuration = config
    }
}

extension UITableView {
    /// Reloads every row (so cells re-measure for a new width) while keeping the first visible row at the
    /// same distance from the top of the visible area. Used after window resizes, sidebar show/hide and
    /// fold/unfold, where the rows' heights change and a plain reload would make the list jump.
    func reloadDataKeepingVisiblePosition() {
        // Width changes usually arrive inside an animation (rotation, sidebar show/hide, live resize).
        // Reconfiguring cells there animates `isHidden` on stack-view children, which can leave them in
        // the wrong state, so the reload always runs without animation.
        UIView.performWithoutAnimation { reloadKeepingPosition() }
    }

    /// Starts remembering which row the user scrolled to. By the time a new width reaches the view
    /// controller UIKit has already re-laid the rows out (with stale heights), so the row at the top
    /// *now* is not the one the user was reading; the last user-driven position is.
    func trackScrollAnchor() {
        guard objc_getAssociatedObject(self, &ScrollAnchorTracker.key) == nil else { return }
        objc_setAssociatedObject(self, &ScrollAnchorTracker.key, ScrollAnchorTracker(self), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    fileprivate var scrollAnchorTracker: ScrollAnchorTracker? {
        objc_getAssociatedObject(self, &ScrollAnchorTracker.key) as? ScrollAnchorTracker
    }

    /// The first row whose bottom is below the top of the visible area, and how far its top sits from
    /// that edge. `nil` when the list is scrolled to the very top.
    fileprivate func currentScrollAnchor() -> ScrollAnchor? {
        let visibleTop = contentOffset.y + adjustedContentInset.top
        guard visibleTop > 1,
              let ip = (indexPathsForVisibleRows ?? []).sorted().first(where: { rectForRow(at: $0).maxY > visibleTop })
        else { return nil }
        return ScrollAnchor(indexPath: ip, offset: rectForRow(at: ip).minY - visibleTop)
    }

    private func reloadKeepingPosition() {
        let anchor: ScrollAnchor? = if let tracker = scrollAnchorTracker { tracker.anchor } else { currentScrollAnchor() }
        scrollAnchorTracker?.isRestoring = true
        defer { scrollAnchorTracker?.isRestoring = false }
        reloadData()
        layoutIfNeeded()
        guard let anchor, anchor.indexPath.section < numberOfSections,
              anchor.indexPath.row < numberOfRows(inSection: anchor.indexPath.section) else {
            if anchor == nil { setContentOffset(CGPoint(x: contentOffset.x, y: -adjustedContentInset.top), animated: false) }
            return
        }
        // Rows above the anchor start out estimated; later passes correct for the ones measured by the first.
        for _ in 0..<3 {
            let minY = -adjustedContentInset.top
            let maxY = max(minY, contentSize.height + adjustedContentInset.bottom - bounds.height)
            let y = rectForRow(at: anchor.indexPath).minY - anchor.offset - adjustedContentInset.top
            setContentOffset(CGPoint(x: contentOffset.x, y: min(max(y, minY), maxY)), animated: false)
            layoutIfNeeded()
        }
    }
}

fileprivate struct ScrollAnchor {
    var indexPath: IndexPath
    var offset: CGFloat
}

/// Records the row at the top of a table whenever the user scrolls it (drag, fling, scroll-to-top).
fileprivate final class ScrollAnchorTracker: NSObject {
    nonisolated(unsafe) static var key: UInt8 = 0
    var anchor: ScrollAnchor?
    var isRestoring = false
    private var observation: NSKeyValueObservation?

    init(_ table: UITableView) {
        super.init()
        anchor = table.currentScrollAnchor()
        observation = table.observe(\.contentOffset, options: [.new]) { [weak self] table, _ in
            MainActor.assumeIsolated {
                guard let self, !self.isRestoring else { return }
                // Only user-driven movement (or scroll-to-top) moves the anchor; layout passes don't.
                if table.isTracking || table.isDragging || table.isDecelerating || table.contentOffset.y + table.adjustedContentInset.top <= 1 {
                    self.anchor = table.currentScrollAnchor()
                }
            }
        }
    }
}

extension UIView {
    /// Sets `isHidden` only when it changes. Setting the same value again on a stack view's arranged
    /// subview (especially inside an animation) is counted by UIStackView and can leave it stuck.
    func setHiddenIfNeeded(_ hidden: Bool) {
        if isHidden != hidden { isHidden = hidden }
    }
}

extension UITableView {
    /// The width a cell's content view actually gets: the table width minus the side safe-area insets
    /// (camera housing on the iPhone Duo's inner display, landscape iPhones), which content views avoid.
    var cellContentWidth: CGFloat {
        insetsContentViewsToSafeArea ? bounds.width - safeAreaInsets.left - safeAreaInsets.right : bounds.width
    }
}
