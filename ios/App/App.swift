import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        Fonts.registerBundledFonts()
        return true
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
        if Flags.reference {
            w.rootViewController = ReferenceController()
        } else {
            w.rootViewController = RootController()
        }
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

/// Top-level container switching cleanly between SignIn, Library, Reader, and forced test states.
final class RootController: UIViewController {
    private var child: UIViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground
        showInitialScreen()
    }

    private func showInitialScreen() {
        if let forced = Flags.forcedState {
            let book = AppModel.shared.books.first ?? Fixtures.sampleBooks()[0]
            switch forced {
            case .signin:
                showSignIn()
            case .library, .offline:
                showLibrary()
            case .reader:
                showReader(book: book)
            case .toc:
                setChild(TocController(
                    bookTitle: book.displayTitle,
                    toc: [],
                    currentHref: "",
                    sectionPercents: [:],
                    timeline: [],
                    images: [],
                    fetchImage: { _, cb in cb(nil) }
                ))
            case .annotations:
                setChild(AnnotationsController(bookId: book.id))
            case .search:
                setChild(SearchController(initialQuery: "retreat"))
            case .typography:
                setChild(TypographyController(bookId: book.id))
            case .settings:
                setChild(SettingsController())
            }
            return
        }

        if AppModel.shared.isSignedIn {
            showLibrary()
            Task { @MainActor in await AppModel.shared.syncNow() }
        } else {
            showSignIn()
        }
    }

    private func showSignIn() {
        let vc = SignInController()
        vc.onSignedIn = { [weak self] in self?.showLibrary() }
        setChild(vc)
    }

    private func showLibrary() {
        let vc = LibraryController()
        vc.onOpenBook = { [weak self] book in self?.showReader(book: book) }
        vc.onOpenSettings = { [weak self] in
            let s = SettingsController()
            s.onSignedOut = { [weak self] in self?.showSignIn() }
            s.modalPresentationStyle = .fullScreen
            self?.present(s, animated: false)
        }
        setChild(vc)
    }

    private func showReader(book: BookRecord) {
        let vc = ReaderController(book: book)
        vc.onClose = { [weak self] in self?.showLibrary() }
        setChild(vc)
    }

    private func setChild(_ next: UIViewController) {
        if let prev = child {
            prev.willMove(toParent: nil)
            prev.view.removeFromSuperview()
            prev.removeFromParent()
        }
        addChild(next)
        next.view.frame = view.bounds
        next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(next.view)
        next.didMove(toParent: self)
        child = next
    }
}
