import Foundation

// Pure, deterministic offline-first merge & export logic for Flow.
// Separates pure state transitions from I/O so every sync rule is unit-tested on Linux.

public enum BookField: String, Codable, Hashable, CaseIterable, Sendable {
    case full
    case position       // cfi + percentage
    case annotations
    case definitions
    case configuration
    case coverUrl
}

public struct PendingMutation: Codable, Equatable, Sendable {
    public var dirtyFields: Set<BookField>
    public var deletedAnnotationIds: Set<String>
    public var deletedDefinitions: Set<String> // lowercased
    public var needsFileUpload: Bool
    public var needsCoverUpload: Bool

    public init(
        dirtyFields: Set<BookField> = [],
        deletedAnnotationIds: Set<String> = [],
        deletedDefinitions: Set<String> = [],
        needsFileUpload: Bool = false,
        needsCoverUpload: Bool = false
    ) {
        self.dirtyFields = dirtyFields
        self.deletedAnnotationIds = deletedAnnotationIds
        self.deletedDefinitions = deletedDefinitions
        self.needsFileUpload = needsFileUpload
        self.needsCoverUpload = needsCoverUpload
    }

    public var isEmpty: Bool {
        dirtyFields.isEmpty && deletedAnnotationIds.isEmpty && deletedDefinitions.isEmpty && !needsFileUpload && !needsCoverUpload
    }
}

public struct MergeOutcome: Equatable, Sendable {
    public var merged: BookRecord
    public var fieldsToPush: Set<BookField>

    public init(merged: BookRecord, fieldsToPush: Set<BookField>) {
        self.merged = merged
        self.fieldsToPush = fieldsToPush
    }
}

public enum SyncEngine {
    /// Merge a locally cached BookRecord with a remote Firestore BookRecord without losing offline
    /// progress, highlights, or definitions from either device.
    public static func mergeBook(
        local: BookRecord,
        remote: BookRecord,
        pending: PendingMutation?
    ) -> MergeOutcome {
        let dirty = pending?.dirtyFields ?? []
        let deletedAnnIds = pending?.deletedAnnotationIds ?? []
        let deletedDefs = pending?.deletedDefinitions ?? []

        if dirty.contains(.full) {
            return MergeOutcome(merged: local, fieldsToPush: [.full])
        }

        var result = remote
        var push: Set<BookField> = []

        let localUpdated = local.updatedAt ?? local.createdAt
        let remoteUpdated = remote.updatedAt ?? remote.createdAt

        // 1. Reading position (cfi + percentage)
        if dirty.contains(.position) {
            if localUpdated >= remoteUpdated || remote.cfi == nil {
                result.cfi = local.cfi
                result.percentage = local.percentage
                result.updatedAt = max(localUpdated, remoteUpdated)
                push.insert(.position)
            }
        }

        // 2. Annotations: union by id, latest updatedAt wins, honor local deletes
        if dirty.contains(.annotations) || !deletedAnnIds.isEmpty {
            let mergedAnns = mergeAnnotations(
                local: local.annotations,
                remote: remote.annotations,
                localDeletedIds: deletedAnnIds
            )
            result.annotations = mergedAnns
            if mergedAnns != remote.annotations {
                result.updatedAt = max(result.updatedAt ?? 0, localUpdated)
                push.insert(.annotations)
            }
        }

        // 3. Definitions: case-insensitive union minus local deletes
        if dirty.contains(.definitions) || !deletedDefs.isEmpty {
            let mergedDefs = mergeDefinitions(
                local: local.definitions,
                remote: remote.definitions,
                localDeletedLowercased: deletedDefs
            )
            result.definitions = mergedDefs
            if mergedDefs != remote.definitions {
                result.updatedAt = max(result.updatedAt ?? 0, localUpdated)
                push.insert(.definitions)
            }
        }

        // 4. Per-book typography configuration
        if dirty.contains(.configuration) {
            if localUpdated >= remoteUpdated || remote.configuration == nil {
                result.configuration = local.configuration
                result.updatedAt = max(result.updatedAt ?? 0, localUpdated)
                push.insert(.configuration)
            }
        }

        // 5. Cover URL
        if dirty.contains(.coverUrl), let localCover = local.coverUrl {
            result.coverUrl = localCover
            if localCover != remote.coverUrl {
                push.insert(.coverUrl)
            }
        }

        return MergeOutcome(merged: result, fieldsToPush: push)
    }

    public static func mergeAnnotations(
        local: [Annotation],
        remote: [Annotation],
        localDeletedIds: Set<String>
    ) -> [Annotation] {
        var byId: [String: Annotation] = [:]
        for r in remote where !localDeletedIds.contains(r.id) {
            byId[r.id] = r
        }
        for l in local where !localDeletedIds.contains(l.id) {
            if let existing = byId[l.id] {
                if l.updatedAt >= existing.updatedAt {
                    byId[l.id] = l
                }
            } else {
                byId[l.id] = l
            }
        }
        return byId.values.sorted {
            if $0.spine.index != $1.spine.index { return $0.spine.index < $1.spine.index }
            if $0.createAt != $1.createAt { return $0.createAt < $1.createAt }
            return $0.id < $1.id
        }
    }

    public static func mergeDefinitions(
        local: [String],
        remote: [String],
        localDeletedLowercased: Set<String>
    ) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for item in remote + local {
            let key = item.lowercased()
            if localDeletedLowercased.contains(key) || seen.contains(key) { continue }
            seen.insert(key)
            out.append(item)
        }
        return out
    }

    /// Exact parity with Flow web AnnotationView.tsx `exportAnnotations`.
    public static func exportAnnotationsMarkdown(_ annotations: [Annotation]) -> String {
        var chapterOrder: [String] = []
        var byChapter: [String: [Annotation]] = [:]
        for a in annotations {
            let title = a.spine.title
            if byChapter[title] == nil {
                chapterOrder.append(title)
                byChapter[title] = []
            }
            byChapter[title]?.append(a)
        }
        return chapterOrder.map { chapter in
            let lines = (byChapter[chapter] ?? []).map { a -> String in
                if let notes = a.notes, !notes.isEmpty {
                    return "- \(a.text) (\(notes))"
                }
                return "- \(a.text) "
            }.joined(separator: "\n")
            return "## \(chapter)\n\(lines)"
        }.joined(separator: "\n\n")
    }

    /// Compute Firestore fieldPaths & encoded fields for a partial patch so unrelated web fields
    /// are never overwritten.
    public static func patchPayload(
        for book: BookRecord,
        fields: Set<BookField>
    ) -> (fieldPaths: [String], values: [String: FirestoreValue]) {
        if fields.contains(.full) {
            let encoded = FirestoreCodec.encodeBookFields(book)
            return (Array(encoded.keys).sorted(), encoded)
        }
        var out: [String: FirestoreValue] = [:]
        if let updatedAt = book.updatedAt {
            out["updatedAt"] = .integer(updatedAt)
        }
        if fields.contains(.position) {
            if let cfi = book.cfi { out["cfi"] = .string(cfi) }
            if let pct = book.percentage { out["percentage"] = .double(pct) }
        }
        if fields.contains(.annotations) {
            out["annotations"] = .array(book.annotations.map { .map(FirestoreCodec.encodeAnnotation($0)) })
        }
        if fields.contains(.definitions) {
            out["definitions"] = .array(book.definitions.map { .string($0) })
        }
        if fields.contains(.configuration) {
            if let typo = book.configuration?.typography, !typo.isEmpty {
                out["configuration"] = .map(["typography": .map(FirestoreCodec.encodeTypography(typo))])
            } else {
                out["configuration"] = .map([:])
            }
        }
        if fields.contains(.coverUrl), let url = book.coverUrl {
            out["coverUrl"] = .string(url)
        }
        return (Array(out.keys).sorted(), out)
    }
}
