import UIKit

// Native iOS 26 Liquid Glass onboarding / Google Sign-In screen.

final class SignInController: UIViewController {
    var onSignedIn: (() -> Void)?

    private let bgGradient = CAGradientLayer()
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let signInButton = Glass.button(
        title: "Continue with Google",
        systemImage: "person.crop.circle.badge.checkmark",
        prominent: true,
        tint: .systemBlue,
        cornerStyle: .capsule,
        pointSize: 17,
        weight: .semibold
    )
    private let errorLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        bgGradient.startPoint = CGPoint(x: 0.0, y: 0.0)
        bgGradient.endPoint = CGPoint(x: 1.0, y: 0.85)
        view.layer.addSublayer(bgGradient)
        updateGradientColors()

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 22
        stack.alignment = .fill
        scrollView.addSubview(stack)

        // App icon badge
        let iconWrap = UIView()
        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        let iconBadge = UIView()
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.backgroundColor = UIColor(red: 0.10, green: 0.16, blue: 0.27, alpha: 1)
        iconBadge.layer.cornerRadius = 20
        iconBadge.layer.cornerCurve = .continuous
        iconBadge.layer.shadowColor = UIColor.black.cgColor
        iconBadge.layer.shadowOpacity = 0.24
        iconBadge.layer.shadowRadius = 16
        iconBadge.layer.shadowOffset = CGSize(width: 0, height: 8)
        iconBadge.layer.borderWidth = 1
        iconBadge.layer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor

        let bookIcon = UIImageView(image: UIImage(
            systemName: "book.closed.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .medium)
        ))
        bookIcon.translatesAutoresizingMaskIntoConstraints = false
        bookIcon.tintColor = .white
        iconBadge.addSubview(bookIcon)
        iconWrap.addSubview(iconBadge)

        NSLayoutConstraint.activate([
            iconBadge.topAnchor.constraint(equalTo: iconWrap.topAnchor),
            iconBadge.leadingAnchor.constraint(equalTo: iconWrap.leadingAnchor),
            iconBadge.bottomAnchor.constraint(equalTo: iconWrap.bottomAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 70),
            iconBadge.heightAnchor.constraint(equalToConstant: 70),
            bookIcon.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            bookIcon.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),
        ])
        stack.addArrangedSubview(iconWrap)

        // Title + subtitle
        let headerStack = UIStackView()
        headerStack.axis = .vertical
        headerStack.spacing = 8
        let titleLbl = UILabel()
        titleLbl.text = "Flow"
        titleLbl.font = .systemFont(ofSize: 38, weight: .bold)
        titleLbl.textColor = .label
        titleLbl.accessibilityTraits = .header

        let subLbl = UILabel()
        subLbl.text = "Your personal ePub library, ready offline on iPhone and seamlessly synced with Flow on the web."
        subLbl.font = .preferredFont(forTextStyle: .body)
        subLbl.textColor = .secondaryLabel
        subLbl.numberOfLines = 0
        headerStack.addArrangedSubview(titleLbl)
        headerStack.addArrangedSubview(subLbl)
        stack.addArrangedSubview(headerStack)

        // Feature highlights
        let features = UIStackView()
        features.axis = .vertical
        features.spacing = 18
        features.addArrangedSubview(makeFeatureRow(
            icon: "arrow.down.circle.fill",
            title: "Read Offline Anywhere",
            detail: "Books and covers stay cached on device for instant opening with zero signal."
        ))
        features.addArrangedSubview(makeFeatureRow(
            icon: "arrow.triangle.2.circlepath",
            title: "Synced With Flow Web",
            detail: "Reading position, highlights, notes, and typography stay in sync automatically."
        ))
        features.addArrangedSubview(makeFeatureRow(
            icon: "highlighter",
            title: "Highlights & Notes",
            detail: "Select text to highlight in 4 colors, write notes, define words, or export Markdown."
        ))
        stack.addArrangedSubview(features)

        errorLabel.font = .preferredFont(forTextStyle: .footnote)
        errorLabel.textColor = .systemRed
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true
        stack.addArrangedSubview(errorLabel)

        // Bottom CTA pinned above safe area
        let footer = UIStackView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.axis = .vertical
        footer.spacing = 10
        footer.alignment = .fill

        signInButton.accessibilityIdentifier = "signin-google-btn"
        signInButton.translatesAutoresizingMaskIntoConstraints = false
        signInButton.heightAnchor.constraint(equalToConstant: 54).isActive = true
        signInButton.addAction(UIAction { [weak self] _ in
            self?.handleSignIn()
        }, for: .touchUpInside)

        let footNote = UILabel()
        footNote.text = "Uses your existing Flow library"
        footNote.font = .preferredFont(forTextStyle: .footnote)
        footNote.textColor = .secondaryLabel
        footNote.textAlignment = .center

        footer.addArrangedSubview(signInButton)
        footer.addArrangedSubview(footNote)
        view.addSubview(footer)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -16),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -28),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),

            footer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            footer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            footer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -18),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        bgGradient.frame = view.bounds
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateGradientColors()
    }

    private func updateGradientColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        bgGradient.colors = [
            UIColor.systemBlue.withAlphaComponent(dark ? 0.22 : 0.12).cgColor,
            UIColor.systemIndigo.withAlphaComponent(dark ? 0.12 : 0.06).cgColor,
            UIColor.systemBackground.cgColor,
        ]
    }

    private func makeFeatureRow(icon: String, title: String, detail: String) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 14
        row.alignment = .top

        let badge = Glass.surface(cornerRadius: 13)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.widthAnchor.constraint(equalToConstant: 42).isActive = true
        badge.heightAnchor.constraint(equalToConstant: 42).isActive = true

        let iv = UIImageView(image: UIImage(
            systemName: icon,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        ))
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.tintColor = .systemBlue
        badge.contentView.addSubview(iv)
        NSLayoutConstraint.activate([
            iv.centerXAnchor.constraint(equalTo: badge.contentView.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: badge.contentView.centerYAnchor),
        ])

        let textStack = UIStackView()
        textStack.axis = .vertical
        textStack.spacing = 3

        let tLbl = UILabel()
        tLbl.text = title
        tLbl.font = .systemFont(ofSize: 15, weight: .semibold)
        tLbl.textColor = .label

        let dLbl = UILabel()
        dLbl.text = detail
        dLbl.font = .systemFont(ofSize: 13.5)
        dLbl.textColor = .secondaryLabel
        dLbl.numberOfLines = 0

        textStack.addArrangedSubview(tLbl)
        textStack.addArrangedSubview(dLbl)

        row.addArrangedSubview(badge)
        row.addArrangedSubview(textStack)
        return row
    }

    private func handleSignIn() {
        if Flags.fixture {
            Haptics.success()
            onSignedIn?()
            return
        }
        errorLabel.isHidden = true
        var cfg = signInButton.configuration
        cfg?.showsActivityIndicator = true
        cfg?.title = "Signing in…"
        signInButton.configuration = cfg
        signInButton.isEnabled = false

        Task { @MainActor in
            do {
                try await AppModel.shared.signIn(from: view.window)
                Haptics.success()
                onSignedIn?()
            } catch {
                Haptics.warning()
                var resetCfg = signInButton.configuration
                resetCfg?.showsActivityIndicator = false
                resetCfg?.title = "Continue with Google"
                signInButton.configuration = resetCfg
                signInButton.isEnabled = true
                errorLabel.text = error.localizedDescription
                errorLabel.isHidden = false
            }
        }
    }
}
