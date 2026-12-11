import MemosKit
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Create or edit a memo.
final class ComposeViewController: UIViewController, UITextViewDelegate, PHPickerViewControllerDelegate,
    UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIDocumentPickerDelegate,
    UIAdaptivePresentationControllerDelegate {

    enum Mode {
        case create(initialText: String?)
        case edit(Memo)
    }

    enum PendingAttachment {
        case existing(Attachment)
        case local(id: UUID, filename: String, mimeType: String, data: Data, preview: UIImage?)

        var id: String {
            switch self {
            case let .existing(a): a.name
            case let .local(id, _, _, _, _): id.uuidString
            }
        }
    }

    private let mode: Mode
    private let textView = UITextView()
    private let placeholder = UILabel()
    private let attachmentsScroll = UIScrollView()
    private let attachmentsStack = UIStackView()
    private var attachmentsHeight: NSLayoutConstraint!
    private let bottomBar = UIView()
    private let visibilityButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)

    private var visibility: Visibility
    private var attachments: [PendingAttachment] = []
    private var isSaving = false
    private let initialText: String
    private let originalContent: String
    private let originalAttachmentNames: [String]
    /// Only the plain new-memo composer reads and writes the saved draft; prefilled (tag) and edit
    /// composers never touch it, so they can't clobber what the user left in the home composer.
    private let usesDraft: Bool
    /// Cleared once the draft has been settled (saved, discarded or posted) so a late autosave can't revive it.
    private var draftIsLive: Bool
    private var draftSaveTask: Task<Void, Never>?

    /// The composer in its navigation controller, presented as a form sheet (a centered card on iPad and
    /// the unfolded Duo, a sheet on compact widths). Always present it through this.
    static func wrapped(mode: Mode) -> UINavigationController {
        let nav = UINavigationController(rootViewController: ComposeViewController(mode: mode))
        nav.modalPresentationStyle = .formSheet
        return nav
    }

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case let .create(initial):
            usesDraft = initial == nil
            visibility = Preferences.defaultVisibility
            originalContent = ""
            originalAttachmentNames = []
            initialText = initial ?? Preferences.draft ?? ""
        case let .edit(memo):
            visibility = memo.visibility == .unspecified ? .private : memo.visibility
            originalContent = memo.content
            originalAttachmentNames = memo.attachments.map(\.name)
            attachments = memo.attachments.map { .existing($0) }
            initialText = memo.content
            usesDraft = false
        }
        draftIsLive = usesDraft
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isEditingExisting: Bool { if case .edit = mode { return true } else { return false } }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = isEditingExisting ? L("Edit Memo") : L("New Memo")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancel() })
        navigationController?.presentationController?.delegate = self
        if let sheet = navigationController?.sheetPresentationController {
            sheet.prefersGrabberVisible = false
        }

        let editorFont = Theme.font(.body)
        textView.font = editorFont
        textView.textColor = .label
        textView.adjustsFontForContentSizeCategory = true
        textView.typingAttributes = editorAttributes
        if !initialText.isEmpty {
            textView.attributedText = NSAttributedString(string: initialText, attributes: editorAttributes)
        }
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        textView.delegate = self
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.smartDashesType = .no
        textView.smartQuotesType = .no

        placeholder.text = L("Write a memo. Use #tags to group it.")
        placeholder.font = editorFont
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.numberOfLines = 0
        textView.addSubview(placeholder)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            placeholder.topAnchor.constraint(equalTo: textView.topAnchor, constant: 16),
            placeholder.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 21),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: textView.frameLayoutGuide.trailingAnchor, constant: -21),
        ])

        attachmentsScroll.showsHorizontalScrollIndicator = false
        attachmentsScroll.contentInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        attachmentsStack.axis = .horizontal
        attachmentsStack.spacing = 8
        attachmentsScroll.addSubview(attachmentsStack)
        attachmentsStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            attachmentsStack.leadingAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.leadingAnchor),
            attachmentsStack.trailingAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.trailingAnchor),
            attachmentsStack.topAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.topAnchor, constant: 8),
            attachmentsStack.bottomAnchor.constraint(equalTo: attachmentsScroll.contentLayoutGuide.bottomAnchor, constant: -8),
            attachmentsStack.heightAnchor.constraint(equalTo: attachmentsScroll.frameLayoutGuide.heightAnchor, constant: -16),
        ])

        setupBottomBar()

        for v in [textView, attachmentsScroll, bottomBar] {
            view.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        attachmentsHeight = attachmentsScroll.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: attachmentsScroll.topAnchor),
            attachmentsScroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            attachmentsScroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            attachmentsScroll.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            attachmentsHeight,
            bottomBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        view.keyboardLayoutGuide.followsUndockedKeyboard = true

        reloadAttachments()
        updateState()

        let saveCommand = UIKeyCommand(title: L("Save"), action: #selector(save), input: "\r", modifierFlags: .command)
        saveCommand.wantsPriorityOverSystemBehavior = true
        addKeyCommand(saveCommand)

        if usesDraft {
            // Keep the draft on disk whenever the app may be suspended or killed.
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(persistDraftNow), name: UIScene.didEnterBackgroundNotification, object: nil)
            nc.addObserver(self, selector: #selector(persistDraftNow), name: UIScene.willDeactivateNotification, object: nil)
        }
    }

    // MARK: Draft

    private func scheduleDraftSave() {
        guard draftIsLive else { return }
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.persistDraftNow()
        }
    }

    @objc private func persistDraftNow() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        guard draftIsLive, !isSaving else { return }
        Preferences.draft = textView.text
    }

    /// Settles the draft for good: stores `text` (or clears it) and stops autosaving.
    private func finishDraft(keeping text: String?) {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        guard usesDraft else { return }
        draftIsLive = false
        Preferences.draft = text
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        textView.becomeFirstResponder()
    }

    // MARK: Bottom bar (MoeMemos-style: four tools on the left, visibility + save on the right)

    private func toolButton(_ icon: Icon, label: String, menu: UIMenu? = nil, action: (() -> Void)? = nil) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = icon.image(22)
        config.baseForegroundColor = .secondaryLabel
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        let button = UIButton(configuration: config)
        button.accessibilityLabel = label
        button.toolTip = label
        if let menu {
            button.menu = menu
            button.showsMenuAsPrimaryAction = true
        }
        if let action { button.addAction(UIAction { _ in action() }, for: .touchUpInside) }
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 40).isActive = true
        button.heightAnchor.constraint(equalToConstant: 40).isActive = true
        return button
    }

    private func setupBottomBar() {
        let line = UIView.hairline()
        bottomBar.backgroundColor = .systemBackground

        var attachItems: [UIMenuElement] = [
            UIAction(title: L("Photo Library"), image: Icon.images.image()) { [weak self] _ in self?.pickPhotos() },
        ]
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            attachItems.append(UIAction(title: L("Take Photo"), image: Icon.camera.image()) { [weak self] _ in self?.takePhoto() })
        }
        attachItems.append(UIAction(title: L("Choose File"), image: Icon.folder.image()) { [weak self] _ in self?.pickFiles() })

        let tools = UIStackView(arrangedSubviews: [
            toolButton(.tag, label: L("Add Tag"), menu: tagMenu()),
            toolButton(.checklist, label: L("Checklist")) { [weak self] in self?.toggleChecklist() },
            toolButton(.attach, label: L("Attach"), menu: UIMenu(children: attachItems)),
            toolButton(.format, label: L("Format"), menu: formatMenu()),
        ])
        tools.spacing = 2

        // "Who can see this" pill
        visibilityButton.showsMenuAsPrimaryAction = true
        visibilityButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        updateVisibilityButton()

        var saveConfig = UIButton.Configuration.filled()
        saveConfig.cornerStyle = .capsule
        var title = AttributedString(L("Save"))
        title.font = Theme.font(.subheadline, weight: .semibold)
        saveConfig.attributedTitle = title
        saveConfig.baseBackgroundColor = Theme.accent
        saveConfig.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
        saveButton.configuration = saveConfig
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)
        saveButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let spacer = UIView()
        let row = UIStackView(arrangedSubviews: [tools, spacer, visibilityButton, saveButton])
        row.alignment = .center
        row.spacing = 8
        bottomBar.addSubview(line)
        bottomBar.addSubview(row)
        [line, row].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            line.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            row.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: bottomBar.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: bottomBar.safeAreaLayoutGuide.trailingAnchor, constant: -12),
        ])
    }

    private func updateVisibilityButton() {
        var config = UIButton.Configuration.plain()
        config.image = visibility.icon.image(16)
        config.imagePadding = 4
        config.baseForegroundColor = visibility == .private ? .secondaryLabel : Theme.accent
        var title = AttributedString(visibility.title)
        title.font = Theme.font(.footnote, weight: .medium)
        config.attributedTitle = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 6, bottom: 7, trailing: 6)
        config.titleLineBreakMode = .byTruncatingTail
        visibilityButton.configuration = config
        visibilityButton.accessibilityLabel = L("Visibility: %@", visibility.title)
        visibilityButton.menu = visibilityMenu()
    }

    private func tagMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            var items: [UIMenuElement] = [UIAction(title: L("New Tag"), image: Icon.add.image()) { _ in
                self?.insert("#")
            }]
            let tags = AppState.shared.tags.prefix(30)
            if !tags.isEmpty {
                items.append(UIMenu(options: .displayInline, children: tags.map { t in
                    UIAction(title: "#\(t.name)") { _ in self?.insert("#\(t.name) ") }
                }))
            }
            completion(items)
        }])
    }

    private func formatMenu() -> UIMenu {
        func wrap(_ title: String, _ icon: Icon, _ prefix: String, _ suffix: String) -> UIAction {
            UIAction(title: title, image: icon.image()) { [weak self] _ in self?.wrapSelection(prefix, suffix) }
        }
        func line(_ title: String, _ icon: Icon, _ prefix: String) -> UIAction {
            UIAction(title: title, image: icon.image()) { [weak self] _ in self?.prefixLines(prefix) }
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: [
                wrap(L("Bold"), .bold, "**", "**"),
                wrap(L("Italic"), .italic, "*", "*"),
                wrap(L("Strikethrough"), .strikethrough, "~~", "~~"),
                wrap(L("Inline Code"), .code, "`", "`"),
                wrap(L("Link"), .link, "[", "](https://)"),
            ]),
            UIMenu(options: .displayInline, children: [
                line(L("Heading"), .heading, "## "),
                line(L("Quote"), .quote, "> "),
                line(L("Bulleted List"), .bulletList, "- "),
                line(L("Numbered List"), .numberList, "1. "),
                wrap(L("Code Block"), .code, "```\n", "\n```"),
            ]),
        ])
    }

    private func visibilityMenu() -> UIMenu {
        UIMenu(title: L("Who can see this"), children: Visibility.selectable.map { v in
            UIAction(title: v.title, subtitle: v.subtitle, image: v.icon.image(), state: v == visibility ? .on : .off) { [weak self] _ in
                guard let self else { return }
                visibility = v
                updateVisibilityButton()
            }
        })
    }

    // MARK: Editing helpers

    private var editorAttributes: [NSAttributedString.Key: Any] {
        let font = Theme.font(.body)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = font.pointSize * 0.25
        return [
            .font: font,
            .foregroundColor: UIColor.label,
            .paragraphStyle: paragraph,
        ]
    }

    private func replaceCharacters(in range: NSRange, with string: String) {
        textView.textStorage.replaceCharacters(in: range, with: NSAttributedString(string: string, attributes: editorAttributes))
        textView.typingAttributes = editorAttributes
    }

    private func insert(_ text: String) {
        textView.typingAttributes = editorAttributes
        textView.insertText(text)
        textView.becomeFirstResponder()
    }

    private func wrapSelection(_ prefix: String, _ suffix: String) {
        let range = textView.selectedRange
        let ns = textView.text as NSString
        let selected = ns.substring(with: range)
        replaceCharacters(in: range, with: prefix + selected + suffix)
        textView.selectedRange = NSRange(location: range.location + (prefix as NSString).length, length: (selected as NSString).length)
        textViewDidChange(textView)
        textView.becomeFirstResponder()
    }

    private func currentLineRange() -> NSRange {
        (textView.text as NSString).lineRange(for: textView.selectedRange)
    }

    private func prefixLines(_ prefix: String) {
        let ns = textView.text as NSString
        let lineRange = currentLineRange()
        let lineText = ns.substring(with: lineRange)
        let caret = textView.selectedRange.location
        if lineText.hasPrefix(prefix) {
            replaceCharacters(in: NSRange(location: lineRange.location, length: (prefix as NSString).length), with: "")
            textView.selectedRange = NSRange(location: max(caret - (prefix as NSString).length, lineRange.location), length: 0)
        } else {
            replaceCharacters(in: NSRange(location: lineRange.location, length: 0), with: prefix)
            textView.selectedRange = NSRange(location: caret + (prefix as NSString).length, length: 0)
        }
        textViewDidChange(textView)
        textView.becomeFirstResponder()
    }

    private func toggleChecklist() {
        let ns = textView.text as NSString
        let lineRange = currentLineRange()
        let lineText = ns.substring(with: lineRange)
        let caret = textView.selectedRange.location
        if let m = lineText.firstMatch(of: #/^- \[[ xX]\] /#) {
            let len = lineText.distance(from: m.range.lowerBound, to: m.range.upperBound)
            replaceCharacters(in: NSRange(location: lineRange.location, length: len), with: "")
            textView.selectedRange = NSRange(location: max(caret - len, lineRange.location), length: 0)
        } else {
            replaceCharacters(in: NSRange(location: lineRange.location, length: 0), with: "- [ ] ")
            textView.selectedRange = NSRange(location: caret + 6, length: 0)
        }
        textViewDidChange(textView)
        textView.becomeFirstResponder()
    }

    /// Continues lists and checklists when pressing return, and ends them on an empty item.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n", range.length == 0 else { return true }
        let ns = textView.text as NSString
        let lineRange = ns.lineRange(for: NSRange(location: range.location, length: 0))
        let line = ns.substring(with: NSRange(location: lineRange.location, length: range.location - lineRange.location))
        var marker: String?
        var emptyItem = false
        if let m = line.firstMatch(of: #/^(\s*)([-*+] \[[ xX]\] )(.*)$/#) {
            marker = "\(m.1)- [ ] "
            emptyItem = m.3.isEmpty
        } else if let m = line.firstMatch(of: #/^(\s*)([-*+] )(.*)$/#) {
            marker = "\(m.1)\(m.2)"
            emptyItem = m.3.isEmpty
        } else if let m = line.firstMatch(of: #/^(\s*)(\d+)\. (.*)$/#) {
            marker = "\(m.1)\((Int(m.2) ?? 0) + 1). "
            emptyItem = m.3.isEmpty
        }
        guard let marker else { return true }
        if emptyItem {
            // Remove the empty marker instead of continuing the list.
            replaceCharacters(in: NSRange(location: lineRange.location, length: range.location - lineRange.location), with: "")
            textView.selectedRange = NSRange(location: lineRange.location, length: 0)
        } else {
            textView.typingAttributes = editorAttributes
            textView.insertText("\n" + marker)
        }
        textViewDidChange(textView)
        return false
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        if textView.text.isEmpty {
            textView.typingAttributes = editorAttributes
        }
    }

    func textViewDidChange(_ textView: UITextView) {
        if textView.text.isEmpty {
            textView.typingAttributes = editorAttributes
        }
        updateState()
        scheduleDraftSave()
    }

    private var hasChanges: Bool {
        let names = attachments.map(\.id)
        return textView.text != originalContent || names != originalAttachmentNames
    }

    private var canSave: Bool {
        !isSaving && (!textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
    }

    private func updateState() {
        placeholder.isHidden = !textView.text.isEmpty
        saveButton.isEnabled = canSave
        isModalInPresentation = hasChanges
    }

    // MARK: Attachments UI

    private func reloadAttachments() {
        attachmentsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in attachments {
            attachmentsStack.addArrangedSubview(thumbnail(for: item))
        }
        attachmentsHeight.constant = attachments.isEmpty ? 0 : 88
        updateState()
    }

    private func thumbnail(for item: PendingAttachment) -> UIView {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.widthAnchor.constraint(equalTo: container.heightAnchor).isActive = true
        let image = UIImageView()
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.layer.cornerRadius = 10
        image.layer.cornerCurve = .continuous
        image.backgroundColor = .tertiarySystemFill
        image.tintColor = .secondaryLabel
        container.addSubview(image)
        image.pinEdges(to: container)

        switch item {
        case let .existing(a):
            if a.isImage {
                image.setImage(url: AppState.shared.client?.fileURL(for: a, thumbnail: true))
            } else {
                image.contentMode = .center
                image.image = Icon.document.image(26)
            }
        case let .local(_, _, _, _, preview):
            if let preview {
                image.image = preview
            } else {
                image.contentMode = .center
                image.image = Icon.document.image(26)
            }
        }

        let remove = UIButton(type: .system)
        var config = UIButton.Configuration.filled()
        config.image = Icon.dismiss.image(12)
        config.cornerStyle = .capsule
        config.baseBackgroundColor = UIColor.black.withAlphaComponent(0.6)
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        remove.configuration = config
        remove.accessibilityLabel = L("Remove Attachment")
        let id = item.id
        remove.addAction(UIAction { [weak self] _ in
            self?.attachments.removeAll { $0.id == id }
            self?.reloadAttachments()
        }, for: .touchUpInside)
        container.addSubview(remove)
        remove.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            remove.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            remove.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
        ])
        return container
    }

    private func addLocal(filename: String, mimeType: String, data: Data, preview: UIImage?) {
        attachments.append(.local(id: UUID(), filename: filename, mimeType: mimeType, data: data, preview: preview))
        reloadAttachments()
        DispatchQueue.main.async {
            let offset = max(self.attachmentsScroll.contentSize.width - self.attachmentsScroll.bounds.width + 16, -16)
            self.attachmentsScroll.setContentOffset(CGPoint(x: offset, y: 0), animated: true)
        }
    }

    // MARK: Pickers

    private func pickPhotos() {
        var config = PHPickerConfiguration()
        config.filter = .any(of: [.images, .livePhotos])
        config.selectionLimit = 9
        config.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        for result in results {
            let provider = result.itemProvider
            Task {
                guard let (data, mime, ext) = await Self.loadImageData(from: provider) else { return }
                let name = "IMG_\(Int(Date().timeIntervalSince1970 * 1000) % 100_000_000).\(ext)"
                addLocal(filename: name, mimeType: mime, data: data, preview: UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 200, height: 200)))
            }
        }
    }

    /// Keeps GIF/PNG as-is; re-encodes everything else (HEIC etc.) as JPEG for broad compatibility.
    private nonisolated static func loadImageData(from provider: NSItemProvider) async -> (Data, String, String)? {
        nonisolated(unsafe) let provider = provider
        for (type, mime, ext) in [(UTType.gif, "image/gif", "gif"), (UTType.png, "image/png", "png")]
        where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            let data: Data? = await withCheckedContinuation { cont in
                provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in cont.resume(returning: data) }
            }
            if let data { return (data, mime, ext) }
        }
        let data: Data? = await withCheckedContinuation { cont in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in cont.resume(returning: data) }
        }
        guard let data, let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
        return (jpeg, "image/jpeg", "jpg")
    }

    private func takePhoto() {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = self
        present(picker, animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        guard let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.85) else { return }
        addLocal(filename: "Camera_\(Int(Date().timeIntervalSince1970)).jpg", mimeType: "image/jpeg", data: data,
                 preview: image.preparingThumbnail(of: CGSize(width: 200, height: 200)))
    }

    private func pickFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        for url in urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            let type = UTType(filenameExtension: url.pathExtension)
            let mime = type?.preferredMIMEType ?? "application/octet-stream"
            let preview = type?.conforms(to: .image) == true ? UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 200, height: 200)) : nil
            addLocal(filename: url.lastPathComponent, mimeType: mime, data: data, preview: preview)
        }
    }

    // MARK: Save / cancel

    @objc private func save() {
        guard canSave, let client = AppState.shared.client else { return }
        persistDraftNow() // survives a crash or kill while uploading
        isSaving = true
        updateState()
        textView.isEditable = false
        saveButton.configuration?.showsActivityIndicator = true
        let content = textView.text ?? ""
        let pending = attachments
        let visibility = visibility

        Task {
            do {
                var names: [String] = []
                for item in pending {
                    switch item {
                    case let .existing(a): names.append(a.name)
                    case let .local(_, filename, mime, data, _):
                        let uploaded = try await client.createAttachment(NewAttachment(filename: filename, type: mime, content: data))
                        names.append(uploaded.name)
                    }
                }
                let memo: Memo
                switch mode {
                case .create:
                    memo = try await client.createMemo(NewMemo(content: content, visibility: visibility, attachments: names))
                    finishDraft(keeping: nil)
                case let .edit(original):
                    var update = MemoUpdate()
                    if content != original.content { update.content = content }
                    if visibility != original.visibility { update.visibility = visibility }
                    if names != original.attachments.map(\.name) { update.attachments = names }
                    memo = try await client.updateMemo(original.name, update)
                }
                NotificationCenter.default.post(name: .memoDidChange, object: memo)
                AppState.shared.refresh()
                dismiss(animated: true)
            } catch {
                isSaving = false
                textView.isEditable = true
                saveButton.configuration?.showsActivityIndicator = false
                updateState()
                textView.becomeFirstResponder()
                presentError(error, title: L("Couldn't save the memo"))
            }
        }
    }

    private func cancel() {
        guard hasChanges, !textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else {
            finishDraft(keeping: nil)
            dismiss(animated: true)
            return
        }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        if usesDraft {
            sheet.addAction(UIAlertAction(title: L("Save Draft"), style: .default) { [weak self] _ in
                guard let self else { return }
                finishDraft(keeping: textView.text)
                dismiss(animated: true)
            })
        }
        sheet.addAction(UIAlertAction(title: L("Discard Changes"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            finishDraft(keeping: nil)
            dismiss(animated: true)
        })
        sheet.addAction(UIAlertAction(title: L("Keep Editing"), style: .cancel))
        sheet.popoverPresentationController?.sourceItem = navigationItem.leftBarButtonItem
        present(sheet, animated: true)
    }

    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        cancel()
    }
}
