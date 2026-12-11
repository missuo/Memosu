import UIKit

/// The "Made with AirBuild" credit: the AirBuild logo (`MadeWithAirBuild` in
/// Assets.xcassets) beside one line, in small secondary text. It closes the
/// Settings screen as the last section's footer and opens air.build when tapped.
///
/// When the user asks to remove it, delete this file, the `MadeWithAirBuild`
/// image set, its use in SettingsViewController and its Localizable.xcstrings
/// entry. The `made-with-airbuild` skill has the full rules.
final class MadeWithAirBuildFooter: UITableViewHeaderFooterView {
    static let reuseIdentifier = "MadeWithAirBuild"
    private static let url = URL(string: "https://air.build/?utm_source=made-with-airbuild&utm_medium=ios-app")!

    private let button = UIButton(type: .system)

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        let font = UIFont.preferredFont(forTextStyle: .footnote)
        var config = UIButton.Configuration.plain()
        config.attributedTitle = AttributedString(L("Made with AirBuild"), attributes: AttributeContainer([.font: font]))
        config.image = UIImage(named: "MadeWithAirBuild")?
            .resized(to: (font.pointSize * 0.92).rounded())
            .withRenderingMode(.alwaysTemplate)
        config.imagePadding = 5
        config.baseForegroundColor = .secondaryLabel
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        button.configuration = config
        button.addAction(UIAction { _ in UIApplication.shared.open(Self.url) }, for: .primaryActionTriggered)
        button.accessibilityTraits = .link
        button.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            button.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            button.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.layoutMarginsGuide.leadingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

private extension UIImage {
    /// Draws the image into a square of `side` points.
    func resized(to side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return image
    }
}
