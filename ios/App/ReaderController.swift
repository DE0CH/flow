import UIKit
import WebKit

// Native iOS 26 Liquid Glass EPUB Reader hosting the offline bundled @flow/epubjs WKWebView
// underneath floating translucent Liquid Glass top/bottom HUD capsules, interactive UISlider scrubber,
// dark refractive text selection pill, return-to-previous-location pill, and inset Liquid Glass sheets.

struct TocEntry {
    let id: String
    let href: String
    let label: String
    let depth: Int
    var expanded: Bool
    let subitems: [TocEntry]
}

struct BookImageItem {
    let path: String
    let alt: String
    let chapter: String
}

struct TimelinePoint {
    let cfi: String
    let chapterTitle: String
    let percentage: Int
    let timestamp: Date
}

struct SearchGroup {
    let title: String
    let matches: [(cfi: String, excerpt: String)]
}

struct TextSelectionInfo {
    let text: String
    let cfi: String
    let spineIndex: Int
    let spineTitle: String
    let rect: CGRect
    var existingAnnotation: Annotation?
}

final class ReaderController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    var onClose: (() -> Void)?

    private var book: BookRecord
    private let initialCfi: String?
    private var webView: WKWebView!
    private var bridgeReady = false
    private var chromeVisible = true
    private var isScrubbing = false
    private var lastScrubbedChapter: String = ""

    private var tocItems: [TocEntry] = []
    private var bookImages: [BookImageItem] = []
    private var sectionPercents: [String: Double] = [:]
    private var timeline: [TimelinePoint] = []
    private var returnCfi: String?
    private var currentChapterTitle: String = ""
    private var currentHref: String = ""
    private var activeSelection: TextSelectionInfo?
    private var imageCompletions: [String: (UIImage?) -> Void] = [:]

    // Top floating Liquid Glass HUD
    private let topHud = UIView()
    private let backBtn = Glass.circleIconButton(systemImage: "chevron.left", accessibilityLabel: "Library", pointSize: 16, weight: .semibold)
    private let titlePill = Glass.surface(cornerRadius: 21, interactive: true)
    private let titleLabel = UILabel()
    private let chapterSubLabel = UILabel()
    private let rightGlassGroup = Glass.container()
    private let searchTopBtn = Glass.circleIconButton(systemImage: "magnifyingglass", accessibilityLabel: "Search", pointSize: 15, weight: .semibold)
    private let aaTopBtn = Glass.button(title: "Aa", prominent: false, cornerStyle: .capsule, pointSize: 14, weight: .bold)

    // Floating return-to-previous-location Liquid Glass pill
    private let returnPill = Glass.surface(cornerRadius: 20, interactive: true)
    private let returnBtn = UIButton(type: .system)
    private let returnDismissBtn = UIButton(type: .system)

    // Bottom floating Liquid Glass Reader Dock
    private let bottomDock = Glass.surface(cornerRadius: 28, interactive: true)
    private let scrubChapterLabel = UILabel()
    private let scrubPctLabel = UILabel()
    private let scrubber = UISlider()
    private var dockButtons: [DockActionButton] = []

    // Floating dark refractive selection popover
    private let selectionMenu = SelectionPillView()
    private weak var activeSearchController: SearchSheetController?

    // Accessibility probe for simulator UI test verification
    private let stateProbe = UIView()

    init(book: BookRecord, initialCfi: String? = nil) {
        self.book = book
        self.initialCfi = initialCfi
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyReaderBackground()

        setupWebView()
        setupTopHUD()
        setupReturnPill()
        setupBottomDock()
        setupSelectionMenu()
        setupProbe()

        updateProgressViews(
            chapter: book.annotations.first?.spine.title ?? book.displayTitle,
            percent: book.progressPercent
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(modelDidChange),
            name: .flowModelDidChange,
            object: nil
        )

        webView.load(URLRequest(url: URL(string: "\(EpubSchemeHandler.scheme)://app/reader.html")!))
    }

    deinit {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "flow")
    }

    override var prefersStatusBarHidden: Bool {
        !chromeVisible
    }

    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation {
        .fade
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        guard isViewLoaded else { return }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.evalJS("window.FlowBridge && window.FlowBridge.resize();")
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if bridgeReady { pushTypographyAndThemeToWeb() }
    }

    // MARK: - View Setup

    private func setupWebView() {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(EpubSchemeHandler(store: AppModel.shared.store), forURLScheme: EpubSchemeHandler.scheme)
        cfg.userContentController.add(self, name: "flow")
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        view.addSubview(webView)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            webView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
        ])
    }

    private func setupTopHUD() {
        topHud.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topHud)

        backBtn.translatesAutoresizingMaskIntoConstraints = false
        backBtn.accessibilityIdentifier = "reader-back-btn"
        backBtn.addAction(UIAction { [weak self] _ in
            self?.onClose?()
        }, for: .touchUpInside)
        topHud.addSubview(backBtn)

        // Centered floating glass title capsule (tap to open Contents)
        titlePill.translatesAutoresizingMaskIntoConstraints = false
        titlePill.accessibilityIdentifier = "reader-title-pill"
        let titleTap = UITapGestureRecognizer(target: self, action: #selector(openContentsFromTitle))
        titlePill.addGestureRecognizer(titleTap)
        topHud.addSubview(titlePill)

        let titleStack = UIStackView(arrangedSubviews: [titleLabel, chapterSubLabel])
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.axis = .vertical
        titleStack.alignment = .center
        titleStack.spacing = 1
        titleLabel.text = book.displayTitle
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chapterSubLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        chapterSubLabel.textColor = .secondaryLabel
        chapterSubLabel.lineBreakMode = .byTruncatingTail
        chapterSubLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titlePill.contentView.addSubview(titleStack)

        // Grouped right Liquid Glass controls (Search + Aa)
        rightGlassGroup.translatesAutoresizingMaskIntoConstraints = false
        topHud.addSubview(rightGlassGroup)

        let rightStack = UIStackView(arrangedSubviews: [searchTopBtn, aaTopBtn])
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.axis = .horizontal
        rightStack.spacing = 8
        rightGlassGroup.contentView.addSubview(rightStack)

        searchTopBtn.accessibilityIdentifier = "reader-search-btn"
        searchTopBtn.addAction(UIAction { [weak self] _ in self?.openSearch() }, for: .touchUpInside)
        aaTopBtn.accessibilityIdentifier = "reader-aa-btn"
        aaTopBtn.accessibilityLabel = "Themes and Typography"
        aaTopBtn.addAction(UIAction { [weak self] _ in self?.openAppearance() }, for: .touchUpInside)

        NSLayoutConstraint.activate([
            topHud.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            topHud.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            topHud.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            topHud.heightAnchor.constraint(equalToConstant: 44),

            backBtn.leadingAnchor.constraint(equalTo: topHud.leadingAnchor),
            backBtn.centerYAnchor.constraint(equalTo: topHud.centerYAnchor),
            backBtn.widthAnchor.constraint(equalToConstant: 42),
            backBtn.heightAnchor.constraint(equalToConstant: 42),

            rightGlassGroup.trailingAnchor.constraint(equalTo: topHud.trailingAnchor),
            rightGlassGroup.centerYAnchor.constraint(equalTo: topHud.centerYAnchor),

            rightStack.topAnchor.constraint(equalTo: rightGlassGroup.contentView.topAnchor),
            rightStack.bottomAnchor.constraint(equalTo: rightGlassGroup.contentView.bottomAnchor),
            rightStack.leadingAnchor.constraint(equalTo: rightGlassGroup.contentView.leadingAnchor),
            rightStack.trailingAnchor.constraint(equalTo: rightGlassGroup.contentView.trailingAnchor),

            searchTopBtn.widthAnchor.constraint(equalToConstant: 42),
            searchTopBtn.heightAnchor.constraint(equalToConstant: 42),
            aaTopBtn.heightAnchor.constraint(equalToConstant: 42),
            aaTopBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 46),

            titlePill.centerYAnchor.constraint(equalTo: topHud.centerYAnchor),
            titlePill.leadingAnchor.constraint(greaterThanOrEqualTo: backBtn.trailingAnchor, constant: 10),
            titlePill.trailingAnchor.constraint(lessThanOrEqualTo: rightGlassGroup.leadingAnchor, constant: -10),
            titlePill.centerXAnchor.constraint(equalTo: topHud.centerXAnchor).withPriority(.defaultHigh),
            titlePill.heightAnchor.constraint(equalToConstant: 42),

            titleStack.leadingAnchor.constraint(equalTo: titlePill.contentView.leadingAnchor, constant: 14),
            titleStack.trailingAnchor.constraint(equalTo: titlePill.contentView.trailingAnchor, constant: -14),
            titleStack.centerYAnchor.constraint(equalTo: titlePill.contentView.centerYAnchor),
        ])
    }

    private func setupReturnPill() {
        returnPill.translatesAutoresizingMaskIntoConstraints = false
        returnPill.isHidden = true
        returnPill.alpha = 0
        view.addSubview(returnPill)

        var btnCfg = UIButton.Configuration.plain()
        btnCfg.image = UIImage(systemName: "arrow.uturn.backward", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        btnCfg.imagePadding = 6
        btnCfg.baseForegroundColor = .systemBlue
        btnCfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 6)
        returnBtn.configuration = btnCfg
        returnBtn.translatesAutoresizingMaskIntoConstraints = false
        returnBtn.addAction(UIAction { [weak self] _ in
            Haptics.light()
            self?.jumpToReturnLocation()
        }, for: .touchUpInside)

        var xCfg = UIButton.Configuration.plain()
        xCfg.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        xCfg.baseForegroundColor = .secondaryLabel
        xCfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 12)
        returnDismissBtn.configuration = xCfg
        returnDismissBtn.translatesAutoresizingMaskIntoConstraints = false
        returnDismissBtn.addAction(UIAction { [weak self] _ in
            Haptics.light()
            self?.hideReturnPill()
        }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [returnBtn, returnDismissBtn])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        returnPill.contentView.addSubview(row)

        NSLayoutConstraint.activate([
            returnPill.topAnchor.constraint(equalTo: topHud.bottomAnchor, constant: 10),
            returnPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            returnPill.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            returnPill.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),

            row.topAnchor.constraint(equalTo: returnPill.contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: returnPill.contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: returnPill.contentView.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: returnPill.contentView.trailingAnchor),
        ])
    }

    private func setupBottomDock() {
        bottomDock.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomDock)

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 6
        bottomDock.contentView.addSubview(stack)

        // Chapter + Percentage meta row
        let metaRow = UIStackView(arrangedSubviews: [scrubChapterLabel, scrubPctLabel])
        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 8

        scrubChapterLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        scrubChapterLabel.textColor = .secondaryLabel
        scrubChapterLabel.lineBreakMode = .byTruncatingTail
        scrubChapterLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        scrubPctLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        scrubPctLabel.textColor = .secondaryLabel
        scrubPctLabel.textAlignment = .right
        scrubPctLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        // Volumetric iOS 26 UISlider scrubber
        scrubber.minimumValue = 0
        scrubber.maximumValue = 100
        scrubber.isContinuous = true
        scrubber.accessibilityIdentifier = "reader-scrubber"
        scrubber.addTarget(self, action: #selector(scrubberChanged), for: .valueChanged)
        scrubber.addTarget(self, action: #selector(scrubberEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        // 4 dock action buttons
        let actionsRow = UIStackView()
        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.spacing = 4

        let specs: [(String, String, String, () -> Void)] = [
            ("Contents", "list.bullet", "reader-dock-contents", { [weak self] in self?.openContents(tab: .chapters) }),
            ("Notes", "highlighter", "reader-dock-notes", { [weak self] in self?.openContents(tab: .notes) }),
            ("Themes", "textformat.size", "reader-dock-themes", { [weak self] in self?.openAppearance() }),
            ("Search", "magnifyingglass", "reader-dock-search", { [weak self] in self?.openSearch() }),
        ]
        for (title, sym, aid, handler) in specs {
            let btn = DockActionButton(title: title, systemImage: sym)
            btn.accessibilityIdentifier = aid
            btn.addAction(UIAction { _ in
                Haptics.light()
                handler()
            }, for: .touchUpInside)
            dockButtons.append(btn)
            actionsRow.addArrangedSubview(btn)
        }

        stack.addArrangedSubview(metaRow)
        stack.addArrangedSubview(scrubber)
        stack.addArrangedSubview(actionsRow)

        NSLayoutConstraint.activate([
            bottomDock.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            bottomDock.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            bottomDock.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),

            stack.topAnchor.constraint(equalTo: bottomDock.contentView.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: bottomDock.contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: bottomDock.contentView.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: bottomDock.contentView.bottomAnchor, constant: -10),
        ])
    }

    private func setupSelectionMenu() {
        selectionMenu.isHidden = true
        selectionMenu.alpha = 0
        selectionMenu.onCopy = { [weak self] in self?.copySelection() }
        selectionMenu.onNote = { [weak self] in self?.openNoteEditorForSelection() }
        selectionMenu.onDefine = { [weak self] in self?.toggleDefineSelection() }
        selectionMenu.onSearch = { [weak self] in self?.searchSelection() }
        selectionMenu.onColor = { [weak self] color in self?.highlightSelection(color: color) }
        view.addSubview(selectionMenu)
    }

    private func setupProbe() {
        stateProbe.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        stateProbe.isAccessibilityElement = true
        stateProbe.accessibilityIdentifier = "reader-state"
        stateProbe.accessibilityLabel = "loading"
        view.addSubview(stateProbe)
    }

    // MARK: - HUD Animations

    private func setChromeVisible(_ visible: Bool, animated: Bool = true) {
        chromeVisible = visible
        let apply = {
            self.topHud.alpha = visible ? 1 : 0
            self.topHud.transform = visible ? .identity : CGAffineTransform(translationX: 0, y: -18)
            self.bottomDock.alpha = visible ? 1 : 0
            self.bottomDock.transform = visible ? .identity : CGAffineTransform(translationX: 0, y: 24)
            self.setNeedsStatusBarAppearanceUpdate()
        }
        topHud.isUserInteractionEnabled = visible
        bottomDock.isUserInteractionEnabled = visible
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2, options: [.allowUserInteraction]) {
                apply()
            }
        } else {
            apply()
        }
    }

    // MARK: - Scrubber

    @objc private func scrubberChanged() {
        isScrubbing = true
        let pct = Int(scrubber.value.rounded())
        scrubPctLabel.text = "\(pct)%"
        let frac = Double(scrubber.value) / 100.0
        if let match = nearestSection(for: frac) {
            let label = tocLabel(forHref: match.href) ?? currentChapterTitle
            scrubChapterLabel.text = label
            if label != lastScrubbedChapter {
                lastScrubbedChapter = label
                Haptics.selection()
            }
        }
    }

    @objc private func scrubberEnded() {
        defer { isScrubbing = false }
        let frac = Double(scrubber.value) / 100.0
        if let match = nearestSection(for: frac) {
            Haptics.light()
            jumpTo(target: match.href)
        }
    }

    private func nearestSection(for frac: Double) -> (href: String, pct: Double)? {
        let sorted = sectionPercents.sorted { $0.value < $1.value }
        guard !sorted.isEmpty else { return nil }
        var chosen = sorted[0]
        for entry in sorted {
            if entry.value <= frac + 0.005 {
                chosen = entry
            } else {
                break
            }
        }
        return (chosen.key, chosen.value)
    }

    private func tocLabel(forHref href: String) -> String? {
        func search(_ items: [TocEntry]) -> String? {
            for item in items {
                let base = item.href.split(separator: "#").first.map(String.init) ?? item.href
                if !base.isEmpty && (href.hasSuffix(base) || base.hasSuffix(href)) {
                    return item.label
                }
                if let nested = search(item.subitems) { return nested }
            }
            return nil
        }
        return search(tocItems)
    }

    // MARK: - Model Updates

    @objc private func modelDidChange() {
        if let updated = AppModel.shared.books.first(where: { $0.id == book.id }) {
            let annsChanged = updated.annotations != book.annotations
            let typoChanged = updated.configuration != book.configuration
            book = updated
            if bridgeReady && annsChanged { pushAnnotationsToWeb() }
            if bridgeReady && typoChanged { pushTypographyAndThemeToWeb() }
        }
    }

    // MARK: - WKWebView Bridge

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        bridgeReady = true
        loadCurrentBookInWeb()
    }

    private func effectiveTypography() -> TypographyConfiguration {
        let g = AppModel.shared.settings.typography
        let b = book.configuration?.typography
        return TypographyConfiguration(
            fontSize: b?.fontSize ?? g.fontSize ?? "18px",
            fontWeight: b?.fontWeight ?? g.fontWeight,
            fontFamily: b?.fontFamily ?? g.fontFamily ?? "Georgia",
            lineHeight: b?.lineHeight ?? g.lineHeight ?? 1.6,
            textAlign: b?.textAlign ?? g.textAlign,
            spread: b?.spread ?? g.spread ?? "none",
            zoom: b?.zoom ?? g.zoom
        )
    }

    private func currentThemeDict() -> [String: Any] {
        let idx = AppModel.shared.settings.theme?.background ?? 0
        let theme = ReaderTheme(rawValue: idx) ?? .light
        return theme.resolved(for: traitCollection)
    }

    private func applyReaderBackground() {
        let bgHex = (currentThemeDict()["bg"] as? String) ?? "#fcfbf8"
        let bg = UIColor.fromHex(bgHex)
        view.backgroundColor = bg
        webView?.backgroundColor = bg
    }

    private func customFontsArray() -> [[String: String]] {
        AppModel.shared.store.listCustomFonts().map { url in
            let family = url.deletingPathExtension().lastPathComponent
            let encoded = url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.lastPathComponent
            return ["family": family, "url": "\(EpubSchemeHandler.scheme)://font/\(encoded)"]
        }
    }

    private func jsonString(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let str = String(data: data, encoding: .utf8) else { return "{}" }
        return str
    }

    private func annotationsJSON() -> [[String: Any]] {
        book.annotations.map { a in
            var d: [String: Any] = [
                "id": a.id,
                "bookId": a.bookId,
                "cfi": a.cfi,
                "color": a.color.rawValue,
                "type": a.type.rawValue,
                "text": a.text,
            ]
            if let notes = a.notes { d["notes"] = notes }
            return d
        }
    }

    private func typographyDict(_ t: TypographyConfiguration) -> [String: Any] {
        var d: [String: Any] = [:]
        if let v = t.fontSize { d["fontSize"] = v }
        if let v = t.fontWeight { d["fontWeight"] = v }
        if let v = t.fontFamily, !v.isEmpty { d["fontFamily"] = v }
        if let v = t.lineHeight { d["lineHeight"] = v }
        if let v = t.textAlign { d["textAlign"] = v }
        if let v = t.spread { d["spread"] = v }
        if let v = t.zoom { d["zoom"] = v }
        return d
    }

    private func loadCurrentBookInWeb() {
        applyReaderBackground()
        var opts: [String: Any] = [
            "url": "\(EpubSchemeHandler.scheme)://book/\(book.id).epub",
            "typography": typographyDict(effectiveTypography()),
            "theme": currentThemeDict(),
            "customFonts": customFontsArray(),
            "annotations": annotationsJSON(),
            "enableSelectionMenu": AppModel.shared.settings.enableTextSelectionMenu,
        ]
        if let cfi = initialCfi ?? book.cfi, !cfi.isEmpty {
            opts["cfi"] = cfi
        }
        evalJS("window.FlowBridge && window.FlowBridge.loadBook(\(jsonString(opts)));")
    }

    func pushTypographyAndThemeToWeb() {
        applyReaderBackground()
        let typo = jsonString(typographyDict(effectiveTypography()))
        let theme = jsonString(currentThemeDict())
        let fonts = jsonString(customFontsArray())
        evalJS("window.FlowBridge && window.FlowBridge.applyTypography(\(typo), \(theme), \(fonts));")
    }

    private func pushAnnotationsToWeb() {
        evalJS("window.FlowBridge && window.FlowBridge.setAnnotations(\(jsonString(annotationsJSON())));")
    }

    private func evalJS(_ code: String) {
        webView?.evaluateJavaScript(code, completionHandler: nil)
    }

    // MARK: - JS -> Swift Messages

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        switch type {
        case "ready":
            if let rawToc = body["toc"] as? [[String: Any]] {
                tocItems = parseToc(rawToc)
            }

        case "sectionsLoaded":
            if let rawImgs = body["images"] as? [[String: Any]] {
                bookImages = rawImgs.compactMap { d in
                    guard let p = d["path"] as? String else { return nil }
                    return BookImageItem(path: p, alt: (d["alt"] as? String) ?? "", chapter: (d["chapter"] as? String) ?? "")
                }
            }
            if let percents = body["sectionPercents"] as? [String: Double] {
                sectionPercents = percents
            }

        case "relocated":
            guard let cfi = body["cfi"] as? String else { return }
            let pct = (body["percentage"] as? Double) ?? book.percentage ?? 0
            let chapter = (body["chapterTitle"] as? String) ?? ""
            currentChapterTitle = chapter.isEmpty ? book.displayTitle : chapter
            currentHref = (body["href"] as? String) ?? ""
            let pctInt = max(0, min(100, Int((pct * 100).rounded())))

            updateProgressViews(chapter: currentChapterTitle, percent: pctInt)
            AppModel.shared.updatePosition(bookId: book.id, cfi: cfi, percentage: pct)

            if timeline.first?.cfi != cfi {
                timeline.insert(TimelinePoint(cfi: cfi, chapterTitle: currentChapterTitle, percentage: pctInt, timestamp: Date()), at: 0)
                if timeline.count > 40 { timeline.removeLast() }
            }
            stateProbe.accessibilityLabel = "ready"
            stateProbe.accessibilityValue = "\(currentChapterTitle)|\(cfi)"

        case "error":
            let msg = (body["message"] as? String) ?? "unknown"
            stateProbe.accessibilityLabel = "error: \(msg)"

        case "tap":
            if !selectionMenu.isHidden {
                dismissSelectionMenu()
                return
            }
            let zone = (body["zone"] as? String) ?? "center"
            if zone == "left" {
                Haptics.light()
                evalJS("window.FlowBridge.prev();")
            } else if zone == "right" {
                Haptics.light()
                evalJS("window.FlowBridge.next();")
            } else {
                Haptics.light()
                setChromeVisible(!chromeVisible)
            }

        case "selection":
            guard let text = body["text"] as? String,
                  let cfi = body["cfi"] as? String else { return }
            let r = (body["rect"] as? [String: Any]) ?? [:]
            let rect = CGRect(
                x: (r["x"] as? Double) ?? 40,
                y: (r["y"] as? Double) ?? 120,
                width: (r["width"] as? Double) ?? 100,
                height: (r["height"] as? Double) ?? 24
            )
            let existing = book.annotations.first(where: { $0.cfi == cfi })
            let isDef = book.definitions.contains(where: { $0.lowercased() == text.lowercased() })
            activeSelection = TextSelectionInfo(
                text: text,
                cfi: cfi,
                spineIndex: (body["spineIndex"] as? Int) ?? 0,
                spineTitle: (body["spineTitle"] as? String) ?? currentChapterTitle,
                rect: rect,
                existingAnnotation: existing
            )
            selectionMenu.setDefined(isDef)
            presentSelectionMenu(near: rect)

        case "annotationTap":
            guard let raw = body["annotation"] as? [String: Any],
                  let cfi = raw["cfi"] as? String,
                  let ann = book.annotations.first(where: { $0.cfi == cfi }) else { return }
            Haptics.light()
            let r = (body["rect"] as? [String: Any]) ?? [:]
            let rect = CGRect(
                x: (r["x"] as? Double) ?? 40,
                y: (r["y"] as? Double) ?? 120,
                width: (r["width"] as? Double) ?? 100,
                height: (r["height"] as? Double) ?? 24
            )
            activeSelection = TextSelectionInfo(
                text: ann.text,
                cfi: ann.cfi,
                spineIndex: ann.spine.index,
                spineTitle: ann.spine.title,
                rect: rect,
                existingAnnotation: ann
            )
            openNoteEditorForSelection()

        case "imageTap":
            let src = (body["src"] as? String) ?? ""
            let alt = (body["alt"] as? String) ?? ""
            if let dataIdx = src.range(of: "base64,"),
               let data = Data(base64Encoded: String(src[dataIdx.upperBound...])),
               let img = UIImage(data: data) {
                presentImageViewer(img, caption: alt)
            }

        case "archiveImage":
            guard let reqId = body["requestId"] as? String,
                  let cb = imageCompletions.removeValue(forKey: reqId) else { return }
            let img = (body["base64"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap { UIImage(data: $0) }
            cb(img)

        case "searchResults":
            let groups = ((body["groups"] as? [[String: Any]]) ?? []).map { g -> SearchGroup in
                let title = (g["title"] as? String) ?? ""
                let matches = ((g["matches"] as? [[String: Any]]) ?? []).compactMap { m -> (String, String)? in
                    guard let cfi = m["cfi"] as? String, let ex = m["excerpt"] as? String else { return nil }
                    return (cfi, ex)
                }
                return SearchGroup(title: title, matches: matches)
            }
            activeSearchController?.updateResults(groups)

        default:
            break
        }
    }

    private func parseToc(_ items: [[String: Any]]) -> [TocEntry] {
        items.map { d in
            let sub = (d["subitems"] as? [[String: Any]]) ?? []
            return TocEntry(
                id: (d["id"] as? String) ?? UUID().uuidString,
                href: (d["href"] as? String) ?? "",
                label: (d["label"] as? String) ?? "",
                depth: (d["depth"] as? Int) ?? 0,
                expanded: true,
                subitems: parseToc(sub)
            )
        }
    }

    private func updateProgressViews(chapter: String, percent: Int) {
        chapterSubLabel.text = chapter
        if !isScrubbing {
            scrubChapterLabel.text = chapter
            scrubPctLabel.text = "\(percent)%"
            scrubber.value = Float(percent)
        }
    }

    // MARK: - Floating Selection Pill

    private func presentSelectionMenu(near rect: CGRect) {
        let mw = min(view.bounds.width - 32, 290)
        let mh: CGFloat = 94
        let webFrame = webView.frame
        let safe = view.safeAreaInsets
        let mx = max(safe.left + 16, min(view.bounds.width - safe.right - 16 - mw, webFrame.minX + rect.midX - mw / 2))
        let aboveY = webFrame.minY + rect.minY - mh - 12
        let belowY = webFrame.minY + rect.maxY + 12
        let minTop = safe.top + 60
        let maxBottom = view.bounds.height - safe.bottom - 140 - mh
        let my = (aboveY >= minTop) ? aboveY : min(maxBottom, belowY)

        selectionMenu.frame = CGRect(x: mx.rounded(), y: my.rounded(), width: mw, height: mh)
        selectionMenu.isHidden = false
        selectionMenu.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4) {
            self.selectionMenu.alpha = 1
            self.selectionMenu.transform = .identity
        }
    }

    private func dismissSelectionMenu() {
        activeSelection = nil
        evalJS("window.FlowBridge && window.FlowBridge.clearSelection();")
        UIView.animate(withDuration: 0.14, animations: {
            self.selectionMenu.alpha = 0
        }, completion: { _ in
            self.selectionMenu.isHidden = true
        })
    }

    private func copySelection() {
        if let text = activeSelection?.text {
            UIPasteboard.general.string = text
            Haptics.success()
        }
        dismissSelectionMenu()
    }

    private func searchSelection() {
        let query = activeSelection?.text ?? ""
        dismissSelectionMenu()
        openSearch(initialQuery: query)
    }

    private func toggleDefineSelection() {
        guard let sel = activeSelection else { return }
        Haptics.success()
        if book.definitions.contains(where: { $0.lowercased() == sel.text.lowercased() }) {
            AppModel.shared.removeDefinition(bookId: book.id, term: sel.text)
        } else {
            AppModel.shared.addDefinition(bookId: book.id, term: sel.text)
        }
        dismissSelectionMenu()
    }

    private func highlightSelection(color: AnnotationColor, notes: String? = nil) {
        guard let sel = activeSelection else { return }
        Haptics.success()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let ann = Annotation(
            id: sel.existingAnnotation?.id ?? UUID().uuidString.lowercased(),
            bookId: book.id,
            cfi: sel.cfi,
            spine: AnnotationSpine(index: sel.spineIndex, title: sel.spineTitle.isEmpty ? currentChapterTitle : sel.spineTitle),
            createAt: sel.existingAnnotation?.createAt ?? now,
            updatedAt: now,
            type: .highlight,
            color: color,
            notes: notes ?? sel.existingAnnotation?.notes,
            text: sel.text
        )
        AppModel.shared.putAnnotation(bookId: book.id, annotation: ann)
        dismissSelectionMenu()
    }

    private func openNoteEditorForSelection() {
        guard let sel = activeSelection else { return }
        let alert = UIAlertController(title: "Highlight Note", message: sel.text, preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Add a note"
            tf.text = sel.existingAnnotation?.notes
        }
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self] _ in
            let note = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            self?.highlightSelection(color: sel.existingAnnotation?.color ?? .yellow, notes: (note?.isEmpty == false) ? note : nil)
        })
        if sel.existingAnnotation != nil {
            alert.addAction(UIAlertAction(title: "Delete Highlight", style: .destructive) { [weak self] _ in
                guard let self else { return }
                Haptics.medium()
                AppModel.shared.removeAnnotation(bookId: self.book.id, cfi: sel.cfi)
                self.dismissSelectionMenu()
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            self?.dismissSelectionMenu()
        })
        present(alert, animated: true)
    }

    // MARK: - Navigation & Return Pill

    private func jumpTo(target: String, selector: String? = nil, recordReturn: Bool = true) {
        if recordReturn, let prev = book.cfi, !prev.isEmpty {
            returnCfi = prev
            var cfg = returnBtn.configuration ?? .plain()
            cfg.title = "Back to \(currentChapterTitle) (\(book.progressPercent)%)"
            returnBtn.configuration = cfg
            returnPill.isHidden = false
            UIView.animate(withDuration: 0.22) { self.returnPill.alpha = 1 }
        }
        let escapedTarget = target.replacingOccurrences(of: "'", with: "\\'")
        if let sel = selector {
            let escapedSel = sel.replacingOccurrences(of: "'", with: "\\'")
            evalJS("window.FlowBridge.displayFromSelector('\(escapedTarget)', '\(escapedSel)');")
        } else {
            evalJS("window.FlowBridge.display('\(escapedTarget)');")
        }
    }

    private func jumpToReturnLocation() {
        guard let target = returnCfi else { return }
        hideReturnPill()
        jumpTo(target: target, recordReturn: false)
    }

    private func hideReturnPill() {
        returnCfi = nil
        UIView.animate(withDuration: 0.16, animations: { self.returnPill.alpha = 0 }) { _ in
            self.returnPill.isHidden = true
        }
    }

    // MARK: - Native iOS 26 Sheets

    @objc private func openContentsFromTitle() {
        Haptics.light()
        openContents(tab: .chapters)
    }

    private func openContents(tab: ContentsSheetController.Tab) {
        let vc = ContentsSheetController(
            bookId: book.id,
            bookTitle: book.displayTitle,
            toc: tocItems,
            currentHref: currentHref,
            sectionPercents: sectionPercents,
            timeline: timeline,
            images: bookImages,
            initialTab: tab,
            fetchImage: { [weak self] path, completion in
                self?.fetchArchiveImage(path: path, completion: completion)
            }
        )
        vc.onSelectHref = { [weak self] href in
            self?.dismiss(animated: true)
            let parts = href.split(separator: "#", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                self?.jumpTo(target: parts[0], selector: "#\(parts[1])")
            } else {
                self?.jumpTo(target: href)
            }
        }
        vc.onSelectCfi = { [weak self] cfi in
            self?.dismiss(animated: true)
            self?.jumpTo(target: cfi)
        }
        vc.onSelectImage = { [weak self] img, caption in
            self?.dismiss(animated: true) {
                self?.presentImageViewer(img, caption: caption)
            }
        }
        presentSheet(vc, detents: [.medium(), .large()], undimmedMedium: false)
    }

    private func openAppearance() {
        let vc = AppearanceSheetController(bookId: book.id)
        vc.onChanged = { [weak self] in
            self?.pushTypographyAndThemeToWeb()
        }
        presentSheet(vc, detents: [.medium(), .large()], undimmedMedium: true)
    }

    private func openSearch(initialQuery: String = "") {
        let vc = SearchSheetController(initialQuery: initialQuery)
        vc.onSearch = { [weak self] q in
            let escaped = q.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            self?.evalJS("window.FlowBridge && window.FlowBridge.search('\(escaped)');")
        }
        vc.onSelectCfi = { [weak self] cfi in
            self?.dismiss(animated: true)
            self?.jumpTo(target: cfi)
        }
        activeSearchController = vc
        presentSheet(vc, detents: [.medium(), .large()], undimmedMedium: false)
    }

    private func presentSheet(
        _ vc: UIViewController,
        detents: [UISheetPresentationController.Detent],
        undimmedMedium: Bool
    ) {
        vc.modalPresentationStyle = .pageSheet
        if let sheet = vc.sheetPresentationController {
            sheet.detents = detents
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 32
            if undimmedMedium {
                sheet.largestUndimmedDetentIdentifier = .medium
            }
        }
        present(vc, animated: true)
    }

    private func fetchArchiveImage(path: String, completion: @escaping (UIImage?) -> Void) {
        let reqId = UUID().uuidString
        imageCompletions[reqId] = completion
        let escaped = path.replacingOccurrences(of: "'", with: "\\'")
        evalJS("window.FlowBridge && window.FlowBridge.getArchiveImage('\(escaped)', '\(reqId)');")
    }

    private func presentImageViewer(_ image: UIImage, caption: String) {
        let vc = ImageViewerController(image: image, caption: caption)
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: true)
    }
}

// MARK: - Bottom Dock Action Button (SF Symbol + label with tactile bounce)

private final class DockActionButton: UIControl {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()

    init(title: String, systemImage: String) {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 2
        stack.isUserInteractionEnabled = false
        addSubview(stack)

        iconView.image = UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        iconView.tintColor = .label
        iconView.contentMode = .scaleAspectFit

        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        titleLabel.textColor = .label

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
                self.alpha = self.isHighlighted ? 0.65 : 1.0
            }
        }
    }
}

// MARK: - Floating Dark Refractive Text Selection Capsule

final class SelectionPillView: UIView {
    var onCopy: (() -> Void)?
    var onNote: (() -> Void)?
    var onDefine: (() -> Void)?
    var onSearch: (() -> Void)?
    var onColor: ((AnnotationColor) -> Void)?

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterialDark))
    private let defineBtn = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.34
        layer.shadowRadius = 20
        layer.shadowOffset = CGSize(width: 0, height: 10)

        blurView.translatesAutoresizingMaskIntoConstraints = false
        blurView.layer.cornerRadius = 24
        blurView.layer.cornerCurve = .continuous
        blurView.clipsToBounds = true
        blurView.layer.borderWidth = 0.75
        blurView.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        addSubview(blurView)

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 8
        blurView.contentView.addSubview(stack)

        let actionsRow = UIStackView()
        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.spacing = 2

        let copyBtn = makeActionButton("Copy") { [weak self] in self?.onCopy?() }
        let noteBtn = makeActionButton("Note") { [weak self] in self?.onNote?() }
        configureActionButton(defineBtn, title: "Define") { [weak self] in self?.onDefine?() }
        let searchBtn = makeActionButton("Search") { [weak self] in self?.onSearch?() }

        actionsRow.addArrangedSubview(copyBtn)
        actionsRow.addArrangedSubview(noteBtn)
        actionsRow.addArrangedSubview(defineBtn)
        actionsRow.addArrangedSubview(searchBtn)

        let sep = UIView()
        sep.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.heightAnchor.constraint(equalToConstant: 0.5).isActive = true

        let swatchesRow = UIStackView()
        swatchesRow.axis = .horizontal
        swatchesRow.distribution = .equalCentering
        swatchesRow.alignment = .center
        swatchesRow.isLayoutMarginsRelativeArrangement = true
        swatchesRow.layoutMargins = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)

        for color in AnnotationColor.allCases {
            let dot = SwatchDotButton(color: color)
            dot.addAction(UIAction { [weak self] _ in
                Haptics.light()
                self?.onColor?(color)
            }, for: .touchUpInside)
            swatchesRow.addArrangedSubview(dot)
        }

        stack.addArrangedSubview(actionsRow)
        stack.addArrangedSubview(sep)
        stack.addArrangedSubview(swatchesRow)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.topAnchor.constraint(equalTo: blurView.contentView.topAnchor, constant: 9),
            stack.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setDefined(_ defined: Bool) {
        var cfg = defineBtn.configuration ?? .plain()
        cfg.title = defined ? "Undefine" : "Define"
        defineBtn.configuration = cfg
    }

    private func makeActionButton(_ title: String, action: @escaping () -> Void) -> UIButton {
        let btn = UIButton(type: .system)
        configureActionButton(btn, title: title, action: action)
        return btn
    }

    private func configureActionButton(_ btn: UIButton, title: String, action: @escaping () -> Void) {
        var cfg = UIButton.Configuration.plain()
        var attr = AttributedString(title)
        attr.font = .systemFont(ofSize: 12.5, weight: .semibold)
        cfg.attributedTitle = attr
        cfg.baseForegroundColor = .white
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
        btn.configuration = cfg
        btn.addAction(UIAction { _ in
            Haptics.light()
            action()
        }, for: .touchUpInside)
    }
}

private final class SwatchDotButton: UIControl {
    init(color: AnnotationColor) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 26).isActive = true
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        backgroundColor = color.uiColor
        layer.cornerRadius = 13
        layer.borderWidth = 2
        layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        accessibilityLabel = "Highlight \(color.rawValue)"
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.82, y: 0.82) : .identity
            }
        }
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
