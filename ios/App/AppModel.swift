import Foundation
import Network
import UIKit
import WebKit

// Central offline-first coordinator holding OfflineStore, FirebaseClient, AuthManager,
// reachability monitor, background downloads, and EPUB metadata extraction.

extension Notification.Name {
    static let flowModelDidChange = Notification.Name("flow.model.didChange")
}

@MainActor
final class AppModel: NSObject, WKScriptMessageHandler {
    static let shared = AppModel()

    let config: FirebaseConfig
    let store: OfflineStore
    let firebase: FirebaseClient
    let auth: AuthManager

    private let pathMonitor = NWPathMonitor()
    private(set) var isOnline: Bool = true
    private(set) var isSyncing: Bool = false
    private(set) var lastError: String?
    private(set) var downloadingBookIds: Set<String> = []

    // Headless WKWebView used to extract BookMetadata + cover from newly imported .epub files via @flow/epubjs
    private var metaWebView: WKWebView?
    private var metaContinuations: [String: CheckedContinuation<(BookMetadata, Data?), Error>] = [:]

    private override init() {
        let loadedConfig = Self.loadFirebaseConfig()
        self.config = loadedConfig
        self.firebase = FirebaseClient(config: loadedConfig)
        self.auth = AuthManager(config: loadedConfig, client: firebase)

        let baseDir: URL
        if Flags.fixture {
            baseDir = FileManager.default.temporaryDirectory.appendingPathComponent("flow-fixture-store", isDirectory: true)
            try? FileManager.default.removeItem(at: baseDir)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            baseDir = appSupport.appendingPathComponent("Flow", isDirectory: true)
            if Flags.reset {
                try? FileManager.default.removeItem(at: baseDir)
            }
        }
        self.store = try! OfflineStore(rootURL: baseDir)
        super.init()

        if Flags.fixture {
            seedFixtureStore()
        } else {
            startReachability()
        }
    }

    private static func loadFirebaseConfig() -> FirebaseConfig {
        let info = Bundle.main.infoDictionary ?? [:]
        return FirebaseConfig(
            apiKey: (info["FLOW_FIREBASE_API_KEY"] as? String) ?? "",
            projectId: (info["FLOW_FIREBASE_PROJECT_ID"] as? String) ?? "flow-epub",
            storageBucket: (info["FLOW_FIREBASE_STORAGE_BUCKET"] as? String) ?? "flow-epub.firebasestorage.app",
            iosClientId: (info["FLOW_GOOGLE_IOS_CLIENT_ID"] as? String) ?? "",
            reversedClientId: (info["FLOW_GOOGLE_REVERSED_CLIENT_ID"] as? String) ?? ""
        )
    }

    private func seedFixtureStore() {
        let books = Fixtures.sampleBooks()
        if let epubURL = Bundle.main.url(forResource: "meditations", withExtension: "epub", subdirectory: "Fixture")
            ?? Bundle.main.url(forResource: "meditations", withExtension: "epub"),
           let epubData = try? Data(contentsOf: epubURL) {
            for id in Fixtures.cachedFixtureIds {
                try? store.saveBookFile(epubData, for: id)
            }
        }
        try? store.mutate { s in
            s.books = books
            s.lastSyncedAt = 1_700_000_006_000
        }
        isOnline = Flags.forcedState != .offline
    }

    private func startReachability() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let nowOnline = (path.status == .satisfied)
                let becameOnline = !self.isOnline && nowOnline
                self.isOnline = nowOnline
                self.notify()
                if becameOnline && self.auth.isSignedIn {
                    await self.syncNow()
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "flow.reachability"))
    }

    var books: [BookRecord] { store.snapshot().books }
    var settings: GlobalSettings { store.snapshot().settings }
    var isSignedIn: Bool { Flags.fixture ? (Flags.forcedState != .signin) : auth.isSignedIn }
    var accountEmail: String {
        if Flags.fixture { return Fixtures.sampleEmail }
        return auth.session?.email ?? auth.session?.uid ?? ""
    }

    var uncachedBookCount: Int {
        books.filter { !isBookCached($0.id) }.count
    }

    var cachedBookCount: Int {
        books.filter { isBookCached($0.id) }.count
    }

    func cachedStorageLabel() -> String {
        if Flags.fixture {
            let bytes = books.filter { isBookCached($0.id) }.reduce(Int64(0)) { $0 + $1.size }
            return "\(cachedBookCount) of \(books.count) · \(formattedBytes(bytes))"
        }
        return "\(cachedBookCount) of \(books.count) · \(formattedBytes(store.cachedStorageBytes()))"
    }

    func removeOfflineCopy(bookId: String) {
        let pendingUploads = Set(store.snapshot().pending.filter { $0.value.needsFileUpload }.keys)
        guard !pendingUploads.contains(bookId) else { return }
        store.removeBookFile(for: bookId)
        notify()
    }

    func markdownExport(for book: BookRecord) -> String {
        var lines: [String] = ["# \(book.displayTitle)"]
        if !book.displayAuthor.isEmpty {
            lines.append("*\(book.displayAuthor)*")
        }
        lines.append("")
        if !book.annotations.isEmpty {
            lines.append("## Highlights & Notes")
            lines.append("")
            for ann in book.annotations {
                if !ann.spine.title.isEmpty {
                    lines.append("### \(ann.spine.title)")
                }
                lines.append("> \(ann.text)")
                if let note = ann.notes, !note.isEmpty {
                    lines.append("")
                    lines.append(note)
                }
                lines.append("")
            }
        }
        if !book.definitions.isEmpty {
            lines.append("## Vocabulary")
            lines.append("")
            for term in book.definitions {
                lines.append("- \(term)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    func isBookCached(_ id: String) -> Bool {
        if Flags.fixture { return Fixtures.cachedFixtureIds.contains(id) || store.isBookCached(id) }
        return store.isBookCached(id)
    }

    func syncTimeLabel() -> String {
        if Flags.fixture { return Fixtures.sampleSyncTime }
        guard let ms = store.snapshot().lastSyncedAt else { return "Not synced" }
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    func formattedBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024 * 1024)
        if mb >= 0.1 { return String(format: "%.1f MB", mb) }
        let kb = max(1, Double(bytes) / 1024)
        return String(format: "%.0f KB", kb)
    }

    func notify() {
        NotificationCenter.default.post(name: .flowModelDidChange, object: self)
    }

    // MARK: - Auth & Sync

    func signIn(from window: UIWindow?) async throws {
        _ = try await auth.signInWithGoogle(from: window)
        lastError = nil
        notify()
        await syncNow()
    }

    func signOut() {
        auth.signOut()
        notify()
    }

    func syncNow() async {
        guard !Flags.fixture, isOnline, auth.isSignedIn, !isSyncing else { return }
        isSyncing = true
        lastError = nil
        notify()
        defer {
            isSyncing = false
            notify()
        }
        do {
            let session = try await auth.validSession()
            _ = try await firebase.syncAll(session: session, store: store)
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Offline EPUB Download

    func ensureBookDownloaded(_ book: BookRecord) async throws {
        if isBookCached(book.id) { return }
        guard !Flags.fixture else { return }
        guard isOnline else {
            throw FirebaseError.network("Offline — download this book while connected to read it offline.")
        }
        downloadingBookIds.insert(book.id)
        notify()
        defer {
            downloadingBookIds.remove(book.id)
            notify()
        }
        let session = try await auth.validSession()
        let data = try await firebase.downloadFile(session: session, bookId: book.id)
        try store.saveBookFile(data, for: book.id)
    }

    func downloadAllMissing() async {
        let missing = books.filter { !isBookCached($0.id) }
        for b in missing {
            try? await ensureBookDownloaded(b)
        }
    }

    // MARK: - Import (.epub, .zip backup, URL, custom fonts)

    func importLocalFile(at url: URL) async throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()

        if ext == "zip" {
            _ = try FlowBackup.unpack(data, into: store)
            notify()
            await syncNow()
            return
        }

        if ["ttf", "otf", "woff2"].contains(ext) {
            _ = try store.saveCustomFont(data, filename: url.lastPathComponent)
            notify()
            return
        }

        try await importEpubData(data, filename: url.lastPathComponent)
    }

    func importFromURL(_ urlString: String) async throws {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw FirebaseError.network("Invalid URL")
        }
        let (data, resp) = try await URLSession.shared.data(from: url)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FirebaseError.httpError(http.statusCode, "Download failed")
        }
        let filename = url.lastPathComponent.isEmpty ? "book.epub" : url.lastPathComponent
        try await importEpubData(data, filename: filename)
    }

    func importEpubData(_ data: Data, filename: String) async throws {
        let name = filename.hasSuffix(".epub") ? filename : "\(filename).epub"
        if books.contains(where: { $0.name == name }) {
            return
        }
        let id = UUID().uuidString.lowercased()
        try store.saveBookFile(data, for: id)

        let (metadata, coverData): (BookMetadata, Data?)
        do {
            (metadata, coverData) = try await extractMetadataUsingEpubJS(bookId: id, fallbackName: name)
        } catch {
            let fallbackTitle = name.hasSuffix(".epub") ? String(name.dropLast(5)) : name
            (metadata, coverData) = (BookMetadata(title: fallbackTitle, creator: ""), nil)
        }

        if let coverData {
            try? store.saveCoverFile(coverData, for: id)
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let book = BookRecord(
            id: id,
            name: name,
            size: Int64(data.count),
            metadata: metadata,
            createdAt: nowMs,
            updatedAt: nowMs,
            definitions: [],
            annotations: []
        )
        try store.upsertLocalBook(book, markFullUpload: true, hasCover: coverData != nil)
        notify()
        await syncNow()
    }

    func deleteBooks(_ ids: [String]) async {
        try? store.markBooksDeleted(ids)
        notify()
        await syncNow()
    }

    func exportBackupFile() throws -> URL {
        let data = try FlowBackup.pack(store: store)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd"
        let filename = "flow_backup_\(df.string(from: Date())).zip"
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try data.write(to: dst, options: .atomic)
        return dst
    }

    func clearOfflineCache() {
        store.clearCachedBookFiles()
        notify()
    }

    // MARK: - Reading State & Settings Mutations (offline-first + async sync)

    func updatePosition(bookId: String, cfi: String, percentage: Double) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? store.updatePosition(bookId: bookId, cfi: cfi, percentage: percentage, nowMs: nowMs)
        notify()
        scheduleBackgroundPush(bookId: bookId)
    }

    func putAnnotation(bookId: String, annotation: Annotation) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? store.putAnnotation(bookId: bookId, annotation: annotation, nowMs: nowMs)
        notify()
        scheduleBackgroundPush(bookId: bookId)
    }

    func removeAnnotation(bookId: String, cfi: String) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? store.removeAnnotation(bookId: bookId, cfi: cfi, nowMs: nowMs)
        notify()
        scheduleBackgroundPush(bookId: bookId)
    }

    func addDefinition(bookId: String, term: String) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? store.addDefinition(bookId: bookId, term: term, nowMs: nowMs)
        notify()
        scheduleBackgroundPush(bookId: bookId)
    }

    func removeDefinition(bookId: String, term: String) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? store.removeDefinition(bookId: bookId, term: term, nowMs: nowMs)
        notify()
        scheduleBackgroundPush(bookId: bookId)
    }

    func updateBookTypography(bookId: String, typography: TypographyConfiguration) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? store.updateBookTypography(bookId: bookId, typography: typography, nowMs: nowMs)
        notify()
        scheduleBackgroundPush(bookId: bookId)
    }

    func updateGlobalSettings(_ mutateFn: (inout GlobalSettings) -> Void) {
        try? store.mutate { s in mutateFn(&s.settings) }
        applyColorSchemePreference()
        notify()
    }

    func applyColorSchemePreference() {
        let pref = settings.colorScheme
        let style: UIUserInterfaceStyle
        switch pref {
        case .system: style = .unspecified
        case .light: style = .light
        case .dark: style = .dark
        }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for w in scene.windows {
                w.overrideUserInterfaceStyle = style
            }
        }
    }

    private var pushTasks: [String: Task<Void, Never>] = [:]
    private func scheduleBackgroundPush(bookId: String) {
        guard !Flags.fixture, isOnline, auth.isSignedIn else { return }
        pushTasks[bookId]?.cancel()
        pushTasks[bookId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, let self else { return }
            let snap = self.store.snapshot()
            guard let book = snap.books.first(where: { $0.id == bookId }),
                  let pending = snap.pending[bookId],
                  !pending.dirtyFields.isEmpty else { return }
            do {
                let session = try await self.auth.validSession()
                try await self.firebase.patchBook(session: session, book: book, fields: pending.dirtyFields)
                try? self.store.mutate { s in
                    if s.pending[bookId]?.dirtyFields == pending.dirtyFields {
                        s.pending[bookId]?.dirtyFields.removeAll()
                        s.pending[bookId]?.deletedAnnotationIds.removeAll()
                        s.pending[bookId]?.deletedDefinitions.removeAll()
                        if s.pending[bookId]?.isEmpty == true {
                            s.pending.removeValue(forKey: bookId)
                        }
                    }
                    s.lastSyncedAt = Int64(Date().timeIntervalSince1970 * 1000)
                }
                self.notify()
            } catch {
                // Remains queued in OfflineStore.pending until next sync
            }
        }
    }

    // MARK: - Headless @flow/epubjs Metadata Extraction

    private func ensureMetaWebView() -> WKWebView {
        if let web = metaWebView { return web }
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(EpubSchemeHandler(store: store), forURLScheme: EpubSchemeHandler.scheme)
        cfg.userContentController.add(self, name: "flow")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 320), configuration: cfg)
        web.load(URLRequest(url: URL(string: "\(EpubSchemeHandler.scheme)://app/reader.html")!))
        metaWebView = web
        return web
    }

    private func extractMetadataUsingEpubJS(bookId: String, fallbackName: String) async throws -> (BookMetadata, Data?) {
        let web = ensureMetaWebView()
        try? await Task.sleep(nanoseconds: 350_000_000)
        let reqId = UUID().uuidString
        return try await withCheckedThrowingContinuation { cont in
            metaContinuations[reqId] = cont
            let js = "window.FlowBridge && window.FlowBridge.extractMetadata('\(EpubSchemeHandler.scheme)://book/\(bookId).epub', '\(reqId)');"
            web.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              (body["type"] as? String) == "metadataExtracted",
              let reqId = body["requestId"] as? String else { return }
        Task { @MainActor in
            guard let cont = self.metaContinuations.removeValue(forKey: reqId) else { return }
            if let err = body["error"] as? String {
                cont.resume(throwing: FirebaseError.network(err))
                return
            }
            let rawMeta = (body["metadata"] as? [String: Any]) ?? [:]
            let meta = BookMetadata(
                title: (rawMeta["title"] as? String) ?? "",
                creator: (rawMeta["creator"] as? String) ?? "",
                description: rawMeta["description"] as? String,
                pubdate: rawMeta["pubdate"] as? String,
                publisher: rawMeta["publisher"] as? String,
                identifier: rawMeta["identifier"] as? String,
                language: rawMeta["language"] as? String,
                rights: rawMeta["rights"] as? String,
                modifiedDate: rawMeta["modified_date"] as? String
            )
            let coverData = (body["coverBase64"] as? String).flatMap { Data(base64Encoded: $0) }
            cont.resume(returning: (meta, coverData))
        }
    }
}
