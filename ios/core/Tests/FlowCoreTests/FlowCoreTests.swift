import Foundation
import XCTest
@testable import FlowCore

final class FlowCoreTests: XCTestCase {
    private func sampleBook(
        id: String = "book-1",
        updatedAt: Int64 = 1_700_000_000_000,
        cfi: String? = "epubcfi(/6/8[chap04]!/4/2/1:0)",
        percentage: Double? = 0.42
    ) -> BookRecord {
        BookRecord(
            id: id,
            name: "Meditations.epub",
            size: 1_450_000,
            metadata: BookMetadata(title: "Meditations", creator: "Marcus Aurelius", language: "en"),
            createdAt: 1_690_000_000_000,
            updatedAt: updatedAt,
            cfi: cfi,
            percentage: percentage,
            definitions: ["equanimity"],
            annotations: [
                Annotation(
                    id: "ann-1",
                    bookId: id,
                    cfi: "epubcfi(/6/8[chap04]!/4/2/1:0,/4/2/1:45)",
                    spine: AnnotationSpine(index: 3, title: "Book IV"),
                    createAt: 1_695_000_000_000,
                    updatedAt: 1_695_000_000_000,
                    type: .highlight,
                    color: .yellow,
                    notes: "Inner citadel",
                    text: "retire into thyself"
                )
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
            ),
            coverUrl: "https://firebasestorage.googleapis.com/v0/b/flow-epub.firebasestorage.app/o/users%2Fu1%2Fcovers%2Fbook-1?alt=media&token=abc"
        )
    }

    func testFirestoreRoundTripMatchesWebSchema() throws {
        let book = sampleBook()
        let fields = FirestoreCodec.encodeBookFields(book)
        let body = try FirestoreCodec.encodeFieldsBody(fields)

        // Verify exact web field names including `createAt` on annotations
        let rawText = String(data: body, encoding: .utf8)!
        XCTAssertTrue(rawText.contains("\"createAt\""))
        XCTAssertTrue(rawText.contains("\"textAlign\""))
        XCTAssertTrue(rawText.contains("\"coverUrl\""))

        // Wrap in Firestore document envelope and decode back
        let rawObj = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        let docEnvelope: [String: Any] = [
            "name": "projects/flow-epub/databases/(default)/documents/users/uid123/books/\(book.id)",
            "fields": rawObj["fields"]!,
        ]
        let envelopeData = try JSONSerialization.data(withJSONObject: docEnvelope)
        let decoded = try FirestoreCodec.decodeBookDocument(envelopeData)
        XCTAssertEqual(decoded, book)
    }

    func testMergePreservesOfflineHighlightsAndRemoteHighlights() {
        var local = sampleBook(updatedAt: 2000, cfi: "epubcfi(/6/10!/4/2)", percentage: 0.55)
        let localAnn = Annotation(
            id: "ann-local",
            bookId: "book-1",
            cfi: "epubcfi(/6/10!/4/4)",
            spine: AnnotationSpine(index: 4, title: "Book V"),
            createAt: 1900,
            updatedAt: 1900,
            color: .blue,
            text: "renew thyself"
        )
        local.annotations.append(localAnn)
        local.definitions.append("providence")

        var remote = sampleBook(updatedAt: 1500, cfi: "epubcfi(/6/8!/4/2)", percentage: 0.42)
        let remoteAnn = Annotation(
            id: "ann-remote",
            bookId: "book-1",
            cfi: "epubcfi(/6/6!/4/2)",
            spine: AnnotationSpine(index: 1, title: "Book II"),
            createAt: 1400,
            updatedAt: 1400,
            color: .green,
            text: "wake up in the morning"
        )
        remote.annotations.append(remoteAnn)

        let pending = PendingMutation(
            dirtyFields: [.position, .annotations, .definitions],
            deletedAnnotationIds: ["ann-1"], // deleted offline on phone
            deletedDefinitions: []
        )

        let outcome = SyncEngine.mergeBook(local: local, remote: remote, pending: pending)
        XCTAssertEqual(outcome.merged.cfi, "epubcfi(/6/10!/4/2)")
        XCTAssertEqual(outcome.merged.percentage, 0.55)
        // ann-1 deleted offline, ann-local & ann-remote both kept!
        XCTAssertEqual(Set(outcome.merged.annotations.map(\.id)), Set(["ann-local", "ann-remote"]))
        XCTAssertEqual(Set(outcome.merged.definitions.map { $0.lowercased() }), Set(["equanimity", "providence"]))
        XCTAssertEqual(outcome.fieldsToPush, [.position, .annotations, .definitions])
    }

    func testExportAnnotationsMarkdownMatchesWeb() {
        let anns = [
            Annotation(id: "1", bookId: "b", cfi: "c1", spine: .init(index: 1, title: "Book IV"), createAt: 1, updatedAt: 1, color: .yellow, notes: "Key idea", text: "Retire into thyself"),
            Annotation(id: "2", bookId: "b", cfi: "c2", spine: .init(index: 1, title: "Book IV"), createAt: 2, updatedAt: 2, color: .blue, notes: nil, text: "Renew thyself"),
        ]
        let md = SyncEngine.exportAnnotationsMarkdown(anns)
        XCTAssertEqual(md, "## Book IV\n- Retire into thyself (Key idea)\n- Renew thyself ")
    }

    func testOfflineStoreAndFlowBackupZipRoundTrip() throws {
        let tmpA = FileManager.default.temporaryDirectory.appendingPathComponent("flow-test-a-\(UUID().uuidString)")
        let tmpB = FileManager.default.temporaryDirectory.appendingPathComponent("flow-test-b-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: tmpA)
            try? FileManager.default.removeItem(at: tmpB)
        }

        let storeA = try OfflineStore(rootURL: tmpA)
        let book = sampleBook()
        let fakeEpub = Data("PK\u{03}\u{04}fake-epub-bytes-12345".utf8)
        let fakeCover = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        try storeA.saveBookFile(fakeEpub, for: book.id)
        try storeA.saveCoverFile(fakeCover, for: book.id)
        try storeA.upsertLocalBook(book, markFullUpload: true, hasCover: true)

        XCTAssertTrue(storeA.isBookCached(book.id))
        XCTAssertEqual(storeA.cachedBookCount(), 1)
        XCTAssertEqual(storeA.cachedStorageBytes(), Int64(fakeEpub.count + fakeCover.count))

        // Pack into Flow-compatible backup ZIP
        let zipData = try FlowBackup.pack(store: storeA)

        // Restore into clean store B
        let storeB = try OfflineStore(rootURL: tmpB)
        let restored = try FlowBackup.unpack(zipData, into: storeB)
        XCTAssertEqual(restored, [book])
        XCTAssertEqual(try storeB.readBookFile(for: book.id), fakeEpub)
        XCTAssertEqual(storeB.readCoverFile(for: book.id), fakeCover)
        XCTAssertTrue(storeB.snapshot().pending[book.id]?.needsFileUpload == true)

        // Clearing cache keeps unuploaded local import safe!
        storeB.clearCachedBookFiles()
        XCTAssertTrue(storeB.isBookCached(book.id))
    }

    func testPatchPayloadOnlyIncludesDirtyFields() {
        let book = sampleBook()
        let (paths, values) = SyncEngine.patchPayload(for: book, fields: [.position])
        XCTAssertEqual(Set(paths), Set(["cfi", "percentage", "updatedAt"]))
        XCTAssertNil(values["annotations"])
        XCTAssertNil(values["metadata"])
    }
}
