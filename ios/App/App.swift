import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let cfg = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        cfg.delegateClass = SceneDelegate.self
        return cfg
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = RootController()
        w.makeKeyAndVisible()
        self.window = w
        AppModel.shared.applyColorSchemePreference()

        if let url = connectionOptions.urlContexts.first?.url {
            handleIncomingURL(url)
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for ctx in URLContexts {
            handleIncomingURL(ctx.url)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard url.isFileURL else { return }
        Task { @MainActor in
            try? await AppModel.shared.importLocalFile(at: url)
        }
    }
}

/// Top-level container coordinating SignIn, MainTabController, Reader presentation, and Settings.
final class RootController: UIViewController {
    private var child: UIViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        showInitialScreen()
    }

    private func showInitialScreen() {
        if let forced = Flags.forcedState {
            let book = AppModel.shared.books.first ?? Fixtures.sampleBooks()[0]
            switch forced {
            case .signin:
                showSignIn()
            case .library, .offline:
                showMainTabs()
            case .reader:
                showReader(book: book, initialCfi: nil)
            case .toc:
                setChild(ContentsSheetController(
                    bookId: book.id,
                    bookTitle: book.displayTitle,
                    toc: [
                        TocEntry(id: "1", href: "book1.xhtml", label: "Book I — Debts and Lessons", depth: 0, expanded: true, subitems: []),
                        TocEntry(id: "2", href: "book2.xhtml", label: "Book II — On the River Gran", depth: 0, expanded: true, subitems: []),
                        TocEntry(id: "3", href: "book4.xhtml", label: "Book IV — The Inner Citadel", depth: 0, expanded: true, subitems: []),
                    ],
                    currentHref: "book4.xhtml",
                    sectionPercents: ["book1.xhtml": 0.08, "book2.xhtml": 0.19, "book4.xhtml": 0.42],
                    timeline: [],
                    images: [],
                    initialTab: .chapters,
                    fetchImage: { _, cb in cb(nil) }
                ))
            case .annotations:
                setChild(ContentsSheetController(
                    bookId: book.id,
                    bookTitle: book.displayTitle,
                    toc: [],
                    currentHref: "",
                    sectionPercents: [:],
                    timeline: [],
                    images: [],
                    initialTab: .notes,
                    fetchImage: { _, cb in cb(nil) }
                ))
            case .search:
                setChild(SearchSheetController(initialQuery: "retreat"))
            case .typography:
                setChild(AppearanceSheetController(bookId: book.id))
            case .settings:
                let nav = UINavigationController(rootViewController: SettingsController())
                nav.navigationBar.prefersLargeTitles = true
                setChild(nav)
            }
            return
        }

        if AppModel.shared.isSignedIn {
            showMainTabs()
            Task { @MainActor in await AppModel.shared.syncNow() }
        } else {
            showSignIn()
        }
    }

    private func showSignIn(animated: Bool = false) {
        let vc = SignInController()
        vc.onSignedIn = { [weak self] in self?.showMainTabs(animated: true) }
        setChild(vc, animated: animated)
    }

    private func showMainTabs(animated: Bool = false) {
        let tabs = MainTabController()
        tabs.onOpenBook = { [weak self] book, cfi in
            self?.presentReader(book: book, initialCfi: cfi)
        }
        tabs.onOpenSettings = { [weak self] in
            self?.presentSettings()
        }
        setChild(tabs, animated: animated)
    }

    private func showReader(book: BookRecord, initialCfi: String?) {
        let vc = ReaderController(book: book, initialCfi: initialCfi)
        vc.onClose = { [weak self] in self?.showMainTabs(animated: true) }
        setChild(vc)
    }

    private func presentReader(book: BookRecord, initialCfi: String?) {
        let vc = ReaderController(book: book, initialCfi: initialCfi)
        vc.modalPresentationStyle = .fullScreen
        vc.modalTransitionStyle = .coverVertical
        vc.onClose = { [weak vc] in
            vc?.dismiss(animated: true)
        }
        present(vc, animated: true)
    }

    private func presentSettings() {
        let settings = SettingsController()
        settings.onSignedOut = { [weak self] in
            self?.showSignIn(animated: true)
        }
        let nav = UINavigationController(rootViewController: settings)
        nav.navigationBar.prefersLargeTitles = true
        nav.modalPresentationStyle = .pageSheet
        present(nav, animated: true)
    }

    private func setChild(_ next: UIViewController, animated: Bool = false) {
        let prev = child
        addChild(next)
        next.view.frame = view.bounds
        next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if animated, let prev {
            next.view.alpha = 0
            view.addSubview(next.view)
            UIView.animate(withDuration: 0.25, animations: {
                next.view.alpha = 1
            }, completion: { _ in
                prev.willMove(toParent: nil)
                prev.view.removeFromSuperview()
                prev.removeFromParent()
                next.didMove(toParent: self)
            })
        } else {
            if let prev {
                prev.willMove(toParent: nil)
                prev.view.removeFromSuperview()
                prev.removeFromParent()
            }
            view.addSubview(next.view)
            next.didMove(toParent: self)
        }
        child = next
    }
}
