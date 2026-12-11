import MemosKit
import UIKit
import UniformTypeIdentifiers

/// Sign in with an access token or a username and password.
/// A plain form: a wordmark, one sentence, labelled filled fields, one button.
final class LoginViewController: UIViewController, UITextFieldDelegate, UIGestureRecognizerDelegate {
    enum Mode { case initial, addAccount }

    private let mode: Mode
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let hostField = UITextField()
    private let tokenField = SecretField()
    private let usernameField = UITextField()
    private let passwordField = SecretField()
    private let tokenGroup = UIStackView()
    private let passwordGroup = UIStackView()
    private let hintLabel = UILabel()
    private let switchMethodButton = UIButton(type: .system)
    private let loginButton = UIButton(type: .system)
    private var usesToken = true

    init(mode: Mode) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        if mode == .addAccount {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
        }

        scroll.keyboardDismissMode = .interactive
        // The scroll view ends at the keyboard but doesn't follow the focused field on its own:
        // the lower fields (the password) would sit behind the keyboard.
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidShow), name: UIResponder.keyboardDidShowNotification, object: nil)
        // Tapping anywhere outside a field puts the keyboard away.
        let tap = UITapGestureRecognizer(target: view, action: #selector(UIView.endEditing(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])

        stack.axis = .vertical
        stack.spacing = 0
        scroll.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let width = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -Theme.margin * 2 - 8)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: mode == .initial ? 96 : 24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            // Never wider than the screen, whatever a field's text wants (a pasted token is one long line).
            stack.widthAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -Theme.margin * 2 - 8),
            width,
        ])

        let wordmark = UILabel()
        wordmark.text = mode == .initial ? "Memosu" : L("Add Account")
        wordmark.font = Theme.title(.largeTitle, weight: .bold)
        wordmark.adjustsFontForContentSizeCategory = true
        let lede = UILabel()
        lede.text = mode == .initial
            ? L("A notebook for your own Memos server. Sign in to start writing.")
            : L("Sign in to another Memos server or account.")
        lede.font = Theme.font(.body)
        lede.textColor = Theme.secondaryText
        lede.numberOfLines = 0
        stack.addArrangedSubview(wordmark)
        stack.setCustomSpacing(8, after: wordmark)
        stack.addArrangedSubview(lede)
        stack.setCustomSpacing(40, after: lede)

        configure(hostField, placeholder: "memos.example.com")
        hostField.keyboardType = .URL
        hostField.textContentType = .URL
        hostField.returnKeyType = .next
        stack.addArrangedSubview(field(L("Server"), hostField))
        stack.setCustomSpacing(24, after: stack.arrangedSubviews.last!)

        configure(tokenField, placeholder: "memos_pat_…")
        tokenField.isSecureTextEntry = true
        tokenField.returnKeyType = .go
        tokenGroup.axis = .vertical
        tokenGroup.addArrangedSubview(field(L("Access token"), tokenField))

        configure(usernameField, placeholder: "")
        usernameField.textContentType = .username
        usernameField.returnKeyType = .next
        configure(passwordField, placeholder: "")
        passwordField.isSecureTextEntry = true
        passwordField.textContentType = .password
        passwordField.returnKeyType = .go
        passwordGroup.axis = .vertical
        passwordGroup.spacing = 24
        passwordGroup.addArrangedSubview(field(L("Username"), usernameField))
        passwordGroup.addArrangedSubview(field(L("Password"), passwordField))

        stack.addArrangedSubview(tokenGroup)
        stack.addArrangedSubview(passwordGroup)

        hintLabel.font = Theme.font(.footnote)
        hintLabel.textColor = Theme.secondaryText
        hintLabel.numberOfLines = 0
        stack.setCustomSpacing(12, after: tokenGroup)
        stack.setCustomSpacing(12, after: passwordGroup)
        stack.addArrangedSubview(hintLabel)
        stack.setCustomSpacing(32, after: hintLabel)

        var config = UIButton.Configuration.filled()
        config.cornerStyle = .large
        config.baseBackgroundColor = Theme.accent
        var title = AttributedString(L("Sign In"))
        title.font = Theme.font(.body, weight: .semibold)
        config.attributedTitle = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 15, leading: 20, bottom: 15, trailing: 20)
        loginButton.configuration = config
        loginButton.addTarget(self, action: #selector(login), for: .touchUpInside)
        stack.addArrangedSubview(loginButton)
        stack.setCustomSpacing(12, after: loginButton)

        var switchConfig = UIButton.Configuration.plain()
        switchConfig.baseForegroundColor = Theme.accent
        switchConfig.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)
        switchMethodButton.configuration = switchConfig
        switchMethodButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            usesToken.toggle()
            UIView.animate(withDuration: 0.2) { self.updateMethod() }
        }, for: .touchUpInside)
        stack.addArrangedSubview(switchMethodButton)

        [hostField, tokenField, usernameField, passwordField].forEach { $0.delegate = self }
        updateMethod()
        #if DEBUG
        // Lets layout with a long token be checked without typing: MEMOSU_DEBUG_PREFILL_TOKEN=<text>.
        if let text = ProcessInfo.processInfo.environment["MEMOSU_DEBUG_PREFILL_TOKEN"] { tokenField.text = text }
        #endif
    }

    private func configure(_ field: UITextField, placeholder: String) {
        field.placeholder = placeholder
        // Long text scrolls inside the field instead of widening the form.
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.clearButtonMode = field is SecretField ? .never : .whileEditing
        field.font = Theme.font(.body)
        field.adjustsFontForContentSizeCategory = true
        field.translatesAutoresizingMaskIntoConstraints = false
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
    }

    /// A small label over a filled, rounded box holding the field. The box takes the accent
    /// outline while its field is being edited.
    private func field(_ label: String, _ field: UITextField) -> UIView {
        let caption = UILabel()
        caption.text = label
        caption.font = Theme.font(.footnote, weight: .medium)
        caption.textColor = Theme.secondaryText
        field.accessibilityLabel = label

        let box = FieldBox()
        box.addSubview(field)
        field.translatesAutoresizingMaskIntoConstraints = false
        let trailing: CGFloat = field is SecretField ? 4 : 10
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: box.topAnchor),
            field.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            field.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -trailing),
        ])
        // Tapping the box's padding focuses the field too.
        // Same delegate as the page's tap: touches on controls (the field itself, the paste and eye
        // buttons) are left alone, otherwise this tap would swallow the paste control's tap.
        let focus = UITapGestureRecognizer(target: field, action: #selector(UIResponder.becomeFirstResponder))
        focus.delegate = self
        box.addGestureRecognizer(focus)
        boxes[ObjectIdentifier(field)] = box

        let group = UIStackView(arrangedSubviews: [caption, box])
        group.axis = .vertical
        group.spacing = 6
        return group
    }

    private var boxes: [ObjectIdentifier: FieldBox] = [:]

    func textFieldDidBeginEditing(_ textField: UITextField) {
        boxes[ObjectIdentifier(textField)]?.isEditing = true
        // Moving between fields with the keyboard already up.
        DispatchQueue.main.async { [weak self] in self?.revealFocusedField() }
    }

    @objc private func keyboardDidShow() { revealFocusedField() }

    /// Scrolls the focused field's box, with a little room around it, above the keyboard.
    private func revealFocusedField() {
        guard let field = [hostField, tokenField, usernameField, passwordField].first(where: \.isFirstResponder),
              let box = boxes[ObjectIdentifier(field)] else { return }
        view.layoutIfNeeded()
        // Computed by hand: scrollRectToVisible leaves the offset alone here.
        let rect = box.convert(box.bounds, to: scroll).insetBy(dx: 0, dy: -16)
        let inset = scroll.adjustedContentInset
        let minY = -inset.top
        let maxY = max(minY, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        var y = scroll.contentOffset.y
        if rect.maxY > y + scroll.bounds.height - inset.bottom { y = rect.maxY - scroll.bounds.height + inset.bottom }
        if rect.minY < y + inset.top { y = rect.minY - inset.top }
        y = min(max(y, minY), maxY)
        guard abs(y - scroll.contentOffset.y) > 0.5 else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: true)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        boxes[ObjectIdentifier(textField)]?.isEditing = false
    }

    private func updateMethod() {
        tokenGroup.isHidden = !usesToken
        passwordGroup.isHidden = usesToken
        tokenGroup.alpha = usesToken ? 1 : 0
        passwordGroup.alpha = usesToken ? 0 : 1
        hintLabel.text = usesToken
            ? L("Create one in Memos under Settings › My Account › Access Tokens.")
            : L("Memosu creates an access token for this device. Your password isn't stored.")
        var config = switchMethodButton.configuration
        var title = AttributedString(usesToken ? L("Sign in with a password instead") : L("Sign in with an access token instead"))
        title.font = Theme.font(.subheadline, weight: .medium)
        config?.attributedTitle = title
        switchMethodButton.configuration = config
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        switch textField {
        case hostField: (usesToken ? tokenField : usernameField).becomeFirstResponder()
        case usernameField: passwordField.becomeFirstResponder()
        default: login()
        }
        return false
    }

    private func setLoading(_ loading: Bool) {
        var config = loginButton.configuration
        config?.showsActivityIndicator = loading
        var title = AttributedString(loading ? L("Signing In…") : L("Sign In"))
        title.font = Theme.font(.body, weight: .semibold)
        config?.attributedTitle = title
        loginButton.configuration = config
        loginButton.isEnabled = !loading
        view.isUserInteractionEnabled = !loading
    }

    @objc private func login() {
        view.endEditing(true)
        guard let baseURL = MemosClient.normalizeBaseURL(hostField.text ?? "") else {
            presentError(MemosError.invalidURL(hostField.text ?? ""), title: L("Check the server address"))
            return
        }
        let token = tokenField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let username = usernameField.text?.trimmingCharacters(in: .whitespaces) ?? ""
        let password = passwordField.text ?? ""
        if usesToken, token.isEmpty {
            tokenField.becomeFirstResponder()
            return
        }
        if !usesToken, username.isEmpty || password.isEmpty {
            (username.isEmpty ? usernameField : passwordField).becomeFirstResponder()
            return
        }

        setLoading(true)
        let anonymous = MemosClient(baseURL: baseURL, session: AccountStore.session)
        let usesToken = usesToken
        Task {
            defer { setLoading(false) }
            do {
                _ = try await anonymous.instanceProfile()
                let client: MemosClient
                let user: User
                if usesToken {
                    client = anonymous.withToken(token)
                    user = try await client.currentUser()
                } else {
                    let device = UIDevice.current.name
                    (client, user) = try await anonymous.signInForPersonalAccessToken(
                        username: username, password: password, tokenDescription: "Memosu (\(device))")
                }
                let account = Account(host: baseURL.absoluteString, token: client.token ?? "", username: user.username,
                                      userName: user.name, displayName: user.title, avatarUrl: user.avatarUrl)
                if mode == .addAccount { dismiss(animated: true) }
                AccountStore.shared.add(account)
            } catch {
                presentError(error, title: L("Couldn't sign in"))
            }
        }
    }

    /// Taps on a field or a button (Paste, Show/Hide, Sign In) keep the keyboard up; only empty space dismisses it.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v = touch.view
        while let current = v {
            if current is UIControl { return false }
            v = current.superview
        }
        return true
    }
}

/// A secret field (access token, password): hidden by default, with a button that pastes the
/// clipboard over the whole field (a secret is pasted whole, trimmed) and one that shows or hides it.
///
/// Paste is a system `UIPasteControl`: a tap on it is the user's permission, so iOS shows no
/// "Allow Paste" prompt (a denied or missing prompt made a plain button paste nothing), and the
/// system greys it out whenever the clipboard holds no text, including text copied in another app.
final class SecretField: UITextField {
    private let revealButton = UIButton(type: .system)
    private var pasteControl = SecretField.makePasteControl(for: UITraitCollection.current)
    private let buttons = UIStackView()

    /// The paste control refuses translucent colors (it falls back to a black disc) and reads
    /// dynamic colors only once, so it gets opaque colors resolved for the current appearance:
    /// the field box's fill, and a gray matching the eye button. It's rebuilt when the appearance changes.
    private static func makePasteControl(for traits: UITraitCollection) -> UIPasteControl {
        let config = UIPasteControl.Configuration()
        config.displayMode = .iconOnly
        config.cornerStyle = .capsule
        config.baseForegroundColor = UIColor.systemGray.resolvedColor(with: traits)
        config.baseBackgroundColor = UIColor.secondarySystemBackground.resolvedColor(with: traits)
        let control = UIPasteControl(configuration: config)
        control.accessibilityLabel = L("Paste")
        control.translatesAutoresizingMaskIntoConstraints = false
        control.widthAnchor.constraint(equalToConstant: 36).isActive = true
        control.heightAnchor.constraint(equalToConstant: 36).isActive = true
        return control
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isSecureTextEntry = true
        pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.plainText.identifier])

        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = Theme.secondaryText
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
        revealButton.configuration = config
        revealButton.translatesAutoresizingMaskIntoConstraints = false
        revealButton.widthAnchor.constraint(equalToConstant: 36).isActive = true
        revealButton.heightAnchor.constraint(equalToConstant: 36).isActive = true
        pasteControl.target = self
        revealButton.addAction(UIAction { [weak self] _ in self?.toggleReveal() }, for: .touchUpInside)
        updateRevealButton()

        buttons.addArrangedSubview(pasteControl)
        buttons.addArrangedSubview(revealButton)
        buttons.alignment = .center
        rightView = buttons
        rightViewMode = .always
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.rebuildPasteControl() }
    }

    private func rebuildPasteControl() {
        let control = SecretField.makePasteControl(for: traitCollection)
        control.target = self
        pasteControl.removeFromSuperview()
        buttons.insertArrangedSubview(control, at: 0)
        pasteControl = control
    }

    required init?(coder: NSCoder) { fatalError() }

    override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        itemProviders.contains { $0.canLoadObject(ofClass: String.self) }
    }

    /// Called by the paste control (and by the field's own Paste menu): the clipboard replaces the whole field.
    override func paste(itemProviders: [NSItemProvider]) {
        guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: String.self) }) else { return }
        _ = provider.loadObject(ofClass: String.self) { [weak self] string, _ in
            guard let string else { return }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { @MainActor in self?.replaceText(with: trimmed) }
        }
    }

    /// A secure field that is being edited wipes text set from code on the next keystroke.
    /// Typing the text in through `insertText` makes it the field's own, so later keystrokes append.
    private func replaceText(with string: String) {
        if isFirstResponder {
            text = ""
            insertText(string)
        } else {
            text = string
            sendActions(for: .editingChanged)
        }
    }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        // Coming back to a hidden field normally clears it on the first keystroke; keep what is there.
        if became, isSecureTextEntry, let current = text, !current.isEmpty {
            text = ""
            insertText(current)
        }
        return became
    }

    private func toggleReveal() {
        let current = text ?? ""
        isSecureTextEntry.toggle()
        if isFirstResponder {
            text = ""
            insertText(current)
        } else {
            text = current
        }
        updateRevealButton()
    }

    private func updateRevealButton() {
        revealButton.configuration?.image = (isSecureTextEntry ? Icon.eye : Icon.eyeOff).image(22)
        revealButton.accessibilityLabel = isSecureTextEntry ? L("Show") : L("Hide")
    }
}

/// The filled, rounded container behind a login field.
final class FieldBox: UIView {
    var isEditing = false { didSet { updateBorder() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.borderWidth = 1.5
        updateBorder()
        // CGColor doesn't follow light/dark changes on its own.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateBorder() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateBorder() {
        layer.borderColor = isEditing ? Theme.accent.cgColor : UIColor.clear.cgColor
    }
}
