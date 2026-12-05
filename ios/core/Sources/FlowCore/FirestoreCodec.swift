import Foundation

// Firestore REST API v1 codec.
// Converts between BookRecord and Firestore's typed Value representation
// (stringValue / integerValue / doubleValue / booleanValue / mapValue / arrayValue / nullValue)
// without pulling in Firebase/gRPC/Protobuf dependencies.

public enum FirestoreValue: Equatable, Sendable {
    case null
    case boolean(Bool)
    case integer(Int64)
    case double(Double)
    case string(String)
    case array([FirestoreValue])
    case map([String: FirestoreValue])

    public func toJSONObject() -> [String: Any] {
        switch self {
        case .null:
            return ["nullValue": NSNull()]
        case .boolean(let b):
            return ["booleanValue": b]
        case .integer(let i):
            return ["integerValue": String(i)]
        case .double(let d):
            return ["doubleValue": d]
        case .string(let s):
            return ["stringValue": s]
        case .array(let arr):
            return ["arrayValue": arr.isEmpty ? [:] : ["values": arr.map { $0.toJSONObject() }]]
        case .map(let dict):
            var fields: [String: Any] = [:]
            for (k, v) in dict {
                fields[k] = v.toJSONObject()
            }
            return ["mapValue": fields.isEmpty ? [:] : ["fields": fields]]
        }
    }

    public static func fromJSONObject(_ obj: Any) -> FirestoreValue {
        guard let dict = obj as? [String: Any] else { return .null }
        if dict["nullValue"] != nil { return .null }
        if let b = dict["booleanValue"] as? Bool { return .boolean(b) }
        if let s = dict["stringValue"] as? String { return .string(s) }
        if let s = dict["integerValue"] as? String, let i = Int64(s) { return .integer(i) }
        if let i = dict["integerValue"] as? Int64 { return .integer(i) }
        if let i = dict["integerValue"] as? Int { return .integer(Int64(i)) }
        if let d = dict["doubleValue"] as? Double { return .double(d) }
        if let i = dict["doubleValue"] as? Int { return .double(Double(i)) }
        if let arr = dict["arrayValue"] as? [String: Any] {
            let vals = (arr["values"] as? [Any]) ?? []
            return .array(vals.map { fromJSONObject($0) })
        }
        if let m = dict["mapValue"] as? [String: Any] {
            let raw = (m["fields"] as? [String: Any]) ?? [:]
            var out: [String: FirestoreValue] = [:]
            for (k, v) in raw {
                out[k] = fromJSONObject(v)
            }
            return .map(out)
        }
        return .null
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var int64Value: Int64? {
        switch self {
        case .integer(let i): return i
        case .double(let d): return Int64(d)
        default: return nil
        }
    }

    public var intValue: Int? {
        int64Value.map { Int($0) }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .integer(let i): return Double(i)
        default: return nil
        }
    }

    public var arrayValue: [FirestoreValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var mapValue: [String: FirestoreValue]? {
        if case .map(let m) = self { return m }
        return nil
    }
}

public enum FirestoreCodecError: Error, Equatable {
    case invalidJSON
    case missingDocumentName
}

public enum FirestoreCodec {
    public static func encodeBookFields(_ book: BookRecord) -> [String: FirestoreValue] {
        var fields: [String: FirestoreValue] = [
            "name": .string(book.name),
            "size": .integer(book.size),
            "metadata": .map(encodeMetadata(book.metadata)),
            "createdAt": .integer(book.createdAt),
            "definitions": .array(book.definitions.map { .string($0) }),
            "annotations": .array(book.annotations.map { .map(encodeAnnotation($0)) }),
        ]
        if let updatedAt = book.updatedAt {
            fields["updatedAt"] = .integer(updatedAt)
        }
        if let cfi = book.cfi {
            fields["cfi"] = .string(cfi)
        }
        if let percentage = book.percentage {
            fields["percentage"] = .double(percentage)
        }
        if let config = book.configuration, let typo = config.typography, !typo.isEmpty {
            fields["configuration"] = .map([
                "typography": .map(encodeTypography(typo)),
            ])
        }
        if let coverUrl = book.coverUrl {
            fields["coverUrl"] = .string(coverUrl)
        }
        return fields
    }

    public static func encodeFieldsBody(_ fields: [String: FirestoreValue]) throws -> Data {
        var rawFields: [String: Any] = [:]
        for (k, v) in fields {
            rawFields[k] = v.toJSONObject()
        }
        return try JSONSerialization.data(withJSONObject: ["fields": rawFields], options: [.sortedKeys])
    }

    public static func decodeBookDocument(_ data: Data) throws -> BookRecord {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FirestoreCodecError.invalidJSON
        }
        return try decodeBookDocumentObject(json)
    }

    public static func decodeBookList(_ data: Data) throws -> (books: [BookRecord], nextPageToken: String?) {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FirestoreCodecError.invalidJSON
        }
        let docs = (json["documents"] as? [[String: Any]]) ?? []
        let books = try docs.map { try decodeBookDocumentObject($0) }
        let next = json["nextPageToken"] as? String
        return (books, next)
    }

    public static func decodeBookDocumentObject(_ json: [String: Any]) throws -> BookRecord {
        guard let fullName = json["name"] as? String,
              let id = fullName.split(separator: "/").last.map(String.init),
              !id.isEmpty else {
            throw FirestoreCodecError.missingDocumentName
        }
        let rawFields = (json["fields"] as? [String: Any]) ?? [:]
        var fields: [String: FirestoreValue] = [:]
        for (k, v) in rawFields {
            fields[k] = FirestoreValue.fromJSONObject(v)
        }

        let name = fields["name"]?.stringValue ?? ""
        let size = fields["size"]?.int64Value ?? 0
        let metadata = decodeMetadata(fields["metadata"]?.mapValue ?? [:])
        let createdAt = fields["createdAt"]?.int64Value ?? 0
        let updatedAt = fields["updatedAt"]?.int64Value
        let cfi = fields["cfi"]?.stringValue
        let percentage = fields["percentage"]?.doubleValue
        let definitions = (fields["definitions"]?.arrayValue ?? []).compactMap { $0.stringValue }
        let annotations = (fields["annotations"]?.arrayValue ?? []).compactMap { v -> Annotation? in
            guard let m = v.mapValue else { return nil }
            return decodeAnnotation(m, fallbackBookId: id)
        }
        let configuration: BookConfiguration? = {
            guard let cfgMap = fields["configuration"]?.mapValue,
                  let typoMap = cfgMap["typography"]?.mapValue else { return nil }
            let typo = decodeTypography(typoMap)
            return typo.isEmpty ? nil : BookConfiguration(typography: typo)
        }()
        let coverUrl = fields["coverUrl"]?.stringValue

        return BookRecord(
            id: id,
            name: name,
            size: size,
            metadata: metadata,
            createdAt: createdAt,
            updatedAt: updatedAt,
            cfi: cfi,
            percentage: percentage,
            definitions: definitions,
            annotations: annotations,
            configuration: configuration,
            coverUrl: coverUrl
        )
    }

    // MARK: - Sub-object codecs

    private static func encodeMetadata(_ m: BookMetadata) -> [String: FirestoreValue] {
        var out: [String: FirestoreValue] = [
            "title": .string(m.title),
            "creator": .string(m.creator),
        ]
        if let v = m.description { out["description"] = .string(v) }
        if let v = m.pubdate { out["pubdate"] = .string(v) }
        if let v = m.publisher { out["publisher"] = .string(v) }
        if let v = m.identifier { out["identifier"] = .string(v) }
        if let v = m.language { out["language"] = .string(v) }
        if let v = m.rights { out["rights"] = .string(v) }
        if let v = m.modifiedDate { out["modified_date"] = .string(v) }
        if let v = m.layout { out["layout"] = .string(v) }
        if let v = m.orientation { out["orientation"] = .string(v) }
        if let v = m.flow { out["flow"] = .string(v) }
        if let v = m.viewport { out["viewport"] = .string(v) }
        if let v = m.spread { out["spread"] = .string(v) }
        return out
    }

    private static func decodeMetadata(_ m: [String: FirestoreValue]) -> BookMetadata {
        BookMetadata(
            title: m["title"]?.stringValue ?? "",
            creator: m["creator"]?.stringValue ?? "",
            description: m["description"]?.stringValue,
            pubdate: m["pubdate"]?.stringValue,
            publisher: m["publisher"]?.stringValue,
            identifier: m["identifier"]?.stringValue,
            language: m["language"]?.stringValue,
            rights: m["rights"]?.stringValue,
            modifiedDate: m["modified_date"]?.stringValue,
            layout: m["layout"]?.stringValue,
            orientation: m["orientation"]?.stringValue,
            flow: m["flow"]?.stringValue,
            viewport: m["viewport"]?.stringValue,
            spread: m["spread"]?.stringValue
        )
    }

    public static func encodeAnnotation(_ a: Annotation) -> [String: FirestoreValue] {
        var out: [String: FirestoreValue] = [
            "id": .string(a.id),
            "bookId": .string(a.bookId),
            "cfi": .string(a.cfi),
            "spine": .map([
                "index": .integer(Int64(a.spine.index)),
                "title": .string(a.spine.title),
            ]),
            "createAt": .integer(a.createAt),
            "updatedAt": .integer(a.updatedAt),
            "type": .string(a.type.rawValue),
            "color": .string(a.color.rawValue),
            "text": .string(a.text),
        ]
        if let notes = a.notes {
            out["notes"] = .string(notes)
        }
        return out
    }

    private static func decodeAnnotation(_ m: [String: FirestoreValue], fallbackBookId: String) -> Annotation? {
        guard let id = m["id"]?.stringValue,
              let cfi = m["cfi"]?.stringValue,
              let text = m["text"]?.stringValue else { return nil }
        let spineMap = m["spine"]?.mapValue ?? [:]
        let spine = AnnotationSpine(
            index: spineMap["index"]?.intValue ?? 0,
            title: spineMap["title"]?.stringValue ?? ""
        )
        let type = AnnotationType(rawValue: m["type"]?.stringValue ?? "highlight") ?? .highlight
        let color = AnnotationColor(rawValue: m["color"]?.stringValue ?? "yellow") ?? .yellow
        return Annotation(
            id: id,
            bookId: m["bookId"]?.stringValue ?? fallbackBookId,
            cfi: cfi,
            spine: spine,
            createAt: m["createAt"]?.int64Value ?? 0,
            updatedAt: m["updatedAt"]?.int64Value ?? 0,
            type: type,
            color: color,
            notes: m["notes"]?.stringValue,
            text: text
        )
    }

    public static func encodeTypography(_ t: TypographyConfiguration) -> [String: FirestoreValue] {
        var out: [String: FirestoreValue] = [:]
        if let v = t.fontSize { out["fontSize"] = .string(v) }
        if let v = t.fontWeight { out["fontWeight"] = .integer(Int64(v)) }
        if let v = t.fontFamily { out["fontFamily"] = .string(v) }
        if let v = t.lineHeight { out["lineHeight"] = .double(v) }
        if let v = t.textAlign { out["textAlign"] = .string(v) }
        if let v = t.spread { out["spread"] = .string(v) }
        if let v = t.zoom { out["zoom"] = .double(v) }
        return out
    }

    private static func decodeTypography(_ m: [String: FirestoreValue]) -> TypographyConfiguration {
        TypographyConfiguration(
            fontSize: m["fontSize"]?.stringValue,
            fontWeight: m["fontWeight"]?.intValue,
            fontFamily: m["fontFamily"]?.stringValue,
            lineHeight: m["lineHeight"]?.doubleValue,
            textAlign: m["textAlign"]?.stringValue,
            spread: m["spread"]?.stringValue,
            zoom: m["zoom"]?.doubleValue
        )
    }
}
