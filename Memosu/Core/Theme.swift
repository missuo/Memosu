import MemosKit
import UIKit

// MARK: - Localization

/// Looks up a string in Localizable.xcstrings. English is the source language.
nonisolated func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

/// Looks up a format string and fills it in, e.g. `L("%lld comments", 3)`.
nonisolated func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), locale: Formatters.locale, arguments: args)
}

// MARK: - Design tokens

/// Plain system backgrounds and the system font, with one blue accent used only where
/// something is interactive or marked (tags, checkboxes, pins, the primary action).
enum Theme {
    static var accent: UIColor { UIColor(named: "AccentColor") ?? .systemBlue }

    static let background = UIColor.systemBackground
    static let groupedBackground = UIColor.systemGroupedBackground
    static let cardBackground = UIColor.secondarySystemGroupedBackground
    static let cardHighlight = UIColor { tc in
        tc.userInterfaceStyle == .dark ? .tertiarySystemGroupedBackground : .systemGray6
    }
    static let cardBorder = UIColor { tc in
        tc.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.09) : UIColor.black.withAlphaComponent(0.06)
    }
    static let pinnedCardBorder = UIColor { tc in
        (UIColor(named: "AccentColor") ?? .systemBlue).withAlphaComponent(tc.userInterfaceStyle == .dark ? 0.42 : 0.30)
    }
    static let secondaryText = UIColor.secondaryLabel
    static let tertiaryText = UIColor.tertiaryLabel
    static let tagBackground = UIColor { tc in
        (UIColor(named: "AccentColor") ?? .systemBlue).withAlphaComponent(tc.userInterfaceStyle == .dark ? 0.22 : 0.10)
    }

    /// Text column width on wide screens (iPad, unfolded foldables).
    static let readableWidth: CGFloat = 640
    static let margin: CGFloat = 20
    static let cardMargin: CGFloat = 16
    static let cardRadius: CGFloat = 14
    static let cardPadding = UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
    static let commentCardRadius: CGFloat = 12
    static let commentCardPadding = UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)

    static var bodyFont: UIFont { font(.body) }

    /// System sans (SF / PingFang) for reading.
    static func font(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular) -> UIFont {
        let defaultSize = UIFont.preferredFont(
            forTextStyle: style,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        ).pointSize
        return UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: defaultSize, weight: weight))
    }

    /// Titles and day headings: the system font, set apart by weight only.
    static func title(_ style: UIFont.TextStyle, weight: UIFont.Weight = .semibold) -> UIFont {
        font(style, weight: weight)
    }

    /// Tabular figures, so times line up down the timeline.
    static func tabular(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular) -> UIFont {
        let base = font(style, weight: weight)
        let d = base.fontDescriptor.addingAttributes([
            .featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                                UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]],
        ])
        return UIFont(descriptor: d, size: base.pointSize)
    }

}

// MARK: - Icons (Fluent UI System Icons by Microsoft, MIT licensed)

nonisolated enum Icon: String {
    case memos = "note"
    case explore = "compass_northwest"
    case archive
    case attach
    case tag = "number_symbol"
    case settings
    case compose
    case more = "more_horizontal"
    case pin
    case pinOff = "pin_off"
    case lock = "lock_closed"
    case people
    case globe
    case comment
    case react = "emoji_add"
    case copy
    case share = "share_ios"
    case link
    case delete
    case edit
    case restore = "arrow_undo"
    case checkboxOn = "checkbox_checked"
    case checkboxOff = "checkbox_unchecked"
    case checklist = "task_list_ltr"
    case image
    case images = "image_multiple"
    case camera
    case document
    case folder
    case video
    case mic
    case bold = "text_bold"
    case italic = "text_italic"
    case strikethrough = "text_strikethrough"
    case code
    case quote = "text_quote"
    case bulletList = "text_bullet_list_ltr"
    case numberList = "text_number_list_ltr"
    case heading = "text_header_2"
    case format = "text_font"
    case send
    case search
    case dismiss
    case arrowUp = "arrow_up"
    case server
    case key
    case person
    case add
    case signOut = "sign_out"
    case chevronDown = "chevron_down"
    case eye
    case eyeOff = "eye_off"
    case paste = "clipboard_paste"
    case book
    case info
    case checkmark
    case cloudSync = "cloud_sync"
    case sync = "arrow_sync"
    case notebook

    nonisolated(unsafe) private static var cache: [String: UIImage] = [:]

    /// A template image drawn at `size` points from the vector source.
    func image(_ size: CGFloat = 22, filled: Bool = false) -> UIImage {
        let name = "fluent.\(rawValue)\(filled ? ".fill" : "")"
        let key = "\(name)@\(size)"
        if let hit = Self.cache[key] { return hit }
        guard let source = UIImage(named: name) else { return UIImage() }
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            source.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
        }.withRenderingMode(.alwaysTemplate)
        Self.cache[key] = rendered
        return rendered
    }
}

// MARK: - Dates

enum Formatters {
    /// Dates follow the app's language, not the device region, so the UI never mixes languages.
    nonisolated static let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")

    private static func template(_ t: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate(t)
        return f
    }

    static let time = template("jmm")
    static let weekdayDay = template("EEEEMMMMd")
    static let dayWithYear = template("yMMMMd")
    static let dayTime = template("MMMdjmm")
    static let full = template("yMMMMdjmm")
    static let yearDayTime = template("yMMMdjmm")

    /// Heading for a day of memos: "Today", "Yesterday", "Wednesday, July 15", "March 21, 2025".
    static func dayTitle(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L("Today") }
        if cal.isDateInYesterday(date) { return L("Yesterday") }
        if cal.isDate(date, equalTo: Date(), toGranularity: .year) { return weekdayDay.string(from: date) }
        return dayWithYear.string(from: date)
    }

    /// Date and time on one line: "Today 4:46 PM", "Jul 15, 4:46 AM", "Mar 21, 2025, 2:05 AM".
    static func compact(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L("Today") + " " + time.string(from: date) }
        if cal.isDateInYesterday(date) { return L("Yesterday") + " " + time.string(from: date) }
        if cal.isDate(date, equalTo: Date(), toGranularity: .year) { return dayTime.string(from: date) }
        return yearDayTime.string(from: date)
    }
}

// MARK: - Helpers

extension UIViewController {
    func presentError(_ error: Error, title: String? = nil) {
        if error is CancellationError { return }
        if let urlError = error as? URLError, urlError.code == .cancelled { return }
        let alert = UIAlertController(title: title ?? L("Something went wrong"), message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("OK"), style: .default))
        present(alert, animated: true)
    }

    func confirm(_ title: String, message: String? = nil, destructive: String, action: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: destructive, style: .destructive) { _ in action() })
        alert.addAction(UIAlertAction(title: L("Cancel"), style: .cancel))
        present(alert, animated: true)
    }
}

extension UIView {
    func pinEdges(to other: UIView, insets: UIEdgeInsets = .zero) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -insets.bottom),
        ])
    }

    /// Pins to a centered text column: full width minus margins, at most `Theme.readableWidth`.
    func pinToColumn(of host: UIView, horizontalMargin: CGFloat = Theme.margin, top: CGFloat = 0, bottom: CGFloat = 0) {
        translatesAutoresizingMaskIntoConstraints = false
        let leading = leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: horizontalMargin)
        leading.priority = .defaultHigh
        let trailing = trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -horizontalMargin)
        trailing.priority = .defaultHigh
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: host.topAnchor, constant: top),
            bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -bottom),
            centerXAnchor.constraint(equalTo: host.centerXAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: Theme.readableWidth),
            leadingAnchor.constraint(greaterThanOrEqualTo: host.leadingAnchor, constant: horizontalMargin),
            leading, trailing,
        ])
    }

    static func columnWidth(in width: CGFloat, margin: CGFloat = Theme.margin) -> CGFloat {
        max(min(width - margin * 2, Theme.readableWidth), 50)
    }

    /// A one-pixel separator line that follows the display it is on (external displays, Duo screens).
    static func hairline() -> UIView { HairlineView() }
}

/// One physical pixel tall at the current `traitCollection.displayScale`, updated when the scale changes.
final class HairlineView: UIView {
    private var height: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .separator
        translatesAutoresizingMaskIntoConstraints = false
        height = heightAnchor.constraint(equalToConstant: 1)
        height.isActive = true
        updateHeight()
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: HairlineView, _: UITraitCollection) in
            view.updateHeight()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateHeight()
    }

    private func updateHeight() {
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : UITraitCollection.current.displayScale
        height.constant = 1 / max(scale, 1)
    }
}

/// A brief confirmation near the bottom of the screen. Says what happened, in the action's own words.
enum Toast {
    static func show(_ text: String, in view: UIView?) {
        guard let host = view?.window ?? view else { return }
        let label = UILabel()
        label.text = text
        label.font = Theme.font(.subheadline, weight: .medium)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.layer.cornerRadius = 18
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.contentView.addSubview(label)
        label.pinEdges(to: blur.contentView, insets: UIEdgeInsets(top: 9, left: 16, bottom: 9, right: 16))
        host.addSubview(blur)
        blur.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            blur.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            blur.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor, constant: -72),
        ])
        blur.alpha = 0
        UIView.animate(withDuration: 0.2) { blur.alpha = 1 }
        UIView.animate(withDuration: 0.25, delay: 1.5, options: []) { blur.alpha = 0 } completion: { _ in blur.removeFromSuperview() }
    }
}

// MARK: - Model presentation

extension Visibility {
    static var selectable: [Visibility] { [.private, .protected, .public] }

    var title: String {
        switch self {
        case .private: L("Private")
        case .protected: L("Members")
        case .public: L("Public")
        case .space: L("Space")
        case .unspecified: L("Private")
        }
    }

    var subtitle: String? {
        switch self {
        case .private: L("Only you")
        case .protected: L("Anyone signed in to this server")
        case .public: L("Anyone with the link")
        default: nil
        }
    }

    var icon: Icon {
        switch self {
        case .private, .unspecified: .lock
        case .protected, .space: .people
        case .public: .globe
        }
    }
}

extension Memo {
    var displayDate: Date { createTime ?? updateTime ?? Date() }
    var imageAttachments: [Attachment] { attachments.filter(\.isImage) }
    var fileAttachments: [Attachment] { attachments.filter { !$0.isImage } }
}

extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
