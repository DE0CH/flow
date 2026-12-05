import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Lightweight Firebase Auth + Firestore + Storage REST client for DE0CH/flow (`flow-epub`).
// Uses the exact same paths, auth tokens, and security rules as the web app with zero SDK bloat.

public enum FirebaseError: Error, Equatable, CustomStringConvertible {
    case notAuthenticated
    case httpError(Int, String)
    case invalidResponse
    case network(String)

    public var description: String {
        switch self {
        case .notAuthenticated: return "Not signed in"
        case .httpError(let code, let body): return "HTTP \(code): \(body.prefix(200))"
        case .invalidResponse: return "Invalid server response"
        case .network(let msg): return msg
        }
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw FirebaseError.invalidResponse
        }
        return (data, http)
    }
}

public final class FirebaseClient: @unchecked Sendable {
    public let config: FirebaseConfig
    private let transport: HTTPTransport

    public init(config: FirebaseConfig, transport: HTTPTransport = URLSessionTransport()) {
        self.config = config
        self.transport = transport
    }

    // MARK: - Auth

    public func signInWithGoogle(idToken: String) async throws -> AuthSession {
        let url = URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(config.apiKey)")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encodedIdToken = idToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? idToken
        let body: [String: Any] = [
            "postBody": "id_token=\(encodedIdToken)&providerId=google.com",
            "requestUri": "http://localhost",
            "returnIdpCredential": true,
            "returnSecureToken": true,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, http) = try await transport.send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw FirebaseError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let uid = json["localId"] as? String,
              let fbIdToken = json["idToken"] as? String,
              let refreshToken = json["refreshToken"] as? String else {
            throw FirebaseError.invalidResponse
        }
        let expiresIn = Double((json["expiresIn"] as? String) ?? "3600") ?? 3600
        return AuthSession(
            uid: uid,
            email: json["email"] as? String,
            displayName: json["displayName"] as? String,
            idToken: fbIdToken,
            refreshToken: refreshToken,
            expiresAt: Date().timeIntervalSince1970 + expiresIn
        )
    }

    public func refreshSession(_ session: AuthSession) async throws -> AuthSession {
        let url = URL(string: "https://securetoken.googleapis.com/v1/token?key=\(config.apiKey)")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encoded = session.refreshToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? session.refreshToken
        req.httpBody = Data("grant_type=refresh_token&refresh_token=\(encoded)".utf8)
        let (data, http) = try await transport.send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw FirebaseError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idToken = json["id_token"] as? String,
              let refreshToken = json["refresh_token"] as? String else {
            throw FirebaseError.invalidResponse
        }
        let expiresIn = Double((json["expires_in"] as? String) ?? "3600") ?? 3600
        return AuthSession(
            uid: (json["user_id"] as? String) ?? session.uid,
            email: session.email,
            displayName: session.displayName,
            idToken: idToken,
            refreshToken: refreshToken,
            expiresAt: Date().timeIntervalSince1970 + expiresIn
        )
    }

    // MARK: - Firestore (`users/{uid}/books/{bookId}`)

    private func firestoreBase(uid: String) -> String {
        "https://firestore.googleapis.com/v1/projects/\(config.projectId)/databases/(default)/documents/users/\(uid)/books"
    }

    public func listBooks(session: AuthSession) async throws -> [BookRecord] {
        var all: [BookRecord] = []
        var pageToken: String? = nil
        repeat {
            var comps = URLComponents(string: firestoreBase(uid: session.uid))!
            var items = [URLQueryItem(name: "pageSize", value: "200")]
            if let token = pageToken {
                items.append(URLQueryItem(name: "pageToken", value: token))
            }
            comps.queryItems = items
            var req = URLRequest(url: comps.url!)
            req.httpMethod = "GET"
            req.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
            let (data, http) = try await transport.send(req)
            guard (200..<300).contains(http.statusCode) else {
                throw FirebaseError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            let page = try FirestoreCodec.decodeBookList(data)
            all.append(contentsOf: page.books)
            pageToken = page.nextPageToken
        } while pageToken != nil
        return all
    }

    public func patchBook(session: AuthSession, book: BookRecord, fields: Set<BookField>) async throws {
        let (fieldPaths, values) = SyncEngine.patchPayload(for: book, fields: fields)
        guard !fieldPaths.isEmpty else { return }

        var comps = URLComponents(string: "\(firestoreBase(uid: session.uid))/\(book.id)")!
        if !fields.contains(.full) {
            comps.queryItems = fieldPaths.map { URLQueryItem(name: "updateMask.fieldPaths", value: $0) }
        }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "PATCH"
        req.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try FirestoreCodec.encodeFieldsBody(values)
        let (data, http) = try await transport.send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw FirebaseError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    public func deleteBookDoc(session: AuthSession, bookId: String) async throws {
        let url = URL(string: "\(firestoreBase(uid: session.uid))/\(bookId)")!
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
        let (data, http) = try await transport.send(req)
        if http.statusCode == 404 { return }
        guard (200..<300).contains(http.statusCode) else {
            throw FirebaseError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    // MARK: - Firebase Storage (`users/{uid}/files/{bookId}`, `users/{uid}/covers/{bookId}`)

    private func encodeStoragePath(_ path: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    public func downloadFile(session: AuthSession, bookId: String) async throws -> Data {
        let path = encodeStoragePath("users/\(session.uid)/files/\(bookId)")
        let url = URL(string: "https://firebasestorage.googleapis.com/v0/b/\(config.storageBucket)/o/\(path)?alt=media")!
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
        let (data, http) = try await transport.send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw FirebaseError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    public func uploadFile(session: AuthSession, bookId: String, data: Data) async throws {
        let path = encodeStoragePath("users/\(session.uid)/files/\(bookId)")
        let url = URL(string: "https://firebasestorage.googleapis.com/v0/b/\(config.storageBucket)/o?uploadType=media&name=\(path)")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/epub+zip", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        let (resp, http) = try await transport.send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw FirebaseError.httpError(http.statusCode, String(data: resp, encoding: .utf8) ?? "")
        }
    }

    /// Uploads a cover image and returns the exact Firebase Storage download URL format Flow web expects.
    public func uploadCover(session: AuthSession, bookId: String, data: Data, contentType: String = "image/jpeg") async throws -> String {
        let path = encodeStoragePath("users/\(session.uid)/covers/\(bookId)")
        let url = URL(string: "https://firebasestorage.googleapis.com/v0/b/\(config.storageBucket)/o?uploadType=media&name=\(path)")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        let (resp, http) = try await transport.send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw FirebaseError.httpError(http.statusCode, String(data: resp, encoding: .utf8) ?? "")
        }
        let json = (try? JSONSerialization.jsonObject(with: resp) as? [String: Any]) ?? [:]
        let rawTokens = (json["downloadTokens"] as? String) ?? ""
        let token = rawTokens.split(separator: ",").first.map(String.init) ?? ""
        if token.isEmpty {
            return "https://firebasestorage.googleapis.com/v0/b/\(config.storageBucket)/o/\(path)?alt=media"
        }
        return "https://firebasestorage.googleapis.com/v0/b/\(config.storageBucket)/o/\(path)?alt=media&token=\(token)"
    }

    public func downloadCover(session: AuthSession, bookId: String, coverUrl: String?) async throws -> Data? {
        let path = encodeStoragePath("users/\(session.uid)/covers/\(bookId)")
        let url = URL(string: "https://firebasestorage.googleapis.com/v0/b/\(config.storageBucket)/o/\(path)?alt=media")!
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
        if let (data, http) = try? await transport.send(req), (200..<300).contains(http.statusCode), !data.isEmpty {
            return data
        }
        if let coverUrl, let fallback = URL(string: coverUrl) {
            let (data, http) = try await transport.send(URLRequest(url: fallback))
            if (200..<300).contains(http.statusCode), !data.isEmpty {
                return data
            }
        }
        return nil
    }

    public func deleteStorageObjects(session: AuthSession, bookId: String) async {
        for folder in ["files", "covers"] {
            let path = encodeStoragePath("users/\(session.uid)/\(folder)/\(bookId)")
            guard let url = URL(string: "https://firebasestorage.googleapis.com/v0/b/\(config.storageBucket)/o/\(path)") else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "DELETE"
            req.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
            _ = try? await transport.send(req)
        }
    }

    // MARK: - Bidirectional Offline Sync

    public func syncAll(session: AuthSession, store: OfflineStore) async throws -> [BookRecord] {
        let snap = store.snapshot()

        // 1. Push local deletions
        var clearedDeletes: [String] = []
        for id in snap.deletedBookIds {
            try await deleteBookDoc(session: session, bookId: id)
            await deleteStorageObjects(session: session, bookId: id)
            clearedDeletes.append(id)
        }
        if !clearedDeletes.isEmpty {
            try store.mutate { s in
                for id in clearedDeletes { s.deletedBookIds.remove(id) }
            }
        }

        // 2. Fetch remote books
        let remoteBooks = try await listBooks(session: session)
        let remoteById = Dictionary(uniqueKeysWithValues: remoteBooks.map { ($0.id, $0) })

        let currentSnap = store.snapshot()
        var mergedBooks: [BookRecord] = []
        var clearedPending: [String] = []
        var seenIds: Set<String> = []

        // 3. Reconcile local books with remote
        for var local in currentSnap.books {
            seenIds.insert(local.id)
            let pending = currentSnap.pending[local.id]

            if let remote = remoteById[local.id] {
                let outcome = SyncEngine.mergeBook(local: local, remote: remote, pending: pending)
                var finalBook = outcome.merged
                if pending?.needsFileUpload == true, let epub = try? store.readBookFile(for: local.id) {
                    try await uploadFile(session: session, bookId: local.id, data: epub)
                }
                if pending?.needsCoverUpload == true, let cover = store.readCoverFile(for: local.id) {
                    let url = try await uploadCover(session: session, bookId: local.id, data: cover)
                    finalBook.coverUrl = url
                    var fields = outcome.fieldsToPush
                    fields.insert(.coverUrl)
                    try await patchBook(session: session, book: finalBook, fields: fields)
                } else if !outcome.fieldsToPush.isEmpty {
                    try await patchBook(session: session, book: finalBook, fields: outcome.fieldsToPush)
                }
                mergedBooks.append(finalBook)
                if pending != nil { clearedPending.append(local.id) }
            } else if pending?.dirtyFields.contains(.full) == true {
                // Imported offline — upload file, cover, and doc
                if let epub = try? store.readBookFile(for: local.id) {
                    try await uploadFile(session: session, bookId: local.id, data: epub)
                }
                if let cover = store.readCoverFile(for: local.id) {
                    local.coverUrl = try await uploadCover(session: session, bookId: local.id, data: cover)
                }
                try await patchBook(session: session, book: local, fields: [.full])
                mergedBooks.append(local)
                clearedPending.append(local.id)
            } else {
                // Deleted on another device
                store.removeBookFile(for: local.id)
                store.removeCoverFile(for: local.id)
            }
        }

        // 4. Add remote books not yet on this device
        for remote in remoteBooks where !seenIds.contains(remote.id) && !currentSnap.deletedBookIds.contains(remote.id) {
            mergedBooks.append(remote)
        }

        mergedBooks.sort { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try store.mutate { s in
            s.books = mergedBooks
            for id in clearedPending { s.pending.removeValue(forKey: id) }
            s.lastSyncedAt = nowMs
        }

        // 5. Cache missing cover images best-effort
        for book in mergedBooks where !store.isCoverCached(book.id) {
            if let cover = try? await downloadCover(session: session, bookId: book.id, coverUrl: book.coverUrl) {
                try? store.saveCoverFile(cover, for: book.id)
            }
        }

        return mergedBooks
    }
}
