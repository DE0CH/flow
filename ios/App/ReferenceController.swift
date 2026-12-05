import UIKit
import WebKit

// `-reference`: renders Web/index.html in a WKWebView holding the screen named by `-state`.
// The phone replica captures both the native UIKit screen and this HTML reference and compares pixels.

final class ReferenceController: UIViewController {
    override func loadView() {
        let stateName = Flags.forcedState?.rawValue ?? "library"
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let script = WKUserScript(
            source: "window.STATE = { screen: '\(stateName)' };",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        cfg.userContentController.addUserScript(script)

        let web = WKWebView(frame: .zero, configuration: cfg)
        web.isOpaque = false
        web.backgroundColor = .ground
        web.underPageBackgroundColor = .ground
        web.scrollView.backgroundColor = .ground
        web.scrollView.showsVerticalScrollIndicator = false
        if let dir = Bundle.main.url(forResource: "Web", withExtension: nil) {
            web.loadFileURL(dir.appendingPathComponent("index.html"), allowingReadAccessTo: dir)
        }
        view = web
    }
}
