import UIKit
import UniformTypeIdentifiers

// Native iOS 26 Library view with Large Title navigation, Continue Reading hero card,
// offline filter chips, responsive shadowed book grid, pull-to-refresh, UIMenu import,
// and UIContextMenuConfiguration on every book.

final class LibraryController: UIViewController,
                               UICollectionViewDataSource,
                               UICollectionViewDelegate,
                               UIDocumentPickerDelegate {
    enum Mode {
        case all
        case offlineOnly
    }

    enum Filter: Int, CaseIterable {
        case all = 0
        case offline = 1
        case cloud = 2
    }

    var onOpenBook: ((BookRecord) -> Void)?
    var onOpenSettings: (() -> Void)?

    private let mode: Mode
    private var filter: Filter = .all
    private var collectionView: UICollectionView!
    private let refreshControl = UIRefreshControl()

    // Computed data snapshot
    private var allBooks: [BookRecord] = []
    private var continueBook: BookRecord?
    private var gridBooks: [BookRecord] = []

    private enum SectionKind: Int {
        case offlineBanner
        case filterChips
        case continueReading
        case booksGrid
    }
    private var visibleSections: [SectionKind] = []

    init(mode: Mode = .all) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = mode == .all ? "Library" : "Offline"
        navigationItem.largeTitleDisplayMode = .always

        configureNavBar()
        configureCollectionView()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(modelDidChange),
            name: .flowModelDidChange,
            object: nil
        )
        reloadData()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.collectionView.collectionViewLayout.invalidateLayout()
        })
    }

    // MARK: - Navigation Bar (pure native UIBarButtonItems -> automatic iOS 26 Liquid Glass pills)

    private func configureNavBar() {
        let importMenu = UIMenu(title: "Add to Library", children: [
            UIAction(title: "Import ePub or Backup…", image: UIImage(systemName: "doc.badge.plus")) { [weak self] _ in
                Haptics.light()
                self?.presentFileImporter()
            },
            UIAction(title: "Download ePub from URL…", image: UIImage(systemName: "link")) { [weak self] _ in
                Haptics.light()
                self?.presentURLImportPrompt()
            },
            UIAction(title: "Import Custom Font (.ttf / .otf)…", image: UIImage(systemName: "textformat")) { [weak self] _ in
                Haptics.light()
                self?.presentFontImporter()
            },
        ])

        let addItem = UIBarButtonItem(
            image: UIImage(systemName: "plus"),
            menu: importMenu
        )
        addItem.accessibilityLabel = "Import"
        addItem.accessibilityIdentifier = "library-import-btn"

        let settingsItem = UIBarButtonItem(
            image: UIImage(systemName: "gearshape"),
            style: .plain,
            target: self,
            action: #selector(openSettingsTapped)
        )
        settingsItem.accessibilityLabel = "Settings"
        settingsItem.accessibilityIdentifier = "library-settings-btn"

        var items = [settingsItem, addItem]
        if AppModel.shared.isSyncing {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            items.append(UIBarButtonItem(customView: spinner))
        }
        navigationItem.rightBarButtonItems = items
    }

    @objc private func openSettingsTapped() {
        Haptics.light()
        onOpenSettings?()
    }

    // MARK: - Collection View

    private func configureCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self

        collectionView.register(OfflineBannerCell.self, forCellWithReuseIdentifier: OfflineBannerCell.reuseID)
        collectionView.register(FilterChipsCell.self, forCellWithReuseIdentifier: FilterChipsCell.reuseID)
        collectionView.register(ContinueReadingCell.self, forCellWithReuseIdentifier: ContinueReadingCell.reuseID)
        collectionView.register(BookGridCell.self, forCellWithReuseIdentifier: BookGridCell.reuseID)
        collectionView.register(
            LibrarySectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: LibrarySectionHeaderView.reuseID
        )

        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, env in
            guard let self, sectionIndex < self.visibleSections.count else { return nil }
            let kind = self.visibleSections[sectionIndex]
            let contentWidth = env.container.effectiveContentSize.width

            switch kind {
            case .offlineBanner:
                let item = NSCollectionLayoutItem(layoutSize: .init(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(52)
                ))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: .init(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(52)
                ), subitems: [item])
                let sec = NSCollectionLayoutSection(group: group)
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16)
                return sec

            case .filterChips:
                let item = NSCollectionLayoutItem(layoutSize: .init(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .absolute(38)
                ))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: .init(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .absolute(38)
                ), subitems: [item])
                let sec = NSCollectionLayoutSection(group: group)
                sec.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 10, trailing: 16)
                return sec

            case .continueReading:
                let item = NSCollectionLayoutItem(layoutSize: .init(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(134)
                ))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: .init(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(134)
                ), subitems: [item])
                let sec = NSCollectionLayoutSection(group: group)
                sec.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16)
                let hdr = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(32)),
                    elementKind: UICollectionView.elementKindSectionHeader,
                    alignment: .top
                )
                sec.boundarySupplementaryItems = [hdr]
                return sec

            case .booksGrid:
                let cols: Int
                if contentWidth >= 900 { cols = 5 }
                else if contentWidth >= 680 { cols = 4 }
                else if contentWidth >= 500 { cols = 3 }
                else { cols = 2 }

                let spacing: CGFloat = 16
                let item = NSCollectionLayoutItem(layoutSize: .init(
                    widthDimension: .fractionalWidth(1.0 / CGFloat(cols)),
                    heightDimension: .estimated(280)
                ))
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(280)),
                    repeatingSubitem: item,
                    count: cols
                )
                group.interItemSpacing = .fixed(spacing)

                let sec = NSCollectionLayoutSection(group: group)
                sec.interGroupSpacing = 18
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 28, trailing: 16)
                let hdr = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(32)),
                    elementKind: UICollectionView.elementKindSectionHeader,
                    alignment: .top
                )
                sec.boundarySupplementaryItems = [hdr]
                return sec
            }
        }
    }

    // MARK: - Data Loading

    @objc private func modelDidChange() {
        configureNavBar()
        reloadData()
    }

    @objc private func handlePullToRefresh() {
        Haptics.light()
        Task { @MainActor in
            await AppModel.shared.syncNow()
            refreshControl.endRefreshing()
        }
    }

    private func reloadData() {
        let model = AppModel.shared
        allBooks = model.books.sorted { lhs, rhs in
            (lhs.updatedAt ?? lhs.createdAt) > (rhs.updatedAt ?? rhs.createdAt)
        }

        let filtered: [BookRecord]
        switch mode {
        case .offlineOnly:
            filtered = allBooks.filter { model.isBookCached($0.id) }
        case .all:
            switch filter {
            case .all: filtered = allBooks
            case .offline: filtered = allBooks.filter { model.isBookCached($0.id) }
            case .cloud: filtered = allBooks.filter { !model.isBookCached($0.id) }
            }
        }

        // Continue Reading card appears on All/Offline when at least one book exists
        if mode == .all && filter == .all, let top = filtered.first {
            continueBook = top
            gridBooks = filtered.count > 1 ? Array(filtered.dropFirst()) : filtered
        } else {
            continueBook = nil
            gridBooks = filtered
        }

        var secs: [SectionKind] = []
        if !model.isOnline { secs.append(.offlineBanner) }
        if mode == .all { secs.append(.filterChips) }
        if continueBook != nil { secs.append(.continueReading) }
        if !gridBooks.isEmpty { secs.append(.booksGrid) }
        visibleSections = secs

        updateEmptyState(isEmpty: filtered.isEmpty)
        collectionView.reloadData()
    }

    private func updateEmptyState(isEmpty: Bool) {
        if !isEmpty {
            contentUnavailableConfiguration = nil
            return
        }
        var cfg = UIContentUnavailableConfiguration.empty()
        if mode == .offlineOnly || filter == .offline {
            cfg.image = UIImage(systemName: "arrow.down.circle")
            cfg.text = "No Offline Books"
            cfg.secondaryText = "Download books from your Library to read anywhere without signal."
        } else if filter == .cloud {
            cfg.image = UIImage(systemName: "checkmark.icloud")
            cfg.text = "All Books Downloaded"
            cfg.secondaryText = "Every book in your library is already cached for offline reading."
        } else {
            cfg.image = UIImage(systemName: "books.vertical")
            cfg.text = "Your Library Is Empty"
            cfg.secondaryText = "Import an .epub file, download from a URL, or restore a Flow backup."
            var btnCfg = UIButton.Configuration.filled()
            btnCfg.title = "Import ePub"
            btnCfg.cornerStyle = .capsule
            cfg.button = btnCfg
            cfg.buttonProperties.primaryAction = UIAction { [weak self] _ in
                self?.presentFileImporter()
            }
        }
        contentUnavailableConfiguration = cfg
    }

    // MARK: - UICollectionViewDataSource

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        visibleSections.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch visibleSections[section] {
        case .offlineBanner, .filterChips, .continueReading: return 1
        case .booksGrid: return gridBooks.count
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let model = AppModel.shared
        switch visibleSections[indexPath.section] {
        case .offlineBanner:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: OfflineBannerCell.reuseID, for: indexPath) as! OfflineBannerCell
            cell.configure(cachedCount: model.cachedBookCount, totalCount: allBooks.count)
            return cell

        case .filterChips:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: FilterChipsCell.reuseID, for: indexPath) as! FilterChipsCell
            let offlineCount = allBooks.filter { model.isBookCached($0.id) }.count
            let cloudCount = allBooks.count - offlineCount
            cell.configure(
                selected: filter,
                allCount: allBooks.count,
                offlineCount: offlineCount,
                cloudCount: cloudCount
            )
            cell.onSelect = { [weak self] newFilter in
                guard let self, self.filter != newFilter else { return }
                Haptics.selection()
                self.filter = newFilter
                self.reloadData()
            }
            return cell

        case .continueReading:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ContinueReadingCell.reuseID, for: indexPath) as! ContinueReadingCell
            if let book = continueBook {
                let cached = model.isBookCached(book.id)
                let dl = model.downloadingBookIds.contains(book.id)
                cell.configure(book: book, isCached: cached, isDownloading: dl)
                cell.onContinue = { [weak self] in
                    self?.openOrDownload(book)
                }
            }
            return cell

        case .booksGrid:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: BookGridCell.reuseID, for: indexPath) as! BookGridCell
            let book = gridBooks[indexPath.item]
            cell.configure(
                book: book,
                isCached: model.isBookCached(book.id),
                isDownloading: model.downloadingBookIds.contains(book.id),
                sizeText: model.formattedBytes(book.size)
            )
            return cell
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let hdr = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: LibrarySectionHeaderView.reuseID,
            for: indexPath
        ) as! LibrarySectionHeaderView

        switch visibleSections[indexPath.section] {
        case .continueReading:
            hdr.configure(title: "Continue Reading", actionTitle: nil, onAction: nil)
        case .booksGrid:
            let title: String
            if mode == .offlineOnly { title = "Downloaded Books" }
            else if filter == .offline { title = "Offline Books" }
            else if filter == .cloud { title = "In Cloud" }
            else { title = "All Books" }

            let missing = AppModel.shared.uncachedBookCount
            let showDownloadAll = missing > 0 && AppModel.shared.isOnline && mode == .all
            hdr.configure(
                title: title,
                actionTitle: showDownloadAll ? "Download All" : nil,
                onAction: { [weak self] in
                    Haptics.light()
                    Task { @MainActor in
                        await AppModel.shared.downloadAllMissing()
                        Haptics.success()
                        self?.reloadData()
                    }
                }
            )
        default:
            hdr.configure(title: "", actionTitle: nil, onAction: nil)
        }
        return hdr
    }

    // MARK: - Selection & Tactile Press Animations

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        let kind = visibleSections[indexPath.section]
        guard kind == .continueReading || kind == .booksGrid,
              let cell = collectionView.cellForItem(at: indexPath) else { return }
        UIView.animate(withDuration: 0.16, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            cell.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        guard let cell = collectionView.cellForItem(at: indexPath) else { return }
        UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
            cell.transform = .identity
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch visibleSections[indexPath.section] {
        case .continueReading:
            if let book = continueBook {
                Haptics.light()
                openOrDownload(book)
            }
        case .booksGrid:
            Haptics.light()
            openOrDownload(gridBooks[indexPath.item])
        default:
            break
        }
    }

    // Native iOS long-press Context Menu on every book!
    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let book: BookRecord
        switch visibleSections[indexPath.section] {
        case .continueReading:
            guard let b = continueBook else { return nil }
            book = b
        case .booksGrid:
            book = gridBooks[indexPath.item]
        default:
            return nil
        }

        let isCached = AppModel.shared.isBookCached(book.id)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            var actions: [UIMenuElement] = [
                UIAction(title: "Open Book", image: UIImage(systemName: "book.pages")) { [weak self] _ in
                    self?.openOrDownload(book)
                }
            ]

            if isCached {
                actions.append(UIAction(title: "Remove Offline Copy", image: UIImage(systemName: "icloud.slash")) { _ in
                    Haptics.light()
                    AppModel.shared.removeOfflineCopy(bookId: book.id)
                })
            } else {
                actions.append(UIAction(title: "Download for Offline", image: UIImage(systemName: "arrow.down.circle")) { [weak self] _ in
                    Haptics.light()
                    Task { @MainActor in
                        do {
                            try await AppModel.shared.ensureBookDownloaded(book)
                            Haptics.success()
                        } catch {
                            self?.showAlert(title: "Download Failed", message: error.localizedDescription)
                        }
                    }
                })
            }

            if !book.annotations.isEmpty || !book.definitions.isEmpty {
                actions.append(UIAction(title: "Copy Notes as Markdown", image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.string = AppModel.shared.markdownExport(for: book)
                    Haptics.success()
                })
            }

            actions.append(UIAction(title: "Delete Book", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.confirmDelete(book)
            })

            return UIMenu(title: book.displayTitle, children: actions)
        }
    }

    private func openOrDownload(_ book: BookRecord) {
        if AppModel.shared.isBookCached(book.id) {
            onOpenBook?(book)
            return
        }
        Task { @MainActor in
            do {
                try await AppModel.shared.ensureBookDownloaded(book)
                Haptics.success()
                onOpenBook?(book)
            } catch {
                Haptics.warning()
                showAlert(title: "Cannot Open Offline", message: error.localizedDescription)
            }
        }
    }

    private func confirmDelete(_ book: BookRecord) {
        let alert = UIAlertController(
            title: "Delete “\(book.displayTitle)”?",
            message: "This removes the book from your device and synced Flow library.",
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: "Delete Book", style: .destructive) { _ in
            Haptics.medium()
            Task { @MainActor in
                await AppModel.shared.deleteBooks([book.id])
            }
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = alert.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(alert, animated: true)
    }

    // MARK: - Importers

    private func presentFileImporter() {
        let epub = UTType(filenameExtension: "epub") ?? .data
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [epub, .zip], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true)
    }

    private func presentFontImporter() {
        let ttf = UTType(filenameExtension: "ttf") ?? .font
        let otf = UTType(filenameExtension: "otf") ?? .font
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [ttf, otf, .font], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true)
    }

    private func presentURLImportPrompt() {
        let alert = UIAlertController(
            title: "Download ePub from URL",
            message: "Paste a direct link to an .epub file.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "https://example.com/book.epub"
            tf.keyboardType = .URL
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Download", style: .default) { [weak self] _ in
            guard let urlStr = alert.textFields?.first?.text, !urlStr.isEmpty else { return }
            Task { @MainActor in
                do {
                    try await AppModel.shared.importFromURL(urlStr)
                    Haptics.success()
                } catch {
                    Haptics.warning()
                    self?.showAlert(title: "Import Failed", message: error.localizedDescription)
                }
            }
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                do {
                    try await AppModel.shared.importLocalFile(at: url)
                } catch {
                    showAlert(title: "Import Failed", message: error.localizedDescription)
                }
            }
            Haptics.success()
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - Section Header

private final class LibrarySectionHeaderView: UICollectionReusableView {
    static let reuseID = "LibrarySectionHeaderView"
    private let titleLabel = UILabel()
    private let actionBtn = UIButton(type: .system)
    private var onAction: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = .label

        var cfg = UIButton.Configuration.plain()
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 2)
        actionBtn.configuration = cfg
        actionBtn.translatesAutoresizingMaskIntoConstraints = false
        actionBtn.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .touchUpInside)

        addSubview(titleLabel)
        addSubview(actionBtn)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionBtn.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionBtn.leadingAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, actionTitle: String?, onAction: (() -> Void)?) {
        titleLabel.text = title
        self.onAction = onAction
        if let actionTitle {
            var cfg = actionBtn.configuration ?? .plain()
            cfg.title = actionTitle
            actionBtn.configuration = cfg
            actionBtn.isHidden = false
        } else {
            actionBtn.isHidden = true
        }
    }
}

// MARK: - Offline Status Banner Cell

private final class OfflineBannerCell: UICollectionViewCell {
    static let reuseID = "OfflineBannerCell"
    private let card = UIView()
    private let iconView = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.14)
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        contentView.addSubview(card)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(systemName: "wifi.slash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        iconView.tintColor = .systemOrange
        card.addSubview(iconView)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .label
        label.numberOfLines = 2
        card.addSubview(label)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            iconView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            iconView.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),

            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: card.topAnchor, constant: 11),
            label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(cachedCount: Int, totalCount: Int) {
        label.text = "Offline — \(cachedCount) of \(totalCount) books ready to read. Progress syncs when reconnected."
    }
}

// MARK: - Filter Chips Cell

private final class FilterChipsCell: UICollectionViewCell {
    static let reuseID = "FilterChipsCell"
    var onSelect: ((LibraryController.Filter) -> Void)?

    private let stack = UIStackView()
    private var buttons: [UIButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        contentView.addSubview(stack)

        for filter in LibraryController.Filter.allCases {
            let btn = UIButton(type: .system)
            btn.tag = filter.rawValue
            btn.addAction(UIAction { [weak self] _ in
                self?.onSelect?(filter)
            }, for: .touchUpInside)
            buttons.append(btn)
            stack.addArrangedSubview(btn)
        }
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(spacer)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(selected: LibraryController.Filter, allCount: Int, offlineCount: Int, cloudCount: Int) {
        let titles = ["All (\(allCount))", "Offline (\(offlineCount))", "Cloud (\(cloudCount))"]
        for (idx, btn) in buttons.enumerated() {
            let active = idx == selected.rawValue
            var cfg: UIButton.Configuration
            if active {
                cfg = .filled()
                cfg.baseBackgroundColor = .label
                cfg.baseForegroundColor = .systemBackground
            } else {
                if #available(iOS 26.0, *) {
                    cfg = .glass()
                } else {
                    cfg = .gray()
                }
                cfg.baseForegroundColor = .secondaryLabel
            }
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
            var attr = AttributedString(titles[idx])
            attr.font = .systemFont(ofSize: 13, weight: .semibold)
            cfg.attributedTitle = attr
            btn.configuration = cfg
            btn.accessibilityIdentifier = "filter-chip-\(idx)"
        }
    }
}

// MARK: - Continue Reading Hero Card Cell

private final class ContinueReadingCell: UICollectionViewCell {
    static let reuseID = "ContinueReadingCell"
    var onContinue: (() -> Void)?

    private let card = UIView()
    private let coverView = CoverArtView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let progressBar = UIProgressView(progressViewStyle: .default)
    private let pctLabel = UILabel()
    private let continueBtn = Glass.button(
        title: "Continue",
        prominent: true,
        tint: .systemBlue,
        cornerStyle: .capsule,
        pointSize: 13,
        weight: .semibold
    )

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.08
        card.layer.shadowRadius = 14
        card.layer.shadowOffset = CGSize(width: 0, height: 5)
        contentView.addSubview(card)

        coverView.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(coverView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        card.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 1
        card.addSubview(subtitleLabel)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.tintColor = .systemBlue
        progressBar.trackTintColor = .systemFill
        progressBar.layer.cornerRadius = 2.5
        progressBar.clipsToBounds = true
        card.addSubview(progressBar)

        pctLabel.translatesAutoresizingMaskIntoConstraints = false
        pctLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        pctLabel.textColor = .secondaryLabel
        card.addSubview(pctLabel)

        continueBtn.translatesAutoresizingMaskIntoConstraints = false
        continueBtn.accessibilityIdentifier = "continue-reading-btn"
        continueBtn.addAction(UIAction { [weak self] _ in self?.onContinue?() }, for: .touchUpInside)
        card.addSubview(continueBtn)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            coverView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            coverView.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            coverView.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            coverView.widthAnchor.constraint(equalToConstant: 72),
            coverView.heightAnchor.constraint(equalToConstant: 106),

            titleLabel.topAnchor.constraint(equalTo: coverView.topAnchor, constant: 2),
            titleLabel.leadingAnchor.constraint(equalTo: coverView.trailingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            progressBar.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            progressBar.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 5),

            pctLabel.centerYAnchor.constraint(equalTo: progressBar.centerYAnchor),
            pctLabel.leadingAnchor.constraint(equalTo: progressBar.trailingAnchor, constant: 8),
            pctLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),

            continueBtn.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            continueBtn.bottomAnchor.constraint(equalTo: coverView.bottomAnchor),
            continueBtn.heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(book: BookRecord, isCached: Bool, isDownloading: Bool) {
        coverView.configure(book: book, isCached: isCached, isDownloading: isDownloading, compact: true)
        titleLabel.text = book.displayTitle
        let chapter = book.annotations.first?.spine.title
        if let chapter, !chapter.isEmpty, !book.displayAuthor.isEmpty {
            subtitleLabel.text = "\(book.displayAuthor) · \(chapter)"
        } else if !book.displayAuthor.isEmpty {
            subtitleLabel.text = book.displayAuthor
        } else {
            subtitleLabel.text = isCached ? "Downloaded for offline reading" : "In Cloud"
        }
        progressBar.progress = Float(book.progressPercent) / 100.0
        pctLabel.text = "\(book.progressPercent)%"
        var cfg = continueBtn.configuration
        cfg?.title = isDownloading ? "Downloading…" : (isCached ? "Continue" : "Download")
        cfg?.showsActivityIndicator = isDownloading
        continueBtn.configuration = cfg
        accessibilityIdentifier = "hero-\(book.id)"
    }
}

// MARK: - Book Grid Cell

private final class BookGridCell: UICollectionViewCell {
    static let reuseID = "BookGridCell"
    private let coverView = CoverArtView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        coverView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        contentView.addSubview(titleLabel)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 12, weight: .regular)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 1
        contentView.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            coverView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverView.heightAnchor.constraint(equalTo: coverView.widthAnchor, multiplier: 1.42),

            titleLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),

            statusLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            statusLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(book: BookRecord, isCached: Bool, isDownloading: Bool, sizeText: String) {
        coverView.configure(book: book, isCached: isCached, isDownloading: isDownloading, compact: false)
        titleLabel.text = book.displayTitle
        if isDownloading {
            statusLabel.text = "Downloading…"
        } else if isCached {
            statusLabel.text = "Downloaded"
        } else {
            statusLabel.text = "In Cloud · \(sizeText)"
        }
        accessibilityIdentifier = "book-cell-\(book.id)"
        accessibilityLabel = book.displayTitle
    }
}
