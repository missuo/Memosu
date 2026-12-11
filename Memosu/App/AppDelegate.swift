import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    #if DEBUG
    override init() {
        DebugLaunch.applyLanguage()
        super.init()
    }
    #endif

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024)
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }

    // MARK: Main menu (hardware keyboard)

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        // ⌘N works wherever focus is: sidebar, timeline or a memo. MainSplitViewController handles it.
        let newMemo = UIKeyCommand(title: L("New Memo"), image: Icon.compose.image(),
                                   action: #selector(MainSplitViewController.newMemo(_:)), input: "n", modifierFlags: .command)
        builder.insertChild(UIMenu(options: .displayInline, children: [newMemo]), atStartOfMenu: .file)
    }

    /// Fallback when the responder chain doesn't pass through the split view (e.g. nothing is focused).
    @objc func newMemo(_ sender: Any?) {
        mainSplit?.newMemo(sender)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(newMemo(_:)) { return mainSplit?.canCompose ?? false }
        return super.canPerformAction(action, withSender: sender)
    }

    private var mainSplit: MainSplitViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.lazy.compactMap { $0.rootViewController?.children.last as? MainSplitViewController }.first
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.tintColor = Theme.accent
        window.rootViewController = RootViewController()
        window.makeKeyAndVisible()
        self.window = window
        #if DEBUG
        Task { await DebugLaunch.run() }
        #endif
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        // Accounts added or removed on another device arrive through iCloud Keychain.
        AccountStore.shared.reloadFromKeychain()
        if AccountStore.shared.current != nil { AppState.shared.refresh() }
    }
}

/// Swaps between the login flow and the main interface when the account changes.
final class RootViewController: UIViewController {
    private var content: UIViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        NotificationCenter.default.addObserver(self, selector: #selector(accountChanged), name: .accountDidChange, object: nil)
        reload(animated: false)
    }

    @objc private func accountChanged() { reload(animated: true) }

    private func reload(animated: Bool) {
        AppState.shared.reset()
        let next: UIViewController
        if AccountStore.shared.current != nil {
            AppState.shared.refresh()
            next = MainSplitViewController()
        } else {
            next = UINavigationController(rootViewController: LoginViewController(mode: .initial))
        }
        let old = content
        addChild(next)
        next.view.frame = view.bounds
        next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(next.view)
        next.didMove(toParent: self)
        content = next

        old?.willMove(toParent: nil)
        if animated, let oldView = old?.view {
            next.view.alpha = 0
            UIView.animate(withDuration: 0.25) {
                next.view.alpha = 1
                oldView.alpha = 0
            } completion: { _ in
                oldView.removeFromSuperview()
                old?.removeFromParent()
            }
        } else {
            old?.view.removeFromSuperview()
            old?.removeFromParent()
        }
    }

    override var childForStatusBarStyle: UIViewController? { content }
}
