import UIKit

// Unified native iOS 26 sheet for Book Contents: Chapters, Notes & Highlights, Images, and History.

final class ContentsSheetController: UIViewController,
                                     UITableViewDataSource,
                                     UITableViewDelegate,
                                     UICollectionViewDataSource,
                                     UICollectionViewDelegate {
    enum Tab: Int {
        case chapters = 0
        case notes = 1
        case images = 2
        case history = 3
    }

    var onSelectHref: ((String) -> Void)?
    var onSelectCfi: ((String) -> Void)?
    var onSelectImage: ((UIImage, String) -> Void)?

    private let bookId: String
    private let bookTitle: String
    private let flatToc: [TocEntry]
    private let currentHref: String
    private let sectionPercents: [String: Double]
    private let timeline: [TimelinePoint]
    private let images: [BookImageItem]
    private let fetchImage: (String, @escaping (UIImage?) -> Void) -> Void
    private var loadedImages: [String: UIImage] = [:]

    private var selectedTab: Tab
    private let segControl = UISegmentedControl(items: ["Chapters", "Notes", "Images", "History"])
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var imageCollection: UICollectionView!
    private let exportBtn = Glass.circleIconButton(systemImage: "square.and.arrow.up", accessibilityLabel: "Export Markdown", pointSize: 14, weight: .semibold)

    init(
        bookId: String,
        bookTitle: String,
        toc: [TocEntry],
        currentHref: String,
        sectionPercents: [String: Double],
        timeline: [TimelinePoint],
        images: [BookImageItem],
        initialTab: Tab = .chapters,
        fetchImage: @escaping (String, @escaping (UIImage?) -> Void) -> Void
    ) {
        self.bookId = bookId
        self.bookTitle = bookTitle
        self.flatToc = Self.flatten(toc)
        self.currentHref = currentHref
        self.sectionPercents = sectionPercents
        self.timeline = timeline
        self.images = images
        self.selectedTab = initialTab
        self.fetchImage = fetchImage
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func flatten(_ items: [TocEntry]) -> [TocEntry] {
        var out: [TocEntry] = []
        for item in items {
            out.append(item)
            out.append(contentsOf: flatten(item.subitems))
        }
        return out
    }

    private var book: BookRecord? {
        AppModel.shared.books.first(where: { $0.id == bookId })
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        buildHeader()
        buildContentViews()
        switchTab(selectedTab)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadContent),
            name: .flowModelDidChange,
            object: nil
        )
    }

    private func buildHeader() {
        let header = UIStackView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.axis = .vertical
        header.spacing = 12
        view.addSubview(header)

        let topRow = UIStackView()
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 10

        let titleLbl = UILabel()
        titleLbl.text = bookTitle
        titleLbl.font = .systemFont(ofSize: 20, weight: .bold)
        titleLbl.textColor = .label
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.setContentHuggingPriority(.defaultLow, for: .horizontal)

        exportBtn.translatesAutoresizingMaskIntoConstraints = false
        exportBtn.widthAnchor.constraint(equalToConstant: 34).isActive = true
        exportBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true
        exportBtn.addAction(UIAction { [weak self] _ in self?.exportMarkdown() }, for: .touchUpInside)

        let closeBtn = Glass.circleIconButton(systemImage: "xmark", accessibilityLabel: "Close", pointSize: 13, weight: .bold)
        closeBtn.accessibilityIdentifier = "contents-close-btn"
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.widthAnchor.constraint(equalToConstant: 34).isActive = true
        closeBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true
        closeBtn.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)

        topRow.addArrangedSubview(titleLbl)
        topRow.addArrangedSubview(exportBtn)
        topRow.addArrangedSubview(closeBtn)

        segControl.selectedSegmentIndex = selectedTab.rawValue
        segControl.accessibilityIdentifier = "contents-seg-control"
        segControl.addAction(UIAction { [weak self] _ in
            guard let self, let tab = Tab(rawValue: self.segControl.selectedSegmentIndex) else { return }
            Haptics.selection()
            self.switchTab(tab)
        }, for: .valueChanged)

        header.addArrangedSubview(topRow)
        header.addArrangedSubview(segControl)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 18),
            header.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
        ])

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(HighlightTableCell.self, forCellReuseIdentifier: HighlightTableCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 52
        view.addSubview(tableView)

        let layout = UICollectionViewCompositionalLayout { _, _ in
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(0.5), heightDimension: .absolute(170)))
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(170)),
                repeatingSubitem: item,
                count: 2
            )
            group.interItemSpacing = .fixed(12)
            let sec = NSCollectionLayoutSection(group: group)
            sec.interGroupSpacing = 12
            sec.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 24, trailing: 16)
            return sec
        }
        imageCollection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        imageCollection.translatesAutoresizingMaskIntoConstraints = false
        imageCollection.backgroundColor = .clear
        imageCollection.dataSource = self
        imageCollection.delegate = self
        imageCollection.register(ArchiveImageCell.self, forCellWithReuseIdentifier: ArchiveImageCell.reuseID)
        view.addSubview(imageCollection)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            imageCollection.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            imageCollection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            imageCollection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            imageCollection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildContentViews() {}

    @objc private func reloadContent() {
        tableView.reloadData()
        imageCollection.reloadData()
        updateEmptyState()
    }

    private func switchTab(_ tab: Tab) {
        selectedTab = tab
        exportBtn.isHidden = (tab != .notes)
        tableView.isHidden = (tab == .images)
        imageCollection.isHidden = (tab != .images)
        reloadContent()
    }

    private func updateEmptyState() {
        let isEmpty: Bool
        let title: String
        let detail: String
        let icon: String

        switch selectedTab {
        case .chapters:
            isEmpty = flatToc.isEmpty
            icon = "list.bullet"
            title = "No Chapters Listed"
            detail = "This ePub does not include a table of contents."
        case .notes:
            let hasAnns = !(book?.annotations.isEmpty ?? true)
            let hasDefs = !(book?.definitions.isEmpty ?? true)
            isEmpty = !hasAnns && !hasDefs
            icon = "highlighter"
            title = "No Highlights or Notes"
            detail = "Select text while reading to highlight in 4 colors, add notes, or save vocabulary."
        case .images:
            isEmpty = images.isEmpty
            icon = "photo.on.rectangle"
            title = "No Images in Book"
            detail = "Illustrations embedded in this ePub will appear here."
        case .history:
            isEmpty = timeline.isEmpty
            icon = "clock"
            title = "No Reading History Yet"
            detail = "Recent page positions appear here as you read or jump between chapters."
        }

        if isEmpty {
            var cfg = UIContentUnavailableConfiguration.empty()
            cfg.image = UIImage(systemName: icon)
            cfg.text = title
            cfg.secondaryText = detail
            tableView.backgroundView = UIContentUnavailableView(configuration: cfg)
            imageCollection.backgroundView = UIContentUnavailableView(configuration: cfg)
        } else {
            tableView.backgroundView = nil
            imageCollection.backgroundView = nil
        }
    }

    private func exportMarkdown() {
        guard let book else { return }
        Haptics.light()
        let md = AppModel.shared.markdownExport(for: book)
        let sheet = UIActivityViewController(activityItems: [md], applicationActivities: nil)
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = exportBtn
            pop.sourceRect = exportBtn.bounds
        }
        present(sheet, animated: true)
    }

    // MARK: - UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        switch selectedTab {
        case .chapters: return flatToc.isEmpty ? 0 : 1
        case .notes:
            var n = 0
            if !(book?.annotations.isEmpty ?? true) { n += 1 }
            if !(book?.definitions.isEmpty ?? true) { n += 1 }
            return n
        case .history: return timeline.isEmpty ? 0 : 1
        case .images: return 0
        }
    }

    private func notesSectionIsHighlights(_ section: Int) -> Bool {
        !(book?.annotations.isEmpty ?? true) && section == 0
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch selectedTab {
        case .notes: return notesSectionIsHighlights(section) ? "Highlights & Notes" : "Vocabulary"
        case .history: return "Recent Positions"
        default: return nil
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch selectedTab {
        case .chapters: return flatToc.count
        case .notes:
            if notesSectionIsHighlights(section) { return book?.annotations.count ?? 0 }
            return book?.definitions.count ?? 0
        case .history: return timeline.count
        case .images: return 0
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch selectedTab {
        case .chapters:
            let cell = tableView.dequeueReusableCell(withIdentifier: "tocCell")
                ?? UITableViewCell(style: .value1, reuseIdentifier: "tocCell")
            let item = flatToc[indexPath.row]
            let isCurrent = !currentHref.isEmpty && (item.href.hasSuffix(currentHref) || currentHref.hasSuffix(item.href.split(separator: "#").first.map(String.init) ?? ""))
            var cfg = cell.defaultContentConfiguration()
            let indent = String(repeating: "   ", count: min(3, item.depth))
            cfg.text = indent + item.label
            cfg.textProperties.font = .systemFont(ofSize: item.depth == 0 ? 15 : 14, weight: isCurrent ? .semibold : .regular)
            cfg.textProperties.color = isCurrent ? .systemBlue : (item.depth == 0 ? .label : .secondaryLabel)

            let baseHref = item.href.split(separator: "#").first.map(String.init) ?? item.href
            if let frac = sectionPercents.first(where: { $0.key.hasSuffix(baseHref) || baseHref.hasSuffix($0.key) })?.value {
                let pct = Int((frac * 100).rounded())
                cfg.secondaryText = isCurrent ? "✓ \(pct)%" : "\(pct)%"
                cfg.secondaryTextProperties.color = isCurrent ? .systemBlue : .secondaryLabel
                cfg.secondaryTextProperties.font = .monospacedDigitSystemFont(ofSize: 13, weight: isCurrent ? .semibold : .regular)
            } else {
                cfg.secondaryText = isCurrent ? "✓" : nil
            }
            cell.contentConfiguration = cfg
            return cell

        case .notes:
            if notesSectionIsHighlights(indexPath.section) {
                let cell = tableView.dequeueReusableCell(withIdentifier: HighlightTableCell.reuseID, for: indexPath) as! HighlightTableCell
                if let ann = book?.annotations[indexPath.row] {
                    cell.configure(annotation: ann)
                }
                return cell
            } else {
                let cell = tableView.dequeueReusableCell(withIdentifier: "defCell")
                    ?? UITableViewCell(style: .default, reuseIdentifier: "defCell")
                var cfg = cell.defaultContentConfiguration()
                cfg.text = book?.definitions[indexPath.row]
                cfg.image = UIImage(systemName: "character.book.closed")
                cfg.imageProperties.tintColor = .systemBlue
                cell.contentConfiguration = cfg
                return cell
            }

        case .history:
            let cell = tableView.dequeueReusableCell(withIdentifier: "histCell")
                ?? UITableViewCell(style: .value1, reuseIdentifier: "histCell")
            let pt = timeline[indexPath.row]
            var cfg = cell.defaultContentConfiguration()
            cfg.text = pt.chapterTitle
            let df = DateFormatter()
            df.dateFormat = "HH:mm"
            cfg.secondaryText = "\(pt.percentage)% · \(df.string(from: pt.timestamp))"
            cfg.secondaryTextProperties.color = .secondaryLabel
            cfg.secondaryTextProperties.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            cell.contentConfiguration = cfg
            return cell

        case .images:
            return UITableViewCell()
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        Haptics.light()
        switch selectedTab {
        case .chapters:
            let item = flatToc[indexPath.row]
            onSelectHref?(item.href)
        case .notes:
            if notesSectionIsHighlights(indexPath.section), let ann = book?.annotations[indexPath.row] {
                onSelectCfi?(ann.cfi)
            }
        case .history:
            let pt = timeline[indexPath.row]
            onSelectCfi?(pt.cfi)
        case .images:
            break
        }
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard selectedTab == .notes, let book else { return nil }
        let del = UIContextualAction(style: .destructive, title: "Delete") { _, _, done in
            Haptics.medium()
            if self.notesSectionIsHighlights(indexPath.section) {
                AppModel.shared.removeAnnotation(bookId: book.id, cfi: book.annotations[indexPath.row].cfi)
            } else {
                AppModel.shared.removeDefinition(bookId: book.id, term: book.definitions[indexPath.row])
            }
            done(true)
        }
        del.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [del])
    }

    // MARK: - Images Collection

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        images.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ArchiveImageCell.reuseID, for: indexPath) as! ArchiveImageCell
        let item = images[indexPath.item]
        if let img = loadedImages[item.path] {
            cell.configure(image: img, caption: item.alt.isEmpty ? item.chapter : item.alt)
        } else {
            cell.configure(image: nil, caption: item.alt.isEmpty ? item.chapter : item.alt)
            fetchImage(item.path) { [weak self] img in
                guard let self, let img else { return }
                self.loadedImages[item.path] = img
                if let visible = self.imageCollection.cellForItem(at: indexPath) as? ArchiveImageCell {
                    visible.configure(image: img, caption: item.alt.isEmpty ? item.chapter : item.alt)
                }
            }
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let item = images[indexPath.item]
        guard let img = loadedImages[item.path] else { return }
        Haptics.light()
        onSelectImage?(img, item.alt.isEmpty ? item.chapter : item.alt)
    }
}

private final class ArchiveImageCell: UICollectionViewCell {
    static let reuseID = "ArchiveImageCell"
    private let imageView = UIImageView()
    private let captionLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFit
        contentView.addSubview(imageView)

        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        captionLabel.font = .systemFont(ofSize: 11, weight: .medium)
        captionLabel.textColor = .secondaryLabel
        captionLabel.textAlignment = .center
        captionLabel.numberOfLines = 1
        contentView.addSubview(captionLabel)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        contentView.addSubview(spinner)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            imageView.bottomAnchor.constraint(equalTo: captionLabel.topAnchor, constant: -6),

            captionLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            captionLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            captionLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            captionLabel.heightAnchor.constraint(equalToConstant: 16),

            spinner.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: imageView.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(image: UIImage?, caption: String) {
        imageView.image = image
        captionLabel.text = caption
        if image == nil { spinner.startAnimating() } else { spinner.stopAnimating() }
    }
}
