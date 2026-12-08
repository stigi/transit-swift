import Foundation

/// The three Transit encodings. The raw values are the names the
/// specification and the other implementations use: `json`,
/// `json-verbose` and `msgpack`.
public enum TransitFormat: String, Sendable, CaseIterable {
    /// JSON with caching; maps are written as `["^ ", k, v, ...]`.
    case json
    /// JSON without caching; maps are JSON objects and dates are RFC 3339 strings.
    /// Meant for people to read: prefer ``json`` on the wire.
    case jsonVerbose = "json-verbose"
    /// MessagePack with caching.
    case msgpack

    public var mimeType: String {
        switch self {
        case .json, .jsonVerbose: return "application/transit+json"
        case .msgpack: return "application/transit+msgpack"
        }
    }
}

/// Writes ``TransitValue``s as Transit JSON, JSON-Verbose or MessagePack.
///
/// ```swift
/// let writer = TransitWriter(format: .json)
/// let data = try writer.write([.keyword("name"): "Ada"])
/// // ["^ ","~:name","Ada"]
/// ```
///
/// A writer holds no state between calls, so one instance can be shared
/// across threads. Every top-level value starts with an empty cache.
public struct TransitWriter: Sendable {
    public var format: TransitFormat
    /// Whether keywords and symbols must follow the EDN rules (``Keyword/isValid(_:)``,
    /// ``Symbol/isValid(_:)``). When on, writing a name that breaks them throws
    /// ``TransitError/invalidKeyword(_:)`` or ``TransitError/invalidSymbol(_:)``.
    public var validatesNames: Bool

    public init(format: TransitFormat = .json, validatesNames: Bool = false) {
        self.format = format
        self.validatesNames = validatesNames
    }

    /// Encodes one top-level value.
    public func write(_ value: TransitValue) throws -> Data {
        Data(try writeBytes(value))
    }

    /// Encodes any ``TransitValueConvertible`` value.
    public func write<T: TransitValueConvertible>(_ value: T) throws -> Data {
        try write(value.transitValue)
    }

    /// Encodes one top-level value as a JSON string. Fails for ``TransitFormat/msgpack``.
    public func writeString(_ value: TransitValue) throws -> String {
        guard format != .msgpack else {
            throw TransitError.conversionFailed("MessagePack output is binary; use write(_:)")
        }
        return String(decoding: try writeBytes(value), as: UTF8.self)
    }

    /// Encodes several top-level values one after another, as a stream that
    /// ``TransitReader/readAll(_:)`` reads back. JSON values are separated by newlines.
    public func writeAll<S: Sequence>(_ values: S) throws -> Data where S.Element == TransitValue {
        switch format {
        case .json, .jsonVerbose:
            var m = Marshaler(emitter: JSONEmitter(), format: format, validatesNames: validatesNames)
            for v in values { try m.marshalTop(v) }
            return Data(m.emitter.bytes)
        case .msgpack:
            var m = Marshaler(emitter: MessagePackEmitter(), format: format, validatesNames: validatesNames)
            for v in values { try m.marshalTop(v) }
            return Data(m.emitter.bytes)
        }
    }

    func writeBytes(_ value: TransitValue) throws -> [UInt8] {
        switch format {
        case .json, .jsonVerbose:
            var m = Marshaler(emitter: JSONEmitter(), format: format, validatesNames: validatesNames)
            try m.marshalTop(value, separate: false)
            return m.emitter.bytes
        case .msgpack:
            var m = Marshaler(emitter: MessagePackEmitter(), format: format, validatesNames: validatesNames)
            try m.marshalTop(value, separate: false)
            return m.emitter.bytes
        }
    }
}

/// Implements the write flow of the specification on top of an ``Emitter``.
struct Marshaler<E: Emitter> {
    var emitter: E
    private var cache = WriteCache()
    private let verbose: Bool
    private let msgpack: Bool
    private let useCache: Bool
    private let validatesNames: Bool

    /// Largest integer written as a JSON number; larger ones become `"~i..."`
    /// because JavaScript cannot hold them exactly.
    private static var jsonIntMax: Int64 { 9_007_199_254_740_991 } // 2^53 - 1

    init(emitter: E, format: TransitFormat, validatesNames: Bool = false) {
        self.validatesNames = validatesNames
        self.emitter = emitter
        self.verbose = format == .jsonVerbose
        self.msgpack = format == .msgpack
        self.useCache = format != .jsonVerbose
    }

    mutating func marshalTop(_ value: TransitValue, separate: Bool = true) throws {
        cache = WriteCache()
        if Marshaler.isScalar(value) {
            // Some JSON parsers reject scalars at top level, so they are quoted.
            try emitTagged("'") { try $0.marshal(value, asMapKey: false) }
        } else {
            try marshal(value, asMapKey: false)
        }
        if separate { emitter.endTopLevelValue() }
    }

    /// Scalars have a single-character tag: everything but composites.
    private static func isScalar(_ v: TransitValue) -> Bool {
        switch v {
        case .array, .map, .list, .set, .link, .ratio: return false
        case let .tagged(t): return hasStringForm(t)
        default: return true
        }
    }

    /// Whether a tagged value is written in string form, `"~" + tag + rep`:
    /// when the tag is one Unicode scalar, which is what a reader takes as
    /// the tag, and the rep is a string. Tags that would read back as an
    /// escape (`~~`, `~^`, `` ~` ``) or a tag marker (`~#`) use the array form.
    static func hasStringForm(_ t: TaggedValue) -> Bool {
        guard case .string = t.rep else { return false }
        var scalars = t.tag.unicodeScalars.makeIterator()
        guard let only = scalars.next(), scalars.next() == nil else { return false }
        return only != "~" && only != "^" && only != "`" && only != "#"
    }

    /// Whether a value can be a key in a map written as a JSON object /
    /// `"^ "` array, i.e. whether it has a string form.
    private static func isStringable(_ v: TransitValue) -> Bool {
        switch v {
        case .array, .map, .list, .set, .link, .ratio: return false
        case let .tagged(t):
            return hasStringForm(t)
        default: return true
        }
    }

    @inline(__always)
    private mutating func emitString(_ s: String, asMapKey: Bool) {
        emitter.emitString(useCache ? cache.cache(s, asMapKey: asMapKey) : s)
    }

    mutating func marshal(_ value: TransitValue, asMapKey: Bool) throws {
        switch value {
        // JSON object keys must be strings, so in JSON these scalars switch to
        // string form as keys. MessagePack maps take any key, and the
        // reference implementation writes them natively there.
        case .null:
            if asMapKey && !msgpack { emitString("~_", asMapKey: true) } else { emitter.emitNull() }

        case let .bool(b):
            if asMapKey && !msgpack { emitString(b ? "~?t" : "~?f", asMapKey: true) } else { emitter.emitBool(b) }

        case let .int(i):
            if msgpack {
                emitter.emitInt(i)
            } else if asMapKey || i > Self.jsonIntMax || i < -Self.jsonIntMax {
                emitString("~i" + String(i), asMapKey: asMapKey)
            } else {
                emitter.emitInt(i)
            }

        case let .double(d):
            if d.isNaN {
                emitString("~zNaN", asMapKey: asMapKey)
            } else if d.isInfinite {
                emitString(d < 0 ? "~z-INF" : "~zINF", asMapKey: asMapKey)
            } else if asMapKey && !msgpack {
                emitString("~d" + formatDouble(d), asMapKey: true)
            } else {
                emitter.emitDouble(d)
            }

        case let .string(s):
            emitString(Self.escape(s), asMapKey: asMapKey)

        case let .bytes(data):
            emitString("~b" + data.base64EncodedString(), asMapKey: asMapKey)

        case let .keyword(k):
            if validatesNames && !k.isValid { throw TransitError.invalidKeyword(k.rawValue) }
            emitString("~:" + k.rawValue, asMapKey: asMapKey)

        case let .symbol(s):
            if validatesNames && !s.isValid { throw TransitError.invalidSymbol(s.rawValue) }
            emitString("~$" + s.rawValue, asMapKey: asMapKey)

        case let .bigInt(n):
            emitString("~n" + n.description, asMapKey: asMapKey)

        case let .bigDecimal(f):
            emitString("~f" + f.description, asMapKey: asMapKey)

        case let .uri(u):
            emitString("~r" + u.rawValue, asMapKey: asMapKey)

        case let .char(c):
            emitString("~c" + String(c), asMapKey: asMapKey)

        case let .uuid(u):
            if msgpack && !asMapKey {
                let (hi, lo) = Self.uuidHalves(u)
                try emitTagged("u") { m in
                    m.emitter.beginArray(count: 2)
                    m.emitter.emitInt(hi)
                    m.emitter.emitInt(lo)
                    m.emitter.endArray()
                }
            } else {
                emitString("~u" + u.uuidString.lowercased(), asMapKey: asMapKey)
            }

        case let .date(d):
            let ms = TransitDate.millis(d)
            if verbose {
                emitString("~t" + TransitDate.rfc3339(millis: ms), asMapKey: asMapKey)
            } else if msgpack && !asMapKey {
                try emitTagged("m") { $0.emitter.emitInt(ms) }
            } else {
                emitString("~m" + String(ms), asMapKey: asMapKey)
            }

        case let .array(elements):
            guard !asMapKey else { throw TransitError.unencodableMapKey(value.description) }
            try emitArray(elements)

        case let .list(elements):
            guard !asMapKey else { throw TransitError.unencodableMapKey(value.description) }
            try emitTagged("list") { try $0.emitArray(elements) }

        case let .set(elements):
            guard !asMapKey else { throw TransitError.unencodableMapKey(value.description) }
            try emitTagged("set") { try $0.emitArray(elements) }

        case let .map(m):
            guard !asMapKey else { throw TransitError.unencodableMapKey(value.description) }
            try emitMap(m)

        case let .link(l):
            guard !asMapKey else { throw TransitError.unencodableMapKey(value.description) }
            try emitTagged("link") { try $0.marshal(l.rep, asMapKey: false) }

        case let .ratio(r):
            guard !asMapKey else { throw TransitError.unencodableMapKey(value.description) }
            // Both components as big integers ("~n"), as transit-clj and transit-java write them.
            try emitTagged("ratio") { try $0.emitArray([.bigInt(r.numerator), .bigInt(r.denominator)]) }

        case let .tagged(t):
            guard !t.tag.isEmpty else { throw TransitError.invalidTag(t.tag) }
            if Self.hasStringForm(t), case let .string(s) = t.rep {
                emitString("~" + t.tag + s, asMapKey: asMapKey)
            } else if asMapKey {
                throw TransitError.unencodableMapKey(value.description)
            } else {
                try emitTagged(t.tag) { try $0.marshal(t.rep, asMapKey: false) }
            }
        }
    }

    /// Strings that start with a character Transit gives meaning to are escaped with `~`.
    @inline(__always)
    private static func escape(_ s: String) -> String {
        guard let first = s.utf8.first else { return s }
        if first == UInt8(ascii: "~") || first == UInt8(ascii: "^") || first == UInt8(ascii: "`") {
            return "~" + s
        }
        return s
    }

    private static func uuidHalves(_ u: UUID) -> (Int64, Int64) {
        let b = u.uuid
        let hi = [b.0, b.1, b.2, b.3, b.4, b.5, b.6, b.7].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let lo = [b.8, b.9, b.10, b.11, b.12, b.13, b.14, b.15].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return (Int64(bitPattern: hi), Int64(bitPattern: lo))
    }

    private mutating func emitArray<C: Collection>(_ elements: C) throws where C.Element == TransitValue {
        emitter.beginArray(count: elements.count)
        for e in elements { try marshal(e, asMapKey: false) }
        emitter.endArray()
    }

    /// `["~#tag", rep]`, or `{"~#tag": rep}` in verbose mode.
    private mutating func emitTagged(_ tag: String, rep: (inout Marshaler) throws -> Void) throws {
        if verbose {
            emitter.beginMap(count: 1)
            emitString("~#" + tag, asMapKey: true)
            try rep(&self)
            emitter.endMap()
        } else {
            emitter.beginArray(count: 2)
            emitString("~#" + tag, asMapKey: false)
            try rep(&self)
            emitter.endArray()
        }
    }

    private mutating func emitMap(_ m: [TransitValue: TransitValue]) throws {
        if m.keys.allSatisfy(Self.isStringable) {
            if msgpack || verbose {
                emitter.beginMap(count: m.count)
            } else {
                emitter.beginArray(count: 2 * m.count + 1)
                emitter.emitString("^ ")
            }
            for (k, v) in m {
                try marshal(k, asMapKey: true)
                try marshal(v, asMapKey: false)
            }
            if msgpack || verbose { emitter.endMap() } else { emitter.endArray() }
        } else {
            // Composite keys: written as a flat array of keys and values.
            try emitTagged("cmap") { m2 in
                m2.emitter.beginArray(count: 2 * m.count)
                for (k, v) in m {
                    try m2.marshal(k, asMapKey: false)
                    try m2.marshal(v, asMapKey: false)
                }
                m2.emitter.endArray()
            }
        }
    }
}

// MARK: - Writing from Encodable values

/// Entry points for ``TransitEncoder``, which writes containers as `Encodable`
/// values produce them, before their size is known.
extension Marshaler {
    /// Starts a top-level value: a fresh cache.
    mutating func beginTop() { cache = WriteCache() }

    /// Starts a map whose keys are all stringable (see `isStringable`).
    mutating func beginMapUncounted() -> Int {
        if msgpack || verbose { return emitter.beginMapUncounted() }
        let token = emitter.beginArrayUncounted()
        emitter.emitString("^ ")
        return token
    }

    mutating func endMapUncounted(_ token: Int, entries: Int) {
        if msgpack || verbose {
            emitter.endMapUncounted(token, count: entries)
        } else {
            emitter.endArrayUncounted(token, count: 2 * entries + 1)
        }
    }

    /// Starts a map of `entries` entries whose keys are all stringable.
    mutating func beginMap(entries: Int) {
        if msgpack || verbose {
            emitter.beginMap(count: entries)
        } else {
            emitter.beginArray(count: 2 * entries + 1)
            emitter.emitString("^ ")
        }
    }

    mutating func endMap() {
        if msgpack || verbose { emitter.endMap() } else { emitter.endArray() }
    }

    /// `["~#tag", ` or `{"~#tag": `; the representation follows, then ``endTag()``.
    mutating func beginTag(_ tag: String) {
        if verbose {
            emitter.beginMap(count: 1)
            emitString("~#" + tag, asMapKey: true)
        } else {
            emitter.beginArray(count: 2)
            emitString("~#" + tag, asMapKey: false)
        }
    }

    mutating func endTag() {
        if verbose { emitter.endMap() } else { emitter.endArray() }
    }

    /// Writes a map key already in string form, as from ``keyString(_:)``.
    @inline(__always)
    mutating func emitKeyString(_ s: String) { emitString(s, asMapKey: true) }

    /// The string a keyword or string map key is written as, so it can be
    /// computed once per property name. Nil for other keys.
    func keyString(_ key: TransitValue) throws -> String? {
        switch key {
        case let .keyword(k):
            if validatesNames && !k.isValid { throw TransitError.invalidKeyword(k.rawValue) }
            return "~:" + k.rawValue
        case let .string(s):
            return Self.escape(s)
        default:
            return nil
        }
    }

    static func isStringableKey(_ v: TransitValue) -> Bool { isStringable(v) }
}
