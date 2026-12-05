import UIKit
import UniformTypeIdentifiers

// iOS 26 inset floating Liquid Glass half-sheet for Themes & Typography (Aa).
// Leaves sheet background clear/system so UISheetPresentationController renders native Liquid Glass
// at .medium() detent and morphs smoothly to opaque when expanded to .large().

final class AppearanceSheetController: UIViewController, UIDocumentPickerDelegate {
    var onChanged: (() -> Void)?

    private let bookId: String
    private var scope: Int = 0 // 0 = This Book, 1 = All Books

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let scopeControl = UISegmentedControl(items: ["This Book", "All Books"])
    private var themeCards: [ThemeCardButton] = []
    private let fontSlider = UISlider()
    private let fontValueLabel = UILabel()
    private let fontPickerButton = UIButton(type: .system)
    private let lineHeightButton = UIButton(type: .system)
    private let weightButton = UIButton(type: .system)
    private let alignControl = UISegmentedControl(items: ["Auto", "Left", "Justify"])
    private let spreadControl = UISegmentedControl(items: ["Single", "Double"])

    init(bookId: String) {
        self.bookId = bookId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        if #available(iOS 26.0, *) {
            view.backgroundColor = .clear
        } else {
            view.backgroundColor = .systemGroupedBackground
        }

        buildUI()
        syncFromModel()
    }

    private func buildUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 14
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
        ])

        // Header row
        let hdr = UIStackView()
        hdr.axis = .horizontal
        hdr.alignment = .center
        let titleLbl = UILabel()
        titleLbl.text = "Themes & Settings"
        titleLbl.font = .systemFont(ofSize: 20, weight: .bold)
        titleLbl.textColor = .label
        let closeBtn = Glass.circleIconButton(systemImage: "xmark", accessibilityLabel: "Close", pointSize: 13, weight: .bold)
        closeBtn.accessibilityIdentifier = "appearance-close-btn"
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.widthAnchor.constraint(equalToConstant: 34).isActive = true
        closeBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true
        closeBtn.addAction(UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        }, for: .touchUpInside)
        hdr.addArrangedSubview(titleLbl)
        hdr.addArrangedSubview(closeBtn)
        stack.addArrangedSubview(hdr)

        // Scope segmented control
        scopeControl.selectedSegmentIndex = 0
        scopeControl.accessibilityIdentifier = "appearance-scope-seg"
        scopeControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            self.scope = self.scopeControl.selectedSegmentIndex
            self.syncFromModel()
        }, for: .valueChanged)
        stack.addArrangedSubview(scopeControl)

        // 4 Theme Cards
        let themeRow = UIStackView()
        themeRow.axis = .horizontal
        themeRow.distribution = .fillEqually
        themeRow.spacing = 10
        for theme in ReaderTheme.allCases {
            let card = ThemeCardButton(theme: theme)
            card.accessibilityIdentifier = "theme-card-\(theme.title.lowercased())"
            card.addAction(UIAction { [weak self] _ in
                Haptics.selection()
                AppModel.shared.updateGlobalSettings { s in
                    var t = s.theme ?? ThemeConfiguration()
                    t.background = theme.rawValue
                    s.theme = t
                }
                self?.syncFromModel()
                self?.onChanged?()
            }, for: .touchUpInside)
            themeCards.append(card)
            themeRow.addArrangedSubview(card)
        }
        themeRow.heightAnchor.constraint(equalToConstant: 66).isActive = true
        stack.addArrangedSubview(themeRow)

        // Grouped card 1: Font Size + Font Family + Line Spacing + Weight
        let group1 = makeGroupCard()
        let g1Stack = UIStackView()
        g1Stack.translatesAutoresizingMaskIntoConstraints = false
        g1Stack.axis = .vertical
        group1.addSubview(g1Stack)
        pin(g1Stack, inside: group1)

        // Font size slider row
        let sliderRow = UIStackView()
        sliderRow.axis = .horizontal
        sliderRow.alignment = .center
        sliderRow.spacing = 12
        sliderRow.isLayoutMarginsRelativeArrangement = true
        sliderRow.layoutMargins = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

        let smallA = UILabel()
        smallA.text = "A"
        smallA.font = .systemFont(ofSize: 13, weight: .bold)
        smallA.textColor = .secondaryLabel

        fontSlider.minimumValue = 13
        fontSlider.maximumValue = 28
        fontSlider.accessibilityIdentifier = "appearance-fontsize-slider"
        fontSlider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let px = Int(self.fontSlider.value.rounded())
            self.fontValueLabel.text = "\(px)px"
            self.mutateTypography { $0.fontSize = "\(px)px" }
        }, for: .valueChanged)

        let bigA = UILabel()
        bigA.text = "A"
        bigA.font = .systemFont(ofSize: 21, weight: .bold)
        bigA.textColor = .label

        fontValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        fontValueLabel.textColor = .secondaryLabel
        fontValueLabel.widthAnchor.constraint(equalToConstant: 36).isActive = true
        fontValueLabel.textAlignment = .right

        sliderRow.addArrangedSubview(smallA)
        sliderRow.addArrangedSubview(fontSlider)
        sliderRow.addArrangedSubview(bigA)
        sliderRow.addArrangedSubview(fontValueLabel)
        g1Stack.addArrangedSubview(sliderRow)

        g1Stack.addArrangedSubview(makeSeparator())
        configurePickerButton(fontPickerButton)
        g1Stack.addArrangedSubview(makeRow(title: "Font", trailing: fontPickerButton))

        g1Stack.addArrangedSubview(makeSeparator())
        configurePickerButton(lineHeightButton)
        g1Stack.addArrangedSubview(makeRow(title: "Line Spacing", trailing: lineHeightButton))

        g1Stack.addArrangedSubview(makeSeparator())
        configurePickerButton(weightButton)
        g1Stack.addArrangedSubview(makeRow(title: "Font Weight", trailing: weightButton))

        stack.addArrangedSubview(group1)

        // Grouped card 2: Alignment + Page View + Reset
        let group2 = makeGroupCard()
        let g2Stack = UIStackView()
        g2Stack.translatesAutoresizingMaskIntoConstraints = false
        g2Stack.axis = .vertical
        group2.addSubview(g2Stack)
        pin(g2Stack, inside: group2)

        alignControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            let vals: [String?] = [nil, "left", "justify"]
            self.mutateTypography { $0.textAlign = vals[self.alignControl.selectedSegmentIndex] }
        }, for: .valueChanged)
        g2Stack.addArrangedSubview(makeRow(title: "Alignment", trailing: alignControl))

        g2Stack.addArrangedSubview(makeSeparator())
        spreadControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            let val = self.spreadControl.selectedSegmentIndex == 1 ? "auto" : "none"
            self.mutateTypography { $0.spread = val }
        }, for: .valueChanged)
        g2Stack.addArrangedSubview(makeRow(title: "Page View", trailing: spreadControl))

        g2Stack.addArrangedSubview(makeSeparator())
        let resetBtn = UIButton(type: .system)
        var rCfg = UIButton.Configuration.plain()
        rCfg.title = "Reset Typography to Default"
        rCfg.baseForegroundColor = .systemRed
        rCfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        resetBtn.configuration = rCfg
        resetBtn.contentHorizontalAlignment = .leading
        resetBtn.addAction(UIAction { [weak self] _ in
            Haptics.medium()
            self?.resetTypography()
        }, for: .touchUpInside)
        g2Stack.addArrangedSubview(resetBtn)

        stack.addArrangedSubview(group2)
    }

    private func makeGroupCard() -> UIView {
        let card = UIView()
        card.backgroundColor = UIColor.secondarySystemGroupedBackground.withAlphaComponent(0.76)
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        return card
    }

    private func makeSeparator() -> UIView {
        let sep = UIView()
        sep.backgroundColor = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return sep
    }

    private func makeRow(title: String, trailing: UIView) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

        let lbl = UILabel()
        lbl.text = title
        lbl.font = .systemFont(ofSize: 15, weight: .regular)
        lbl.textColor = .label
        lbl.setContentHuggingPriority(.defaultLow, for: .horizontal)

        row.addArrangedSubview(lbl)
        row.addArrangedSubview(trailing)
        return row
    }

    private func configurePickerButton(_ btn: UIButton) {
        var cfg = UIButton.Configuration.plain()
        cfg.baseForegroundColor = .secondaryLabel
        cfg.indicator = .popup
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 4)
        btn.configuration = cfg
        btn.showsMenuAsPrimaryAction = true
    }

    private func pin(_ child: UIView, inside parent: UIView) {
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }

    // MARK: - Model Sync

    private func currentTypography() -> TypographyConfiguration {
        if scope == 0, let book = AppModel.shared.books.first(where: { $0.id == bookId }),
           let b = book.configuration?.typography {
            return b
        }
        return AppModel.shared.settings.typography
    }

    private func mutateTypography(_ edit: (inout TypographyConfiguration) -> Void) {
        if scope == 0 {
            var typo = currentTypography()
            edit(&typo)
            AppModel.shared.updateBookTypography(bookId: bookId, typography: typo)
        } else {
            AppModel.shared.updateGlobalSettings { s in
                edit(&s.typography)
            }
        }
        syncFromModel()
        onChanged?()
    }

    private func resetTypography() {
        if scope == 0 {
            AppModel.shared.updateBookTypography(bookId: bookId, typography: TypographyConfiguration())
        } else {
            AppModel.shared.updateGlobalSettings { s in
                s.typography = TypographyConfiguration()
            }
        }
        syncFromModel()
        onChanged?()
    }

    private func syncFromModel() {
        let bgIdx = AppModel.shared.settings.theme?.background ?? 0
        for card in themeCards {
            card.isSelectedTheme = (card.theme.rawValue == bgIdx)
        }

        let typo = currentTypography()
        let px = Int((typo.fontSize ?? "18px").replacingOccurrences(of: "px", with: "")) ?? 18
        fontSlider.value = Float(max(13, min(28, px)))
        fontValueLabel.text = "\(px)px"

        // Font menu
        let currentFont = typo.fontFamily ?? "Original"
        var fontCfg = fontPickerButton.configuration ?? .plain()
        fontCfg.title = currentFont
        fontPickerButton.configuration = fontCfg

        let builtIn = ["Original", "Georgia", "Charter", "Palatino", "Iowan Old Style", "New York", "-apple-system", "PingFang SC"]
        let custom = AppModel.shared.store.listCustomFonts().map { $0.deletingPathExtension().lastPathComponent }
        var fontActions: [UIMenuElement] = (builtIn + custom).map { name in
            UIAction(
                title: name == "-apple-system" ? "San Francisco" : name,
                state: (name == currentFont || (name == "Original" && typo.fontFamily == nil)) ? .on : .off
            ) { [weak self] _ in
                Haptics.selection()
                self?.mutateTypography { $0.fontFamily = (name == "Original") ? nil : name }
            }
        }
        fontActions.append(UIAction(title: "Import Custom Font…", image: UIImage(systemName: "plus")) { [weak self] _ in
            self?.presentFontImporter()
        })
        fontPickerButton.menu = UIMenu(title: "Reading Font", children: fontActions)

        // Line height menu
        let lh = typo.lineHeight ?? 1.6
        var lhCfg = lineHeightButton.configuration ?? .plain()
        lhCfg.title = String(format: "%.1f×", lh)
        lineHeightButton.configuration = lhCfg
        let lhChoices: [Double] = [1.2, 1.4, 1.6, 1.8, 2.0, 2.2]
        lineHeightButton.menu = UIMenu(title: "Line Spacing", children: lhChoices.map { val in
            UIAction(title: String(format: "%.1f×", val), state: abs(val - lh) < 0.05 ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.mutateTypography { $0.lineHeight = val }
            }
        })

        // Font weight menu
        let wt = typo.fontWeight ?? 400
        let wtChoices: [(String, Int)] = [("Light", 300), ("Regular", 400), ("Medium", 500), ("Semibold", 600)]
        var wtCfg = weightButton.configuration ?? .plain()
        wtCfg.title = wtChoices.first(where: { $0.1 == wt })?.0 ?? "Regular"
        weightButton.configuration = wtCfg
        weightButton.menu = UIMenu(title: "Font Weight", children: wtChoices.map { label, val in
            UIAction(title: label, state: val == wt ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.mutateTypography { $0.fontWeight = val }
            }
        })

        // Alignment
        switch typo.textAlign {
        case "left":    alignControl.selectedSegmentIndex = 1
        case "justify": alignControl.selectedSegmentIndex = 2
        default:        alignControl.selectedSegmentIndex = 0
        }

        // Spread
        spreadControl.selectedSegmentIndex = (typo.spread == "auto" || typo.spread == "always") ? 1 : 0
    }

    private func presentFontImporter() {
        let ttf = UTType(filenameExtension: "ttf") ?? .font
        let otf = UTType(filenameExtension: "otf") ?? .font
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [ttf, otf, .font], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in
            try? await AppModel.shared.importLocalFile(at: url)
            let family = url.deletingPathExtension().lastPathComponent
            mutateTypography { $0.fontFamily = family }
            Haptics.success()
        }
    }
}

private final class ThemeCardButton: UIControl {
    let theme: ReaderTheme
    private let aaLabel = UILabel()
    private let nameLabel = UILabel()

    var isSelectedTheme: Bool = false {
        didSet { updateBorder() }
    }

    init(theme: ReaderTheme) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = theme.previewBackground
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)

        let stack = UIStackView(arrangedSubviews: [aaLabel, nameLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 2
        stack.isUserInteractionEnabled = false
        addSubview(stack)

        aaLabel.text = "Aa"
        aaLabel.font = UIFont(name: "Georgia-Bold", size: 18) ?? .boldSystemFont(ofSize: 18)
        aaLabel.textColor = theme.previewForeground

        nameLabel.text = theme.title
        nameLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        nameLabel.textColor = theme.previewForeground.withAlphaComponent(0.76)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.93, y: 0.93) : .identity
            }
        }
    }

    private func updateBorder() {
        layer.borderWidth = isSelectedTheme ? 2.5 : 0.5
        layer.borderColor = isSelectedTheme
            ? UIColor.systemBlue.cgColor
            : UIColor.separator.cgColor
    }
}
