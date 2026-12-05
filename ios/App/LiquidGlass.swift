import UIKit

// Native iOS 26 Liquid Glass design helpers, haptics, reader themes, and reusable book cover view.
// Uses real iOS 26 UIGlassEffect / UIGlassContainerEffect / UIButton.Configuration.glass()
// with crisp translucent material fallbacks on iOS 17–18.

enum Haptics {
    @MainActor static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @MainActor static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    @MainActor static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    @MainActor static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    @MainActor static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

enum Glass {
    /// Creates a floating Liquid Glass surface on iOS 26 (or translucent systemChromeMaterial on iOS 17–18).
    @MainActor
    static func surface(
        cornerRadius: CGFloat,
        interactive: Bool = false,
        tint: UIColor? = nil
    ) -> UIVisualEffectView {
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect()
            effect.isInteractive = interactive
            if let tint {
                effect.tintColor = tint
            }
            let view = UIVisualEffectView(effect: effect)
            view.layer.cornerRadius = cornerRadius
            view.layer.cornerCurve = .continuous
            return view
        } else {
            let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
            view.layer.cornerRadius = cornerRadius
            view.layer.cornerCurve = .continuous
            view.clipsToBounds = true
            view.layer.borderWidth = 0.5
            view.layer.borderColor = UIColor.separator.cgColor
            return view
        }
    }

    /// Groups adjacent glass controls into one cohesive optical glass space on iOS 26.
    @MainActor
    static func container() -> UIVisualEffectView {
        if #available(iOS 26.0, *) {
            return UIVisualEffectView(effect: UIGlassContainerEffect())
        } else {
            return UIVisualEffectView(effect: nil)
        }
    }

    /// Creates a native Liquid Glass UIButton with tactile press animation and haptic tap feedback.
    @MainActor
    static func button(
        title: String? = nil,
        systemImage: String? = nil,
        prominent: Bool = false,
        tint: UIColor? = nil,
        cornerStyle: UIButton.Configuration.CornerStyle = .capsule,
        pointSize: CGFloat = 15,
        weight: UIImage.SymbolWeight = .semibold
    ) -> UIButton {
        var config: UIButton.Configuration
        if #available(iOS 26.0, *) {
            config = prominent ? .prominentGlass() : .glass()
        } else {
            config = prominent ? .filled() : .gray()
        }
        config.cornerStyle = cornerStyle
        config.title = title
        if let systemImage {
            let sym = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            config.image = UIImage(systemName: systemImage, withConfiguration: sym)
            config.imagePadding = title == nil ? 0 : 6
        }
        if let tint {
            config.baseBackgroundColor = tint
        }
        if prominent {
            config.baseForegroundColor = .white
        }
        let btn = UIButton(configuration: config)
        btn.configurationUpdateHandler = { button in
            let pressed = button.isHighlighted
            UIView.animate(withDuration: 0.16, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                button.transform = pressed ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
                button.alpha = button.isEnabled ? 1.0 : 0.45
            }
        }
        btn.addAction(UIAction { _ in Haptics.light() }, for: .touchDown)
        return btn
    }

    /// Creates a circular icon-only Liquid Glass button (e.g. Back, Close, Search).
    @MainActor
    static func circleIconButton(
        systemImage: String,
        accessibilityLabel: String,
        pointSize: CGFloat = 16,
        weight: UIImage.SymbolWeight = .semibold
    ) -> UIButton {
        let btn = button(
            title: nil,
            systemImage: systemImage,
            prominent: false,
            cornerStyle: .capsule,
            pointSize: pointSize,
            weight: weight
        )
        btn.accessibilityLabel = accessibilityLabel
        return btn
    }
}

/// Four Apple Books–inspired reading themes persisted via `GlobalSettings.theme.background` (0..3).
enum ReaderTheme: Int, CaseIterable {
    case light = 0
    case sepia = 1
    case gray = 2
    case black = 3

    var title: String {
        switch self {
        case .light: return "Light"
        case .sepia: return "Sepia"
        case .gray:  return "Gray"
        case .black: return "Black"
        }
    }

    var bgHex: String {
        switch self {
        case .light: return "#fcfbf8"
        case .sepia: return "#f6efe2"
        case .gray:  return "#3b3d42"
        case .black: return "#000000"
        }
    }

    var fgHex: String {
        switch self {
        case .light: return "#1b1917"
        case .sepia: return "#2c2116"
        case .gray:  return "#eceef2"
        case .black: return "#e5e5ea"
        }
    }

    var isDark: Bool {
        self == .gray || self == .black
    }

    var previewBackground: UIColor { UIColor.fromHex(bgHex) }
    var previewForeground: UIColor { UIColor.fromHex(fgHex) }

    func resolved(for traitCollection: UITraitCollection) -> [String: Any] {
        if self == .light && traitCollection.userInterfaceStyle == .dark {
            // Respect system Dark Mode when user is on default Light theme
            return ["dark": true, "bg": "#151618", "fg": "#ebeae6"]
        }
        return ["dark": isDark, "bg": bgHex, "fg": fgHex]
    }
}

extension AnnotationColor {
    var uiColor: UIColor {
        switch self {
        case .yellow: return UIColor(red: 0.96, green: 0.76, blue: 0.12, alpha: 1)
        case .red:    return UIColor(red: 0.96, green: 0.34, blue: 0.31, alpha: 1)
        case .green:  return UIColor(red: 0.20, green: 0.78, blue: 0.35, alpha: 1)
        case .blue:   return UIColor(red: 0.14, green: 0.52, blue: 0.98, alpha: 1)
        }
    }
}

extension UIColor {
    static func fromHex(_ hex: String) -> UIColor {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var rgb: UInt64 = 0
        guard Scanner(string: s).scanHexInt64(&rgb), s.count == 6 else { return .systemBackground }
        return UIColor(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// UIView backed directly by CAGradientLayer so its gradient always tracks Auto Layout bounds automatically.
private final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    var gradientLayer: CAGradientLayer { layer as! CAGradientLayer }
}

/// Rounded, shadowed book cover view with loaded cover art OR deterministic editorial gradient,
/// subtle spine sheen, floating `%` badge, offline/cloud status badge, and active download spinner.
final class CoverArtView: UIView {
    private let shadowLayerView = UIView()
    private let clipView = GradientView()
    private let spineHighlight = UIView()
    private let imageView = UIImageView()
    private let fallbackTitle = UILabel()
    private let fallbackAuthor = UILabel()
    private let pctBadge = UILabel()
    private let statusBadge = UIView()
    private let statusIcon = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    private var compact: Bool = false
    private var titleLeading: NSLayoutConstraint?
    private var titleTrailing: NSLayoutConstraint?
    private var authorLeading: NSLayoutConstraint?
    private var authorTrailing: NSLayoutConstraint?

    private static let palettes: [(UIColor, UIColor)] = [
        (UIColor(red: 0.14, green: 0.26, blue: 0.44, alpha: 1), UIColor(red: 0.06, green: 0.12, blue: 0.22, alpha: 1)), // Navy
        (UIColor(red: 0.58, green: 0.25, blue: 0.13, alpha: 1), UIColor(red: 0.29, green: 0.11, blue: 0.05, alpha: 1)), // Rust
        (UIColor(red: 0.19, green: 0.38, blue: 0.14, alpha: 1), UIColor(red: 0.08, green: 0.18, blue: 0.06, alpha: 1)), // Forest
        (UIColor(red: 0.35, green: 0.17, blue: 0.54, alpha: 1), UIColor(red: 0.15, green: 0.07, blue: 0.26, alpha: 1)), // Plum
        (UIColor(red: 0.16, green: 0.34, blue: 0.40, alpha: 1), UIColor(red: 0.07, green: 0.16, blue: 0.20, alpha: 1)), // Slate Teal
        (UIColor(red: 0.48, green: 0.18, blue: 0.31, alpha: 1), UIColor(red: 0.23, green: 0.07, blue: 0.15, alpha: 1)), // Burgundy
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        backgroundColor = .clear

        shadowLayerView.translatesAutoresizingMaskIntoConstraints = false
        shadowLayerView.backgroundColor = .clear
        shadowLayerView.layer.shadowColor = UIColor.black.cgColor
        shadowLayerView.layer.shadowOpacity = 0.22
        shadowLayerView.layer.shadowRadius = 12
        shadowLayerView.layer.shadowOffset = CGSize(width: 0, height: 6)
        addSubview(shadowLayerView)

        clipView.translatesAutoresizingMaskIntoConstraints = false
        clipView.layer.cornerRadius = 13
        clipView.layer.cornerCurve = .continuous
        clipView.clipsToBounds = true
        clipView.gradientLayer.startPoint = CGPoint(x: 0.1, y: 0.0)
        clipView.gradientLayer.endPoint = CGPoint(x: 0.9, y: 1.0)
        shadowLayerView.addSubview(clipView)

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        clipView.addSubview(imageView)

        spineHighlight.translatesAutoresizingMaskIntoConstraints = false
        spineHighlight.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        clipView.addSubview(spineHighlight)

        fallbackTitle.translatesAutoresizingMaskIntoConstraints = false
        fallbackTitle.textColor = .white
        fallbackTitle.numberOfLines = 4
        fallbackTitle.lineBreakMode = .byTruncatingTail
        fallbackTitle.adjustsFontSizeToFitWidth = true
        fallbackTitle.minimumScaleFactor = 0.72
        fallbackTitle.font = UIFont(name: "Georgia-Bold", size: 15) ?? .boldSystemFont(ofSize: 15)
        clipView.addSubview(fallbackTitle)

        fallbackAuthor.translatesAutoresizingMaskIntoConstraints = false
        fallbackAuthor.textColor = UIColor.white.withAlphaComponent(0.80)
        fallbackAuthor.numberOfLines = 2
        fallbackAuthor.lineBreakMode = .byTruncatingTail
        fallbackAuthor.font = .systemFont(ofSize: 11, weight: .medium)
        clipView.addSubview(fallbackAuthor)

        pctBadge.translatesAutoresizingMaskIntoConstraints = false
        pctBadge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        pctBadge.textColor = .white
        pctBadge.textAlignment = .center
        pctBadge.backgroundColor = UIColor.black.withAlphaComponent(0.54)
        pctBadge.layer.cornerRadius = 9
        pctBadge.layer.cornerCurve = .continuous
        pctBadge.clipsToBounds = true
        clipView.addSubview(pctBadge)

        statusBadge.translatesAutoresizingMaskIntoConstraints = false
        statusBadge.layer.cornerRadius = 12
        statusBadge.layer.cornerCurve = .continuous
        statusBadge.layer.shadowColor = UIColor.black.cgColor
        statusBadge.layer.shadowOpacity = 0.25
        statusBadge.layer.shadowRadius = 4
        statusBadge.layer.shadowOffset = CGSize(width: 0, height: 2)
        clipView.addSubview(statusBadge)

        statusIcon.translatesAutoresizingMaskIntoConstraints = false
        statusIcon.contentMode = .scaleAspectFit
        statusBadge.addSubview(statusIcon)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = .white
        spinner.hidesWhenStopped = true
        clipView.addSubview(spinner)

        let tLead = fallbackTitle.leadingAnchor.constraint(equalTo: clipView.leadingAnchor, constant: 11)
        let tTrail = fallbackTitle.trailingAnchor.constraint(equalTo: clipView.trailingAnchor, constant: -11)
        let aLead = fallbackAuthor.leadingAnchor.constraint(equalTo: clipView.leadingAnchor, constant: 11)
        let aTrail = fallbackAuthor.trailingAnchor.constraint(equalTo: clipView.trailingAnchor, constant: -38)
        titleLeading = tLead
        titleTrailing = tTrail
        authorLeading = aLead
        authorTrailing = aTrail

        NSLayoutConstraint.activate([
            shadowLayerView.topAnchor.constraint(equalTo: topAnchor),
            shadowLayerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            shadowLayerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            shadowLayerView.bottomAnchor.constraint(equalTo: bottomAnchor),

            clipView.topAnchor.constraint(equalTo: shadowLayerView.topAnchor),
            clipView.leadingAnchor.constraint(equalTo: shadowLayerView.leadingAnchor),
            clipView.trailingAnchor.constraint(equalTo: shadowLayerView.trailingAnchor),
            clipView.bottomAnchor.constraint(equalTo: shadowLayerView.bottomAnchor),

            imageView.topAnchor.constraint(equalTo: clipView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: clipView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),

            spineHighlight.topAnchor.constraint(equalTo: clipView.topAnchor),
            spineHighlight.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            spineHighlight.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),
            spineHighlight.widthAnchor.constraint(equalToConstant: 3),

            aLead,
            aTrail,
            fallbackAuthor.bottomAnchor.constraint(equalTo: clipView.bottomAnchor, constant: -10),

            tLead,
            tTrail,
            fallbackTitle.bottomAnchor.constraint(equalTo: fallbackAuthor.topAnchor, constant: -3),

            pctBadge.topAnchor.constraint(equalTo: clipView.topAnchor, constant: 8),
            pctBadge.trailingAnchor.constraint(equalTo: clipView.trailingAnchor, constant: -8),
            pctBadge.heightAnchor.constraint(equalToConstant: 18),
            pctBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 34),

            statusBadge.trailingAnchor.constraint(equalTo: clipView.trailingAnchor, constant: -8),
            statusBadge.bottomAnchor.constraint(equalTo: clipView.bottomAnchor, constant: -8),
            statusBadge.widthAnchor.constraint(equalToConstant: 24),
            statusBadge.heightAnchor.constraint(equalToConstant: 24),

            statusIcon.centerXAnchor.constraint(equalTo: statusBadge.centerXAnchor),
            statusIcon.centerYAnchor.constraint(equalTo: statusBadge.centerYAnchor),
            statusIcon.widthAnchor.constraint(equalToConstant: 13),
            statusIcon.heightAnchor.constraint(equalToConstant: 13),

            spinner.centerXAnchor.constraint(equalTo: clipView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: clipView.centerYAnchor),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shadowLayerView.layer.shadowPath = UIBezierPath(
            roundedRect: bounds,
            cornerRadius: clipView.layer.cornerRadius
        ).cgPath
    }

    func configure(book: BookRecord, isCached: Bool, isDownloading: Bool, compact: Bool = false) {
        self.compact = compact
        clipView.layer.cornerRadius = compact ? 10 : 13
        fallbackTitle.font = UIFont(name: "Georgia-Bold", size: compact ? 10 : 15) ?? .boldSystemFont(ofSize: compact ? 10 : 15)
        fallbackTitle.numberOfLines = compact ? 2 : 4
        fallbackAuthor.font = .systemFont(ofSize: compact ? 8 : 11, weight: .medium)
        titleLeading?.constant = compact ? 7 : 11
        titleTrailing?.constant = compact ? -7 : -11
        authorLeading?.constant = compact ? 7 : 11
        authorTrailing?.constant = compact ? -7 : -38

        // Stable palette index per book ID
        let hash = book.id.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let pair = Self.palettes[abs(hash) % Self.palettes.count]
        clipView.backgroundColor = pair.0
        clipView.gradientLayer.colors = [pair.0.cgColor, pair.1.cgColor]

        if let data = AppModel.shared.store.readCoverFile(for: book.id), let img = UIImage(data: data) {
            imageView.image = img
            imageView.isHidden = false
            fallbackTitle.isHidden = true
            fallbackAuthor.isHidden = true
        } else {
            imageView.image = nil
            imageView.isHidden = true
            fallbackTitle.text = book.displayTitle
            fallbackAuthor.text = book.displayAuthor
            fallbackTitle.isHidden = false
            fallbackAuthor.isHidden = book.displayAuthor.isEmpty
        }

        pctBadge.isHidden = compact
        pctBadge.text = " \(book.progressPercent)% "

        statusBadge.isHidden = compact || isDownloading
        if isCached {
            statusBadge.backgroundColor = UIColor.white.withAlphaComponent(0.92)
            statusIcon.tintColor = UIColor.black
            statusIcon.image = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        } else {
            statusBadge.backgroundColor = UIColor.black.withAlphaComponent(0.62)
            statusIcon.tintColor = .white
            statusIcon.image = UIImage(systemName: "icloud.and.arrow.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        }

        if isDownloading {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
    }
}
