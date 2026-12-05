import Foundation

// Local disk persistence for offline-first Flow reading.
// Stores library metadata, dirty sync queues, cached .epub files, cover images, and custom fonts
// under a dedicated directory (Application Support/Flow on iOS, never purged by the OS).

public struct LocalLibraryState: Codable, Equatable, Sendable {
    public var books: [BookRecord]
    public var pending: [String: PendingMutation]
    public var deletedBookIds: Set<String>
    public var lastSyncedAt: Int64?
    public var settings: GlobalSettings

    public init(
        books: [BookRecord] = [],
        pending: [String: PendingMutation] = [:],
        deletedBookIds: Set<String> = [],
        lastSyncedAt: Int64? = nil,
        settings: GlobalSettings = GlobalSettings()
    ) {
        self.books = books
        self.pending = pending
        self.deletedBookIds = deletedBookIds
        self.lastSyncedAt = lastSyncedAt
        self.settings = settings
    }
}

public final class OfflineStore: @unchecked Sendable {
    public let rootURL: URL
    public let booksDir: URL
    public let coversDir: URL
    public let fontsDir: URL
    private let stateURL: URL
    private let fm = FileManager.default
    private let lock = NSLock()
    private var state: LocalLibraryState

    public init(rootURL: URL) throws {
        self.rootURL = rootURL
        self.booksDir = rootURL.appendingPathComponent("books", isDirectory: true)
        self.coversDir = rootURL.appendingPathComponent("covers", isDirectory: true)
        self.fontsDir = rootURL.appendingPathComponent("fonts", isDirectory: true)
        self.stateURL = rootURL.appendingPathComponent("library.json")

        try fm.createDirectory(at: booksDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: coversDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: fontsDir, withIntermediateDirectories: true)

        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(LocalLibraryState.self, from: data) {
            self.state = decoded
        } else {
            self.state = LocalLibraryState()
        }
    }

    public func snapshot() -> LocalLibraryState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    @discardableResult
    public func mutate<T>(_ body: (inout LocalLibraryState) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        let result = try body(&state)
        try persistLocked()
        return result
    }

    private func persistLocked() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: stateURL, options: .atomic)
    }

    // MARK: - Book & Cover Files

    public func bookFileURL(for id: String) -> URL {
        booksDir.appendingPathComponent("\(id).epub")
    }

    public func coverFileURL(for id: String) -> URL {
        coversDir.appendingPathComponent(id)
    }

    public func isBookCached(_ id: String) -> Bool {
        fm.fileExists(atPath: bookFileURL(for: id).path)
    }

    public func isCoverCached(_ id: String) -> Bool {
        fm.fileExists(atPath: coverFileURL(for: id).path)
    }

    public func saveBookFile(_ data: Data, for id: String) throws {
        try data.write(to: bookFileURL(for: id), options: .atomic)
    }

    public func saveBookFile(movingFrom tempURL: URL, for id: String) throws {
        let dst = bookFileURL(for: id)
        if fm.fileExists(atPath: dst.path) {
            try fm.removeItem(at: dst)
        }
        try fm.moveItem(at: tempURL, to: dst)
    }

    public func readBookFile(for id: String) throws -> Data {
        try Data(contentsOf: bookFileURL(for: id))
    }

    public func removeBookFile(for id: String) {
        try? fm.removeItem(at: bookFileURL(for: id))
    }

    public func saveCoverFile(_ data: Data, for id: String) throws {
        try data.write(to: coverFileURL(for: id), options: .atomic)
    }

    public func readCoverFile(for id: String) -> Data? {
        try? Data(contentsOf: coverFileURL(for: id))
    }

    public func removeCoverFile(for id: String) {
        try? fm.removeItem(at: coverFileURL(for: id))
    }

    public func cachedBookCount() -> Int {
        let books = snapshot().books
        return books.filter { isBookCached($0.id) }.count
    }

    public func cachedStorageBytes() -> Int64 {
        var total: Int64 = 0
        for dir in [booksDir, coversDir] {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { continue }
            for url in items {
                if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    total += Int64(size)
                }
            }
        }
        return total
    }

    /// Evicts cached .epub files on disk while keeping library metadata, sync queue, and cloud books untouched.
    public func clearCachedBookFiles() {
        guard let items = try? fm.contentsOfDirectory(at: booksDir, includingPropertiesForKeys: nil) else { return }
        let pendingUploads = Set(snapshot().pending.filter { $0.value.needsFileUpload }.keys)
        for url in items {
            let id = url.deletingPathExtension().lastPathComponent
            if pendingUploads.contains(id) { continue } // never drop an unuploaded local import
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Custom Fonts

    public func listCustomFonts() -> [URL] {
        (try? fm.contentsOfDirectory(at: fontsDir, includingPropertiesForKeys: nil))?
            .filter { ["ttf", "otf", "woff2"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending } ?? []
    }

    public func saveCustomFont(_ data: Data, filename: String) throws -> URL {
        let clean = URL(fileURLWithPath: filename).lastPathComponent
        let dst = fontsDir.appendingPathComponent(clean)
        try data.write(to: dst, options: .atomic)
        return dst
    }

    public func removeCustomFont(filename: String) {
        let clean = URL(fileURLWithPath: filename).lastPathComponent
        try? fm.removeItem(at: fontsDir.appendingPathComponent(clean))
    }

    // MARK: - High-level mutations

    public func upsertLocalBook(_ book: BookRecord, markFullUpload: Bool = false, hasCover: Bool = false) throws {
        try mutate { s in
            if let idx = s.books.firstIndex(where: { $0.id == book.id }) {
                s.books[idx] = book
            } else {
                s.books.insert(book, at: 0)
            }
            s.deletedBookIds.remove(book.id)
            if markFullUpload {
                var p = s.pending[book.id] ?? PendingMutation()
                p.dirtyFields.insert(.full)
                p.needsFileUpload = true
                p.needsCoverUpload = hasCover
                s.pending[book.id] = p
            }
        }
    }

    public func updatePosition(bookId: String, cfi: String, percentage: Double, nowMs: Int64) throws {
        try mutate { s in
            guard let idx = s.books.firstIndex(where: { $0.id == bookId }) else { return }
            s.books[idx].cfi = cfi
            s.books[idx].percentage = percentage
            s.books[idx].updatedAt = nowMs
            var p = s.pending[bookId] ?? PendingMutation()
            p.dirtyFields.insert(.position)
            s.pending[bookId] = p
        }
    }

    public func putAnnotation(bookId: String, annotation: Annotation, nowMs: Int64) throws {
        try mutate { s in
            guard let idx = s.books.firstIndex(where: { $0.id == bookId }) else { return }
            if let aIdx = s.books[idx].annotations.firstIndex(where: { $0.cfi == annotation.cfi || $0.id == annotation.id }) {
                s.books[idx].annotations[aIdx] = annotation
            } else {
                s.books[idx].annotations.append(annotation)
            }
            s.books[idx].updatedAt = nowMs
            var p = s.pending[bookId] ?? PendingMutation()
            p.dirtyFields.insert(.annotations)
            p.deletedAnnotationIds.remove(annotation.id)
            s.pending[bookId] = p
        }
    }

    public func removeAnnotation(bookId: String, cfi: String, nowMs: Int64) throws {
        try mutate { s in
            guard let idx = s.books.firstIndex(where: { $0.id == bookId }) else { return }
            let removedIds = s.books[idx].annotations.filter { $0.cfi == cfi }.map { $0.id }
            s.books[idx].annotations.removeAll { $0.cfi == cfi }
            s.books[idx].updatedAt = nowMs
            var p = s.pending[bookId] ?? PendingMutation()
            p.dirtyFields.insert(.annotations)
            for id in removedIds { p.deletedAnnotationIds.insert(id) }
            s.pending[bookId] = p
        }
    }

    public func addDefinition(bookId: String, term: String, nowMs: Int64) throws {
        try mutate { s in
            guard let idx = s.books.firstIndex(where: { $0.id == bookId }) else { return }
            let key = term.lowercased()
            if !s.books[idx].definitions.contains(where: { $0.lowercased() == key }) {
                s.books[idx].definitions.append(term)
            }
            s.books[idx].updatedAt = nowMs
            var p = s.pending[bookId] ?? PendingMutation()
            p.dirtyFields.insert(.definitions)
            p.deletedDefinitions.remove(key)
            s.pending[bookId] = p
        }
    }

    public func removeDefinition(bookId: String, term: String, nowMs: Int64) throws {
        try mutate { s in
            guard let idx = s.books.firstIndex(where: { $0.id == bookId }) else { return }
            let key = term.lowercased()
            s.books[idx].definitions.removeAll { $0.lowercased() == key }
            s.books[idx].updatedAt = nowMs
            var p = s.pending[bookId] ?? PendingMutation()
            p.dirtyFields.insert(.definitions)
            p.deletedDefinitions.insert(key)
            s.pending[bookId] = p
        }
    }

    public func updateBookTypography(bookId: String, typography: TypographyConfiguration, nowMs: Int64) throws {
        try mutate { s in
            guard let idx = s.books.firstIndex(where: { $0.id == bookId }) else { return }
            s.books[idx].configuration = typography.isEmpty ? nil : BookConfiguration(typography: typography)
            s.books[idx].updatedAt = nowMs
            var p = s.pending[bookId] ?? PendingMutation()
            p.dirtyFields.insert(.configuration)
            s.pending[bookId] = p
        }
    }

    public func markBooksDeleted(_ ids: [String]) throws {
        try mutate { s in
            let idSet = Set(ids)
            s.books.removeAll { idSet.contains($0.id) }
            for id in ids {
                s.pending.removeValue(forKey: id)
                s.deletedBookIds.insert(id)
            }
        }
        for id in ids {
            removeBookFile(for: id)
            removeCoverFile(for: id)
        }
    }
}
