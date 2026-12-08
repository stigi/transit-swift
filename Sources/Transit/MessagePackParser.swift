import Foundation

/// A MessagePack parser that decodes Transit as it goes.
struct MessagePackParser<Builder: ValueBuilder> {
    private let b: UnsafeRawBufferPointer
    private var i = 0
    private var depth = 0
    var decoder: ValueDecoder
    var builder: Builder

    init(_ bytes: UnsafeRawBufferPointer, decoder: ValueDecoder, builder: Builder) {
        self.b = bytes
        self.decoder = decoder
        self.builder = builder
    }

    var atEnd: Bool { i >= b.count }
    var position: Int { i }

    func error(_ message: String) -> TransitError {
        .malformedInput(message, offset: i)
    }

    mutating func readTopLevel() throws -> Builder.Node {
        decoder.resetCache()
        return try parseValue()
    }

    @inline(__always)
    private mutating func byte() throws -> UInt8 {
        guard i < b.count else { throw TransitError.unexpectedEndOfInput }
        defer { i += 1 }
        return b[i]
    }

    @inline(__always)
    private mutating func bigEndian<T: FixedWidthInteger>(_: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard i + size <= b.count else { throw TransitError.unexpectedEndOfInput }
        var v: T = 0
        withUnsafeMutableBytes(of: &v) { $0.copyMemory(from: UnsafeRawBufferPointer(rebasing: b[i..<(i + size)])) }
        i += size
        return T(bigEndian: v)
    }

    @inline(__always)
    private mutating func take(_ n: Int) throws -> UnsafeRawBufferPointer {
        // `n <= b.count - i` rather than `i + n <= b.count`: the sum can overflow a 32-bit Int.
        guard n >= 0, n <= b.count - i else { throw TransitError.unexpectedEndOfInput }
        defer { i += n }
        return UnsafeRawBufferPointer(rebasing: b[i..<(i + n)])
    }

    /// A 32-bit length or count from a header. On a 32-bit platform (watchOS on
    /// arm64_32) a value of 2^31 or more doesn't fit in Int, and no input that
    /// large can exist there either, so it is reported as truncated input.
    @inline(__always)
    private mutating func length32() throws -> Int {
        guard let n = Int(exactly: try bigEndian(UInt32.self)) else { throw TransitError.unexpectedEndOfInput }
        return n
    }

    /// The length of the string starting at the current byte, or nil if the next value is not a string.
    @inline(__always)
    private mutating func stringHeader() throws -> Int? {
        guard i < b.count else { throw TransitError.unexpectedEndOfInput }
        let c = b[i]
        switch c {
        case 0xA0...0xBF: i += 1; return Int(c & 0x1F)
        case 0xD9: i += 1; return Int(try bigEndian(UInt8.self))
        case 0xDA: i += 1; return Int(try bigEndian(UInt16.self))
        case 0xDB: i += 1; return try length32()
        default: return nil
        }
    }

    private mutating func enter() throws {
        depth += 1
        if depth > decoder.maxDepth { throw TransitError.nestingTooDeep(limit: decoder.maxDepth) }
    }

    private mutating func parseValue(asMapKey: Bool = false) throws -> Builder.Node {
        if let n = try stringHeader() {
            let bytes = try take(n)
            switch try decoder.parseString(bytes, asMapKey: asMapKey) {
            case let .value(v): return builder.value(v)
            case let .tag(t): throw TransitError.invalidTag(t)
            case .mapMarker: return builder.value(.string("^ "))
            }
        }
        let c = try byte()
        switch c {
        case 0x00...0x7F: return builder.int(Int64(c))
        case 0xE0...0xFF: return builder.int(Int64(Int8(bitPattern: c)))
        case 0x80...0x8F: return try parseMap(count: Int(c & 0x0F))
        case 0x90...0x9F: return try parseArray(count: Int(c & 0x0F))
        case 0xC0: return builder.null()
        case 0xC2: return builder.bool(false)
        case 0xC3: return builder.bool(true)
        case 0xC4: return builder.value(.bytes(Data(try take(Int(try bigEndian(UInt8.self))))))
        case 0xC5: return builder.value(.bytes(Data(try take(Int(try bigEndian(UInt16.self))))))
        case 0xC6: return builder.value(.bytes(Data(try take(try length32()))))
        case 0xCA: return builder.double(Double(Float(bitPattern: try bigEndian(UInt32.self))))
        case 0xCB: return builder.double(Double(bitPattern: try bigEndian(UInt64.self)))
        case 0xCC: return builder.int(Int64(try bigEndian(UInt8.self)))
        case 0xCD: return builder.int(Int64(try bigEndian(UInt16.self)))
        case 0xCE: return builder.int(Int64(try bigEndian(UInt32.self)))
        case 0xCF:
            let u = try bigEndian(UInt64.self)
            if let v = Int64(exactly: u) { return builder.int(v) }
            return builder.value(.bigInt(BigInt(u)))
        case 0xD0: return builder.int(Int64(try bigEndian(Int8.self)))
        case 0xD1: return builder.int(Int64(try bigEndian(Int16.self)))
        case 0xD2: return builder.int(Int64(try bigEndian(Int32.self)))
        case 0xD3: return builder.int(try bigEndian(Int64.self))
        case 0xDC: return try parseArray(count: Int(try bigEndian(UInt16.self)))
        case 0xDD: return try parseArray(count: try length32())
        case 0xDE: return try parseMap(count: Int(try bigEndian(UInt16.self)))
        case 0xDF: return try parseMap(count: try length32())
        default:
            i -= 1
            throw error(String(format: "Unsupported MessagePack type 0x%02x", c))
        }
    }

    private mutating func parseArray(count: Int) throws -> Builder.Node {
        try enter()
        defer { depth -= 1 }
        guard count > 0 else { return builder.endArray(builder.beginArray(capacity: 0)) }

        // Each element takes at least one byte; don't trust a huge count from the header.
        var elements: Builder.ArrayState
        if let n = try stringHeader() {
            let bytes = try take(n)
            switch try decoder.parseString(bytes, asMapKey: false) {
            case .mapMarker:
                guard count % 2 == 1 else { throw error("Map-as-array with odd number of entries") }
                var entries = builder.beginMap(capacity: min(count / 2, b.count - i))
                for _ in 0 ..< count / 2 {
                    let k = try parseValue(asMapKey: true)
                    let v = try parseValue()
                    builder.append(key: k, value: v, to: &entries)
                }
                return builder.endMap(entries)
            case let .tag(tag) where count == 2:
                let state = builder.beginTagged()
                let rep = try parseValue()
                let decoder = self.decoder
                return try builder.endTagged(tag, state, rep: rep, decoder: decoder)
            case let .tag(tag):
                throw TransitError.invalidTag(tag)
            case let .value(v):
                elements = builder.beginArray(capacity: min(count, b.count - i + 1))
                let first = builder.value(v)
                builder.append(first, to: &elements)
            }
        } else {
            elements = builder.beginArray(capacity: min(count, b.count - i))
            let first = try parseValue()
            builder.append(first, to: &elements)
        }
        for _ in 1 ..< count {
            let element = try parseValue()
            builder.append(element, to: &elements)
        }
        return builder.endArray(elements)
    }

    private mutating func parseMap(count: Int) throws -> Builder.Node {
        try enter()
        defer { depth -= 1 }
        guard count > 0 else { return builder.endMap(builder.beginMap(capacity: 0)) }
        // A string first key may be the tag of a tagged value: {"~#tag": rep}.
        var firstKey: ParsedString?
        if let n = try stringHeader() {
            let parsed = try decoder.parseString(try take(n), asMapKey: true)
            if case let .tag(tag) = parsed {
                guard count == 1 else { throw TransitError.invalidTag(tag) }
                let state = builder.beginTagged()
                let rep = try parseValue()
                let decoder = self.decoder
                return try builder.endTagged(tag, state, rep: rep, decoder: decoder)
            }
            firstKey = parsed
        }
        var entries = builder.beginMap(capacity: min(count, b.count - i))
        for index in 0 ..< count {
            let key: Builder.Node
            if index == 0, let parsed = firstKey {
                if case let .value(v) = parsed {
                    key = builder.value(v)
                } else {
                    key = builder.value(.string("^ "))
                }
            } else {
                key = try parseValue(asMapKey: true)
            }
            let value = try parseValue()
            builder.append(key: key, value: value, to: &entries)
        }
        return builder.endMap(entries)
    }
}
