import Foundation

// Launch flags for the phone replica UI tests and HTML-vs-UIKit pixel comparisons.
//   -reference          show Web/index.html in a WKWebView
//   -fixture            deterministic offline library + meditations.epub fixture
//   -state <name>       signin | library | offline | reader | toc | annotations | search | typography | settings
//   -reset              wipe local sandbox state on boot

enum ForcedState: String {
    case signin
    case library
    case offline
    case reader
    case toc
    case annotations
    case search
    case typography
    case settings
}

enum Flags {
    private static let args = ProcessInfo.processInfo.arguments

    static let reference = args.contains("-reference")
    static let fixture = args.contains("-fixture")
    static let reset = args.contains("-reset")

    static let forcedState: ForcedState? = {
        guard let i = args.firstIndex(of: "-state"), i + 1 < args.count else { return nil }
        return ForcedState(rawValue: args[i + 1])
    }()
}

enum Fixtures {
    static let sampleEmail = "keanu.reeves@example.com"
    static let sampleSyncTime = "09:41"

    static func sampleBooks() -> [BookRecord] {
        [
            BookRecord(
                id: "fixture-meditations",
                name: "Meditations.epub",
                size: 1_468_006,
                metadata: BookMetadata(title: "Meditations", creator: "Marcus Aurelius", language: "en"),
                createdAt: 1_700_000_000_000,
                updatedAt: 1_700_000_006_000,
                cfi: "epubcfi(/6/6!/4/2/1:0)",
                percentage: 0.42,
                definitions: ["equanimity", "providence"],
                annotations: [
                    Annotation(
                        id: "ann-1",
                        bookId: "fixture-meditations",
                        cfi: "epubcfi(/6/6!/4/4,/1:64,/1:129)",
                        spine: AnnotationSpine(index: 2, title: "Book IV"),
                        createAt: 1_700_000_001_000,
                        updatedAt: 1_700_000_001_000,
                        type: .highlight,
                        color: .yellow,
                        notes: "Core theme — inner citadel as refuge",
                        text: "it is in thy power whenever thou shalt choose to retire into thyself"
                    ),
                    Annotation(
                        id: "ann-2",
                        bookId: "fixture-meditations",
                        cfi: "epubcfi(/6/6!/4/6,/1:45,/1:58)",
                        spine: AnnotationSpine(index: 2, title: "Book IV"),
                        createAt: 1_700_000_002_000,
                        updatedAt: 1_700_000_002_000,
                        type: .highlight,
                        color: .blue,
                        notes: nil,
                        text: "renew thyself"
                    ),
                    Annotation(
                        id: "ann-3",
                        bookId: "fixture-meditations",
                        cfi: "epubcfi(/6/4!/4/4,/1:0,/1:93)",
                        spine: AnnotationSpine(index: 1, title: "Book II"),
                        createAt: 1_700_000_000_500,
                        updatedAt: 1_700_000_000_500,
                        type: .highlight,
                        color: .green,
                        notes: nil,
                        text: "When you wake up in the morning, tell yourself: the people I deal with today will be meddling."
                    ),
                ],
                configuration: BookConfiguration(
                    typography: TypographyConfiguration(
                        fontSize: "18px",
                        fontWeight: 400,
                        fontFamily: "Georgia",
                        lineHeight: 1.6,
                        textAlign: "left",
                        spread: "none",
                        zoom: 1.0
                    )
                )
            ),
            BookRecord(
                id: "fixture-gatsby",
                name: "The Great Gatsby.epub",
                size: 943_718,
                metadata: BookMetadata(title: "The Great Gatsby", creator: "F. Scott Fitzgerald", language: "en"),
                createdAt: 1_700_000_000_000,
                updatedAt: 1_700_000_005_000,
                percentage: 0.68
            ),
            BookRecord(
                id: "fixture-weicheng",
                name: "围城.epub",
                size: 2_202_009,
                metadata: BookMetadata(title: "围城", creator: "钱钟书", language: "zh-CN"),
                createdAt: 1_700_000_000_000,
                updatedAt: 1_700_000_004_000,
                percentage: 0.19
            ),
            BookRecord(
                id: "fixture-pride",
                name: "Pride and Prejudice.epub",
                size: 1_887_436,
                metadata: BookMetadata(title: "Pride and Prejudice", creator: "Jane Austen", language: "en"),
                createdAt: 1_700_000_000_000,
                updatedAt: 1_700_000_003_000,
                percentage: 0.0
            ),
            BookRecord(
                id: "fixture-artofwar",
                name: "The Art of War.epub",
                size: 629_145,
                metadata: BookMetadata(title: "The Art of War", creator: "Sun Tzu", language: "en"),
                createdAt: 1_700_000_000_000,
                updatedAt: 1_700_000_002_000,
                percentage: 1.0
            ),
            BookRecord(
                id: "fixture-siddhartha",
                name: "Siddhartha.epub",
                size: 734_003,
                metadata: BookMetadata(title: "Siddhartha", creator: "Hermann Hesse", language: "en"),
                createdAt: 1_700_000_000_000,
                updatedAt: 1_700_000_001_000,
                percentage: 0.12
            ),
        ]
    }

    static let cachedFixtureIds: Set<String> = [
        "fixture-meditations",
        "fixture-gatsby",
        "fixture-weicheng",
        "fixture-artofwar",
    ]
}
