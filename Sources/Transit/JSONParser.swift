import Foundation

/// A JSON parser that decodes Transit as it goes, without building an
/// intermediate JSON tree. Handles both JSON and JSON-Verbose.
struct JSONParser<Builder: ValueBuilder> {
    private let b: UnsafeRawBufferPointer
    private var i = 0
    private var depth = 0
    var decoder: ValueDecoder
    var builder: Builder
    /// Reused for strings that contain escape sequences.
    private var scratch: [UInt8] = []

    init(_ bytes: UnsafeRawBufferPointer, decoder: ValueDecoder, builder: Builder) {
        self.b = bytes
        self.decoder = decoder
        self.builder = builder
    }

    var position: Int { i }

    func error(_ message: String) -> TransitError {
        .malformedInput(message, offset: i)
    }

    mutating func atEnd() -> Bool {
        skipWhitespace()
        return i >= b.count
    }

    mutating func readTopLevel() throws -> Builder.Node {
        decoder.resetCache()
        return try parseValue()
    }

    @inline(__always)
    private mutating func skipWhitespace() {
        while i < b.count {
            switch b[i] {
            case 0x20, 0x0A, 0x0D, 0x09: i += 1
            default: return
            }
        }
    }

    @inline(__always)
    private mutating func peek() throws -> UInt8 {
        skipWhitespace()
        guard i < b.count else { throw TransitError.unexpectedEndOfInput }
        return b[i]
    }

    @inline(__always)
    private mutating func expect(_ c: UInt8) throws {
        guard try peek() == c else { throw error("Expected '\(Character(UnicodeScalar(c)))'") }
        i += 1
    }

    /// After an element: true if another follows (`,` consumed), false at `close` (consumed).
    @inline(__always)
    private mutating func more(_ close: UInt8) throws -> Bool {
        let c = try peek()
        i += 1
        if c == UInt8(ascii: ",") { return true }
        if c == close { return false }
        i -= 1
        throw error("Expected ',' or '\(Character(UnicodeScalar(close)))'")
    }

    private mutating func parseValue(asMapKey: Bool = false) throws -> Builder.Node {
        switch try peek() {
        case UInt8(ascii: "\""):
            switch try parseString(asMapKey: asMapKey) {
            case let .value(v): return builder.value(v)
            case let .tag(t): throw TransitError.invalidTag(t)
            case .mapMarker: return builder.value(.string("^ "))
            }
        case UInt8(ascii: "["):
            return try parseArray()
        case UInt8(ascii: "{"):
            return try parseObject()
        case UInt8(ascii: "t"):
            try literal("true")
            return builder.bool(true)
        case UInt8(ascii: "f"):
            try literal("false")
            return builder.bool(false)
        case UInt8(ascii: "n"):
            try literal("null")
            return builder.null()
        default:
            return try parseNumber()
        }
    }

    private mutating func literal(_ word: StaticString) throws {
        let n = word.utf8CodeUnitCount
        let available = min(n, b.count - i)
        guard memcmp(b.baseAddress! + i, word.utf8Start, available) == 0 else {
            throw error("Invalid literal")
        }
        guard available == n else { throw TransitError.unexpectedEndOfInput }
        i += n
    }

    private mutating func enter() throws {
        depth += 1
        if depth > decoder.maxDepth { throw TransitError.nestingTooDeep(limit: decoder.maxDepth) }
    }

    private mutating func parseArray() throws -> Builder.Node {
        i += 1 // [
        try enter()
        defer { depth -= 1 }
        if try peek() == UInt8(ascii: "]") {
            i += 1
            return builder.endArray(builder.beginArray(capacity: 0))
        }

        var elements: Builder.ArrayState
        if b[i] == UInt8(ascii: "\"") {
            switch try parseString(asMapKey: false) {
            case .mapMarker:
                return try parseMapAsArray()
            case let .tag(tag):
                try expect(UInt8(ascii: ","))
                let state = builder.beginTagged()
                let rep = try parseValue()
                try expect(UInt8(ascii: "]"))
                let decoder = self.decoder
                return try builder.endTagged(tag, state, rep: rep, decoder: decoder)
            case let .value(v):
                elements = builder.beginArray(capacity: 0)
                let first = builder.value(v)
                builder.append(first, to: &elements)
            }
        } else {
            elements = builder.beginArray(capacity: 0)
            let first = try parseValue()
            builder.append(first, to: &elements)
        }

        while try more(UInt8(ascii: "]")) {
            let element = try parseValue()
            builder.append(element, to: &elements)
        }
        return builder.endArray(elements)
    }

    /// The rest of `["^ ", k1, v1, ...]`.
    private mutating func parseMapAsArray() throws -> Builder.Node {
        var entries = builder.beginMap(capacity: 0)
        while try more(UInt8(ascii: "]")) {
            let k = try parseValue(asMapKey: true)
            try expect(UInt8(ascii: ","))
            let v = try parseValue()
            builder.append(key: k, value: v, to: &entries)
        }
        return builder.endMap(entries)
    }

    private mutating func objectKey() throws -> ParsedString {
        guard try peek() == UInt8(ascii: "\"") else { throw error("Expected string key") }
        return try parseString(asMapKey: true)
    }

    private mutating func parseObject() throws -> Builder.Node {
        i += 1 // {
        try enter()
        defer { depth -= 1 }
        if try peek() == UInt8(ascii: "}") {
            i += 1
            return builder.endMap(builder.beginMap(capacity: 0))
        }
        var parsed = try objectKey()
        if case let .tag(tag) = parsed {
            // {"~#tag": rep}: a tagged value in verbose form.
            try expect(UInt8(ascii: ":"))
            let state = builder.beginTagged()
            let rep = try parseValue()
            try expect(UInt8(ascii: "}"))
            let decoder = self.decoder
            return try builder.endTagged(tag, state, rep: rep, decoder: decoder)
        }
        var entries = builder.beginMap(capacity: 0)
        while true {
            let key: Builder.Node
            switch parsed {
            case let .tag(tag): throw TransitError.invalidTag(tag)
            case .mapMarker: key = builder.value(.string("^ "))
            case let .value(v): key = builder.value(v)
            }
            try expect(UInt8(ascii: ":"))
            let value = try parseValue()
            builder.append(key: key, value: value, to: &entries)
            guard try more(UInt8(ascii: "}")) else { break }
            parsed = try objectKey()
        }
        return builder.endMap(entries)
    }

    private mutating func parseString(asMapKey: Bool) throws -> ParsedString {
        i += 1 // opening quote
        let start = i
        // Fast path: no escape sequences, decode straight from the input.
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "\"") {
                let s = UnsafeRawBufferPointer(rebasing: b[start..<i])
                i += 1
                return try decoder.parseString(s, asMapKey: asMapKey)
            }
            if c == UInt8(ascii: "\\") { break }
            if c < 0x20 { throw error("Control character in string") }
            i += 1
        }
        guard i < b.count else { throw TransitError.unexpectedEndOfInput }

        scratch.removeAll(keepingCapacity: true)
        scratch.append(contentsOf: UnsafeRawBufferPointer(rebasing: b[start..<i]))
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "\"") {
                i += 1
                // Move the buffer out so the decoder can be mutated while it is borrowed.
                let buffer = scratch
                scratch = []
                defer { scratch = buffer }
                return try buffer.withUnsafeBytes { try decoder.parseString($0, asMapKey: asMapKey) }
            }
            if c == UInt8(ascii: "\\") {
                i += 1
                guard i < b.count else { throw TransitError.unexpectedEndOfInput }
                let e = b[i]
                i += 1
                switch e {
                case UInt8(ascii: "\""): scratch.append(0x22)
                case UInt8(ascii: "\\"): scratch.append(0x5C)
                case UInt8(ascii: "/"): scratch.append(0x2F)
                case UInt8(ascii: "b"): scratch.append(0x08)
                case UInt8(ascii: "f"): scratch.append(0x0C)
                case UInt8(ascii: "n"): scratch.append(0x0A)
                case UInt8(ascii: "r"): scratch.append(0x0D)
                case UInt8(ascii: "t"): scratch.append(0x09)
                case UInt8(ascii: "u"):
                    var scalar = try hex4()
                    if (0xD800..<0xDC00).contains(scalar) {
                        // A high surrogate must be followed by a low one.
                        guard i + 1 < b.count, b[i] == UInt8(ascii: "\\"), b[i + 1] == UInt8(ascii: "u") else {
                            throw error("Unpaired surrogate")
                        }
                        i += 2
                        let low = try hex4()
                        guard (0xDC00..<0xE000).contains(low) else { throw error("Invalid surrogate pair") }
                        scalar = 0x10000 + ((scalar - 0xD800) << 10) + (low - 0xDC00)
                    } else if (0xDC00..<0xE000).contains(scalar) {
                        throw error("Unpaired surrogate")
                    }
                    appendUTF8(UInt32(scalar))
                default:
                    throw error("Invalid escape sequence")
                }
            } else {
                if c < 0x20 { throw error("Control character in string") }
                scratch.append(c)
                i += 1
            }
        }
        throw TransitError.unexpectedEndOfInput
    }

    private mutating func hex4() throws -> Int {
        guard i + 4 <= b.count else { throw TransitError.unexpectedEndOfInput }
        var v = 0
        for _ in 0..<4 {
            let c = b[i]
            let d: Int
            switch c {
            case 0x30...0x39: d = Int(c - 0x30)
            case 0x41...0x46: d = Int(c - 0x41 + 10)
            case 0x61...0x66: d = Int(c - 0x61 + 10)
            default: throw error("Invalid \\u escape")
            }
            v = v << 4 | d
            i += 1
        }
        return v
    }

    private mutating func appendUTF8(_ s: UInt32) {
        switch s {
        case 0..<0x80:
            scratch.append(UInt8(s))
        case 0x80..<0x800:
            scratch.append(UInt8(0xC0 | (s >> 6)))
            scratch.append(UInt8(0x80 | (s & 0x3F)))
        case 0x800..<0x10000:
            scratch.append(UInt8(0xE0 | (s >> 12)))
            scratch.append(UInt8(0x80 | ((s >> 6) & 0x3F)))
            scratch.append(UInt8(0x80 | (s & 0x3F)))
        default:
            scratch.append(UInt8(0xF0 | (s >> 18)))
            scratch.append(UInt8(0x80 | ((s >> 12) & 0x3F)))
            scratch.append(UInt8(0x80 | ((s >> 6) & 0x3F)))
            scratch.append(UInt8(0x80 | (s & 0x3F)))
        }
    }

    private mutating func parseNumber() throws -> Builder.Node {
        let start = i
        if i < b.count && b[i] == UInt8(ascii: "-") { i += 1 }
        let intStart = i
        while i < b.count && b[i] >= 0x30 && b[i] <= 0x39 { i += 1 }
        guard i > intStart else { throw i >= b.count ? TransitError.unexpectedEndOfInput : error("Unexpected character") }
        var isDouble = false
        if i < b.count && b[i] == UInt8(ascii: ".") {
            isDouble = true
            i += 1
            let fracStart = i
            while i < b.count && b[i] >= 0x30 && b[i] <= 0x39 { i += 1 }
            guard i > fracStart else { throw i >= b.count ? TransitError.unexpectedEndOfInput : error("Invalid number") }
        }
        if i < b.count && (b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E")) {
            isDouble = true
            i += 1
            if i < b.count && (b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-")) { i += 1 }
            let expStart = i
            while i < b.count && b[i] >= 0x30 && b[i] <= 0x39 { i += 1 }
            guard i > expStart else { throw i >= b.count ? TransitError.unexpectedEndOfInput : error("Invalid number") }
        }
        let text = UnsafeRawBufferPointer(rebasing: b[start..<i])
        if !isDouble {
            if let v = parseInt64(text) { return builder.int(v) }
            // Too large for Int64.
            return builder.value(.bigInt(BigInt(String(decoding: text, as: UTF8.self))!))
        }
        guard let d = Double(String(decoding: text, as: UTF8.self)) else { throw error("Invalid number") }
        return builder.double(d)
    }
}
