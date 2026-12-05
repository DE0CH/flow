import UIKit
import UniformTypeIdentifiers

// Native UIKit Library screen drawn to Web/index.html (#library & #offline).
// Full Flow web parity: offline caching status, Download all, .epub/.zip import, URL import & share link,
// ZIP backup export, multi-select delete/download, and instant offline book opening.

final class LibraryController: UIViewController, UIDocumentPickerDelegate {
    var onOpenBook: ((BookRecord) -> Void)?
    var onOpenSettings: (() -> Void)?

    private let topSafeFill = Box(.panel)
    private let topBar = UIView()
    private let titleLabel = Label("Flow", size: 20, weight: 700, color: .ink, lineHeight: 26)
    private let importBtn = IconButton(Icon.plus, iconSize: 20, label: "Import")
    private let syncBtn = IconButton(Icon.sync, iconSize: 18, label: "Sync")
    private let settingsBtn = IconButton(Icon.settings, iconSize: 18, label: "Settings")
    private let topRule = Box(.rule)

    private let statusBar = UIView()
    private let statusPip = Box(.ink)
    private let statusLabel = Label("", size: 13, weight: 400, color: .muted, lineHeight: 18)
    private let statusRightBtn = UIControl()
    private let statusRightLabel = Label("", size: 13, weight: 600, color: .ink, lineHeight: 18, numeric: true)
    private let statusRule = Box(.rule)

    private let actionBar = UIView()
    private var actionCells: [BarTextButton] = []
    private let actionRule = Box(.rule)

    // Expandable URL import bar (matching Flow web's URL field + Share + Download)
    private let urlBar = UIView()
    private let urlField = UITextField()
    private let urlShareBtn = BarTextButton("Share", size: 13, weight: 600, showLeftRule: true)
    private let urlDownloadBtn = BarTextButton("Download", size: 13, weight: 600, showLeftRule: false)
    private let urlRule = Box(.rule)
    private var showURLBar = false

    private let scrollView = UIScrollView()
    private let gridContainer = UIView()
    private var bookCards: [BookCardView] = []
    private let emptyLabel = WrappedLabel(
        "No books yet. Tap Import or URL to add an ePub, or pull down to sync.",
        size: 15, weight: 400, color: .muted, lineHeight: 22
    )
    private let sampleBtn = FlatButton("Download sample book", primary: false)

    private var selectMode = false
    private var selectedIds: Set<String> = []
    private var noticeText: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground

        view.addSubview(scrollView)
        scrollView.backgroundColor = .ground
        scrollView.alwaysBounceVertical = true
        scrollView.addSubview(gridContainer)
        gridContainer.addSubview(emptyLabel)
        gridContainer.addSubview(sampleBtn)

        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(handlePullRefresh(_:)), for: .valueChanged)
        scrollView.refreshControl = refresh

        view.addSubview(topSafeFill)

        // Top bar
        topBar.backgroundColor = .panel
        topBar.addSubview(titleLabel)
        topBar.addSubview(importBtn)
        topBar.addSubview(syncBtn)
        topBar.addSubview(settingsBtn)
        topBar.addSubview(topRule)
        view.addSubview(topBar)

        importBtn.onTap = { [weak self] in self?.presentFilePicker() }
        syncBtn.onTap = { [weak self] in self?.triggerSync() }
        settingsBtn.onTap = { [weak self] in self?.onOpenSettings?() }

        // Status bar
        statusBar.backgroundColor = .panel
        statusBar.addSubview(statusPip)
        statusBar.addSubview(statusLabel)
        statusRightLabel.rightAligned = true
        statusRightLabel.isAccessibilityElement = false
        statusRightBtn.addSubview(statusRightLabel)
        statusRightBtn.isAccessibilityElement = true
        statusRightBtn.accessibilityTraits = .button
        statusRightBtn.addTarget(self, action: #selector(handleStatusAction), for: .touchUpInside)
        statusBar.addSubview(statusRightBtn)
        statusBar.addSubview(statusRule)
        view.addSubview(statusBar)

        // 4-cell Action strip
        actionBar.backgroundColor = .panel
        for idx in 0..<4 {
            let cell = BarTextButton("", size: 13, weight: 600, showLeftRule: idx > 0)
            cell.onTap = { [weak self] in self?.handleActionCell(idx) }
            actionCells.append(cell)
            actionBar.addSubview(cell)
        }
        actionBar.addSubview(actionRule)
        view.addSubview(actionBar)

        // URL import bar
        urlBar.backgroundColor = .panel
        urlBar.isHidden = true
        urlField.font = Fonts.ui(14, 400)
        urlField.textColor = .ink
        urlField.placeholder = "https://link.to/remote.epub"
        urlField.keyboardType = .URL
        urlField.autocapitalizationType = .none
        urlField.autocorrectionType = .no
        urlField.clearButtonMode = .whileEditing
        urlField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        urlField.leftViewMode = .always
        urlDownloadBtn.filled = true
        urlShareBtn.onTap = { [weak self] in self?.copyShareURL() }
        urlDownloadBtn.onTap = { [weak self] in self?.downloadFromURL() }
        urlBar.addSubview(urlField)
        urlBar.addSubview(urlShareBtn)
        urlBar.addSubview(urlDownloadBtn)
        urlBar.addSubview(urlRule)
        view.addSubview(urlBar)

        sampleBtn.onTap = { [weak self] in self?.downloadSampleBook() }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadData),
            name: .flowModelDidChange,
            object: nil
        )
        reloadData()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reloadData()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutAll(in: view.bounds.size)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.layoutAll(in: size)
        })
    }

    @objc func reloadData() {
        let model = AppModel.shared
        let books = model.books

        // Status bar
        if !model.isOnline {
            statusBar.backgroundColor = .stWarn
            statusRule.backgroundColor = .stWarn
            statusPip.backgroundColor = .stWarnText
            statusPip.layer.borderWidth = 0
            statusLabel.color = .stWarnText
            statusLabel.text = noticeText ?? "Offline mode"
            let cachedCount = books.filter { model.isBookCached($0.id) }.count
            statusRightLabel.color = .stWarnText
            statusRightLabel.text = "\(cachedCount) of \(books.count) available"
            statusRightBtn.isEnabled = false
            statusRightBtn.accessibilityLabel = statusRightLabel.text
        } else {
            statusBar.backgroundColor = .panel
            statusRule.backgroundColor = .rule
            statusPip.backgroundColor = model.lastError != nil ? .stBad : .ink
            statusPip.layer.borderWidth = 0
            statusLabel.color = model.lastError != nil ? .stBad : .muted
            if let notice = noticeText {
                statusLabel.text = notice
            } else if model.isSyncing {
                statusLabel.text = "Syncing…"
            } else if let err = model.lastError {
                statusLabel.text = err
            } else {
                statusLabel.text = "Synced \(model.syncTimeLabel())"
            }

            let missing = model.uncachedBookCount
            if missing > 0 {
                statusRightLabel.color = .ink
                statusRightLabel.text = "Download all (\(missing))"
                statusRightBtn.isEnabled = true
            } else {
                statusRightLabel.color = .muted
                statusRightLabel.text = "\(books.count) offline"
                statusRightBtn.isEnabled = false
            }
            statusRightBtn.accessibilityLabel = statusRightLabel.text
        }

        // Action strip labels
        if selectMode {
            let allSelected = !books.isEmpty && selectedIds.count == books.count
            actionCells[0].setTitle(allSelected ? "None" : "All")
            actionCells[1].setTitle("Download")
            actionCells[2].setTitle("Delete (\(selectedIds.count))")
            actionCells[3].setTitle("Cancel")
            actionCells[0].filled = false
            actionCells[1].filled = false
            actionCells[2].filled = !selectedIds.isEmpty
            actionCells[3].filled = false
        } else {
            actionCells[0].setTitle("Import")
            actionCells[1].setTitle("URL")
            actionCells[2].setTitle("Export")
            actionCells[3].setTitle("Select")
            actionCells[0].filled = false
            actionCells[1].filled = showURLBar
            actionCells[2].filled = false
            actionCells[3].filled = false
        }

        // Rebuild book cards
        bookCards.forEach { $0.removeFromSuperview() }
        bookCards.removeAll()

        emptyLabel.isHidden = !books.isEmpty
        sampleBtn.isHidden = !books.isEmpty

        for book in books {
            let cached = model.isBookCached(book.id)
            let downloading = model.downloadingBookIds.contains(book.id)
            let coverImage = model.store.readCoverFile(for: book.id).flatMap { UIImage(data: $0) }
            let card = BookCardView(
                book: book,
                coverImage: coverImage,
                cached: cached,
                downloading: downloading,
                sizeText: model.formattedBytes(book.size),
                selectMode: selectMode,
                selected: selectedIds.contains(book.id)
            )
            card.onTap = { [weak self] in self?.handleBookTap(book) }
            card.onLongPress = { [weak self] in self?.handleBookLongPress(book) }
            gridContainer.addSubview(card)
            bookCards.append(card)
        }

        layoutAll(in: view.bounds.size)
    }

    private func layoutAll(in size: CGSize) {
        let safe = view.safeAreaInsets
        let x0 = safe.left
        let w = size.width - safe.left - safe.right
        var y = safe.top

        topSafeFill.frame = CGRect(x: 0, y: 0, width: size.width, height: safe.top)

        // Top bar (52pt)
        topBar.frame = CGRect(x: 0, y: y, width: size.width, height: 52)
        let btnW: CGFloat = 48
        settingsBtn.frame = CGRect(x: x0 + w - btnW, y: 0, width: btnW, height: 51)
        syncBtn.frame = CGRect(x: x0 + w - btnW * 2, y: 0, width: btnW, height: 51)
        importBtn.frame = CGRect(x: x0 + w - btnW * 3, y: 0, width: btnW, height: 51)
        titleLabel.frame = CGRect(x: x0 + 16, y: 13, width: max(0, w - btnW * 3 - 24), height: 26)
        topRule.frame = CGRect(x: 0, y: 51, width: size.width, height: 1)
        y += 52

        // Status bar (36pt)
        statusBar.frame = CGRect(x: 0, y: y, width: size.width, height: 36)
        statusPip.frame = CGRect(x: x0 + 16, y: 14, width: 8, height: 8)
        let rightW = min(170, statusRightLabel.naturalWidth + 8)
        statusRightBtn.frame = CGRect(x: x0 + w - 16 - rightW, y: 0, width: rightW, height: 35)
        statusRightLabel.frame = CGRect(x: 0, y: 9, width: rightW, height: 18)
        statusLabel.frame = CGRect(x: x0 + 32, y: 9, width: max(0, w - 48 - rightW - 8), height: 18)
        statusRule.frame = CGRect(x: 0, y: 35, width: size.width, height: 1)
        y += 36

        // 4-cell Action bar (44pt)
        actionBar.frame = CGRect(x: 0, y: y, width: size.width, height: 44)
        var cx = x0
        for (i, cell) in actionCells.enumerated() {
            let cw = (i == 3) ? (x0 + w - cx) : (w / 4).rounded()
            cell.frame = CGRect(x: cx, y: 0, width: cw, height: 43)
            cx += cw
        }
        actionRule.frame = CGRect(x: 0, y: 43, width: size.width, height: 1)
        y += 44

        // Optional URL bar (44pt)
        urlBar.isHidden = !showURLBar
        if showURLBar {
            urlBar.frame = CGRect(x: 0, y: y, width: size.width, height: 44)
            let dlW: CGFloat = 88
            let shW: CGFloat = 64
            urlDownloadBtn.frame = CGRect(x: x0 + w - dlW, y: 0, width: dlW, height: 43)
            urlShareBtn.frame = CGRect(x: x0 + w - dlW - shW, y: 0, width: shW, height: 43)
            urlField.frame = CGRect(x: x0, y: 0, width: max(0, w - dlW - shW), height: 43)
            urlRule.frame = CGRect(x: 0, y: 43, width: size.width, height: 1)
            y += 44
        }

        // Scrollable book grid
        scrollView.frame = CGRect(x: 0, y: y, width: size.width, height: max(0, size.height - y))

        let pad: CGFloat = 16
        let gap: CGFloat = 12
        let cols: Int = w >= 720 ? 4 : (w >= 520 ? 3 : 2)
        let cardW = ((w - pad * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols)).rounded(.down)
        let coverH = ((cardW - 2) * 4 / 3).rounded(.down)
        let cardH = coverH + 3 + 58 + 2

        if bookCards.isEmpty {
            let textW = min(w - 32, 340)
            let th = emptyLabel.heightForWidth(textW)
            emptyLabel.frame = CGRect(x: x0 + pad, y: 32, width: textW, height: th)
            sampleBtn.frame = CGRect(x: x0 + pad, y: 32 + th + 16, width: min(textW, 220), height: 44)
            let contentH = 32 + th + 16 + 44 + 32 + safe.bottom
            gridContainer.frame = CGRect(x: 0, y: 0, width: size.width, height: contentH)
            scrollView.contentSize = CGSize(width: size.width, height: contentH)
        } else {
            for (idx, card) in bookCards.enumerated() {
                let col = idx % cols
                let row = idx / cols
                let bx = x0 + pad + CGFloat(col) * (cardW + gap)
                let by = pad + CGFloat(row) * (cardH + gap)
                card.frame = CGRect(x: bx, y: by, width: cardW, height: cardH)
            }
            let rows = (bookCards.count + cols - 1) / cols
            let contentH = pad * 2 + CGFloat(rows) * cardH + CGFloat(max(0, rows - 1)) * gap + safe.bottom
            gridContainer.frame = CGRect(x: 0, y: 0, width: size.width, height: contentH)
            scrollView.contentSize = CGSize(width: size.width, height: contentH)
        }
    }

    // MARK: - Actions

    @objc private func handlePullRefresh(_ sender: UIRefreshControl) {
        Task { @MainActor in
            await AppModel.shared.syncNow()
            sender.endRefreshing()
        }
    }

    private func triggerSync() {
        noticeText = nil
        Task { @MainActor in
            await AppModel.shared.syncNow()
        }
    }

    @objc private func handleStatusAction() {
        Task { @MainActor in
            await AppModel.shared.downloadAllMissing()
        }
    }

    private func handleActionCell(_ idx: Int) {
        if selectMode {
            switch idx {
            case 0:
                let books = AppModel.shared.books
                if selectedIds.count == books.count { selectedIds.removeAll() }
                else { selectedIds = Set(books.map(\.id)) }
                reloadData()
            case 1:
                let targets = AppModel.shared.books.filter { selectedIds.contains($0.id) }
                selectMode = false
                selectedIds.removeAll()
                reloadData()
                Task { @MainActor in
                    for b in targets { try? await AppModel.shared.ensureBookDownloaded(b) }
                }
            case 2:
                guard !selectedIds.isEmpty else { return }
                let ids = Array(selectedIds)
                selectMode = false
                selectedIds.removeAll()
                reloadData()
                Task { @MainActor in
                    await AppModel.shared.deleteBooks(ids)
                }
            default:
                selectMode = false
                selectedIds.removeAll()
                reloadData()
            }
            return
        }

        switch idx {
        case 0: presentFilePicker()
        case 1:
            showURLBar.toggle()
            if showURLBar { urlField.becomeFirstResponder() } else { urlField.resignFirstResponder() }
            reloadData()
        case 2: exportBackup()
        case 3:
            selectMode = true
            selectedIds.removeAll()
            reloadData()
        default: break
        }
    }

    private func handleBookTap(_ book: BookRecord) {
        if selectMode {
            if selectedIds.contains(book.id) { selectedIds.remove(book.id) }
            else { selectedIds.insert(book.id) }
            reloadData()
            return
        }

        if AppModel.shared.isBookCached(book.id) {
            onOpenBook?(book)
            return
        }

        Task { @MainActor in
            do {
                try await AppModel.shared.ensureBookDownloaded(book)
                onOpenBook?(book)
            } catch {
                showInlineNotice(error.localizedDescription)
            }
        }
    }

    private func handleBookLongPress(_ book: BookRecord) {
        let alert = UIAlertController(title: book.displayTitle, message: nil, preferredStyle: .actionSheet)
        if AppModel.shared.isBookCached(book.id) {
            alert.addAction(UIAlertAction(title: "Remove offline copy", style: .default) { _ in
                AppModel.shared.store.removeBookFile(for: book.id)
                AppModel.shared.notify()
            })
        } else {
            alert.addAction(UIAlertAction(title: "Download for offline", style: .default) { _ in
                Task { @MainActor in
                    try? await AppModel.shared.ensureBookDownloaded(book)
                }
            })
        }
        alert.addAction(UIAlertAction(title: "Delete from library", style: .destructive) { _ in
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

    private func presentFilePicker() {
        var types: [UTType] = [.zip, .data]
        if let epub = UTType(filenameExtension: "epub") { types.insert(epub, at: 0) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                do {
                    try await AppModel.shared.importLocalFile(at: url)
                } catch {
                    showInlineNotice("Import failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func copyShareURL() {
        let raw = (urlField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        UIPasteboard.general.string = "https://flow-de0ch.vercel.app/?src=\(raw)"
        showInlineNotice("Copied Flow share link")
    }

    private func downloadFromURL() {
        let raw = (urlField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        urlField.resignFirstResponder()
        showInlineNotice("Downloading ePub…")
        Task { @MainActor in
            do {
                try await AppModel.shared.importFromURL(raw)
                urlField.text = ""
                showURLBar = false
                noticeText = nil
                reloadData()
            } catch {
                showInlineNotice("Download failed: \(error.localizedDescription)")
            }
        }
    }

    private func downloadSampleBook() {
        showInlineNotice("Downloading sample book…")
        Task { @MainActor in
            do {
                try await AppModel.shared.importFromURL(
                    "https://epubtest.org/books/Fundamental-Accessibility-Tests-Basic-Functionality-v1.0.0.epub"
                )
                noticeText = nil
                reloadData()
            } catch {
                showInlineNotice("Sample failed: \(error.localizedDescription)")
            }
        }
    }

    private func exportBackup() {
        do {
            let fileURL = try AppModel.shared.exportBackupFile()
            let share = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
            if let pop = share.popoverPresentationController {
                pop.sourceView = actionBar
                pop.sourceRect = actionCells[2].frame
            }
            present(share, animated: true)
        } catch {
            showInlineNotice("Export failed: \(error.localizedDescription)")
        }
    }

    private func showInlineNotice(_ text: String) {
        noticeText = text
        reloadData()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self.noticeText == text {
                self.noticeText = nil
                self.reloadData()
            }
        }
    }
}

/// Square Swiss book card matching `.book-card` in Web/index.html.
private final class BookCardView: UIControl {
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?

    private let coverBox = UIView()
    private let coverImageView = UIImageView()
    private let spineBar = Box(.ink)
    private let coverTitleLabel: WrappedLabel
    private let coverAuthorLabel: Label
    private let pctBg = Box(.ink)
    private let pctLabel: Label
    private let coverBottomRule = Box(.rule)

    private let progressTrack = Box(.rule)
    private let progressFill = Box(.ink)

    private let nameLabel: Label
    private let pip = UIView()
    private let stateLabel: Label
    private let sizeLabel: Label
    private let selectBadge = UIView()
    private let selectCheck = Label("✓", size: 12, weight: 700, color: .panel, lineHeight: 16)

    private let pct: Int
    private let hasCoverImage: Bool
    private let isCached: Bool

    init(
        book: BookRecord,
        coverImage: UIImage?,
        cached: Bool,
        downloading: Bool,
        sizeText: String,
        selectMode: Bool,
        selected: Bool
    ) {
        self.pct = book.progressPercent
        self.hasCoverImage = coverImage != nil
        self.isCached = cached
        self.coverTitleLabel = WrappedLabel(book.displayTitle, size: 15, weight: 700, color: .ink, lineHeight: 20, maxLines: 3)
        self.coverAuthorLabel = Label(book.displayAuthor, size: 12, weight: 400, color: .muted, lineHeight: 16)
        self.pctLabel = Label("\(book.progressPercent)%", size: 12, weight: 700, color: .panel, lineHeight: 22, numeric: true)
        self.nameLabel = Label(book.displayTitle, size: 14, weight: 600, color: .ink, lineHeight: 18)
        let stateText = downloading ? "Downloading" : (cached ? "Offline" : "Cloud")
        self.stateLabel = Label(stateText, size: 12, weight: 400, color: .muted, lineHeight: 16)
        self.sizeLabel = Label(sizeText, size: 12, weight: 400, color: .muted, lineHeight: 16, numeric: true)
        super.init(frame: .zero)

        backgroundColor = .panel
        layer.borderWidth = 1
        layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor

        coverBox.backgroundColor = .ground
        coverBox.clipsToBounds = true
        coverBox.isUserInteractionEnabled = false
        addSubview(coverBox)

        coverImageView.image = coverImage
        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverImageView.isHidden = !hasCoverImage
        coverBox.addSubview(coverImageView)

        spineBar.isHidden = hasCoverImage
        coverTitleLabel.isHidden = hasCoverImage
        coverAuthorLabel.isHidden = hasCoverImage
        coverBox.addSubview(spineBar)
        coverBox.addSubview(coverTitleLabel)
        coverBox.addSubview(coverAuthorLabel)

        pctLabel.centred = true
        coverBox.addSubview(pctBg)
        coverBox.addSubview(pctLabel)

        selectBadge.isHidden = !selectMode
        selectBadge.backgroundColor = selected ? .ink : .panel
        selectBadge.layer.borderWidth = 1.5
        selectBadge.layer.borderColor = UIColor.ink.resolvedColor(with: traitCollection).cgColor
        selectCheck.centred = true
        selectCheck.isHidden = !selected
        selectBadge.addSubview(selectCheck)
        coverBox.addSubview(selectBadge)

        addSubview(coverBottomRule)
        addSubview(progressTrack)
        addSubview(progressFill)
        addSubview(nameLabel)

        pip.isUserInteractionEnabled = false
        if cached {
            pip.backgroundColor = .ink
            pip.layer.borderWidth = 0
        } else {
            pip.backgroundColor = .clear
            pip.layer.borderWidth = 1.5
            pip.layer.borderColor = UIColor.muted.resolvedColor(with: traitCollection).cgColor
        }
        addSubview(pip)
        addSubview(stateLabel)
        sizeLabel.rightAligned = true
        addSubview(sizeLabel)

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "\(book.displayTitle), \(book.progressPercent) percent, \(stateText)"

        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        addGestureRecognizer(lp)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.65 : 1 } }

    override func layoutSubviews() {
        super.layoutSubviews()
        let innerW = bounds.width - 2
        let coverH = (innerW * 4 / 3).rounded(.down)

        coverBox.frame = CGRect(x: 1, y: 1, width: innerW, height: coverH)
        coverImageView.frame = coverBox.bounds
        spineBar.frame = CGRect(x: 0, y: 0, width: 4, height: coverH)

        let textW = innerW - 24
        let th = min(60, coverTitleLabel.heightForWidth(textW))
        let authorY = coverH - 12 - 16
        coverAuthorLabel.frame = CGRect(x: 12, y: authorY, width: textW, height: 16)
        coverTitleLabel.frame = CGRect(x: 12, y: authorY - 4 - th, width: textW, height: th)

        let pctW = pctLabel.naturalWidth + 12
        pctBg.frame = CGRect(x: innerW - pctW, y: 0, width: pctW, height: 22)
        pctLabel.frame = pctBg.frame

        selectBadge.frame = CGRect(x: 8, y: 8, width: 22, height: 22)
        selectCheck.frame = CGRect(x: 0, y: 3, width: 22, height: 16)

        coverBottomRule.frame = CGRect(x: 1, y: 1 + coverH - 1, width: innerW, height: 1)

        let trackY = 1 + coverH
        progressTrack.frame = CGRect(x: 1, y: trackY, width: innerW, height: 3)
        progressFill.frame = CGRect(x: 1, y: trackY, width: (innerW * CGFloat(pct) / 100).rounded(), height: 3)

        let metaY = trackY + 3 + 10
        nameLabel.frame = CGRect(x: 11, y: metaY, width: innerW - 20, height: 18)

        let footY = metaY + 18 + 4
        pip.frame = CGRect(x: 11, y: footY + 4, width: 8, height: 8)
        let szW = sizeLabel.naturalWidth + 2
        sizeLabel.frame = CGRect(x: bounds.width - 11 - szW, y: footY, width: szW, height: 16)
        stateLabel.frame = CGRect(x: 25, y: footY, width: max(0, bounds.width - 25 - 11 - szW - 6), height: 16)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor
        if !isCached {
            pip.layer.borderColor = UIColor.muted.resolvedColor(with: traitCollection).cgColor
        }
        selectBadge.layer.borderColor = UIColor.ink.resolvedColor(with: traitCollection).cgColor
    }

    @objc private func tapped() { onTap?() }
    @objc private func longPressed(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { onLongPress?() }
    }
}
