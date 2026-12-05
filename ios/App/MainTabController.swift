import UIKit

// Native iOS 26 UITabBarController using UITab + UISearchTab so iOS 26 automatically renders
// the floating Liquid Glass tab capsule + detached circular Search orb.

final class MainTabController: UITabBarController {
    var onOpenBook: ((BookRecord, String?) -> Void)?
    var onOpenSettings: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()

        if #available(iOS 18.0, *) {
            let libraryTab = UITab(
                title: "Library",
                image: UIImage(systemName: "books.vertical"),
                identifier: "tab.library"
            ) { [weak self] _ in
                self?.makeLibraryNav(mode: .all) ?? UIViewController()
            }

            let offlineTab = UITab(
                title: "Offline",
                image: UIImage(systemName: "arrow.down.circle"),
                identifier: "tab.offline"
            ) { [weak self] _ in
                self?.makeLibraryNav(mode: .offlineOnly) ?? UIViewController()
            }

            let notesTab = UITab(
                title: "Notes",
                image: UIImage(systemName: "highlighter"),
                identifier: "tab.notes"
            ) { [weak self] _ in
                self?.makeNotesNav() ?? UIViewController()
            }

            let searchTab = UISearchTab { [weak self] _ in
                self?.makeSearchNav() ?? UIViewController()
            }
            if #available(iOS 26.0, *) {
                searchTab.automaticallyActivatesSearch = true
            }

            self.tabs = [libraryTab, offlineTab, notesTab, searchTab]
        } else {
            let libNav = makeLibraryNav(mode: .all)
            libNav.tabBarItem = UITabBarItem(title: "Library", image: UIImage(systemName: "books.vertical"), tag: 0)

            let offNav = makeLibraryNav(mode: .offlineOnly)
            offNav.tabBarItem = UITabBarItem(title: "Offline", image: UIImage(systemName: "arrow.down.circle"), tag: 1)

            let notesNav = makeNotesNav()
            notesNav.tabBarItem = UITabBarItem(title: "Notes", image: UIImage(systemName: "highlighter"), tag: 2)

            let searchNav = makeSearchNav()
            searchNav.tabBarItem = UITabBarItem(tabBarSystemItem: .search, tag: 3)

            self.viewControllers = [libNav, offNav, notesNav, searchNav]
        }
    }

    private func makeLibraryNav(mode: LibraryController.Mode) -> UINavigationController {
        let vc = LibraryController(mode: mode)
        vc.onOpenBook = { [weak self] book in
            self?.onOpenBook?(book, nil)
        }
        vc.onOpenSettings = { [weak self] in
            self?.onOpenSettings?()
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.navigationBar.prefersLargeTitles = true
        return nav
    }

    private func makeNotesNav() -> UINavigationController {
        let vc = NotesOverviewController()
        vc.onOpenHighlight = { [weak self] book, cfi in
            self?.onOpenBook?(book, cfi)
        }
        vc.onOpenSettings = { [weak self] in
            self?.onOpenSettings?()
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.navigationBar.prefersLargeTitles = true
        return nav
    }

    private func makeSearchNav() -> UINavigationController {
        let vc = LibrarySearchController()
        vc.onOpenBook = { [weak self] book, cfi in
            self?.onOpenBook?(book, cfi)
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.navigationBar.prefersLargeTitles = true
        return nav
    }
}
