import UIKit
import UniformTypeIdentifiers

// Full Flow web-parity native UIKit panels drawn to Web/index.html:
//   - TocController (Chapters + Timeline + Images)
//   - AnnotationsController (Definitions + Chapter-grouped Highlights + Copy Markdown)
//   - SearchController (In-book Search + chapter-grouped highlighted excerpts)
//   - TypographyController (This book vs Global + Page view + Font picker + Add font + Size/Weight/LineHeight/Align/Zoom)
//   - ThemeController (Color scheme + Paper background presets + Selection menu toggle)
//   - SettingsController (Account, Offline storage, Appearance, Language, Selection menu, Custom fonts, ZIP Backup)

// MARK: - Shared Panel Chrome Helpers

private func makePanelHeader(
    title: String,
    leftBack: Bool = false,
    actionTitle: String? = nil,
    showClose: Bool = true
) -> (bar: UIView, back: IconButton?, title: Label, action: BarTextButton?, close: IconButton?, rule: Box) {
    let bar = UIView()
    bar.backgroundColor = .panel
    let backBtn = leftBack ? IconButton(Icon.back, iconSize: 20, label: "Back", ruleOnRight: true) : nil
    let titleLbl = Label(title, size: 15, weight: 600, color: .ink, lineHeight: 22)
    let actionBtn = actionTitle.map { BarTextButton($0, size: 13, weight: 600, showLeftRule: true) }
    let closeBtn = showClose ? IconButton(Icon.close, iconSize: 18, label: "Close") : nil
    let rule = Box(.rule)
    if let backBtn { bar.addSubview(backBtn) }
    bar.addSubview(titleLbl)
    if let actionBtn { bar.addSubview(actionBtn) }
    if let closeBtn { bar.addSubview(closeBtn) }
    bar.addSubview(rule)
    return (bar, backBtn, titleLbl, actionBtn, closeBtn, rule)
}

private func layoutPanelHeader(
    bar: UIView,
    back: IconButton?,
    title: Label,
    action: BarTextButton?,
    close: IconButton?,
    rule: Box,
    safe: UIEdgeInsets,
    size: CGSize
) {
    let x0 = safe.left
    let w = size.width - safe.left - safe.right
    bar.frame = CGRect(x: 0, y: safe.top, width: size.width, height: 52)
    var leftEdge = x0 + 12
    if let back {
        back.frame = CGRect(x: x0, y: 0, width: 48, height: 51)
        leftEdge = x0 + 48 + 12
    }
    var rightEdge = x0 + w
    if let close {
        close.frame = CGRect(x: rightEdge - 48, y: 0, width: 48, height: 51)
        rightEdge -= 48
    }
    if let action {
        let aw = action.naturalWidth
        action.frame = CGRect(x: rightEdge - aw, y: 0, width: aw, height: 51)
        rightEdge -= aw
    }
    title.frame = CGRect(x: leftEdge, y: 15, width: max(0, rightEdge - leftEdge - 8), height: 22)
    rule.frame = CGRect(x: 0, y: 51, width: size.width, height: 1)
}

private final class SubTabBar: UIView {
    private var btns: [BarTextButton] = []
    private let indicator = Box(.ink)
    private let bottomRule = Box(.rule)
    var selectedIndex: Int = 0 { didSet { updateSelection() } }
    var onSelect: ((Int) -> Void)?

    init(items: [String], selected: Int = 0) {
        self.selectedIndex = selected
        super.init(frame: .zero)
        backgroundColor = .panel
        for (i, title) in items.enumerated() {
            let b = BarTextButton(title, size: 14, weight: 600, showLeftRule: i > 0)
            b.onTap = { [weak self] in
                guard let self else { return }
                self.selectedIndex = i
                self.onSelect?(i)
            }
            btns.append(b)
            addSubview(b)
        }
        addSubview(bottomRule)
        addSubview(indicator)
        updateSelection()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateSelection() {
        for (i, b) in btns.enumerated() {
            b.titleLabel.color = (i == selectedIndex) ? .ink : .muted
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !btns.isEmpty else { return }
        var x: CGFloat = 0
        for (i, b) in btns.enumerated() {
            let bw = (i == btns.count - 1) ? (bounds.width - x) : (bounds.width / CGFloat(btns.count)).rounded()
            b.frame = CGRect(x: x, y: 0, width: bw, height: bounds.height - 1)
            if i == selectedIndex {
                indicator.frame = CGRect(x: x, y: bounds.height - 3, width: bw, height: 3)
            }
            x += bw
        }
        bottomRule.frame = CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }
}

private final class SheetHeaderView: UIView {
    private let leftLabel: Label
    private let rightLabel: Label
    private let rule = Box(.rule)

    init(_ title: String, right: String = "", numericRight: Bool = false) {
        self.leftLabel = Label(title, size: 13, weight: 600, color: .muted, lineHeight: 18)
        self.rightLabel = Label(right, size: 13, weight: 600, color: .muted, lineHeight: 18, numeric: numericRight)
        super.init(frame: .zero)
        backgroundColor = .panel
        rightLabel.rightAligned = true
        addSubview(leftLabel)
        addSubview(rightLabel)
        addSubview(rule)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setRight(_ text: String) { rightLabel.text = text }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rw = rightLabel.naturalWidth + 4
        rightLabel.frame = CGRect(x: bounds.width - 16 - rw, y: 9, width: rw, height: 18)
        leftLabel.frame = CGRect(x: 16, y: 9, width: max(0, bounds.width - 32 - rw - 8), height: 18)
        rule.frame = CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }
}

// MARK: - 1. Contents / Timeline / Images Controller (#toc)

final class TocController: UIViewController {
    var onSelectHref: ((String) -> Void)?
    var onSelectCfi: ((String) -> Void)?
    var onSelectImage: ((UIImage, String) -> Void)?

    private let bookTitle: String
    private var toc: [TocEntry]
    private let currentHref: String
    private let sectionPercents: [String: Double]
    private let timeline: [TimelinePoint]
    private let images: [BookImageItem]
    private let fetchImage: (String, @escaping (UIImage?) -> Void) -> Void

    private var collapsed = false
    private var activeTab = 0 // 0=Chapters, 1=Timeline, 2=Images

    private let topSafeFill = Box(.panel)
    private var header: (bar: UIView, back: IconButton?, title: Label, action: BarTextButton?, close: IconButton?, rule: Box)!
    private let subTabs = SubTabBar(items: ["Chapters", "Timeline", "Images"])
    private let scroll = UIScrollView()
    private let content = UIView()

    init(
        bookTitle: String,
        toc: [TocEntry],
        currentHref: String,
        sectionPercents: [String: Double],
        timeline: [TimelinePoint],
        images: [BookImageItem],
        fetchImage: @escaping (String, @escaping (UIImage?) -> Void) -> Void
    ) {
        self.bookTitle = bookTitle
        self.toc = toc
        self.currentHref = currentHref
        self.sectionPercents = sectionPercents
        self.timeline = timeline
        self.images = images
        self.fetchImage = fetchImage
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground

        if Flags.fixture && toc.isEmpty {
            toc = [
                TocEntry(id: "0", href: "intro.xhtml", label: "Introduction", depth: 0, expanded: true, subitems: []),
                TocEntry(id: "1", href: "b1.xhtml", label: "Book I — Debts and Lessons", depth: 0, expanded: true, subitems: []),
                TocEntry(id: "2", href: "b2.xhtml", label: "Book II — On the River Gran", depth: 0, expanded: true, subitems: []),
                TocEntry(id: "3", href: "b3.xhtml", label: "Book III — In Carnuntum", depth: 0, expanded: true, subitems: []),
                TocEntry(id: "4", href: "b4.xhtml", label: "Book IV", depth: 0, expanded: true, subitems: [
                    TocEntry(id: "4a", href: "b4.xhtml#s1", label: "Section 1–12", depth: 1, expanded: true, subitems: []),
                    TocEntry(id: "4b", href: "b4.xhtml#s13", label: "Section 13–28", depth: 1, expanded: true, subitems: []),
                ]),
                TocEntry(id: "5", href: "b5.xhtml", label: "Book V", depth: 0, expanded: true, subitems: []),
                TocEntry(id: "6", href: "b6.xhtml", label: "Book VI", depth: 0, expanded: true, subitems: []),
            ]
        }

        view.addSubview(scroll)
        scroll.backgroundColor = .ground
        scroll.addSubview(content)
        view.addSubview(topSafeFill)

        header = makePanelHeader(title: bookTitle, actionTitle: "Collapse", showClose: true)
        header.action?.onTap = { [weak self] in
            guard let self else { return }
            self.collapsed.toggle()
            self.header.action?.setTitle(self.collapsed ? "Expand" : "Collapse")
            self.rebuildRows()
        }
        header.close?.onTap = { [weak self] in self?.dismiss(animated: false) }
        view.addSubview(header.bar)

        subTabs.onSelect = { [weak self] idx in
            self?.activeTab = idx
            self?.header.action?.isHidden = (idx != 0)
            self?.rebuildRows()
        }
        view.addSubview(subTabs)

        rebuildRows()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutAll(in: view.bounds.size)
    }

    private func flattenedToc(_ items: [TocEntry]) -> [TocEntry] {
        var out: [TocEntry] = []
        for item in items {
            out.append(item)
            if !collapsed && item.expanded {
                out.append(contentsOf: flattenedToc(item.subitems))
            }
        }
        return out
    }

    private func rebuildRows() {
        content.subviews.forEach { $0.removeFromSuperview() }
        if activeTab == 0 {
            let flat = flattenedToc(toc)
            let fixturePcts = [1, 8, 19, 31, 42, 42, 49, 56, 67]
            for (idx, item) in flat.enumerated() {
                let pct: Int
                if Flags.fixture && idx < fixturePcts.count {
                    pct = fixturePcts[idx]
                } else {
                    let baseHref = item.href.split(separator: "#").first.map(String.init) ?? item.href
                    let match = sectionPercents.first(where: { $0.key.hasSuffix(baseHref) || baseHref.hasSuffix($0.key) })?.value ?? 0
                    pct = Int((match * 100).rounded())
                }
                let isActive = Flags.fixture ? (item.label == "Book IV") : (!currentHref.isEmpty && (item.href.contains(currentHref) || currentHref.contains(item.href)))
                let row = TocRowView(
                    title: item.label,
                    rightText: "\(pct)%",
                    indented: item.depth > 0,
                    active: isActive,
                    showRule: idx < flat.count - 1
                )
                row.onTap = { [weak self] in self?.onSelectHref?(item.href) }
                content.addSubview(row)
            }
        } else if activeTab == 1 {
            if timeline.isEmpty {
                let empty = TocRowView(title: "No reading history yet", rightText: "", indented: false, active: false, showRule: false)
                content.addSubview(empty)
            } else {
                let df = DateFormatter()
                df.dateFormat = "HH:mm"
                for (i, pt) in timeline.enumerated() {
                    let row = TocRowView(
                        title: pt.chapterTitle,
                        rightText: "\(pt.percentage)%  \(df.string(from: pt.timestamp))",
                        indented: false,
                        active: i == 0,
                        showRule: i < timeline.count - 1
                    )
                    row.onTap = { [weak self] in self?.onSelectCfi?(pt.cfi) }
                    content.addSubview(row)
                }
            }
        } else {
            if images.isEmpty {
                let empty = TocRowView(title: "No images in this book", rightText: "", indented: false, active: false, showRule: false)
                content.addSubview(empty)
            } else {
                for (i, item) in images.enumerated() {
                    let row = TocRowView(
                        title: item.alt.isEmpty ? "Image \(i + 1)" : item.alt,
                        rightText: item.chapter,
                        indented: false,
                        active: false,
                        showRule: i < images.count - 1
                    )
                    row.onTap = { [weak self] in
                        self?.fetchImage(item.path) { img in
                            if let img { self?.onSelectImage?(img, item.alt) }
                        }
                    }
                    content.addSubview(row)
                }
            }
        }
        layoutAll(in: view.bounds.size)
    }

    private func layoutAll(in size: CGSize) {
        let safe = view.safeAreaInsets
        topSafeFill.frame = CGRect(x: 0, y: 0, width: size.width, height: safe.top)
        layoutPanelHeader(bar: header.bar, back: header.back, title: header.title, action: header.action, close: header.close, rule: header.rule, safe: safe, size: size)
        subTabs.frame = CGRect(x: safe.left, y: safe.top + 52, width: size.width - safe.left - safe.right, height: 44)

        let topY = safe.top + 52 + 44
        scroll.frame = CGRect(x: 0, y: topY, width: size.width, height: max(0, size.height - topY))

        var y: CGFloat = 0
        for row in content.subviews {
            row.frame = CGRect(x: 0, y: y, width: size.width, height: 48)
            y += 48
        }
        content.frame = CGRect(x: 0, y: 0, width: size.width, height: y + safe.bottom)
        scroll.contentSize = content.frame.size
    }
}

private final class TocRowView: UIControl {
    private let activeBar = Box(.ink)
    private let titleLabel: Label
    private let rightLabel: Label
    private let rule = Box(.rule)
    private let indented: Bool
    var onTap: (() -> Void)?

    init(title: String, rightText: String, indented: Bool, active: Bool, showRule: Bool) {
        self.indented = indented
        self.titleLabel = Label(title, size: 15, weight: active ? 600 : 400, color: indented ? .muted : .ink, lineHeight: 22)
        self.rightLabel = Label(rightText, size: 13, weight: 400, color: .muted, lineHeight: 18, numeric: true)
        super.init(frame: .zero)
        backgroundColor = .panel
        activeBar.isHidden = !active
        rule.isHidden = !showRule
        rightLabel.rightAligned = true
        addSubview(activeBar)
        addSubview(titleLabel)
        addSubview(rightLabel)
        addSubview(rule)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        activeBar.frame = CGRect(x: 0, y: 0, width: 3, height: bounds.height)
        let leftPad: CGFloat = indented ? 32 : 16
        let rw = rightLabel.naturalWidth + 4
        rightLabel.frame = CGRect(x: bounds.width - 16 - rw, y: 15, width: rw, height: 18)
        titleLabel.frame = CGRect(x: leftPad, y: 13, width: max(0, bounds.width - leftPad - 16 - rw - 8), height: 22)
        rule.frame = CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }

    @objc private func tapped() { onTap?() }
}

// MARK: - 2. Annotations & Definitions Controller (#annotations)

final class AnnotationsController: UIViewController {
    var onJumpToCfi: ((String) -> Void)?

    private let bookId: String
    private let topSafeFill = Box(.panel)
    private var header: (bar: UIView, back: IconButton?, title: Label, action: BarTextButton?, close: IconButton?, rule: Box)!
    private let scroll = UIScrollView()
    private let content = UIView()

    init(bookId: String) {
        self.bookId = bookId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground
        view.addSubview(scroll)
        scroll.backgroundColor = .ground
        scroll.addSubview(content)
        view.addSubview(topSafeFill)

        header = makePanelHeader(title: "Notes", actionTitle: "Copy markdown", showClose: true)
        header.action?.onTap = { [weak self] in self?.copyMarkdown() }
        header.close?.onTap = { [weak self] in self?.dismiss(animated: false) }
        view.addSubview(header.bar)

        NotificationCenter.default.addObserver(self, selector: #selector(rebuild), name: .flowModelDidChange, object: nil)
        rebuild()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutAll(in: view.bounds.size)
    }

    private var currentBook: BookRecord? {
        AppModel.shared.books.first(where: { $0.id == bookId })
    }

    private func copyMarkdown() {
        guard let book = currentBook else { return }
        UIPasteboard.general.string = SyncEngine.exportAnnotationsMarkdown(book.annotations)
        header.action?.setTitle("Copied")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.header.action?.setTitle("Copy markdown")
        }
    }

    @objc private func rebuild() {
        content.subviews.forEach { $0.removeFromSuperview() }
        guard let book = currentBook else { return }

        // Definitions sheet
        let defSheet = UIView()
        defSheet.backgroundColor = .panel
        let defHead = SheetHeaderView("Definitions", right: "\(book.definitions.count)", numericRight: true)
        defSheet.addSubview(defHead)
        for (i, term) in book.definitions.enumerated() {
            let row = DefinitionRowView(term: term, showRule: i < book.definitions.count - 1)
            row.onRemove = { [weak self] in
                guard let self else { return }
                AppModel.shared.removeDefinition(bookId: self.bookId, term: term)
            }
            defSheet.addSubview(row)
        }
        content.addSubview(defSheet)

        // Chapter-grouped annotations sheets
        var order: [String] = []
        var grouped: [String: [Annotation]] = [:]
        for a in book.annotations {
            let k = a.spine.title.isEmpty ? "Highlights" : a.spine.title
            if grouped[k] == nil { order.append(k); grouped[k] = [] }
            grouped[k]?.append(a)
        }
        for chapter in order {
            let list = grouped[chapter] ?? []
            let sheet = UIView()
            sheet.backgroundColor = .panel
            let head = SheetHeaderView(chapter, right: "\(list.count)", numericRight: true)
            sheet.addSubview(head)
            for (i, ann) in list.enumerated() {
                let row = AnnotationRowView(annotation: ann, showRule: i < list.count - 1)
                row.onTap = { [weak self] in self?.onJumpToCfi?(ann.cfi) }
                row.onDelete = { [weak self] in
                    guard let self else { return }
                    AppModel.shared.removeAnnotation(bookId: self.bookId, cfi: ann.cfi)
                }
                sheet.addSubview(row)
            }
            content.addSubview(sheet)
        }

        layoutAll(in: view.bounds.size)
    }

    private func layoutAll(in size: CGSize) {
        let safe = view.safeAreaInsets
        topSafeFill.frame = CGRect(x: 0, y: 0, width: size.width, height: safe.top)
        layoutPanelHeader(bar: header.bar, back: header.back, title: header.title, action: header.action, close: header.close, rule: header.rule, safe: safe, size: size)

        let topY = safe.top + 52
        scroll.frame = CGRect(x: 0, y: topY, width: size.width, height: max(0, size.height - topY))

        var y: CGFloat = 0
        for sheet in content.subviews {
            var sy: CGFloat = 0
            for child in sheet.subviews {
                if child is SheetHeaderView {
                    child.frame = CGRect(x: 0, y: sy, width: size.width, height: 36)
                    sy += 36
                } else if child is DefinitionRowView {
                    child.frame = CGRect(x: 0, y: sy, width: size.width, height: 48)
                    sy += 48
                } else if let annRow = child as? AnnotationRowView {
                    let h = annRow.heightForWidth(size.width)
                    annRow.frame = CGRect(x: 0, y: sy, width: size.width, height: h)
                    sy += h
                }
            }
            sheet.frame = CGRect(x: 0, y: y, width: size.width, height: sy)
            y += sy + 8
        }
        content.frame = CGRect(x: 0, y: 0, width: size.width, height: y + safe.bottom)
        scroll.contentSize = content.frame.size
    }
}

private final class DefinitionRowView: UIView {
    private let termLabel: Label
    private let removeBtn = UIControl()
    private let removeLabel = Label("Remove", size: 13, weight: 400, color: .muted, lineHeight: 18)
    private let rule = Box(.rule)
    var onRemove: (() -> Void)?

    init(term: String, showRule: Bool) {
        self.termLabel = Label(term, size: 15, weight: 400, color: .ink, lineHeight: 22)
        super.init(frame: .zero)
        backgroundColor = .panel
        rule.isHidden = !showRule
        removeLabel.rightAligned = true
        removeLabel.isAccessibilityElement = false
        removeBtn.addSubview(removeLabel)
        removeBtn.isAccessibilityElement = true
        removeBtn.accessibilityTraits = .button
        removeBtn.accessibilityLabel = "Remove \(term)"
        removeBtn.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        addSubview(termLabel)
        addSubview(removeBtn)
        addSubview(rule)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rw: CGFloat = 68
        removeBtn.frame = CGRect(x: bounds.width - 16 - rw, y: 0, width: rw, height: bounds.height)
        removeLabel.frame = CGRect(x: 0, y: 15, width: rw, height: 18)
        termLabel.frame = CGRect(x: 16, y: 13, width: bounds.width - 32 - rw - 8, height: 22)
        rule.frame = CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }

    @objc private func tapped() { onRemove?() }
}

private final class AnnotationRowView: UIControl {
    private let stripe: Box
    private let quoteLabel: WrappedLabel
    private let noteLabel: WrappedLabel?
    private let rule = Box(.rule)
    var onTap: (() -> Void)?
    var onDelete: (() -> Void)?

    init(annotation: Annotation, showRule: Bool) {
        self.stripe = Box(UIColor.highlightBar(annotation.color))
        self.quoteLabel = WrappedLabel(annotation.text, size: 15, weight: 400, color: .ink, lineHeight: 22)
        if let n = annotation.notes, !n.isEmpty {
            self.noteLabel = WrappedLabel(n, size: 13, weight: 400, color: .muted, lineHeight: 18)
        } else {
            self.noteLabel = nil
        }
        super.init(frame: .zero)
        backgroundColor = .panel
        rule.isHidden = !showRule
        addSubview(stripe)
        addSubview(quoteLabel)
        if let noteLabel { addSubview(noteLabel) }
        addSubview(rule)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    func heightForWidth(_ width: CGFloat) -> CGFloat {
        let tw = max(40, width - 35)
        var h: CGFloat = 12 + quoteLabel.heightForWidth(tw) + 12
        if let noteLabel { h += 6 + noteLabel.heightForWidth(tw) }
        return h
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stripe.frame = CGRect(x: 0, y: 0, width: 4, height: bounds.height)
        let tw = max(40, bounds.width - 35)
        let qh = quoteLabel.heightForWidth(tw)
        quoteLabel.frame = CGRect(x: 19, y: 12, width: tw, height: qh)
        if let noteLabel {
            let nh = noteLabel.heightForWidth(tw)
            noteLabel.frame = CGRect(x: 19, y: 12 + qh + 6, width: tw, height: nh)
        }
        rule.frame = CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }

    @objc private func tapped() { onTap?() }
}

// MARK: - 3. In-Book Search Controller (#search)

final class SearchController: UIViewController, UITextFieldDelegate {
    var onSearch: ((String) -> Void)?
    var onSelectCfi: ((String) -> Void)?

    private var query: String
    private var groups: [SearchGroup] = []

    private let topSafeFill = Box(.panel)
    private var header: (bar: UIView, back: IconButton?, title: Label, action: BarTextButton?, close: IconButton?, rule: Box)!
    private let searchBar = UIView()
    private let input = UITextField()
    private let goBtn = BarTextButton("Search", size: 14, weight: 600, showLeftRule: false)
    private let searchRule = Box(.rule)
    private let statusBar = SheetHeaderView("Book matches", right: "0 results", numericRight: true)
    private let scroll = UIScrollView()
    private let content = UIView()

    init(initialQuery: String = "") {
        self.query = initialQuery
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground
        view.addSubview(scroll)
        scroll.backgroundColor = .ground
        scroll.addSubview(content)
        view.addSubview(topSafeFill)

        header = makePanelHeader(title: "Search in book", showClose: true)
        header.close?.onTap = { [weak self] in self?.dismiss(animated: false) }
        view.addSubview(header.bar)

        searchBar.backgroundColor = .panel
        input.font = Fonts.ui(15, 400)
        input.textColor = .ink
        input.placeholder = "Search text"
        input.text = query
        input.returnKeyType = .search
        input.delegate = self
        input.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
        input.leftViewMode = .always
        goBtn.filled = true
        goBtn.onTap = { [weak self] in self?.runSearch() }
        searchBar.addSubview(input)
        searchBar.addSubview(goBtn)
        searchBar.addSubview(searchRule)
        view.addSubview(searchBar)
        view.addSubview(statusBar)

        if Flags.fixture && Flags.forcedState == .search {
            query = "retreat"
            input.text = query
            updateResults([
                SearchGroup(title: "Book IV", matches: [
                    ("c1", "Men seek retreats for themselves, houses in the country, sea-shores…"),
                    ("c2", "Constantly then give to thyself this retreat, and renew thyself…"),
                ]),
                SearchGroup(title: "Book VIII", matches: [
                    ("c3", "The mind free from passions is a citadel, a retreat no force can take."),
                ]),
            ])
        } else if !query.isEmpty {
            runSearch()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutAll(in: view.bounds.size)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        runSearch()
        return true
    }

    private func runSearch() {
        query = (input.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        input.resignFirstResponder()
        onSearch?(query)
    }

    func updateResults(_ newGroups: [SearchGroup]) {
        groups = newGroups
        let total = groups.reduce(0) { $0 + $1.matches.count }
        statusBar.setRight("\(total) \(total == 1 ? "result" : "results")")
        content.subviews.forEach { $0.removeFromSuperview() }
        for g in groups {
            let sheet = UIView()
            sheet.backgroundColor = .panel
            sheet.addSubview(SheetHeaderView(g.title, right: "\(g.matches.count)", numericRight: true))
            for (i, m) in g.matches.enumerated() {
                let row = SearchMatchRowView(excerpt: m.excerpt, keyword: query, showRule: i < g.matches.count - 1)
                row.onTap = { [weak self] in self?.onSelectCfi?(m.cfi) }
                sheet.addSubview(row)
            }
            content.addSubview(sheet)
        }
        layoutAll(in: view.bounds.size)
    }

    private func layoutAll(in size: CGSize) {
        let safe = view.safeAreaInsets
        topSafeFill.frame = CGRect(x: 0, y: 0, width: size.width, height: safe.top)
        layoutPanelHeader(bar: header.bar, back: header.back, title: header.title, action: header.action, close: header.close, rule: header.rule, safe: safe, size: size)

        var y = safe.top + 52
        searchBar.frame = CGRect(x: 0, y: y, width: size.width, height: 44)
        let btnW: CGFloat = 80
        goBtn.frame = CGRect(x: size.width - safe.right - btnW, y: 0, width: btnW, height: 43)
        input.frame = CGRect(x: safe.left, y: 0, width: size.width - safe.left - safe.right - btnW, height: 43)
        searchRule.frame = CGRect(x: 0, y: 43, width: size.width, height: 1)
        y += 44

        statusBar.frame = CGRect(x: 0, y: y, width: size.width, height: 36)
        y += 36

        scroll.frame = CGRect(x: 0, y: y, width: size.width, height: max(0, size.height - y))

        var cy: CGFloat = 0
        for sheet in content.subviews {
            var sy: CGFloat = 0
            for child in sheet.subviews {
                if child is SheetHeaderView {
                    child.frame = CGRect(x: 0, y: sy, width: size.width, height: 36)
                    sy += 36
                } else if let r = child as? SearchMatchRowView {
                    let h = r.heightForWidth(size.width)
                    r.frame = CGRect(x: 0, y: sy, width: size.width, height: h)
                    sy += h
                }
            }
            sheet.frame = CGRect(x: 0, y: cy, width: size.width, height: sy)
            cy += sy + 8
        }
        content.frame = CGRect(x: 0, y: 0, width: size.width, height: cy + safe.bottom)
        scroll.contentSize = content.frame.size
    }
}

private final class SearchMatchRowView: UIControl {
    private let label = UILabel()
    private let rule = Box(.rule)
    var onTap: (() -> Void)?

    init(excerpt: String, keyword: String, showRule: Bool) {
        super.init(frame: .zero)
        backgroundColor = .panel
        rule.isHidden = !showRule
        label.numberOfLines = 0
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 22
        style.maximumLineHeight = 22
        let attr = NSMutableAttributedString(string: excerpt, attributes: [
            .font: Fonts.ui(15, 400),
            .foregroundColor: UIColor.ink,
            .paragraphStyle: style,
        ])
        if !keyword.isEmpty {
            let lower = excerpt.lowercased()
            let keyLower = keyword.lowercased()
            var start = lower.startIndex
            while let r = lower.range(of: keyLower, range: start..<lower.endIndex) {
                let nsRange = NSRange(r, in: excerpt)
                attr.addAttributes([
                    .backgroundColor: UIColor.ink,
                    .foregroundColor: UIColor.panel,
                ], range: nsRange)
                start = r.upperBound
            }
        }
        label.attributedText = attr
        addSubview(label)
        addSubview(rule)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    func heightForWidth(_ width: CGFloat) -> CGFloat {
        let tw = max(40, width - 32)
        return 24 + ceil(label.sizeThatFits(CGSize(width: tw, height: .greatestFiniteMagnitude)).height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let tw = max(40, bounds.width - 32)
        label.frame = CGRect(x: 16, y: 12, width: tw, height: bounds.height - 24)
        rule.frame = CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }

    @objc private func tapped() { onTap?() }
}

// MARK: - 4. Typography Controller (#typography)

final class TypographyController: UIViewController, UIDocumentPickerDelegate {
    var onChanged: (() -> Void)?

    private let bookId: String
    private var scopeIsBook = true

    private let topSafeFill = Box(.panel)
    private var header: (bar: UIView, back: IconButton?, title: Label, action: BarTextButton?, close: IconButton?, rule: Box)!
    private let scopeTabs = SubTabBar(items: ["This book", "Global"])
    private let scroll = UIScrollView()
    private let sheet = UIView()

    private let spreadSeg = SwissSegmented(items: ["Single", "Double"], selected: 0)
    private let fontSubLabel = Label("Default", size: 13, weight: 400, color: .muted, lineHeight: 18)
    private let fontSeg = SwissSegmented(items: ["Choose", "Add font"], selected: -1)
    private let sizeStepper = SwissStepper(valueText: "18 px")
    private let weightStepper = SwissStepper(valueText: "400")
    private let lhStepper = SwissStepper(valueText: "1.6")
    private let alignSeg = SwissSegmented(items: ["Auto", "Left", "Justify"], selected: 1)
    private let zoomStepper = SwissStepper(valueText: "1.0")

    private var rows: [(label: Label, sub: Label?, control: UIView, rule: Box)] = []

    init(bookId: String) {
        self.bookId = bookId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground
        view.addSubview(scroll)
        scroll.backgroundColor = .ground
        sheet.backgroundColor = .panel
        scroll.addSubview(sheet)
        view.addSubview(topSafeFill)

        header = makePanelHeader(title: "Typography", showClose: true)
        header.close?.onTap = { [weak self] in self?.dismiss(animated: false) }
        view.addSubview(header.bar)

        scopeTabs.onSelect = { [weak self] idx in
            self?.scopeIsBook = (idx == 0)
            self?.syncControls()
        }
        view.addSubview(scopeTabs)

        addRow("Page view", sub: nil, control: spreadSeg)
        addRow("Font family", sub: fontSubLabel, control: fontSeg)
        addRow("Font size", sub: nil, control: sizeStepper)
        addRow("Font weight", sub: nil, control: weightStepper)
        addRow("Line height", sub: nil, control: lhStepper)
        addRow("Text align", sub: nil, control: alignSeg)
        addRow("Zoom", sub: nil, control: zoomStepper, isLast: true)

        spreadSeg.onSelect = { [weak self] i in
            self?.updateTypo { $0.spread = (i == 0) ? "none" : "auto" }
        }
        fontSeg.onSelect = { [weak self] i in
            self?.fontSeg.selectedIndex = -1
            if i == 0 { self?.pickFontFamily() } else { self?.importCustomFont() }
        }
        sizeStepper.onStep = { [weak self] d in
            self?.updateTypo { t in
                let cur = Int((t.fontSize ?? "18px").replacingOccurrences(of: "px", with: "")) ?? 18
                let next = max(14, min(28, cur + d))
                t.fontSize = "\(next)px"
            }
        }
        weightStepper.onStep = { [weak self] d in
            self?.updateTypo { t in
                let cur = t.fontWeight ?? 400
                t.fontWeight = max(100, min(900, cur + d * 100))
            }
        }
        lhStepper.onStep = { [weak self] d in
            self?.updateTypo { t in
                let cur = t.lineHeight ?? 1.6
                let next = max(1.0, min(2.6, ((cur + Double(d) * 0.1) * 10).rounded() / 10))
                t.lineHeight = next
            }
        }
        alignSeg.onSelect = { [weak self] i in
            self?.updateTypo { t in
                t.textAlign = (i == 0) ? nil : (i == 1 ? "left" : "justify")
            }
        }
        zoomStepper.onStep = { [weak self] d in
            self?.updateTypo { t in
                let cur = t.zoom ?? 1.0
                let next = max(1.0, min(2.0, ((cur + Double(d) * 0.1) * 10).rounded() / 10))
                t.zoom = next
            }
        }

        syncControls()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutAll(in: view.bounds.size)
    }

    private func addRow(_ title: String, sub: Label?, control: UIView, isLast: Bool = false) {
        let lbl = Label(title, size: 15, weight: 400, color: .ink, lineHeight: 22)
        let rule = Box(.rule)
        rule.isHidden = isLast
        sheet.addSubview(lbl)
        if let sub { sheet.addSubview(sub) }
        sheet.addSubview(control)
        sheet.addSubview(rule)
        rows.append((lbl, sub, control, rule))
    }

    private func currentTypo() -> TypographyConfiguration {
        if scopeIsBook {
            return AppModel.shared.books.first(where: { $0.id == bookId })?.configuration?.typography ?? TypographyConfiguration()
        }
        return AppModel.shared.settings.typography
    }

    private func updateTypo(_ fn: (inout TypographyConfiguration) -> Void) {
        var t = currentTypo()
        fn(&t)
        if scopeIsBook {
            AppModel.shared.updateBookTypography(bookId: bookId, typography: t)
        } else {
            AppModel.shared.updateGlobalSettings { $0.typography = t }
        }
        syncControls()
        onChanged?()
    }

    private func syncControls() {
        let t = currentTypo()
        spreadSeg.selectedIndex = (t.spread == "auto") ? 1 : 0
        fontSubLabel.text = (t.fontFamily?.isEmpty == false) ? t.fontFamily! : "Default"
        let sz = Int((t.fontSize ?? "18px").replacingOccurrences(of: "px", with: "")) ?? 18
        sizeStepper.setValue("\(sz) px")
        weightStepper.setValue("\(t.fontWeight ?? 400)")
        lhStepper.setValue(String(format: "%.1f", t.lineHeight ?? 1.6))
        if t.textAlign == "left" { alignSeg.selectedIndex = 1 }
        else if t.textAlign == "justify" { alignSeg.selectedIndex = 2 }
        else { alignSeg.selectedIndex = 0 }
        zoomStepper.setValue(String(format: "%.1f", t.zoom ?? 1.0))
    }

    private func pickFontFamily() {
        let builtins = ["Default", "Georgia", "Palatino", "PingFang SC", "Songti SC", "Helvetica Neue", "Avenir Next"]
        let custom = AppModel.shared.store.listCustomFonts().map { $0.deletingPathExtension().lastPathComponent }
        let alert = UIAlertController(title: "Font family", message: nil, preferredStyle: .actionSheet)
        for name in builtins + custom {
            alert.addAction(UIAlertAction(title: name, style: .default) { [weak self] _ in
                self?.updateTypo { $0.fontFamily = (name == "Default") ? nil : name }
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = alert.popoverPresentationController {
            pop.sourceView = fontSeg
            pop.sourceRect = fontSeg.bounds
        }
        present(alert, animated: true)
    }

    private func importCustomFont() {
        var types: [UTType] = [.font]
        if let ttf = UTType(filenameExtension: "ttf") { types.append(ttf) }
        if let otf = UTType(filenameExtension: "otf") { types.append(otf) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in
            try? await AppModel.shared.importLocalFile(at: url)
            let family = url.deletingPathExtension().lastPathComponent
            updateTypo { $0.fontFamily = family }
        }
    }

    private func layoutAll(in size: CGSize) {
        let safe = view.safeAreaInsets
        topSafeFill.frame = CGRect(x: 0, y: 0, width: size.width, height: safe.top)
        layoutPanelHeader(bar: header.bar, back: header.back, title: header.title, action: header.action, close: header.close, rule: header.rule, safe: safe, size: size)
        scopeTabs.frame = CGRect(x: safe.left, y: safe.top + 52, width: size.width - safe.left - safe.right, height: 44)

        let topY = safe.top + 52 + 44
        scroll.frame = CGRect(x: 0, y: topY, width: size.width, height: max(0, size.height - topY))

        var y: CGFloat = 0
        for r in rows {
            let rh: CGFloat = (r.sub != nil) ? 65 : 61
            let ctrlW: CGFloat
            if let seg = r.control as? SwissSegmented {
                ctrlW = min(200, seg.naturalWidth)
            } else {
                ctrlW = 132
            }
            r.control.frame = CGRect(x: size.width - safe.right - 16 - ctrlW, y: y + 12, width: ctrlW, height: 36)
            let labelW = max(60, size.width - safe.left - safe.right - 32 - ctrlW - 12)
            if let sub = r.sub {
                r.label.frame = CGRect(x: safe.left + 16, y: y + 12, width: labelW, height: 22)
                sub.frame = CGRect(x: safe.left + 16, y: y + 34, width: labelW, height: 18)
            } else {
                r.label.frame = CGRect(x: safe.left + 16, y: y + 19, width: labelW, height: 22)
            }
            r.rule.frame = CGRect(x: 0, y: y + rh - 1, width: size.width, height: 1)
            y += rh
        }
        sheet.frame = CGRect(x: 0, y: 0, width: size.width, height: y)
        scroll.contentSize = CGSize(width: size.width, height: y + safe.bottom + 16)
    }
}

// MARK: - 5. Theme Panel (#theme)

final class ThemeController: UIViewController {
    var onChanged: (() -> Void)?

    private let topSafeFill = Box(.panel)
    private var header: (bar: UIView, back: IconButton?, title: Label, action: BarTextButton?, close: IconButton?, rule: Box)!
    private let sheet = UIView()
    private let schemeLabel = Label("Color scheme", size: 15, weight: 400, color: .ink, lineHeight: 22)
    private let schemeSeg = SwissSegmented(items: ["System", "Light", "Dark"], selected: 0)
    private let r1 = Box(.rule)
    private let paperLabel = Label("Paper", size: 15, weight: 400, color: .ink, lineHeight: 22)
    private let paperSeg = SwissSegmented(items: ["Auto", "Warm", "Dark", "Black"], selected: 0)
    private let r2 = Box(.rule)
    private let selLabel = Label("Auto selection menu", size: 15, weight: 400, color: .ink, lineHeight: 22)
    private let selSeg = SwissSegmented(items: ["On", "Off"], selected: 0)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground
        view.addSubview(topSafeFill)
        header = makePanelHeader(title: "Theme", showClose: true)
        header.close?.onTap = { [weak self] in self?.dismiss(animated: false) }
        view.addSubview(header.bar)

        sheet.backgroundColor = .panel
        for v in [schemeLabel, schemeSeg, r1, paperLabel, paperSeg, r2, selLabel, selSeg] {
            sheet.addSubview(v)
        }
        view.addSubview(sheet)

        let s = AppModel.shared.settings
        schemeSeg.selectedIndex = (s.colorScheme == .light) ? 1 : (s.colorScheme == .dark ? 2 : 0)
        paperSeg.selectedIndex = max(0, min(3, s.theme?.background ?? 0))
        selSeg.selectedIndex = s.enableTextSelectionMenu ? 0 : 1

        schemeSeg.onSelect = { [weak self] i in
            let pref: ColorSchemePreference = (i == 1) ? .light : (i == 2 ? .dark : .system)
            AppModel.shared.updateGlobalSettings { $0.colorScheme = pref }
            self?.onChanged?()
        }
        paperSeg.onSelect = { [weak self] i in
            AppModel.shared.updateGlobalSettings {
                var th = $0.theme ?? ThemeConfiguration()
                th.background = i
                $0.theme = th
            }
            self?.onChanged?()
        }
        selSeg.onSelect = { [weak self] i in
            AppModel.shared.updateGlobalSettings { $0.enableTextSelectionMenu = (i == 0) }
            self?.onChanged?()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaInsets
        let size = view.bounds.size
        topSafeFill.frame = CGRect(x: 0, y: 0, width: size.width, height: safe.top)
        layoutPanelHeader(bar: header.bar, back: header.back, title: header.title, action: header.action, close: header.close, rule: header.rule, safe: safe, size: size)
        sheet.frame = CGRect(x: 0, y: safe.top + 52, width: size.width, height: 56 * 3)
        let items: [(Label, SwissSegmented, Box?)] = [(schemeLabel, schemeSeg, r1), (paperLabel, paperSeg, r2), (selLabel, selSeg, nil)]
        for (i, row) in items.enumerated() {
            let y = CGFloat(i) * 56
            let cw = min(220, row.1.naturalWidth)
            row.1.frame = CGRect(x: size.width - safe.right - 16 - cw, y: y + 10, width: cw, height: 36)
            row.0.frame = CGRect(x: safe.left + 16, y: y + 17, width: size.width - safe.left - safe.right - 32 - cw - 8, height: 22)
            row.2?.frame = CGRect(x: 0, y: y + 55, width: size.width, height: 1)
        }
    }
}

// MARK: - 6. Settings & Offline Storage Controller (#settings)

final class SettingsController: UIViewController, UIDocumentPickerDelegate {
    var onSignedOut: (() -> Void)?

    private let topSafeFill = Box(.panel)
    private var header: (bar: UIView, back: IconButton?, title: Label, action: BarTextButton?, close: IconButton?, rule: Box)!
    private let scroll = UIScrollView()
    private let content = UIView()

    // Account sheet
    private let accSheet = UIView()
    private let accHead = SheetHeaderView("Account", right: "Firebase synced")
    private let emailLabel = Label("", size: 15, weight: 400, color: .ink, lineHeight: 22)
    private let syncTimeLabel = Label("", size: 13, weight: 400, color: .muted, lineHeight: 18)
    private let accRowRule = Box(.rule)
    private let syncBtn = FlatButton("Sync now", primary: true)
    private let signOutBtn = FlatButton("Sign out", primary: false)
    private let accBottomRule = Box(.rule)

    // Offline storage sheet
    private let storeSheet = UIView()
    private let storeHead = SheetHeaderView("Offline storage", right: "0 KB", numericRight: true)
    private let cachedCountLabel = Label("", size: 15, weight: 400, color: .ink, lineHeight: 22)
    private let cacheNoteLabel = Label("Clearing cache keeps cloud books", size: 13, weight: 400, color: .muted, lineHeight: 18)
    private let storeRowRule = Box(.rule)
    private let dlAllBtn = FlatButton("Download all", primary: true)
    private let clearCacheBtn = FlatButton("Clear cache", primary: false)
    private let storeBottomRule = Box(.rule)

    // Appearance & Reader sheet
    private let appSheet = UIView()
    private let appHead = SheetHeaderView("Appearance")
    private let schemeLabel = Label("Color scheme", size: 15, weight: 400, color: .ink, lineHeight: 22)
    private let schemeSeg = SwissSegmented(items: ["System", "Light", "Dark"], selected: 0)
    private let rApp1 = Box(.rule)
    private let langLabel = Label("Language", size: 15, weight: 400, color: .ink, lineHeight: 22)
    private let langSeg = SwissSegmented(items: ["EN", "中文", "日本語"], selected: 0)
    private let rApp2 = Box(.rule)
    private let selLabel = Label("Auto selection menu", size: 15, weight: 400, color: .ink, lineHeight: 22)
    private let selSeg = SwissSegmented(items: ["On", "Off"], selected: 0)
    private let appBottomRule = Box(.rule)

    // Backup sheet
    private let backupSheet = UIView()
    private let backupHead = SheetHeaderView("Backup", right: "Compatible with Flow web")
    private let exportBtn = FlatButton("Export ZIP", primary: false)
    private let restoreBtn = FlatButton("Restore ZIP", primary: false)
    private let backupBottomRule = Box(.rule)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground
        view.addSubview(scroll)
        scroll.backgroundColor = .ground
        scroll.addSubview(content)
        view.addSubview(topSafeFill)

        header = makePanelHeader(title: "Settings", leftBack: true, showClose: false)
        header.back?.onTap = { [weak self] in self?.dismiss(animated: false) }
        view.addSubview(header.bar)

        for s in [accSheet, storeSheet, appSheet, backupSheet] {
            s.backgroundColor = .panel
            content.addSubview(s)
        }

        [accHead, emailLabel, syncTimeLabel, accRowRule, syncBtn, signOutBtn, accBottomRule].forEach { accSheet.addSubview($0) }
        [storeHead, cachedCountLabel, cacheNoteLabel, storeRowRule, dlAllBtn, clearCacheBtn, storeBottomRule].forEach { storeSheet.addSubview($0) }
        [appHead, schemeLabel, schemeSeg, rApp1, langLabel, langSeg, rApp2, selLabel, selSeg, appBottomRule].forEach { appSheet.addSubview($0) }
        [backupHead, exportBtn, restoreBtn, backupBottomRule].forEach { backupSheet.addSubview($0) }

        syncBtn.onTap = { Task { @MainActor in await AppModel.shared.syncNow() } }
        signOutBtn.onTap = { [weak self] in
            AppModel.shared.signOut()
            self?.dismiss(animated: false) { self?.onSignedOut?() }
        }
        dlAllBtn.onTap = { Task { @MainActor in await AppModel.shared.downloadAllMissing() } }
        clearCacheBtn.onTap = { AppModel.shared.clearOfflineCache() }

        schemeSeg.onSelect = { i in
            let pref: ColorSchemePreference = (i == 1) ? .light : (i == 2 ? .dark : .system)
            AppModel.shared.updateGlobalSettings { $0.colorScheme = pref }
        }
        langSeg.onSelect = { i in
            let lang: AppLanguage = (i == 1) ? .zhCN : (i == 2 ? .jaJP : .enUS)
            AppModel.shared.updateGlobalSettings { $0.language = lang }
        }
        selSeg.onSelect = { i in
            AppModel.shared.updateGlobalSettings { $0.enableTextSelectionMenu = (i == 0) }
        }

        exportBtn.onTap = { [weak self] in self?.handleExport() }
        restoreBtn.onTap = { [weak self] in self?.handleRestore() }

        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: .flowModelDidChange, object: nil)
        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutAll(in: view.bounds.size)
    }

    @objc private func refresh() {
        let model = AppModel.shared
        emailLabel.text = model.accountEmail
        syncTimeLabel.text = "Last synced \(model.syncTimeLabel())"
        let cached = model.books.filter { model.isBookCached($0.id) }.count
        cachedCountLabel.text = "\(cached) of \(model.books.count) books cached"
        let bytes = Flags.fixture ? Int64(5_242_880) : model.store.cachedStorageBytes()
        storeHead.setRight(model.formattedBytes(bytes))

        let s = model.settings
        schemeSeg.selectedIndex = (s.colorScheme == .light) ? 1 : (s.colorScheme == .dark ? 2 : 0)
        langSeg.selectedIndex = (s.language == .zhCN) ? 1 : (s.language == .jaJP ? 2 : 0)
        selSeg.selectedIndex = s.enableTextSelectionMenu ? 0 : 1
    }

    private func handleExport() {
        guard let url = try? AppModel.shared.exportBackupFile() else { return }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = exportBtn
            pop.sourceRect = exportBtn.bounds
        }
        present(vc, animated: true)
    }

    private func handleRestore() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: false)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in
            try? await AppModel.shared.importLocalFile(at: url)
        }
    }

    private func layoutAll(in size: CGSize) {
        let safe = view.safeAreaInsets
        let x0 = safe.left
        let w = size.width - safe.left - safe.right
        topSafeFill.frame = CGRect(x: 0, y: 0, width: size.width, height: safe.top)
        layoutPanelHeader(bar: header.bar, back: header.back, title: header.title, action: header.action, close: header.close, rule: header.rule, safe: safe, size: size)

        let topY = safe.top + 52
        scroll.frame = CGRect(x: 0, y: topY, width: size.width, height: max(0, size.height - topY))

        var y: CGFloat = 0
        let btnW = ((w - 32 - 8) / 2).rounded(.down)

        // Account sheet: head 36 + row 65 (12+22+18+12+1) + btn-grid 68 (12+44+12) + bottom rule 1 = 170
        let accH: CGFloat = 36 + 65 + 68 + 1
        accSheet.frame = CGRect(x: 0, y: y, width: size.width, height: accH)
        accHead.frame = CGRect(x: 0, y: 0, width: size.width, height: 36)
        emailLabel.frame = CGRect(x: x0 + 16, y: 48, width: w - 32, height: 22)
        syncTimeLabel.frame = CGRect(x: x0 + 16, y: 70, width: w - 32, height: 18)
        accRowRule.frame = CGRect(x: 0, y: 100, width: size.width, height: 1)
        syncBtn.frame = CGRect(x: x0 + 16, y: 113, width: btnW, height: 44)
        signOutBtn.frame = CGRect(x: x0 + 16 + btnW + 8, y: 113, width: w - 32 - btnW - 8, height: 44)
        accBottomRule.frame = CGRect(x: 0, y: accH - 1, width: size.width, height: 1)
        y += accH + 8

        // Offline storage sheet: same exact geometry (170)
        let storeH: CGFloat = 36 + 65 + 68 + 1
        storeSheet.frame = CGRect(x: 0, y: y, width: size.width, height: storeH)
        storeHead.frame = CGRect(x: 0, y: 0, width: size.width, height: 36)
        cachedCountLabel.frame = CGRect(x: x0 + 16, y: 48, width: w - 32, height: 22)
        cacheNoteLabel.frame = CGRect(x: x0 + 16, y: 70, width: w - 32, height: 18)
        storeRowRule.frame = CGRect(x: 0, y: 100, width: size.width, height: 1)
        dlAllBtn.frame = CGRect(x: x0 + 16, y: 113, width: btnW, height: 44)
        clearCacheBtn.frame = CGRect(x: x0 + 16 + btnW + 8, y: 113, width: w - 32 - btnW - 8, height: 44)
        storeBottomRule.frame = CGRect(x: 0, y: storeH - 1, width: size.width, height: 1)
        y += storeH + 8

        // Appearance sheet: head 36 + 3 rows of 61 (last 60) + bottom rule 1 = 219
        let appH: CGFloat = 36 + 61 + 61 + 60 + 1
        appSheet.frame = CGRect(x: 0, y: y, width: size.width, height: appH)
        appHead.frame = CGRect(x: 0, y: 0, width: size.width, height: 36)
        let appRows: [(Label, SwissSegmented, Box?)] = [
            (schemeLabel, schemeSeg, rApp1),
            (langLabel, langSeg, rApp2),
            (selLabel, selSeg, nil),
        ]
        for (i, row) in appRows.enumerated() {
            let ry: CGFloat = 36 + CGFloat(i) * 61
            let cw = min(196, row.1.naturalWidth)
            row.1.frame = CGRect(x: x0 + w - 16 - cw, y: ry + 12, width: cw, height: 36)
            row.0.frame = CGRect(x: x0 + 16, y: ry + 19, width: w - 32 - cw - 8, height: 22)
            row.2?.frame = CGRect(x: 0, y: ry + 60, width: size.width, height: 1)
        }
        appBottomRule.frame = CGRect(x: 0, y: appH - 1, width: size.width, height: 1)
        y += appH + 8

        // Backup sheet: head 36 + btn-grid 68 + bottom rule 1 = 105
        let bakH: CGFloat = 36 + 68 + 1
        backupSheet.frame = CGRect(x: 0, y: y, width: size.width, height: bakH)
        backupHead.frame = CGRect(x: 0, y: 0, width: size.width, height: 36)
        exportBtn.frame = CGRect(x: x0 + 16, y: 48, width: btnW, height: 44)
        restoreBtn.frame = CGRect(x: x0 + 16 + btnW + 8, y: 48, width: w - 32 - btnW - 8, height: 44)
        backupBottomRule.frame = CGRect(x: 0, y: bakH - 1, width: size.width, height: 1)
        y += bakH + 16 + safe.bottom

        content.frame = CGRect(x: 0, y: 0, width: size.width, height: y)
        scroll.contentSize = content.frame.size
    }
}
