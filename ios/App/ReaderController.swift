import UIKit
import WebKit

// Native UIKit EPUB Reader screen hosting the offline bundled @flow/epubjs WKWebView
// with toggleable top/bottom Swiss chrome bars, floating TextSelectionMenu (Copy/Search/Note/Define/4 colors),
// return-to-previous-location banner, image viewer, and full viewlet panels (Contents/Notes/Search/Type/Theme).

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
    private var webView: WKWebView!
    private var bridgeReady = false
    private var chromeVisible = true

    private var tocItems: [TocEntry] = []
    private var bookImages: [BookImageItem] = []
    private var sectionPercents: [String: Double] = [:]
    private var timeline: [TimelinePoint] = []
    private var returnCfi: String?
    private var currentChapterTitle: String = ""
    private var currentHref: String = ""
    private var activeSelection: TextSelectionInfo?
    private var imageCompletions: [String: (UIImage?) -> Void] = [:]

    // Top chrome (52pt)
    private let topSafeFill = Box(.panel)
    private let topBar = UIView()
    private let backBtn = IconButton(Icon.back, iconSize: 20, label: "Library", ruleOnRight: true)
    private let titleLabel = Label("", size: 15, weight: 600, color: .ink, lineHeight: 22)
    private let searchTopBtn = IconButton(Icon.search, iconSize: 18, label: "Search")
    private let typoTopBtn = BarTextButton("Aa", size: 14, weight: 700, showLeftRule: true, numeric: true)
    private let tocTopBtn = IconButton(Icon.toc, iconSize: 18, label: "Contents")
    private let topRule = Box(.rule)

    // Return-to-previous-location banner
    private let returnBar = UIControl()
    private let returnLabel = Label("Back to previous position", size: 13, weight: 600, color: .panel, lineHeight: 18)
    private let returnDismissBtn = BarTextButton("×", size: 16, weight: 600, showLeftRule: false)

    // Bottom chrome (3pt track + 36pt status + 48pt 5-tab strip)
    private let bottomWrap = UIView()
    private let bottomSafeFill = Box(.panel)
    private let progressTrack = Box(.rule)
    private let progressFill = Box(.ink)
    private let chapterLabel = Label("", size: 13, weight: 400, color: .muted, lineHeight: 18)
    private let pctLabel = Label("0%", size: 13, weight: 400, color: .muted, lineHeight: 18, numeric: true)
    private let statusRule = Box(.rule)
    private var toolButtons: [BarTextButton] = []

    // Floating square selection menu
    private let selectionMenu = SelectionPopoverView()

    // Fixture static reader preview (only when launched with -fixture -state reader for pixel comparison)
    private var fixtureReaderView: FixtureReaderPreview?
    private let stateProbe = UIView()

    init(book: BookRecord) {
        self.book = book
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .panel

        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(EpubSchemeHandler(store: AppModel.shared.store), forURLScheme: EpubSchemeHandler.scheme)
        cfg.userContentController.add(self, name: "flow")
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .panel
        webView.scrollView.isScrollEnabled = false
        view.addSubview(webView)

        if Flags.fixture && Flags.forcedState == .reader {
            let preview = FixtureReaderPreview()
            view.addSubview(preview)
            fixtureReaderView = preview
            webView.isHidden = true
        }

        view.addSubview(topSafeFill)

        // Top bar
        topBar.backgroundColor = .panel
        titleLabel.text = book.displayTitle
        topBar.addSubview(backBtn)
        topBar.addSubview(titleLabel)
        topBar.addSubview(searchTopBtn)
        topBar.addSubview(typoTopBtn)
        topBar.addSubview(tocTopBtn)
        topBar.addSubview(topRule)
        view.addSubview(topBar)

        backBtn.onTap = { [weak self] in self?.onClose?() }
        searchTopBtn.onTap = { [weak self] in self?.openSearch() }
        typoTopBtn.onTap = { [weak self] in self?.openTypography() }
        tocTopBtn.onTap = { [weak self] in self?.openToc() }

        // Return banner
        returnBar.backgroundColor = .ink
        returnBar.isHidden = true
        returnBar.addTarget(self, action: #selector(jumpToReturnLocation), for: .touchUpInside)
        returnDismissBtn.filled = true
        returnDismissBtn.onTap = { [weak self] in
            self?.returnCfi = nil
            self?.returnBar.isHidden = true
        }
        returnBar.addSubview(returnLabel)
        returnBar.addSubview(returnDismissBtn)
        view.addSubview(returnBar)

        // Bottom chrome
        bottomWrap.backgroundColor = .panel
        bottomWrap.addSubview(progressTrack)
        bottomWrap.addSubview(progressFill)
        bottomWrap.addSubview(chapterLabel)
        pctLabel.rightAligned = true
        bottomWrap.addSubview(pctLabel)
        bottomWrap.addSubview(statusRule)

        let toolNames = ["Contents", "Notes", "Search", "Type", "Theme"]
        for (idx, name) in toolNames.enumerated() {
            let btn = BarTextButton(name, size: 13, weight: 600, showLeftRule: idx > 0)
            btn.onTap = { [weak self] in self?.handleToolTap(idx) }
            toolButtons.append(btn)
            bottomWrap.addSubview(btn)
        }
        view.addSubview(bottomWrap)
        view.addSubview(bottomSafeFill)

        // Selection popover
        selectionMenu.isHidden = true
        selectionMenu.onCopy = { [weak self] in self?.copySelection() }
        selectionMenu.onSearch = { [weak self] in self?.searchSelection() }
        selectionMenu.onNote = { [weak self] in self?.openNoteEditorForSelection() }
        selectionMenu.onDefine = { [weak self] in self?.toggleDefineSelection() }
        selectionMenu.onColor = { [weak self] color in self?.highlightSelection(color: color) }
        view.addSubview(selectionMenu)

        updateProgressViews(chapter: book.annotations.first?.spine.title ?? "Book IV", percent: book.progressPercent)

        stateProbe.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        stateProbe.isAccessibilityElement = true
        stateProbe.accessibilityIdentifier = "reader-state"
        stateProbe.accessibilityLabel = "loading"
        view.addSubview(stateProbe)

        NotificationCenter.default.addObserver(self, selector: #selector(modelDidChange), name: .flowModelDidChange, object: nil)

        if fixtureReaderView == nil {
            webView.load(URLRequest(url: URL(string: "\(EpubSchemeHandler.scheme)://app/reader.html")!))
        }
    }

    deinit {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "flow")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutAll(in: view.bounds.size)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.layoutAll(in: size)
        }, completion: { _ in
            self.evalJS("window.FlowBridge && window.FlowBridge.resize();")
        })
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if bridgeReady { pushTypographyAndThemeToWeb() }
    }

    private func layoutAll(in size: CGSize) {
        let safe = view.safeAreaInsets
        let x0 = safe.left
        let w = size.width - safe.left - safe.right

        topSafeFill.frame = CGRect(x: 0, y: 0, width: size.width, height: safe.top)
        topSafeFill.isHidden = !chromeVisible
        topBar.isHidden = !chromeVisible
        bottomWrap.isHidden = !chromeVisible
        bottomSafeFill.isHidden = !chromeVisible

        let topY = safe.top
        topBar.frame = CGRect(x: 0, y: topY, width: size.width, height: 52)
        let btnW: CGFloat = 48
        backBtn.frame = CGRect(x: x0, y: 0, width: btnW, height: 51)
        tocTopBtn.frame = CGRect(x: x0 + w - btnW, y: 0, width: btnW, height: 51)
        typoTopBtn.frame = CGRect(x: x0 + w - btnW * 2, y: 0, width: btnW, height: 51)
        searchTopBtn.frame = CGRect(x: x0 + w - btnW * 3, y: 0, width: btnW, height: 51)
        titleLabel.frame = CGRect(x: x0 + btnW + 12, y: 15, width: max(0, w - btnW * 4 - 24), height: 22)
        topRule.frame = CGRect(x: 0, y: 51, width: size.width, height: 1)

        let bottomH: CGFloat = 3 + 36 + 48
        let bottomY = size.height - safe.bottom - bottomH
        bottomWrap.frame = CGRect(x: 0, y: bottomY, width: size.width, height: bottomH)
        bottomSafeFill.frame = CGRect(x: 0, y: size.height - safe.bottom, width: size.width, height: safe.bottom)

        progressTrack.frame = CGRect(x: 0, y: 0, width: size.width, height: 3)
        progressFill.frame = CGRect(x: 0, y: 0, width: (size.width * CGFloat(book.progressPercent) / 100).rounded(), height: 3)

        let pctW = pctLabel.naturalWidth + 6
        pctLabel.frame = CGRect(x: x0 + w - 16 - pctW, y: 3 + 9, width: pctW, height: 18)
        chapterLabel.frame = CGRect(x: x0 + 16, y: 3 + 9, width: max(0, w - 32 - pctW - 8), height: 18)
        statusRule.frame = CGRect(x: 0, y: 3 + 35, width: size.width, height: 1)

        var tx = x0
        for (i, btn) in toolButtons.enumerated() {
            let tw = (i == toolButtons.count - 1) ? (x0 + w - tx) : (w / CGFloat(toolButtons.count)).rounded()
            btn.frame = CGRect(x: tx, y: 3 + 36, width: tw, height: 48)
            tx += tw
        }

        let contentTop = chromeVisible ? (topY + 52) : safe.top
        let contentBottom = chromeVisible ? bottomY : (size.height - safe.bottom)
        let readerFrame = CGRect(x: x0, y: contentTop, width: w, height: max(0, contentBottom - contentTop))
        webView.frame = readerFrame
        fixtureReaderView?.frame = readerFrame

        if !returnBar.isHidden {
            returnBar.frame = CGRect(x: x0 + 16, y: contentTop + 8, width: w - 32, height: 36)
            returnDismissBtn.frame = CGRect(x: returnBar.bounds.width - 36, y: 0, width: 36, height: 36)
            returnLabel.frame = CGRect(x: 12, y: 9, width: returnBar.bounds.width - 52, height: 18)
        }

        if !selectionMenu.isHidden, let sel = activeSelection {
            let mw = min(w - 32, 300)
            let mh: CGFloat = 82
            let mx = max(x0 + 16, min(x0 + w - 16 - mw, readerFrame.minX + sel.rect.midX - mw / 2))
            let aboveY = readerFrame.minY + sel.rect.minY - mh - 10
            let belowY = readerFrame.minY + sel.rect.maxY + 10
            let my = (aboveY >= contentTop + 8) ? aboveY : min(contentBottom - mh - 8, belowY)
            selectionMenu.frame = CGRect(x: mx.rounded(), y: my.rounded(), width: mw, height: mh)
        }
    }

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
            fontSize: b?.fontSize ?? g.fontSize,
            fontWeight: b?.fontWeight ?? g.fontWeight,
            fontFamily: b?.fontFamily ?? g.fontFamily,
            lineHeight: b?.lineHeight ?? g.lineHeight,
            textAlign: b?.textAlign ?? g.textAlign,
            spread: b?.spread ?? g.spread ?? "none",
            zoom: b?.zoom ?? g.zoom
        )
    }

    private func currentThemeDict() -> [String: Any] {
        let dark = traitCollection.userInterfaceStyle == .dark
        let bgIdx = AppModel.shared.settings.theme?.background ?? 0
        switch bgIdx {
        case 1: return ["dark": false, "bg": "#f6f1e7", "fg": "#1e1a15"] // Warm paper
        case 2: return ["dark": true, "bg": "#1a1d20", "fg": "#e8eaec"]  // Dark
        case 3: return ["dark": true, "bg": "#000000", "fg": "#d8dce0"]  // OLED black
        default:
            return dark
                ? ["dark": true, "bg": "#1a1d20", "fg": "#e8eaec"]
                : ["dark": false, "bg": "#ffffff", "fg": "#14171a"]
        }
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
        var opts: [String: Any] = [
            "url": "\(EpubSchemeHandler.scheme)://book/\(book.id).epub",
            "typography": typographyDict(effectiveTypography()),
            "theme": currentThemeDict(),
            "customFonts": customFontsArray(),
            "annotations": annotationsJSON(),
            "enableSelectionMenu": AppModel.shared.settings.enableTextSelectionMenu,
        ]
        if let cfi = book.cfi, !cfi.isEmpty {
            opts["cfi"] = cfi
        }
        evalJS("window.FlowBridge && window.FlowBridge.loadBook(\(jsonString(opts)));")
    }

    func pushTypographyAndThemeToWeb() {
        let typo = jsonString(typographyDict(effectiveTypography()))
        let theme = jsonString(currentThemeDict())
        let fonts = jsonString(customFontsArray())
        let bgHex = (currentThemeDict()["bg"] as? String) ?? "#ffffff"
        view.backgroundColor = UIColor.fromHex(bgHex)
        webView.backgroundColor = UIColor.fromHex(bgHex)
        evalJS("window.FlowBridge && window.FlowBridge.applyTypography(\(typo), \(theme), \(fonts));")
    }

    private func pushAnnotationsToWeb() {
        evalJS("window.FlowBridge && window.FlowBridge.setAnnotations(\(jsonString(annotationsJSON())));")
    }

    private func evalJS(_ code: String) {
        webView.evaluateJavaScript(code, completionHandler: nil)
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
                evalJS("window.FlowBridge.prev();")
            } else if zone == "right" {
                evalJS("window.FlowBridge.next();")
            } else {
                chromeVisible.toggle()
                layoutAll(in: view.bounds.size)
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
            selectionMenu.isHidden = false
            layoutAll(in: view.bounds.size)

        case "annotationTap":
            guard let raw = body["annotation"] as? [String: Any],
                  let cfi = raw["cfi"] as? String,
                  let ann = book.annotations.first(where: { $0.cfi == cfi }) else { return }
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
        chapterLabel.text = chapter
        pctLabel.text = "\(percent)%"
        let safe = view.safeAreaInsets
        let x0 = safe.left
        let w = view.bounds.width - safe.left - safe.right
        let pctW = pctLabel.naturalWidth + 6
        pctLabel.frame = CGRect(x: x0 + w - 16 - pctW, y: 3 + 9, width: pctW, height: 18)
        chapterLabel.frame = CGRect(x: x0 + 16, y: 3 + 9, width: max(0, w - 32 - pctW - 8), height: 18)
        progressFill.frame = CGRect(x: 0, y: 0, width: (view.bounds.width * CGFloat(percent) / 100).rounded(), height: 3)
    }

    // MARK: - Selection Actions

    private func dismissSelectionMenu() {
        selectionMenu.isHidden = true
        activeSelection = nil
        evalJS("window.FlowBridge && window.FlowBridge.clearSelection();")
    }

    private func copySelection() {
        if let text = activeSelection?.text {
            UIPasteboard.general.string = text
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
        if book.definitions.contains(where: { $0.lowercased() == sel.text.lowercased() }) {
            AppModel.shared.removeDefinition(bookId: book.id, term: sel.text)
        } else {
            AppModel.shared.addDefinition(bookId: book.id, term: sel.text)
        }
        dismissSelectionMenu()
    }

    private func highlightSelection(color: AnnotationColor, notes: String? = nil) {
        guard let sel = activeSelection else { return }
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
        let alert = UIAlertController(title: "Highlight note", message: sel.text, preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Add a note"
            tf.text = sel.existingAnnotation?.notes
        }
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self] _ in
            let note = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            self?.highlightSelection(color: sel.existingAnnotation?.color ?? .yellow, notes: (note?.isEmpty == false) ? note : nil)
        })
        if sel.existingAnnotation != nil {
            alert.addAction(UIAlertAction(title: "Delete highlight", style: .destructive) { [weak self] _ in
                guard let self else { return }
                AppModel.shared.removeAnnotation(bookId: self.book.id, cfi: sel.cfi)
                self.dismissSelectionMenu()
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            self?.dismissSelectionMenu()
        })
        present(alert, animated: true)
    }

    // MARK: - Navigation & Return Banner

    private func jumpTo(target: String, selector: String? = nil, recordReturn: Bool = true) {
        if recordReturn, let prev = book.cfi, !prev.isEmpty {
            returnCfi = prev
            returnLabel.text = "Back to \(currentChapterTitle) (\(book.progressPercent)%)"
            returnBar.isHidden = false
            layoutAll(in: view.bounds.size)
        }
        let escapedTarget = target.replacingOccurrences(of: "'", with: "\\'")
        if let sel = selector {
            let escapedSel = sel.replacingOccurrences(of: "'", with: "\\'")
            evalJS("window.FlowBridge.displayFromSelector('\(escapedTarget)', '\(escapedSel)');")
        } else {
            evalJS("window.FlowBridge.display('\(escapedTarget)');")
        }
    }

    @objc private func jumpToReturnLocation() {
        guard let target = returnCfi else { return }
        returnCfi = nil
        returnBar.isHidden = true
        jumpTo(target: target, recordReturn: false)
    }

    // MARK: - Panels (Contents / Notes / Search / Typography / Theme)

    private weak var activeSearchController: SearchController?

    private func handleToolTap(_ idx: Int) {
        switch idx {
        case 0: openToc()
        case 1: openAnnotations()
        case 2: openSearch()
        case 3: openTypography()
        case 4: openTheme()
        default: break
        }
    }

    private func openToc() {
        let vc = TocController(
            bookTitle: book.displayTitle,
            toc: tocItems,
            currentHref: currentHref,
            sectionPercents: sectionPercents,
            timeline: timeline,
            images: bookImages,
            fetchImage: { [weak self] path, completion in
                self?.fetchArchiveImage(path: path, completion: completion)
            }
        )
        vc.onSelectHref = { [weak self] href in
            self?.dismiss(animated: false)
            let parts = href.split(separator: "#", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                self?.jumpTo(target: parts[0], selector: "#\(parts[1])")
            } else {
                self?.jumpTo(target: href)
            }
        }
        vc.onSelectCfi = { [weak self] cfi in
            self?.dismiss(animated: false)
            self?.jumpTo(target: cfi)
        }
        vc.onSelectImage = { [weak self] img, caption in
            self?.dismiss(animated: false) {
                self?.presentImageViewer(img, caption: caption)
            }
        }
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: false)
    }

    private func openAnnotations() {
        let vc = AnnotationsController(bookId: book.id)
        vc.onJumpToCfi = { [weak self] cfi in
            self?.dismiss(animated: false)
            self?.jumpTo(target: cfi)
        }
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: false)
    }

    private func openSearch(initialQuery: String = "") {
        let vc = SearchController(initialQuery: initialQuery)
        vc.onSearch = { [weak self] q in
            let escaped = q.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            self?.evalJS("window.FlowBridge && window.FlowBridge.search('\(escaped)');")
        }
        vc.onSelectCfi = { [weak self] cfi in
            self?.dismiss(animated: false)
            self?.jumpTo(target: cfi)
        }
        activeSearchController = vc
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: false)
    }

    private func openTypography() {
        let vc = TypographyController(bookId: book.id)
        vc.onChanged = { [weak self] in
            self?.pushTypographyAndThemeToWeb()
        }
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: false)
    }

    private func openTheme() {
        let vc = ThemeController()
        vc.onChanged = { [weak self] in
            self?.pushTypographyAndThemeToWeb()
        }
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: false)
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
        present(vc, animated: false)
    }
}

/// Square Swiss floating text selection menu matching `.sel-menu` in Web/index.html.
final class SelectionPopoverView: UIView {
    var onCopy: (() -> Void)?
    var onSearch: (() -> Void)?
    var onNote: (() -> Void)?
    var onDefine: (() -> Void)?
    var onColor: ((AnnotationColor) -> Void)?

    private let copyBtn = BarTextButton("Copy", size: 13, weight: 600, showLeftRule: false)
    private let searchBtn = BarTextButton("Search", size: 13, weight: 600, showLeftRule: true)
    private let noteBtn = BarTextButton("Note", size: 13, weight: 600, showLeftRule: true)
    private let defineBtn = BarTextButton("Define", size: 13, weight: 600, showLeftRule: true)
    private let midRule = Box(.rule)
    private var swatchBtns: [SwatchButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .panel
        layer.borderWidth = 2
        layer.borderColor = UIColor.ink.resolvedColor(with: traitCollection).cgColor

        copyBtn.onTap = { [weak self] in self?.onCopy?() }
        searchBtn.onTap = { [weak self] in self?.onSearch?() }
        noteBtn.onTap = { [weak self] in self?.onNote?() }
        defineBtn.onTap = { [weak self] in self?.onDefine?() }

        addSubview(copyBtn)
        addSubview(searchBtn)
        addSubview(noteBtn)
        addSubview(defineBtn)
        addSubview(midRule)

        for (i, color) in AnnotationColor.allCases.enumerated() {
            let btn = SwatchButton(color: color, showLeftRule: i > 0)
            btn.onTap = { [weak self] in self?.onColor?(color) }
            swatchBtns.append(btn)
            addSubview(btn)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func setDefined(_ defined: Bool) {
        defineBtn.setTitle(defined ? "Undefine" : "Define")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width - 4
        let topH: CGFloat = 39
        let botH: CGFloat = bounds.height - 4 - topH - 1
        let topBtns = [copyBtn, searchBtn, noteBtn, defineBtn]
        var x: CGFloat = 2
        for (i, b) in topBtns.enumerated() {
            let bw = (i == 3) ? (bounds.width - 2 - x) : (w / 4).rounded()
            b.frame = CGRect(x: x, y: 2, width: bw, height: topH)
            x += bw
        }
        midRule.frame = CGRect(x: 2, y: 2 + topH, width: w, height: 1)
        x = 2
        for (i, b) in swatchBtns.enumerated() {
            let bw = (i == 3) ? (bounds.width - 2 - x) : (w / 4).rounded()
            b.frame = CGRect(x: x, y: 2 + topH + 1, width: bw, height: botH)
            x += bw
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        layer.borderColor = UIColor.ink.resolvedColor(with: traitCollection).cgColor
    }
}

private final class SwatchButton: UIControl {
    private let swatch = UIView()
    private let leftRule = Box(.rule)
    var onTap: (() -> Void)?

    init(color: AnnotationColor, showLeftRule: Bool) {
        super.init(frame: .zero)
        backgroundColor = .panel
        swatch.backgroundColor = UIColor.highlightFill(color)
        swatch.layer.borderWidth = 1
        swatch.layer.borderColor = UIColor.ink.resolvedColor(with: traitCollection).cgColor
        swatch.isUserInteractionEnabled = false
        leftRule.isHidden = !showLeftRule
        addSubview(swatch)
        addSubview(leftRule)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "Highlight \(color.rawValue)"
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        swatch.frame = CGRect(x: ((bounds.width - 20) / 2).rounded(), y: ((bounds.height - 20) / 2).rounded(), width: 20, height: 20)
        leftRule.frame = CGRect(x: 0, y: 0, width: 1, height: bounds.height)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        swatch.layer.borderColor = UIColor.ink.resolvedColor(with: traitCollection).cgColor
    }

    @objc private func tapped() { onTap?() }
}

/// Fullscreen pinch-zoomable image viewer (Flow web PhotoSlider parity).
final class ImageViewerController: UIViewController, UIScrollViewDelegate {
    private let scroll = UIScrollView()
    private let imgView = UIImageView()
    private let topBar = UIView()
    private let captionLabel = Label("", size: 14, weight: 600, color: .white, lineHeight: 20)
    private let closeBtn = IconButton(Icon.close, iconSize: 18, label: "Close")

    init(image: UIImage, caption: String) {
        super.init(nibName: nil, bundle: nil)
        imgView.image = image
        captionLabel.text = caption.isEmpty ? "Image" : caption
    }

    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        scroll.delegate = self
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 4
        scroll.backgroundColor = .black
        imgView.contentMode = .scaleAspectFit
        scroll.addSubview(imgView)
        view.addSubview(scroll)

        topBar.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        closeBtn.backgroundColor = .clear
        closeBtn.iconView.tint = .white
        closeBtn.onTap = { [weak self] in self?.dismiss(animated: false) }
        topBar.addSubview(captionLabel)
        topBar.addSubview(closeBtn)
        view.addSubview(topBar)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaInsets
        topBar.frame = CGRect(x: 0, y: safe.top, width: view.bounds.width, height: 52)
        closeBtn.frame = CGRect(x: view.bounds.width - safe.right - 48, y: 0, width: 48, height: 52)
        captionLabel.frame = CGRect(x: safe.left + 16, y: 16, width: view.bounds.width - safe.left - safe.right - 72, height: 20)
        scroll.frame = view.bounds
        imgView.frame = scroll.bounds
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imgView }
}

/// Deterministic fixture preview for `-fixture -state reader` matching `#reader` in Web/index.html.
private final class FixtureReaderPreview: UIView {
    private let chLabel = Label("Book IV", size: 13, weight: 600, color: .muted, lineHeight: 18, numeric: true)
    private let p1 = UILabel()
    private let p2 = UILabel()
    private let menu = SelectionPopoverView()
    private let p3 = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .panel
        addSubview(chLabel)
        for p in [p1, p2, p3] {
            p.numberOfLines = 0
            addSubview(p)
        }
        addSubview(menu)
        configureText()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func makePara(_ text: String, highlight: (String, UIColor)? = nil) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 26
        style.maximumLineHeight = 26
        let font = UIFont(name: "Georgia", size: 16) ?? UIFont.systemFont(ofSize: 16)
        let attr = NSMutableAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: UIColor.ink,
            .paragraphStyle: style,
        ])
        if let (sub, color) = highlight, let r = text.range(of: sub) {
            attr.addAttribute(.backgroundColor, value: color, range: NSRange(r, in: text))
        }
        return attr
    }

    private func configureText() {
        p1.attributedText = makePara("Men seek retreats for themselves, houses in the country, sea-shores, and mountains; and thou too art wont to desire such things very much.")
        p2.attributedText = makePara(
            "But this is altogether a mark of the most common sort of men, for it is in thy power whenever thou shalt choose to retire into thyself. For nowhere either with more quiet or more freedom from trouble does a man retire than into his own soul.",
            highlight: ("it is in thy power whenever thou shalt choose to retire into thyself", .hlYellow)
        )
        p3.attributedText = makePara(
            "Constantly then give to thyself this retreat, and renew thyself; and let thy principles be brief and fundamental.",
            highlight: ("renew thyself", .hlBlue)
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let x: CGFloat = 20
        let w = bounds.width - 40
        var y: CGFloat = 16
        chLabel.frame = CGRect(x: x, y: y, width: w, height: 18)
        y += 18 + 10
        let h1 = ceil(p1.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height)
        p1.frame = CGRect(x: x, y: y, width: w, height: h1)
        y += h1 + 12
        let h2 = ceil(p2.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height)
        p2.frame = CGRect(x: x, y: y, width: w, height: h2)
        y += h2 + 12
        menu.frame = CGRect(x: x, y: y, width: w, height: 82)
        y += 82 + 12
        let h3 = ceil(p3.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height)
        p3.frame = CGRect(x: x, y: y, width: w, height: h3)
    }
}

private extension UIColor {
    static func fromHex(_ hex: String) -> UIColor {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard let v = UInt32(clean, radix: 16) else { return .panel }
        return UIColor(
            red: CGFloat((v >> 16) & 255) / 255,
            green: CGFloat((v >> 8) & 255) / 255,
            blue: CGFloat(v & 255) / 255,
            alpha: 1
        )
    }
}
