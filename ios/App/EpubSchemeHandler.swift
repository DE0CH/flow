import Foundation
import WebKit

// Offline WKURLSchemeHandler serving:
//   flow-epub://app/<file>        -> bundled ReaderWeb/ (reader.html, epub-bridge.js)
//   flow-epub://book/<bookId>.epub -> local cached EPUB on disk (or fixture meditations.epub)
//   flow-epub://font/<filename>   -> user-imported custom font on disk
// Zero network access required once a book is cached offline.

final class EpubSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "flow-epub"
    private let store: OfflineStore

    init(store: OfflineStore) {
        self.store = store
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let host = url.host else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        let name = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let data: Data?
        let mime: String

        switch host {
        case "app":
            if let dir = Bundle.main.url(forResource: "ReaderWeb", withExtension: nil),
               let d = try? Data(contentsOf: dir.appendingPathComponent(name)) {
                data = d
            } else {
                let ns = name as NSString
                let stem = ns.deletingPathExtension
                let ext = ns.pathExtension
                if let url = Bundle.main.url(forResource: stem, withExtension: ext, subdirectory: "ReaderWeb")
                    ?? Bundle.main.url(forResource: stem, withExtension: ext) {
                    data = try? Data(contentsOf: url)
                } else {
                    data = nil
                }
            }
            mime = name.hasSuffix(".js") ? "application/javascript; charset=utf-8" : "text/html; charset=utf-8"

        case "book":
            let id = name.hasSuffix(".epub") ? String(name.dropLast(5)) : name
            if let local = try? store.readBookFile(for: id) {
                data = local
            } else if Flags.fixture,
                      let fixtureURL = Bundle.main.url(forResource: "meditations", withExtension: "epub", subdirectory: "Fixture")
                        ?? Bundle.main.url(forResource: "meditations", withExtension: "epub") {
                data = try? Data(contentsOf: fixtureURL)
            } else {
                data = nil
            }
            mime = "application/epub+zip"

        case "font":
            let clean = URL(fileURLWithPath: name).lastPathComponent
            data = try? Data(contentsOf: store.fontsDir.appendingPathComponent(clean))
            let lower = clean.lowercased()
            if lower.hasSuffix(".otf") { mime = "font/otf" }
            else if lower.hasSuffix(".woff2") { mime = "font/woff2" }
            else { mime = "font/ttf" }

        default:
            data = nil
            mime = "application/octet-stream"
        }

        guard let body = data else {
            let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
            urlSchemeTask.didReceive(resp)
            urlSchemeTask.didReceive(Data())
            urlSchemeTask.didFinish()
            return
        }

        let headers = [
            "Content-Type": mime,
            "Content-Length": String(body.count),
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store",
        ]
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        urlSchemeTask.didReceive(resp)
        urlSchemeTask.didReceive(body)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
