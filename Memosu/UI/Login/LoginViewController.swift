import MemosKit
import UIKit

/// Sign in with an access token or a username and password.
/// A plain form: a wordmark, one sentence, labelled fields on hairlines, one button.
final class LoginViewController: UIViewController, UITextFieldDelegate {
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
        // Tapping anywhere outside a field puts the keyboard away.
        let tap = UITapGestureRecognizer(target: view, action: #selector(UIView.endEditing(_:)))
        tap.cancelsTouchesInView = false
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
    }

    private func configure(_ field: UITextField, placeholder: String) {
        field.placeholder = placeholder
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.clearButtonMode = field is SecretField ? .never : .whileEditing
        field.font = Theme.font(.body)
        field.adjustsFontForContentSizeCategory = true
        field.translatesAutoresizingMaskIntoConstraints = false
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
    }

    /// A small label over a borderless field with a hairline underneath.
    private func field(_ label: String, _ field: UITextField) -> UIView {
        let caption = UILabel()
        caption.text = label
        caption.font = Theme.font(.footnote, weight: .medium)
        caption.textColor = Theme.secondaryText
        field.accessibilityLabel = label
        let group = UIStackView(arrangedSubviews: [caption, field, UIView.hairline()])
        group.axis = .vertical
        group.spacing = 2
        return group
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
}

/// A secret field (access token, password): hidden by default, with a button that pastes the
/// clipboard over the whole field (a secret is pasted whole, trimmed) and one that shows or hides it.
final class SecretField: UITextField {
    private let revealButton = UIButton(type: .system)
    private let pasteButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isSecureTextEntry = true

        for button in [pasteButton, revealButton] {
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = Theme.secondaryText
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
            button.configuration = config
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 36).isActive = true
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        pasteButton.configuration?.image = Icon.paste.image(22)
        pasteButton.accessibilityLabel = L("Paste")
        pasteButton.addAction(UIAction { [weak self] _ in self?.pasteClipboard() }, for: .touchUpInside)
        revealButton.addAction(UIAction { [weak self] _ in self?.toggleReveal() }, for: .touchUpInside)
        updateRevealButton()

        let buttons = UIStackView(arrangedSubviews: [pasteButton, revealButton])
        buttons.alignment = .center
        rightView = buttons
        rightViewMode = .always

        updatePasteButton()
        NotificationCenter.default.addObserver(self, selector: #selector(updatePasteButton),
                                               name: UIPasteboard.changedNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updatePasteButton),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `hasStrings` doesn't read the clipboard, so it never triggers the paste prompt.
    @objc private func updatePasteButton() {
        pasteButton.isEnabled = UIPasteboard.general.hasStrings
    }

    private func pasteClipboard() {
        guard let string = UIPasteboard.general.string else { return }
        text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        sendActions(for: .editingChanged)
    }

    private func toggleReveal() {
        // Re-set the text so switching back to secure entry doesn't wipe it on the next keystroke.
        let current = text
        isSecureTextEntry.toggle()
        text = nil
        text = current
        updateRevealButton()
    }

    private func updateRevealButton() {
        revealButton.configuration?.image = (isSecureTextEntry ? Icon.eye : Icon.eyeOff).image(22)
        revealButton.accessibilityLabel = isSecureTextEntry ? L("Show") : L("Hide")
    }
}
