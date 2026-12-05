import UIKit

// Native UIKit Sign-in screen drawn to Web/index.html (#signin).

final class SignInController: UIViewController {
    var onSignedIn: (() -> Void)?

    private let sheet = UIView()
    private let markBg = Box(.ink)
    private let markLabel = Label("F", size: 20, weight: 700, color: .panel, lineHeight: 24, numeric: true)
    private let titleLabel = Label("Flow", size: 24, weight: 700, color: .ink, lineHeight: 30)
    private let descLabel = WrappedLabel(
        "Read your ePub library offline on iPhone. Books, reading position, highlights, and typography sync with your Flow account.",
        size: 15, weight: 400, color: .muted, lineHeight: 22
    )
    private let signInBtn = FlatButton("Sign in with Google", primary: true)
    private let noteLabel = Label("Connects to your existing Flow library", size: 13, weight: 400, color: .muted, lineHeight: 18)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ground

        sheet.backgroundColor = .panel
        sheet.layer.borderWidth = 1
        sheet.layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor
        view.addSubview(sheet)

        markLabel.centred = true
        sheet.addSubview(markBg)
        sheet.addSubview(markLabel)
        sheet.addSubview(titleLabel)
        sheet.addSubview(descLabel)
        sheet.addSubview(signInBtn)
        sheet.addSubview(noteLabel)

        signInBtn.onTap = { [weak self] in self?.handleSignIn() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layout(in: view.bounds.size)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.layout(in: size)
        })
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        sheet.layer.borderColor = UIColor.rule.resolvedColor(with: traitCollection).cgColor
    }

    private func layout(in size: CGSize) {
        let safe = view.safeAreaInsets
        let availW = size.width - safe.left - safe.right
        let sheetW = min(availW - 32, 420)
        let innerW = sheetW - 40

        let descH = descLabel.heightForWidth(innerW)
        let sheetH: CGFloat = 24 + 36 + 16 + 30 + 8 + descH + 20 + 48 + 12 + 18 + 24
        let usableH = size.height - safe.top - safe.bottom
        let sheetX = safe.left + ((availW - sheetW) / 2).rounded(.down)
        let sheetY = safe.top + max(24, ((usableH - sheetH) / 2).rounded(.down))

        sheet.frame = CGRect(x: sheetX, y: sheetY, width: sheetW, height: sheetH)

        var y: CGFloat = 24
        markBg.frame = CGRect(x: 20, y: y, width: 36, height: 36)
        markLabel.frame = CGRect(x: 20, y: y + 6, width: 36, height: 24)
        y += 36 + 16

        titleLabel.frame = CGRect(x: 20, y: y, width: innerW, height: 30)
        y += 30 + 8

        descLabel.frame = CGRect(x: 20, y: y, width: innerW, height: descH)
        y += descH + 20

        signInBtn.frame = CGRect(x: 20, y: y, width: innerW, height: 48)
        y += 48 + 12

        noteLabel.frame = CGRect(x: 20, y: y, width: innerW, height: 18)
    }

    private func handleSignIn() {
        signInBtn.isEnabled = false
        signInBtn.setTitle("Signing in…")
        noteLabel.color = .muted
        noteLabel.text = "Opening Google sign-in"

        Task { @MainActor in
            do {
                try await AppModel.shared.signIn(from: view.window)
                onSignedIn?()
            } catch {
                signInBtn.isEnabled = true
                signInBtn.setTitle("Sign in with Google")
                noteLabel.color = .stBad
                noteLabel.text = error.localizedDescription
            }
        }
    }
}
