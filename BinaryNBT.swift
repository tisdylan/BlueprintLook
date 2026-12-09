import Foundation
import zlib

enum ReadError: LocalizedError {
    case invalid(String)
    case limit(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let detail): return detail
        case .limit(let detail): return detail
        }
    }
}

struct BinaryReader {
    let data: Data
    var offset = 0

    mutating func take(_ length: Int) throws -> Range<Int> {
        guard length >= 0, length <= data.count - offset else {
            throw ReadError.invalid("The blueprint ends inside a data field.")
        }
        defer { offset += length }
        return offset ..< offset + length
    }

    mutating func number<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let range = try take(MemoryLayout<T>.size)
        return data.withUnsafeBytes {
            T(bigEndian: $0.loadUnaligned(fromByteOffset: range.lowerBound, as: T.self))
        }
    }

    mutating func count() throws -> Int {
        let length = try number(Int32.self)
        guard length >= 0 else { throw ReadError.invalid("A data field has a negative length.") }
        return Int(length)
    }

    mutating func section() throws -> Data {
        let length = try count()
        let range = try take(length)
        return data.subdata(in: range)
    }

    mutating func text() throws -> String {
        let length = Int(try number(UInt16.self))
        let range = try take(length)
        let field = data[range]
        if let value = String(data: field, encoding: .utf8) { return value }
        // Java's modified UTF-8 encodes nulls and surrogate pairs separately.
        var units: [UInt16] = []
        var i = field.startIndex
        while i < field.endIndex {
            let a = UInt16(field[i])
            i += 1
            if a < 0x80 { units.append(a); continue }
            guard i < field.endIndex, field[i] & 0xc0 == 0x80 else { break }
            let b = UInt16(field[i] & 0x3f)
            i += 1
            if a & 0xe0 == 0xc0 { units.append(((a & 31) << 6) | b); continue }
            guard a & 0xf0 == 0xe0, i < field.endIndex, field[i] & 0xc0 == 0x80 else { break }
            units.append(((a & 15) << 12) | (b << 6) | UInt16(field[i] & 63))
            i += 1
        }
        return String(decoding: units, as: UTF16.self)
    }
}

func inflateNBT(_ compressed: Data) throws -> Data {
    let capacity = 64 * 1024
    let limit = 96 * 1024 * 1024
    var stream = z_stream()
    guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
        throw ReadError.invalid("The decompressor could not start.")
    }
    defer { inflateEnd(&stream) }
    return try compressed.withUnsafeBytes { input in
        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
        stream.avail_in = UInt32(input.count)
        var scratch = [UInt8](repeating: 0, count: capacity)
        var result = Data()
        while true {
            let status = scratch.withUnsafeMutableBufferPointer { buffer -> Int32 in
                stream.next_out = buffer.baseAddress
                stream.avail_out = UInt32(capacity)
                return inflate(&stream, Z_NO_FLUSH)
            }
            guard status == Z_OK || status == Z_STREAM_END else {
                throw ReadError.invalid("The compressed block data is incomplete or damaged.")
            }
            let written = capacity - Int(stream.avail_out)
            guard result.count + written <= limit else {
                throw ReadError.limit("The expanded blueprint exceeds the 96 MiB preview limit.")
            }
            result.append(contentsOf: scratch.prefix(written))
            if status == Z_STREAM_END { return result }
        }
    }
}

enum Tag {
    case integer(Int), text(String), compound([String: Tag]), list([Tag]), words([UInt64]), bytes(Data), omitted

    var fields: [String: Tag]? { if case .compound(let v) = self { return v }; return nil }
    var items: [Tag]? { if case .list(let v) = self { return v }; return nil }
    var value: Int? { if case .integer(let v) = self { return v }; return nil }
    var string: String? { if case .text(let v) = self { return v }; return nil }
    var packed: [UInt64]? { if case .words(let v) = self { return v }; return nil }
}

struct NBTReader {
    private var reader: BinaryReader
    private let byteArrayKeys: Set<String>
    private var remaining = 2_000_000
    private static let skippedKeys: Set<String> = [
        "Entities", "BlockEntities", "TileEntities", "PendingBlockTicks", "PendingFluidTicks",
        "ScheduledBlockTicks", "ScheduledFluidTicks", "PreviewImageData"
    ]

    init(_ data: Data, byteArrayKeys: Set<String> = []) {
        reader = BinaryReader(data: data)
        self.byteArrayKeys = byteArrayKeys
    }

    mutating func root() throws -> [String: Tag] {
        guard try reader.number(UInt8.self) == 10 else {
            throw ReadError.invalid("The blueprint has no NBT compound at its root.")
        }
        _ = try reader.text()
        return try payload(10, depth: 0, keep: true).fields ?? [:]
    }

    private mutating func payload(_ type: UInt8, depth: Int, keep: Bool, key: String? = nil) throws -> Tag {
        remaining -= 1
        guard depth <= 64, remaining >= 0 else { throw ReadError.limit("NBT metadata is too complex to preview.") }
        switch type {
        case 1: return .integer(Int(try reader.number(Int8.self)))
        case 2: return .integer(Int(try reader.number(Int16.self)))
        case 3: return .integer(Int(try reader.number(Int32.self)))
        case 4: return .integer(Int(try reader.number(Int64.self)))
        case 5, 6:
            _ = try reader.take(type == 5 ? 4 : 8)
            return .omitted
        case 7, 11, 12:
            let count = try reader.count()
            let width = type == 7 ? 1 : (type == 11 ? 4 : 8)
            let range = try reader.take(count * width)
            if keep, type == 7, let key, byteArrayKeys.contains(key) { return .bytes(reader.data[range]) }
            guard keep, type == 12 else { return .omitted }
            let words = reader.data.withUnsafeBytes { raw in
                (0..<count).map { UInt64(bigEndian: raw.loadUnaligned(fromByteOffset: range.lowerBound + $0 * 8, as: UInt64.self)) }
            }
            return .words(words)
        case 8: return .text(try reader.text())
        case 9:
            let member = try reader.number(UInt8.self)
            let count = try reader.count()
            guard count <= remaining, (1...12).contains(member) || count == 0 else {
                throw ReadError.invalid("The blueprint contains an invalid NBT list.")
            }
            var values: [Tag] = []
            for _ in 0..<count {
                let value = try payload(member, depth: depth + 1, keep: keep)
                if keep { values.append(value) }
            }
            return keep ? .list(values) : .omitted
        case 10:
            var values: [String: Tag] = [:]
            while true {
                let member = try reader.number(UInt8.self)
                if member == 0 { break }
                let key = try reader.text()
                let retain = keep && !Self.skippedKeys.contains(key)
                let value = try payload(member, depth: depth + 1, keep: retain, key: key)
                if retain { values[key] = value }
            }
            return keep ? .compound(values) : .omitted
        default:
            throw ReadError.invalid("The blueprint contains an unknown NBT tag.")
        }
    }
}
