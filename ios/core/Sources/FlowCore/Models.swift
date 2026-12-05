import Foundation

// Exact 1:1 data models matching DE0CH/flow apps/reader/src/db.ts, annotation.ts, and state.ts.
// Field names (including `createAt` on Annotation) must stay verbatim so Firestore documents
// interoperate seamlessly with existing web users on flow-de0ch.vercel.app.

public struct BookMetadata: Codable, Equatable, Sendable {
    public var title: String
    public var creator: String
    public var description: String?
    public var pubdate: String?
    public var publisher: String?
    public var identifier: String?
    public var language: String?
    public var rights: String?
    public var modifiedDate: String?
    public var layout: String?
    public var orientation: String?
    public var flow: String?
    public var viewport: String?
    public var spread: String?

    enum CodingKeys: String, CodingKey {
        case title, creator, description, pubdate, publisher, identifier, language, rights
        case modifiedDate = "modified_date"
        case layout, orientation, flow, viewport, spread
    }

    public init(
        title: String = "",
        creator: String = "",
        description: String? = nil,
        pubdate: String? = nil,
        publisher: String? = nil,
        identifier: String? = nil,
        language: String? = nil,
        rights: String? = nil,
        modifiedDate: String? = nil,
        layout: String? = nil,
        orientation: String? = nil,
        flow: String? = nil,
        viewport: String? = nil,
        spread: String? = nil
    ) {
        self.title = title
        self.creator = creator
        self.description = description
        self.pubdate = pubdate
        self.publisher = publisher
        self.identifier = identifier
        self.language = language
        self.rights = rights
        self.modifiedDate = modifiedDate
        self.layout = layout
        self.orientation = orientation
        self.flow = flow
        self.viewport = viewport
        self.spread = spread
    }
}

public enum AnnotationType: String, Codable, Equatable, Sendable {
    case highlight
}

public enum AnnotationColor: String, Codable, CaseIterable, Equatable, Sendable {
    case yellow
    case red
    case green
    case blue
}

public struct AnnotationSpine: Codable, Equatable, Sendable {
    public var index: Int
    public var title: String

    public init(index: Int, title: String) {
        self.index = index
        self.title = title
    }
}

public struct Annotation: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var bookId: String
    public var cfi: String
    public var spine: AnnotationSpine
    /// Exact Flow web key name (`createAt`, not `createdAt`).
    public var createAt: Int64
    public var updatedAt: Int64
    public var type: AnnotationType
    public var color: AnnotationColor
    public var notes: String?
    public var text: String

    public init(
        id: String,
        bookId: String,
        cfi: String,
        spine: AnnotationSpine,
        createAt: Int64,
        updatedAt: Int64,
        type: AnnotationType = .highlight,
        color: AnnotationColor = .yellow,
        notes: String? = nil,
        text: String
    ) {
        self.id = id
        self.bookId = bookId
        self.cfi = cfi
        self.spine = spine
        self.createAt = createAt
        self.updatedAt = updatedAt
        self.type = type
        self.color = color
        self.notes = notes
        self.text = text
    }
}

public struct TypographyConfiguration: Codable, Equatable, Sendable {
    public var fontSize: String?
    public var fontWeight: Int?
    public var fontFamily: String?
    public var lineHeight: Double?
    public var textAlign: String?
    public var spread: String?
    public var zoom: Double?

    public init(
        fontSize: String? = nil,
        fontWeight: Int? = nil,
        fontFamily: String? = nil,
        lineHeight: Double? = nil,
        textAlign: String? = nil,
        spread: String? = nil,
        zoom: Double? = nil
    ) {
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.fontFamily = fontFamily
        self.lineHeight = lineHeight
        self.textAlign = textAlign
        self.spread = spread
        self.zoom = zoom
    }

    public var isEmpty: Bool {
        fontSize == nil && fontWeight == nil && fontFamily == nil &&
        lineHeight == nil && textAlign == nil && spread == nil && zoom == nil
    }
}

public struct BookConfiguration: Codable, Equatable, Sendable {
    public var typography: TypographyConfiguration?

    public init(typography: TypographyConfiguration? = nil) {
        self.typography = typography
    }
}

public struct BookRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var size: Int64
    public var metadata: BookMetadata
    public var createdAt: Int64
    public var updatedAt: Int64?
    public var cfi: String?
    public var percentage: Double?
    public var definitions: [String]
    public var annotations: [Annotation]
    public var configuration: BookConfiguration?
    public var coverUrl: String?

    public init(
        id: String,
        name: String,
        size: Int64,
        metadata: BookMetadata,
        createdAt: Int64,
        updatedAt: Int64? = nil,
        cfi: String? = nil,
        percentage: Double? = nil,
        definitions: [String] = [],
        annotations: [Annotation] = [],
        configuration: BookConfiguration? = nil,
        coverUrl: String? = nil
    ) {
        self.id = id
        self.name = name
        self.size = size
        self.metadata = metadata
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.cfi = cfi
        self.percentage = percentage
        self.definitions = definitions
        self.annotations = annotations
        self.configuration = configuration
        self.coverUrl = coverUrl
    }

    public var displayTitle: String {
        let t = metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        return name.hasSuffix(".epub") ? String(name.dropLast(5)) : name
    }

    public var displayAuthor: String {
        metadata.creator.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var progressPercent: Int {
        guard let p = percentage else { return 0 }
        return max(0, min(100, Int((p * 100).rounded())))
    }
}

public enum ColorSchemePreference: String, Codable, Equatable, Sendable {
    case system
    case light
    case dark
}

public enum AppLanguage: String, Codable, Equatable, Sendable {
    case enUS = "en-US"
    case zhCN = "zh-CN"
    case jaJP = "ja-JP"
}

public struct ThemeConfiguration: Codable, Equatable, Sendable {
    public var source: String?
    public var background: Int?

    public init(source: String? = nil, background: Int? = nil) {
        self.source = source
        self.background = background
    }
}

public struct GlobalSettings: Codable, Equatable, Sendable {
    public var typography: TypographyConfiguration
    public var theme: ThemeConfiguration?
    public var enableTextSelectionMenu: Bool
    public var colorScheme: ColorSchemePreference
    public var language: AppLanguage

    public init(
        typography: TypographyConfiguration = TypographyConfiguration(),
        theme: ThemeConfiguration? = nil,
        enableTextSelectionMenu: Bool = true,
        colorScheme: ColorSchemePreference = .system,
        language: AppLanguage = .enUS
    ) {
        self.typography = typography
        self.theme = theme
        self.enableTextSelectionMenu = enableTextSelectionMenu
        self.colorScheme = colorScheme
        self.language = language
    }
}

public struct AuthSession: Codable, Equatable, Sendable {
    public var uid: String
    public var email: String?
    public var displayName: String?
    public var idToken: String
    public var refreshToken: String
    public var expiresAt: TimeInterval

    public init(
        uid: String,
        email: String?,
        displayName: String?,
        idToken: String,
        refreshToken: String,
        expiresAt: TimeInterval
    ) {
        self.uid = uid
        self.email = email
        self.displayName = displayName
        self.idToken = idToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public func isExpired(now: TimeInterval = Date().timeIntervalSince1970, skew: TimeInterval = 120) -> Bool {
        now + skew >= expiresAt
    }
}

public struct FirebaseConfig: Codable, Equatable, Sendable {
    public var apiKey: String
    public var projectId: String
    public var storageBucket: String
    public var iosClientId: String
    public var reversedClientId: String

    public init(
        apiKey: String,
        projectId: String = "flow-epub",
        storageBucket: String = "flow-epub.firebasestorage.app",
        iosClientId: String = "",
        reversedClientId: String = ""
    ) {
        self.apiKey = apiKey
        self.projectId = projectId
        self.storageBucket = storageBucket
        self.iosClientId = iosClientId
        self.reversedClientId = reversedClientId
    }
}
