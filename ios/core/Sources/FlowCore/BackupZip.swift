import Foundation
#if canImport(Compression)
import Compression
#endif

// Portable ZIP archive reader & writer compatible with DE0CH/flow web `apps/reader/src/sync.ts`:
//   data.json           -> {"version": 1, "books": [...]}
//   files/<book.name>   -> raw .epub bytes
//   covers/<book.id>    -> raw cover image bytes
// Writes standard STORE entries (EPUBs & images are already compressed); reads both STORE (0)
// and DEFLATE (8) entries produced by JSZip on Flow web.

public struct ZipEntry: Equatable, Sendable {
    public var path: String
    public var data: Data

    public init(path: String, data: Data) {
        self.path = path
        self.data = data
    }
}

public enum ZipError: Error, Equatable {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case inflateFailed
    case crcMismatch
}

public enum ZipArchive {
    public static func encode(entries: [ZipEntry]) -> Data {
        var out = Data()
        var centralDir = Data()
        var count: UInt16 = 0

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let localOffset = UInt32(out.count)

            // Local file header
            out.appendLE(UInt32(0x04034b50))
            out.appendLE(UInt16(20))       // version needed
            out.appendLE(UInt16(0x0800))   // UTF-8 flag
            out.appendLE(UInt16(0))        // method: STORE
            out.appendLE(UInt16(0))        // mod time
            out.appendLE(UInt16(0))        // mod date
            out.appendLE(crc)
            out.appendLE(size)
            out.appendLE(size)
            out.appendLE(UInt16(nameData.count))
            out.appendLE(UInt16(0))        // extra len
            out.append(nameData)
            out.append(entry.data)

            // Central directory header
            centralDir.appendLE(UInt32(0x02014b50))
            centralDir.appendLE(UInt16(20))
            centralDir.appendLE(UInt16(20))
            centralDir.appendLE(UInt16(0x0800))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(crc)
            centralDir.appendLE(size)
            centralDir.appendLE(size)
            centralDir.appendLE(UInt16(nameData.count))
            centralDir.appendLE(UInt16(0)) // extra
            centralDir.appendLE(UInt16(0)) // comment
            centralDir.appendLE(UInt16(0)) // disk
            centralDir.appendLE(UInt16(0)) // internal attrs
            centralDir.appendLE(UInt32(0)) // external attrs
            centralDir.appendLE(localOffset)
            centralDir.append(nameData)

            count &+= 1
        }

        let cdOffset = UInt32(out.count)
        let cdSize = UInt32(centralDir.count)
        out.append(centralDir)

        // End of central directory
        out.appendLE(UInt32(0x06054b50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(count)
        out.appendLE(count)
        out.appendLE(cdSize)
        out.appendLE(cdOffset)
        out.appendLE(UInt16(0))

        return out
    }

    public static func decode(_ data: Data) throws -> [ZipEntry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw ZipError.invalidArchive }

        // Locate End of Central Directory signature backwards
        var eocdOffset: Int?
        let minOffset = max(0, bytes.count - 65557)
        for i in stride(from: bytes.count - 22, through: minOffset, by: -1) {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
        }
        guard let eocd = eocdOffset else { throw ZipError.invalidArchive }

        let totalEntries = Int(readUInt16(bytes, eocd + 10))
        let cdOffset = Int(readUInt32(bytes, eocd + 16))
        guard cdOffset >= 0 && cdOffset <= bytes.count else { throw ZipError.invalidArchive }

        var cursor = cdOffset
        var entries: [ZipEntry] = []

        for _ in 0..<totalEntries {
            guard cursor + 46 <= bytes.count, readUInt32(bytes, cursor) == 0x02014b50 else {
                throw ZipError.invalidArchive
            }
            let method = readUInt16(bytes, cursor + 10)
            let expectedCrc = readUInt32(bytes, cursor + 16)
            let compSize = Int(readUInt32(bytes, cursor + 20))
            let uncompSize = Int(readUInt32(bytes, cursor + 24))
            let nameLen = Int(readUInt16(bytes, cursor + 28))
            let extraLen = Int(readUInt16(bytes, cursor + 30))
            let commentLen = Int(readUInt16(bytes, cursor + 32))
            let localOffset = Int(readUInt32(bytes, cursor + 42))

            guard cursor + 46 + nameLen <= bytes.count else { throw ZipError.invalidArchive }
            let path = String(decoding: bytes[(cursor + 46)..<(cursor + 46 + nameLen)], as: UTF8.self)
            cursor += 46 + nameLen + extraLen + commentLen

            if path.hasSuffix("/") { continue }

            guard localOffset + 30 <= bytes.count, readUInt32(bytes, localOffset) == 0x04034b50 else {
                throw ZipError.invalidArchive
            }
            let localNameLen = Int(readUInt16(bytes, localOffset + 26))
            let localExtraLen = Int(readUInt16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compSize
            guard dataEnd <= bytes.count else { throw ZipError.invalidArchive }

            let payload = Data(bytes[dataStart..<dataEnd])
            let decoded: Data
            switch method {
            case 0:
                decoded = payload
            case 8:
                decoded = try rawInflate(payload, expectedSize: uncompSize)
            default:
                throw ZipError.unsupportedCompression(method)
            }

            if crc32(decoded) != expectedCrc {
                throw ZipError.crcMismatch
            }
            entries.append(ZipEntry(path: path, data: decoded))
        }

        return entries
    }

    private static func rawInflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        #if canImport(Compression)
        if expectedSize == 0 { return Data() }
        var dstSize = max(expectedSize, 64)
        for _ in 0..<4 {
            var dst = Data(count: dstSize)
            let written: Int = compressed.withUnsafeBytes { srcBuf in
                dst.withUnsafeMutableBytes { dstBuf in
                    guard let srcPtr = srcBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                          let dstPtr = dstBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                    return compression_decode_buffer(dstPtr, dstSize, srcPtr, compressed.count, nil, COMPRESSION_ZLIB)
                }
            }
            if written > 0 && written < dstSize {
                dst.count = written
                return dst
            }
            if written == expectedSize {
                dst.count = written
                return dst
            }
            dstSize *= 2
        }
        throw ZipError.inflateFailed
        #else
        return try PureInflate.inflate(compressed)
        #endif
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : (crc >> 1)
            }
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func readUInt16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readUInt32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
}

private extension Data {
    mutating func appendLE(_ v: UInt16) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }
    mutating func appendLE(_ v: UInt32) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }
}

/// Flow backup ZIP packing & unpacking matching apps/reader/src/sync.ts.
public struct FlowBackupPayload: Codable, Equatable, Sendable {
    public var version: Int
    public var books: [BookRecord]

    public init(version: Int = 1, books: [BookRecord]) {
        self.version = version
        self.books = books
    }
}

public enum FlowBackup {
    public static func pack(store: OfflineStore) throws -> Data {
        let books = store.snapshot().books
        let payload = FlowBackupPayload(version: 1, books: books)
        let dataJSON = try JSONEncoder().encode(payload)
        var entries: [ZipEntry] = [ZipEntry(path: "data.json", data: dataJSON)]

        for book in books {
            if let epub = try? store.readBookFile(for: book.id) {
                entries.append(ZipEntry(path: "files/\(book.name)", data: epub))
            }
            if let cover = store.readCoverFile(for: book.id) {
                entries.append(ZipEntry(path: "covers/\(book.id)", data: cover))
            }
        }
        return ZipArchive.encode(entries: entries)
    }

    public static func unpack(_ zipData: Data, into store: OfflineStore) throws -> [BookRecord] {
        let entries = try ZipArchive.decode(zipData)
        guard let manifest = entries.first(where: { $0.path == "data.json" }) else {
            throw ZipError.invalidArchive
        }
        let payload = try JSONDecoder().decode(FlowBackupPayload.self, from: manifest.data)
        var byName: [String: BookRecord] = [:]
        for book in payload.books {
            byName[book.name] = book
        }

        var coverIds: Set<String> = []
        for entry in entries where entry.path.hasPrefix("covers/") {
            let id = String(entry.path.dropFirst("covers/".count))
            try store.saveCoverFile(entry.data, for: id)
            coverIds.insert(id)
        }

        var fileIds: Set<String> = []
        for entry in entries where entry.path.hasPrefix("files/") {
            let name = String(entry.path.dropFirst("files/".count))
            if let book = byName[name] {
                try store.saveBookFile(entry.data, for: book.id)
                fileIds.insert(book.id)
            }
        }

        for book in payload.books {
            try store.upsertLocalBook(
                book,
                markFullUpload: fileIds.contains(book.id),
                hasCover: coverIds.contains(book.id)
            )
        }
        return payload.books
    }
}

#if !canImport(Compression)
// Pure Swift RFC 1951 raw DEFLATE decoder for Linux unit tests.
enum PureInflate {
    private struct BitReader {
        let bytes: [UInt8]
        var bitPos = 0

        mutating func readBits(_ count: Int) throws -> Int {
            var val = 0
            for i in 0..<count {
                let byteIdx = bitPos >> 3
                guard byteIdx < bytes.count else { throw ZipError.inflateFailed }
                let bit = Int((bytes[byteIdx] >> (bitPos & 7)) & 1)
                val |= (bit << i)
                bitPos += 1
            }
            return val
        }

        mutating func alignToByte() {
            let rem = bitPos & 7
            if rem != 0 { bitPos += (8 - rem) }
        }
    }

    private struct Huffman {
        var counts: [Int]
        var symbols: [Int]

        init(lengths: [Int]) throws {
            let maxBits = 15
            var count = Array(repeating: 0, count: maxBits + 1)
            for l in lengths where l > 0 {
                if l > maxBits { throw ZipError.inflateFailed }
                count[l] += 1
            }
            var offsets = Array(repeating: 0, count: maxBits + 1)
            var sum = 0
            for bits in 1...maxBits {
                offsets[bits] = sum
                sum += count[bits]
            }
            var sym = Array(repeating: 0, count: max(sum, 1))
            for (s, l) in lengths.enumerated() where l > 0 {
                sym[offsets[l]] = s
                offsets[l] += 1
            }
            self.counts = count
            self.symbols = sym
        }

        func decode(_ reader: inout BitReader) throws -> Int {
            var code = 0
            var first = 0
            var index = 0
            for len in 1...15 {
                code |= try reader.readBits(1)
                let count = counts[len]
                if code - count < first {
                    return symbols[index + (code - first)]
                }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw ZipError.inflateFailed
        }
    }

    private static let lenBase = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258]
    private static let lenExtra = [0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0]
    private static let distBase = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577]
    private static let distExtra = [0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13]
    private static let codeOrder = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15]

    static func inflate(_ data: Data) throws -> Data {
        var reader = BitReader(bytes: [UInt8](data))
        var out: [UInt8] = []
        var bfinal = 0

        while bfinal == 0 {
            bfinal = try reader.readBits(1)
            let btype = try reader.readBits(2)
            if btype == 0 {
                reader.alignToByte()
                let len = try reader.readBits(16)
                let nlen = try reader.readBits(16)
                guard (len ^ 0xFFFF) == nlen else { throw ZipError.inflateFailed }
                let start = reader.bitPos >> 3
                guard start + len <= reader.bytes.count else { throw ZipError.inflateFailed }
                out.append(contentsOf: reader.bytes[start..<(start + len)])
                reader.bitPos += len * 8
            } else if btype == 1 || btype == 2 {
                let litTree: Huffman
                let distTree: Huffman
                if btype == 1 {
                    var litLens = Array(repeating: 0, count: 288)
                    for i in 0...143 { litLens[i] = 8 }
                    for i in 144...255 { litLens[i] = 9 }
                    for i in 256...279 { litLens[i] = 7 }
                    for i in 280...287 { litLens[i] = 8 }
                    litTree = try Huffman(lengths: litLens)
                    distTree = try Huffman(lengths: Array(repeating: 5, count: 32))
                } else {
                    let hlit = try reader.readBits(5) + 257
                    let hdist = try reader.readBits(5) + 1
                    let hclen = try reader.readBits(4) + 4
                    var clens = Array(repeating: 0, count: 19)
                    for i in 0..<hclen { clens[codeOrder[i]] = try reader.readBits(3) }
                    let codeTree = try Huffman(lengths: clens)
                    var lengths: [Int] = []
                    while lengths.count < hlit + hdist {
                        let sym = try codeTree.decode(&reader)
                        if sym < 16 {
                            lengths.append(sym)
                        } else if sym == 16 {
                            guard let prev = lengths.last else { throw ZipError.inflateFailed }
                            let rep = try reader.readBits(2) + 3
                            lengths.append(contentsOf: repeatElement(prev, count: rep))
                        } else if sym == 17 {
                            let rep = try reader.readBits(3) + 3
                            lengths.append(contentsOf: repeatElement(0, count: rep))
                        } else if sym == 18 {
                            let rep = try reader.readBits(7) + 11
                            lengths.append(contentsOf: repeatElement(0, count: rep))
                        }
                    }
                    litTree = try Huffman(lengths: Array(lengths[0..<hlit]))
                    distTree = try Huffman(lengths: Array(lengths[hlit..<(hlit + hdist)]))
                }

                while true {
                    let sym = try litTree.decode(&reader)
                    if sym < 256 {
                        out.append(UInt8(sym))
                    } else if sym == 256 {
                        break
                    } else {
                        let idx = sym - 257
                        guard idx < lenBase.count else { throw ZipError.inflateFailed }
                        let length = lenBase[idx] + (try reader.readBits(lenExtra[idx]))
                        let dIdx = try distTree.decode(&reader)
                        guard dIdx < distBase.count else { throw ZipError.inflateFailed }
                        let dist = distBase[dIdx] + (try reader.readBits(distExtra[dIdx]))
                        guard dist <= out.count else { throw ZipError.inflateFailed }
                        for _ in 0..<length {
                            out.append(out[out.count - dist])
                        }
                    }
                }
            } else {
                throw ZipError.inflateFailed
            }
        }
        return Data(out)
    }
}
#endif
