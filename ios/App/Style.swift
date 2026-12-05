import CoreText
import UIKit

// Design tokens and UIKit primitives matching ios/App/Web/index.html to the pixel.
// Square corners everywhere, 1px rules, Core Text baselines matching WebKit's line box rules.

extension UIColor {
    static func pair(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1) -> UIColor {
        func c(_ v: UInt32) -> UIColor {
            UIColor(
                red: CGFloat((v >> 16) & 255) / 255,
                green: CGFloat((v >> 8) & 255) / 255,
                blue: CGFloat(v & 255) / 255,
                alpha: alpha
            )
        }
        return UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) }
    }

    static let ground = pair(0xeef0f2, 0x111315)
    static let panel = pair(0xffffff, 0x1a1d20)
    static let ink = pair(0x14171a, 0xe8eaec)
    static let muted = pair(0x59626b, 0x9ea6ae)
    static let rule = pair(0xd3d8dd, 0x33393f)

    static let stWarn = pair(0xf2a900, 0xffb81c)
    static let stWarnText = pair(0x14171a, 0x111315)
    static let stBad = pair(0xc8102e, 0xff4d5a)

    static let hlYellow = pair(0xd97706, 0xf59e0b, alpha: 0.24)
    static let hlYellowBar = pair(0xd97706, 0xf59e0b)
    static let hlRed = pair(0xdc2626, 0xf87171, alpha: 0.24)
    static let hlRedBar = pair(0xdc2626, 0xf87171)
    static let hlGreen = pair(0x16a34a, 0x4ade80, alpha: 0.24)
    static let hlGreenBar = pair(0x16a34a, 0x4ade80)
    static let hlBlue = pair(0x2563eb, 0x60a5fa, alpha: 0.24)
    static let hlBlueBar = pair(0x2563eb, 0x60a5fa)

    static func highlightFill(_ color: AnnotationColor) -> UIColor {
        switch color {
        case .yellow: return .hlYellow
        case .red: return .hlRed
        case .green: return .hlGreen
        case .blue: return .hlBlue
        }
    }

    static func highlightBar(_ color: AnnotationColor) -> UIColor {
        switch color {
        case .yellow: return .hlYellowBar
        case .red: return .hlRedBar
        case .green: return .hlGreenBar
        case .blue: return .hlBlueBar
        }
    }
}

enum Fonts {
    private static var cache: [String: CTFont] = [:]
    private static var registeredArchivo = false

    static func registerBundledFonts() {
        guard !registeredArchivo else { return }
        registeredArchivo = true
        if let url = Bundle.main.url(forResource: "Archivo", withExtension: "ttf", subdirectory: "Fonts")
            ?? Bundle.main.url(forResource: "Archivo", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func pingFangName(_ weight: Int) -> String {
        weight >= 600 ? "PingFangSC-Semibold" : weight >= 500 ? "PingFangSC-Medium" : "PingFangSC-Regular"
    }

    static func font(_ size: CGFloat, _ weight: Int, numeric: Bool = false) -> CTFont {
        registerBundledFonts()
        let key = "\(size)-\(weight)-\(numeric)"
        if let f = cache[key] { return f }

        let base: CTFont
        if numeric {
            let desc = CTFontDescriptorCreateWithAttributes([
                kCTFontFamilyNameAttribute: "Archivo",
                kCTFontSizeAttribute: size,
                kCTFontFeatureSettingsAttribute: [
                    [
                        kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
                        kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector,
                    ]
                ],
                kCTFontCascadeListAttribute: [
                    CTFontDescriptorCreateWithNameAndSize(pingFangName(weight) as CFString, size),
                ],
            ] as CFDictionary)
            let varAxes: [CFNumber: CFNumber] = [
                NSNumber(value: 0x77676874): NSNumber(value: Double(weight)), // 'wght'
            ]
            let varDesc = CTFontDescriptorCreateCopyWithVariation(desc, 0x77676874 as CFNumber, CGFloat(weight))
            _ = varAxes
            base = CTFontCreateWithFontDescriptor(varDesc, size, nil)
        } else {
            base = CTFontCreateWithName(pingFangName(weight) as CFString, size, nil)
        }
        cache[key] = base
        return base
    }

    static func ui(_ size: CGFloat, _ weight: Int, numeric: Bool = false) -> UIFont {
        font(size, weight, numeric: numeric) as UIFont
    }
}

/// Core Text single-line label matching WebKit's exact baseline calculation.
final class Label: UIView {
    var text: String { didSet { accessibilityLabel = text; setNeedsDisplay() } }
    var color: UIColor { didSet { setNeedsDisplay() } }
    var centred = false
    var rightAligned = false
    let size: CGFloat, weight: Int, lineHeight: CGFloat, numeric: Bool

    init(
        _ text: String = "",
        size: CGFloat = 15,
        weight: Int = 400,
        color: UIColor = .ink,
        lineHeight: CGFloat = 22,
        numeric: Bool = false
    ) {
        self.text = text
        self.size = size
        self.weight = weight
        self.color = color
        self.lineHeight = lineHeight
        self.numeric = numeric
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .topLeft
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityLabel = text
    }

    required init?(coder: NSCoder) { fatalError() }

    private func ctLine(_ color: CGColor? = nil) -> CTLine {
        var attrs: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): Fonts.font(size, weight, numeric: numeric),
        ]
        if let color { attrs[.init(kCTForegroundColorAttributeName as String)] = color }
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    var naturalWidth: CGFloat {
        CGFloat(CTLineGetTypographicBounds(ctLine(), nil, nil, nil)).rounded(.up)
    }

    private var drawnWidth: CGFloat = -1
    override func layoutSubviews() {
        super.layoutSubviews()
        if drawnWidth != bounds.width {
            drawnWidth = bounds.width
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !text.isEmpty else { return }
        let font = Fonts.font(size, weight, numeric: numeric)
        let ascent = CTFontGetAscent(font).rounded(.up)
        let descent = CTFontGetDescent(font).rounded(.up)
        let half = ((lineHeight - (ascent + descent)) / 2).rounded(.down)
        let cg = color.resolvedColor(with: traitCollection).cgColor
        var ct = ctLine(cg)
        var width = CGFloat(CTLineGetTypographicBounds(ct, nil, nil, nil))
        if bounds.width > 0 && width > bounds.width + 0.5 {
            let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): cg,
            ]))
            if let cut = CTLineCreateTruncatedLine(ct, Double(bounds.width), .end, dots) {
                ct = cut
                width = CGFloat(CTLineGetTypographicBounds(ct, nil, nil, nil))
            }
        }
        let x: CGFloat
        if centred { x = ((bounds.width - width) / 2).rounded(.down) }
        else if rightAligned { x = (bounds.width - width).rounded(.down) }
        else { x = 0 }

        ctx.textMatrix = .identity
        ctx.translateBy(x: x, y: half + ascent)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(ct, ctx)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        setNeedsDisplay()
    }
}

/// Multi-line wrapped label with explicit CSS line height, used for book descriptions, quotes, and notes.
final class WrappedLabel: UILabel {
    private let lh: CGFloat
    private let sz: CGFloat
    private let wt: Int

    init(_ text: String = "", size: CGFloat = 15, weight: Int = 400, color: UIColor = .ink, lineHeight: CGFloat = 22, maxLines: Int = 0) {
        self.lh = lineHeight
        self.sz = size
        self.wt = weight
        super.init(frame: .zero)
        numberOfLines = maxLines
        lineBreakMode = .byTruncatingTail
        textColor = color
        setText(text, color: color)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setText(_ value: String, color: UIColor? = nil) {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lh
        style.maximumLineHeight = lh
        style.lineBreakMode = numberOfLines == 0 ? .byWordWrapping : .byTruncatingTail
        let font = Fonts.ui(sz, wt)
        let baseline = ((lh - font.lineHeight) / 2).rounded(.down)
        attributedText = NSAttributedString(string: value, attributes: [
            .font: font,
            .foregroundColor: color ?? textColor ?? UIColor.ink,
            .paragraphStyle: style,
            .baselineOffset: baseline,
        ])
        accessibilityLabel = value
    }

    func heightForWidth(_ width: CGFloat) -> CGFloat {
        guard width > 0 else { return lh }
        let s = sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return ceil(s.height)
    }
}

/// Plain flat view for rules, sheets, pips, and progress bars.
final class Box: UIView {
    init(_ color: UIColor) {
        super.init(frame: .zero)
        backgroundColor = color
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Square-stroke SVG icons matching Web/index.html.
enum Icon {
    static let back = "M15 5l-7 7 7 7"
    static let plus = "M12 5v14M5 12h14"
    static let sync = "M4 9h15M15 5l4 4-4 4M20 15H5M9 11l-4 4 4 4"
    static let settings = "M4 7h16M4 17h16M9 4v6M15 14v6"
    static let search = "M4 4h11v11H4zM15 15l5 5"
    static let toc = "M4 6h16M4 12h12M4 18h16"
    static let close = "M6 6l12 12M18 6L6 18"

    static func path(_ d: String) -> UIBezierPath {
        let p = UIBezierPath()
        var tokens: [String] = []
        var cur = ""
        for ch in d {
            if ch.isLetter {
                if !cur.isEmpty { tokens.append(cur); cur = "" }
                tokens.append(String(ch))
            } else if ch == " " || ch == "," {
                if !cur.isEmpty { tokens.append(cur); cur = "" }
            } else if ch == "-" {
                if !cur.isEmpty { tokens.append(cur) }
                cur = "-"
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { tokens.append(cur) }
        var i = 0
        var cmd = "M"
        var pt = CGPoint.zero
        var startPt = CGPoint.zero
        func num() -> CGFloat {
            defer { i += 1 }
            return i < tokens.count ? CGFloat(Double(tokens[i]) ?? 0) : 0
        }
        while i < tokens.count {
            if let first = tokens[i].first, first.isLetter {
                cmd = tokens[i]
                i += 1
                if cmd == "z" || cmd == "Z" {
                    p.close()
                    pt = startPt
                    continue
                }
            }
            let rel = cmd == cmd.lowercased()
            switch cmd.uppercased() {
            case "M":
                let x = num(), y = num()
                pt = rel ? CGPoint(x: pt.x + x, y: pt.y + y) : CGPoint(x: x, y: y)
                startPt = pt
                p.move(to: pt)
                cmd = rel ? "l" : "L"
            case "L":
                let x = num(), y = num()
                pt = rel ? CGPoint(x: pt.x + x, y: pt.y + y) : CGPoint(x: x, y: y)
                p.addLine(to: pt)
            case "H":
                let x = num()
                pt = CGPoint(x: rel ? pt.x + x : x, y: pt.y)
                p.addLine(to: pt)
            case "V":
                let y = num()
                pt = CGPoint(x: pt.x, y: rel ? pt.y + y : y)
                p.addLine(to: pt)
            default:
                i += 1
            }
        }
        return p
    }
}

final class IconView: UIView {
    private let shape = CAShapeLayer()
    var tint: UIColor { didSet { update() } }
    let d: String, size: CGFloat

    init(_ d: String, size: CGFloat = 18, tint: UIColor = .ink) {
        self.d = d
        self.size = size
        self.tint = tint
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        isUserInteractionEnabled = false
        shape.fillColor = nil
        shape.lineCap = .square
        shape.lineJoin = .miter
        layer.addSublayer(shape)
        update()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func update() {
        let path = Icon.path(d)
        path.apply(CGAffineTransform(scaleX: size / 24, y: size / 24))
        shape.path = path.cgPath
        shape.lineWidth = 2 * size / 24
        shape.strokeColor = tint.resolvedColor(with: traitCollection).cgColor
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        update()
    }
}

final class IconButton: UIControl {
    let iconView: IconView
    private let ruleView: Box
    private let ruleOnRight: Bool
    var onTap: (() -> Void)?

    init(_ path: String, iconSize: CGFloat = 18, label: String, ruleOnRight: Bool = false) {
        self.iconView = IconView(path, size: iconSize, tint: .ink)
        self.ruleView = Box(.rule)
        self.ruleOnRight = ruleOnRight
        super.init(frame: .zero)
        backgroundColor = .panel
        addSubview(iconView)
        addSubview(ruleView)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = label
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1 }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        iconView.frame = CGRect(
            x: ((bounds.width - iconView.size) / 2).rounded(.down),
            y: ((bounds.height - iconView.size) / 2).rounded(.down),
            width: iconView.size,
            height: iconView.size
        )
        ruleView.frame = ruleOnRight
            ? CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height)
            : CGRect(x: 0, y: 0, width: 1, height: bounds.height)
    }

    @objc private func tapped() { onTap?() }
}

final class BarTextButton: UIControl {
    let titleLabel: Label
    private let leftRule = Box(.rule)
    var showLeftRule: Bool { didSet { leftRule.isHidden = !showLeftRule } }
    var filled = false { didSet { refreshColors() } }
    var onTap: (() -> Void)?

    init(_ text: String, size: CGFloat = 13, weight: Int = 600, showLeftRule: Bool = true, numeric: Bool = false) {
        self.titleLabel = Label(text, size: size, weight: weight, color: .ink, lineHeight: 18, numeric: numeric)
        self.showLeftRule = showLeftRule
        super.init(frame: .zero)
        backgroundColor = .panel
        titleLabel.centred = true
        titleLabel.isAccessibilityElement = false
        addSubview(titleLabel)
        addSubview(leftRule)
        leftRule.isHidden = !showLeftRule
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = text
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTitle(_ text: String) {
        titleLabel.text = text
        accessibilityLabel = text
    }

    private func refreshColors() {
        backgroundColor = filled ? .ink : .panel
        titleLabel.color = filled ? .panel : .ink
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1 }
    }

    var naturalWidth: CGFloat { 28 + titleLabel.naturalWidth }

    override func layoutSubviews() {
        super.layoutSubviews()
        let lh = titleLabel.lineHeight
        titleLabel.frame = CGRect(x: 0, y: ((bounds.height - lh) / 2).rounded(.down), width: bounds.width, height: lh)
        leftRule.frame = CGRect(x: 0, y: 0, width: 1, height: bounds.height)
    }

    @objc private func tapped() { onTap?() }
}

final class FlatButton: UIControl {
    private let label: Label
    private let border = CALayer()
    var primary: Bool { didSet { updateStyle() } }
    var onTap: (() -> Void)?

    init(_ text: String, primary: Bool = true) {
        self.primary = primary
        self.label = Label(text, size: 14, weight: 600, color: primary ? .panel : .ink, lineHeight: 20)
        super.init(frame: .zero)
        label.centred = true
        label.isAccessibilityElement = false
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = text
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTitle(_ text: String) {
        label.text = text
        accessibilityLabel = text
    }

    private func updateStyle() {
        backgroundColor = primary ? .ink : .panel
        label.color = primary ? .panel : .ink
        layer.borderWidth = primary ? 0 : 1
        layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor
    }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = CGRect(x: 8, y: ((bounds.height - 20) / 2).rounded(.down), width: bounds.width - 16, height: 20)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateStyle()
    }

    @objc private func tapped() { onTap?() }
}

/// Square Swiss segmented control with shared 1px borders and ink-filled active cell.
final class SwissSegmented: UIView {
    private var buttons: [BarTextButton] = []
    private let outerBorder = UIView()
    var selectedIndex: Int = 0 { didSet { updateSelection() } }
    var onSelect: ((Int) -> Void)?

    init(items: [String], selected: Int = 0) {
        self.selectedIndex = selected
        super.init(frame: .zero)
        backgroundColor = .panel
        layer.borderWidth = 1
        layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor
        for (idx, title) in items.enumerated() {
            let btn = BarTextButton(title, size: 13, weight: 600, showLeftRule: idx > 0)
            btn.onTap = { [weak self] in
                guard let self else { return }
                self.selectedIndex = idx
                self.onSelect?(idx)
            }
            buttons.append(btn)
            addSubview(btn)
        }
        updateSelection()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateSelection() {
        for (i, b) in buttons.enumerated() {
            b.filled = (i == selectedIndex)
        }
    }

    var naturalWidth: CGFloat {
        buttons.reduce(2) { $0 + max(52, $1.titleLabel.naturalWidth + 24) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let innerW = bounds.width - 2
        let innerH = bounds.height - 2
        guard !buttons.isEmpty, innerW > 0 else { return }
        let widths = buttons.map { max(52, $0.titleLabel.naturalWidth + 24) }
        let total = widths.reduce(0, +)
        var x: CGFloat = 1
        for (i, b) in buttons.enumerated() {
            let w: CGFloat = (i == buttons.count - 1)
                ? (bounds.width - 1 - x)
                : ((widths[i] / total) * innerW).rounded()
            b.frame = CGRect(x: x, y: 1, width: w, height: innerH)
            x += w
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor
    }
}

/// Square Swiss stepper: [ - | value | + ]
final class SwissStepper: UIView {
    private let minusBtn = BarTextButton("−", size: 18, weight: 600, showLeftRule: false)
    private let valLabel = Label("", size: 14, weight: 600, color: .ink, lineHeight: 18, numeric: true)
    private let plusBtn = BarTextButton("+", size: 18, weight: 600, showLeftRule: true)
    private let leftRule = Box(.rule)
    var onStep: ((Int) -> Void)?

    init(valueText: String) {
        super.init(frame: .zero)
        backgroundColor = .panel
        layer.borderWidth = 1
        layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor
        valLabel.centred = true
        valLabel.text = valueText
        minusBtn.accessibilityLabel = "Decrease"
        plusBtn.accessibilityLabel = "Increase"
        minusBtn.onTap = { [weak self] in self?.onStep?(-1) }
        plusBtn.onTap = { [weak self] in self?.onStep?(1) }
        addSubview(minusBtn)
        addSubview(leftRule)
        addSubview(valLabel)
        addSubview(plusBtn)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setValue(_ text: String) {
        valLabel.text = text
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height - 2
        let btnW: CGFloat = 36
        let midW = max(56, bounds.width - 2 - btnW * 2)
        minusBtn.frame = CGRect(x: 1, y: 1, width: btnW, height: h)
        leftRule.frame = CGRect(x: 1 + btnW, y: 1, width: 1, height: h)
        valLabel.frame = CGRect(x: 1 + btnW + 1, y: 1 + ((h - 18) / 2).rounded(.down), width: midW - 1, height: 18)
        plusBtn.frame = CGRect(x: bounds.width - 1 - btnW, y: 1, width: btnW, height: h)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor
    }
}
