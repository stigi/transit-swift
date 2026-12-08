import Foundation

/// Converts the rep of an extension type into a value. Receives `.string(rep)`
/// for string-form values (`"~Xrep"`) and the decoded rep otherwise.
public typealias TransitReadHandler = @Sendable (TransitValue) throws -> TransitValue

/// Called for a tag with no handler. The default returns ``TransitValue/tagged(_:)``.
public typealias TransitDefaultReadHandler = @Sendable (_ tag: String, _ rep: TransitValue) throws -> TransitValue

/// Reads Transit JSON, JSON-Verbose or MessagePack into ``TransitValue``s.
///
/// ```swift
/// let reader = TransitReader(format: .json)
/// let value = try reader.read(#"["^ ","~:name","Ada"]"#)
/// value[keyword: "name"] // "Ada"
/// ```
///
/// The JSON reader accepts both JSON and JSON-Verbose. A reader holds no
/// state between calls, so one instance can be shared across threads.
public struct TransitReader: Sendable {
    /// Tags whose handling is fixed by the specification.
    public static let groundTags: Set<String> = ["_", "s", "?", "i", "d", "b", "'", "array", "map"]

    public var format: TransitFormat
    /// Read handlers by tag. Handlers for ground tags (``groundTags``) are dropped.
    public var handlers: [String: TransitReadHandler] {
        didSet { handlers = handlers.filter { !Self.groundTags.contains($0.key) } }
    }
    /// Called for tags with no handler. When nil, such values are returned
    /// as ``TransitValue/tagged(_:)``.
    public var defaultHandler: TransitDefaultReadHandler?
    /// Deepest nesting of arrays and maps accepted, to bound stack use on hostile input.
    public var maxDepth: Int
    /// Whether keywords and symbols must follow the EDN rules (``Keyword/isValid(_:)``,
    /// ``Symbol/isValid(_:)``). Off by default, because Clojure writes any
    /// keyword it is given.
    public var validatesNames: Bool

    /// - Parameters:
    ///   - format: The encoding to read. ``TransitFormat/json`` also reads JSON-Verbose.
    ///   - handlers: Read handlers by tag. They take precedence over the built-in
    ///     handlers for extension types (`set`, `u`, `m`, ...). Handlers for
    ///     ground tags (``groundTags``) are ignored.
    ///   - defaultHandler: Called for tags with no handler. When nil, such values
    ///     are returned as ``TransitValue/tagged(_:)``.
    ///   - maxDepth: Deepest nesting of arrays and maps accepted.
    ///   - validatesNames: Throw ``TransitError/invalidKeyword(_:)`` or
    ///     ``TransitError/invalidSymbol(_:)`` for names that break the EDN rules.
    public init(
        format: TransitFormat = .json,
        handlers: [String: TransitReadHandler] = [:],
        defaultHandler: TransitDefaultReadHandler? = nil,
        maxDepth: Int = 512,
        validatesNames: Bool = false
    ) {
        self.format = format
        self.handlers = handlers.filter { !Self.groundTags.contains($0.key) }
        self.defaultHandler = defaultHandler
        self.maxDepth = maxDepth
        self.validatesNames = validatesNames
    }

    /// Decodes exactly one top-level value.
    public func read(_ data: Data) throws -> TransitValue {
        try data.withUnsafeBytes { raw in
            let decoder = ValueDecoder(reader: self)
            switch format {
            case .json, .jsonVerbose:
                var p = JSONParser(raw, decoder: decoder, builder: TreeBuilder())
                let v = try p.readTopLevel()
                guard p.atEnd() else { throw p.error("Unexpected data after top-level value") }
                return v
            case .msgpack:
                var p = MessagePackParser(raw, decoder: decoder, builder: TreeBuilder())
                let v = try p.readTopLevel()
                guard p.atEnd else { throw p.error("Unexpected data after top-level value") }
                return v
            }
        }
    }

    /// Decodes exactly one top-level value from a JSON string.
    public func read(_ string: String) throws -> TransitValue {
        try read(Data(string.utf8))
    }

    /// Decodes a stream of top-level values written one after another.
    public func readAll(_ data: Data) throws -> [TransitValue] {
        try data.withUnsafeBytes { raw in
            var values: [TransitValue] = []
            let decoder = ValueDecoder(reader: self)
            switch format {
            case .json, .jsonVerbose:
                var p = JSONParser(raw, decoder: decoder, builder: TreeBuilder())
                while !p.atEnd() { values.append(try p.readTopLevel()) }
            case .msgpack:
                var p = MessagePackParser(raw, decoder: decoder, builder: TreeBuilder())
                while !p.atEnd { values.append(try p.readTopLevel()) }
            }
            return values
        }
    }

    /// Decodes the first top-level value in `data` and returns it with the
    /// number of bytes it used, for reading values from a stream as they
    /// arrive. Throws ``TransitError/unexpectedEndOfInput`` when `data` holds
    /// only part of a value: append more bytes and call again.
    public func readPrefix(_ data: Data) throws -> (value: TransitValue, byteCount: Int) {
        try data.withUnsafeBytes { raw in
            let decoder = ValueDecoder(reader: self)
            switch format {
            case .json, .jsonVerbose:
                var p = JSONParser(raw, decoder: decoder, builder: TreeBuilder())
                guard !p.atEnd() else { throw TransitError.unexpectedEndOfInput }
                let v = try p.readTopLevel()
                return (v, p.position)
            case .msgpack:
                var p = MessagePackParser(raw, decoder: decoder, builder: TreeBuilder())
                guard !p.atEnd else { throw TransitError.unexpectedEndOfInput }
                let v = try p.readTopLevel()
                return (v, p.position)
            }
        }
    }

    /// Decodes exactly one top-level value onto `tape`, for ``TransitDecoder``.
    func read(_ data: Data, into tape: Tape) throws {
        try data.withUnsafeBytes { raw in
            let decoder = ValueDecoder(reader: self)
            switch format {
            case .json, .jsonVerbose:
                var p = JSONParser(raw, decoder: decoder, builder: TapeBuilder(tape: tape))
                try p.readTopLevel()
                guard p.atEnd() else { throw p.error("Unexpected data after top-level value") }
            case .msgpack:
                var p = MessagePackParser(raw, decoder: decoder, builder: TapeBuilder(tape: tape))
                try p.readTopLevel()
                guard p.atEnd else { throw p.error("Unexpected data after top-level value") }
            }
        }
    }

    /// Decodes and converts to a ``TransitValueDecodable`` type.
    public func read<T: TransitValueDecodable>(_ type: T.Type, from data: Data) throws -> T {
        try T(transitValue: read(data))
    }
}

/// The format-independent part of the read flow: cache, string decoding and
/// tag dispatch. Parsers call into it with raw UTF-8 bytes.
struct ValueDecoder {
    var cache = ReadCache()
    private let handlers: [String: TransitReadHandler]
    private let hasHandlers: Bool
    private let defaultHandler: TransitDefaultReadHandler?
    let maxDepth: Int
    private let validatesNames: Bool

    init(reader: TransitReader) {
        validatesNames = reader.validatesNames
        handlers = reader.handlers
        hasHandlers = !reader.handlers.isEmpty
        defaultHandler = reader.defaultHandler
        maxDepth = reader.maxDepth
    }

    mutating func resetCache() {
        cache = ReadCache()
    }

    /// Whether a read handler replaces the built-in handling of `tag`.
    @inline(__always)
    func hasHandler(for tag: String) -> Bool {
        hasHandlers && handlers[tag] != nil
    }

    /// Decodes a string read from the wire, consulting and updating the cache.
    @inline(__always)
    mutating func parseString(_ b: UnsafeRawBufferPointer, asMapKey: Bool) throws -> ParsedString {
        let n = b.count
        if n > 1 && b[0] == UInt8(ascii: "^") {
            if n == 2 && b[1] == UInt8(ascii: " ") { return .mapMarker }
            guard let index = CacheCode.index(digits: UnsafeRawBufferPointer(rebasing: b[1...])),
                  let cached = cache.lookup(index)
            else { throw TransitError.invalidCacheCode(String(decoding: b, as: UTF8.self)) }
            return cached
        }
        let parsed = try decodeString(b)
        if CacheCode.isCacheable(b, asMapKey: asMapKey) {
            cache.add(parsed)
        }
        return parsed
    }

    private func decodeString(_ b: UnsafeRawBufferPointer) throws -> ParsedString {
        let n = b.count
        guard n > 1 && b[0] == UInt8(ascii: "~") else {
            return .value(.string(String(decoding: b, as: UTF8.self)))
        }
        let c = b[1]
        switch c {
        case UInt8(ascii: "#"):
            return .tag(String(decoding: UnsafeRawBufferPointer(rebasing: b[2...]), as: UTF8.self))
        case UInt8(ascii: "~"), UInt8(ascii: "^"), UInt8(ascii: "`"):
            return .value(.string(String(decoding: UnsafeRawBufferPointer(rebasing: b[1...]), as: UTF8.self)))
        default:
            // The tag is one character, which may span several UTF-8 bytes.
            let tagLength = c < 0x80 ? 1 : c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : 2
            guard 1 + tagLength <= n else {
                return .value(.string(String(decoding: b, as: UTF8.self)))
            }
            let rest = UnsafeRawBufferPointer(rebasing: b[(1 + tagLength)...])
            if tagLength == 1 {
                return .value(try decodeScalar(tag: c, rest))
            }
            let tag = String(decoding: UnsafeRawBufferPointer(rebasing: b[1..<(1 + tagLength)]), as: UTF8.self)
            return .value(try decodeTagged(tag, .string(String(decoding: rest, as: UTF8.self))))
        }
    }

    /// Decodes `"~" + tag + rest`.
    private func decodeScalar(tag tagByte: UInt8, _ rest: UnsafeRawBufferPointer) throws -> TransitValue {
        if hasHandlers, let handler = handlers[String(UnicodeScalar(tagByte))] {
            return try handler(.string(String(decoding: rest, as: UTF8.self)))
        }
        func str() -> String { String(decoding: rest, as: UTF8.self) }
        func invalid() -> TransitError {
            TransitError.invalidRepresentation(tag: String(UnicodeScalar(tagByte)), rep: str())
        }

        switch tagByte {
        case UInt8(ascii: ":"):
            if validatesNames { return .keyword(try Keyword(validating: str())) }
            return .keyword(Keyword(str()))
        case UInt8(ascii: "$"):
            if validatesNames { return .symbol(try Symbol(validating: str())) }
            return .symbol(Symbol(str()))
        case UInt8(ascii: "i"):
            if let i = parseInt64(rest) { return .int(i) }
            guard let big = BigInt(str()) else { throw invalid() }
            return .bigInt(big)
        case UInt8(ascii: "?"):
            return .bool(rest.first == UInt8(ascii: "t"))
        case UInt8(ascii: "_"):
            return .null
        case UInt8(ascii: "d"):
            guard let d = Double(str()) else { throw invalid() }
            return .double(d)
        case UInt8(ascii: "f"):
            guard let f = BigDecimal(str()) else { throw invalid() }
            return .bigDecimal(f)
        case UInt8(ascii: "n"):
            guard let n = BigInt(str()) else { throw invalid() }
            return .bigInt(n)
        case UInt8(ascii: "z"):
            switch str() {
            case "NaN": return .double(.nan)
            case "INF": return .double(.infinity)
            case "-INF": return .double(-.infinity)
            default: throw invalid()
            }
        case UInt8(ascii: "c"):
            let s = str()
            guard s.count == 1, let ch = s.first else { throw invalid() }
            return .char(ch)
        case UInt8(ascii: "t"):
            guard let ms = TransitDate.parse(rest.bindMemory(to: UInt8.self)) else { throw invalid() }
            return .date(TransitDate.date(millis: ms))
        case UInt8(ascii: "m"):
            guard let ms = parseInt64(rest) else { throw invalid() }
            return .date(TransitDate.date(millis: ms))
        case UInt8(ascii: "r"):
            return .uri(TransitURI(str()))
        case UInt8(ascii: "u"):
            guard let u = parseUUID(rest) else { throw invalid() }
            return .uuid(u)
        case UInt8(ascii: "b"):
            guard let data = Data(base64Encoded: str(), options: .ignoreUnknownCharacters) else { throw invalid() }
            return .bytes(data)
        default:
            return try unknown(String(UnicodeScalar(tagByte)), .string(str()))
        }
    }

    /// Applies the handler for `tag` to a decoded rep (`["~#tag", rep]` or `{"~#tag": rep}`).
    func decodeTagged(_ tag: String, _ rep: TransitValue) throws -> TransitValue {
        if hasHandlers, let handler = handlers[tag] {
            return try handler(rep)
        }
        func invalid() -> TransitError { TransitError.invalidRepresentation(tag: tag, rep: rep.description) }

        switch tag {
        case "'":
            return rep
        case "set":
            guard case let .array(elements) = rep else { throw invalid() }
            return .set(Set(elements))
        case "list":
            guard case let .array(elements) = rep else { throw invalid() }
            return .list(elements)
        case "cmap":
            guard case let .array(elements) = rep, elements.count % 2 == 0 else { throw invalid() }
            var m: [TransitValue: TransitValue] = [:]
            m.reserveCapacity(elements.count / 2)
            var i = 0
            while i < elements.count {
                m[elements[i]] = elements[i + 1]
                i += 2
            }
            return .map(m)
        case "link":
            guard let link = Link(rep: rep) else { throw invalid() }
            return .link(link)
        case "ratio":
            func integer(_ v: TransitValue) -> BigInt? {
                switch v {
                case let .bigInt(b): return b
                case let .int(i): return BigInt(i)
                default: return nil
                }
            }
            guard case let .array(parts) = rep, parts.count == 2,
                  let n = integer(parts[0]), let d = integer(parts[1]),
                  let ratio = Ratio(numerator: n, denominator: d)
            else { throw invalid() }
            return .ratio(ratio)
        case "u":
            switch rep {
            case let .array(halves):
                guard halves.count == 2, case let .int(hi) = halves[0], case let .int(lo) = halves[1] else { throw invalid() }
                return .uuid(Self.uuid(hi: hi, lo: lo))
            case let .string(s):
                guard let u = parseUUID(s) else { throw invalid() }
                return .uuid(u)
            default:
                throw invalid()
            }
        case "m":
            switch rep {
            case let .int(ms): return .date(TransitDate.date(millis: ms))
            case let .string(s):
                guard let ms = Int64(s) else { throw invalid() }
                return .date(TransitDate.date(millis: ms))
            default: throw invalid()
            }
        default:
            // A scalar tag in tagged form, e.g. ["~#t", "2014-..."].
            if tag.utf8.count == 1, case let .string(s) = rep, let byte = tag.utf8.first, byte != UInt8(ascii: "#") {
                var s = s
                return try s.withUTF8 { try decodeScalar(tag: byte, UnsafeRawBufferPointer($0)) }
            }
            return try unknown(tag, rep)
        }
    }

    private func unknown(_ tag: String, _ rep: TransitValue) throws -> TransitValue {
        if let defaultHandler { return try defaultHandler(tag, rep) }
        return .tagged(TaggedValue(tag: tag, rep: rep))
    }

    static func uuid(hi: Int64, lo: Int64) -> UUID {
        let h = UInt64(bitPattern: hi).bigEndian
        let l = UInt64(bitPattern: lo).bigEndian
        var bytes: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &bytes) { raw in
            withUnsafeBytes(of: h) { raw.baseAddress!.copyMemory(from: $0.baseAddress!, byteCount: 8) }
            withUnsafeBytes(of: l) { (raw.baseAddress! + 8).copyMemory(from: $0.baseAddress!, byteCount: 8) }
        }
        return UUID(uuid: bytes)
    }
}

/// Parses an optionally signed decimal integer; nil on overflow or bad input.
@inline(__always)
func parseInt64(_ b: UnsafeRawBufferPointer) -> Int64? {
    var i = 0
    let n = b.count
    var negative = false
    if n > 0 && (b[0] == UInt8(ascii: "-") || b[0] == UInt8(ascii: "+")) {
        negative = b[0] == UInt8(ascii: "-")
        i = 1
    }
    guard i < n else { return nil }
    // Accumulate negatively so that Int64.min parses.
    var v: Int64 = 0
    while i < n {
        let d = b[i]
        guard d >= 0x30 && d <= 0x39 else { return nil }
        let (m, o1) = v.multipliedReportingOverflow(by: 10)
        let (s, o2) = m.subtractingReportingOverflow(Int64(d - 0x30))
        if o1 || o2 { return nil }
        v = s
        i += 1
    }
    if negative { return v }
    return v == .min ? nil : -v
}

/// Parses the canonical form `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`, in either
/// case: what `UUID(uuidString:)` accepts, without its per-byte `strtoul`.
func parseUUID(_ s: UnsafeRawBufferPointer) -> UUID? {
    guard s.count == 36 else { return nil }
    var bytes: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    let ok = withUnsafeMutableBytes(of: &bytes) { out -> Bool in
        var i = 0
        for j in 0..<16 {
            if i == 8 || i == 13 || i == 18 || i == 23 {
                guard s[i] == UInt8(ascii: "-") else { return false }
                i += 1
            }
            guard let hi = hexValue(s[i]), let lo = hexValue(s[i + 1]) else { return false }
            out[j] = hi << 4 | lo
            i += 2
        }
        return true
    }
    return ok ? UUID(uuid: bytes) : nil
}

func parseUUID(_ s: String) -> UUID? {
    var s = s
    return s.withUTF8 { parseUUID(UnsafeRawBufferPointer($0)) }
}

@inline(__always)
private func hexValue(_ c: UInt8) -> UInt8? {
    switch c {
    case UInt8(ascii: "0")...UInt8(ascii: "9"): return c &- UInt8(ascii: "0")
    case UInt8(ascii: "a")...UInt8(ascii: "f"): return c &- UInt8(ascii: "a") &+ 10
    case UInt8(ascii: "A")...UInt8(ascii: "F"): return c &- UInt8(ascii: "A") &+ 10
    default: return nil
    }
}
