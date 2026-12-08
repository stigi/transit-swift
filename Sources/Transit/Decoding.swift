import Foundation

// The Codable decoder reads from a `Tape`: the input as a flat sequence of
// tokens, written by the parser in one pass. A container is a position on
// the tape. Keyed containers search their entries in place, so decoding
// builds no `TransitValue` tree and no dictionaries.

/// State for one call to `TransitDecoder.decode`.
final class DecodingContext {
    let keyStrategy: TransitDecoder.KeyDecodingStrategy
    let userInfo: [CodingUserInfoKey: Any]
    let tape: Tape
    /// A null token after the decoded value, for `superDecoder` on a missing key.
    let nullPosition: Int

    /// The wire keys a property name may be stored under.
    private enum WireKeys {
        /// A keyword (nil when no such keyword exists, so no map can hold
        /// it) or else a string.
        case names(keyword: Keyword?, string: String)
        case custom(TransitValue)
    }

    /// Wire keys by property name, so each name is converted and looked up
    /// once. Caching a missing keyword is safe: every keyword in the input
    /// exists for as long as the input does.
    private var keyCache: [String: WireKeys] = [:]

    /// Where the next key lookup starts, per depth: the entry after the
    /// last key found in the map at `hintMaps[depth]`. Types usually decode
    /// their properties in the order they were encoded, so a lookup mostly
    /// finds its key at the first entry it tries. Kept out of Swift arrays
    /// so that reading them needs no exclusivity checks.
    private let hintMaps: UnsafeMutablePointer<Int>
    private let hints: UnsafeMutablePointer<Int>
    private static let hintDepth = 64

    init(keyStrategy: TransitDecoder.KeyDecodingStrategy, userInfo: [CodingUserInfoKey: Any], tape: Tape) {
        self.keyStrategy = keyStrategy
        self.userInfo = userInfo
        self.tape = tape
        nullPosition = tape.count
        tape.append(.null)
        hintMaps = .allocate(capacity: Self.hintDepth)
        hintMaps.initialize(repeating: -1, count: Self.hintDepth)
        hints = .allocate(capacity: Self.hintDepth)
        hints.initialize(repeating: 0, count: Self.hintDepth)
    }

    deinit {
        hintMaps.deallocate()
        hints.deallocate()
    }

    private func wireKeys(_ name: String) -> WireKeys {
        if let cached = keyCache[name] { return cached }
        let keys: WireKeys
        switch keyStrategy {
        case .automatic, .kebabCase:
            let wire = keyStrategy.isKebabCase ? kebabCase(name) : name
            keys = .names(keyword: Keyword.existing(wire), string: wire)
        case let .custom(f):
            keys = .custom(f(name))
        }
        keyCache[name] = keys
        return keys
    }

    /// Maps with more entries than this are indexed when a keyed container
    /// opens them, so that looking up every key costs linear time.
    static let indexThreshold = 32

    /// The value positions of the map at `start`, by key. The first of
    /// duplicate keys wins, as in a search.
    func index(mapAt start: Int, count: Int) -> [TransitValue: Int] {
        var index = [TransitValue: Int](minimumCapacity: count)
        var p = start + 1
        for _ in 0..<count {
            let v = p + tape.span(at: p)
            let key = tape.value(at: p)
            if index[key] == nil { index[key] = v }
            p = v + tape.span(at: v)
        }
        return index
    }

    /// The position of the value stored under `key` in the map at `start`,
    /// which is `depth` keys deep.
    func lookup(_ key: CodingKey, start: Int, count: Int, depth: Int, index: [TransitValue: Int]?) -> Int? {
        if index == nil && !keyStrategy.isCustom {
            return search(key.stringValue, start: start, count: count, depth: depth)
        }
        switch wireKeys(key.stringValue) {
        case let .names(keyword, string):
            guard let index else { return nil }
            if let keyword, let p = index[.keyword(keyword)] { return p }
            return index[.string(string)]
        case let .custom(wire):
            if let index { return index[wire] }
            var p = start + 1
            for _ in 0..<count {
                let v = p + tape.span(at: p)
                if tape.value(at: p) == wire { return v }
                p = v + tape.span(at: v)
            }
            return nil
        }
    }

    /// Searches the map at `start` for the property `name`, starting at the
    /// hint and wrapping around. A keyword key wins over a string key.
    private func search(_ name: String, start: Int, count: Int, depth: Int) -> Int? {
        guard count > 0 else { return nil }
        let kebab = keyStrategy.isKebabCase
        @inline(__always) func matches(_ wire: String) -> Bool {
            kebab ? isKebabCase(wire, of: name) : wire == name
        }
        let hinted = depth < Self.hintDepth
        let end = start + tape.span(at: start)
        var p = hinted && hintMaps[depth] == start ? hints[depth] : start + 1
        var stringMatch: Int?
        for _ in 0..<count {
            if p >= end { p = start + 1 }
            let v = p + tape.span(at: p)
            let next = v + tape.span(at: v)
            switch tape.base[p] {
            case let .value(.keyword(k)):
                if matches(k.rawValue) {
                    if hinted {
                        hintMaps[depth] = start
                        hints[depth] = next
                    }
                    return v
                }
            case let .string(s):
                if stringMatch == nil && matches(s) { stringMatch = v }
            default:
                break
            }
            p = next
        }
        return stringMatch
    }

    /// The property name for the key at `position`, for `allKeys`.
    func name(at position: Int) -> String? {
        let name: String
        switch tape.base[position] {
        case let .value(.keyword(k)): name = k.rawValue
        case let .string(s): name = s
        default: return nil
        }
        return keyStrategy.isKebabCase ? camelCase(name) : name
    }

    /// Decodes a `T` from the value at `position`, found at `key` below `path`.
    ///
    /// The types Transit has its own representation for are converted here,
    /// by comparing `T` with each in turn. This returns `T` rather than
    /// `T?` from a helper: in unspecialized code, `Optional<T>` costs a
    /// metadata lookup per call.
    func decode<T: Decodable>(_ type: T.Type, at position: Int, path: CodingPathNode, key: CodingKey?) throws -> T {
        let t = T.self
        func mismatch() -> DecodingError { self.mismatch(T.self, at: position, path, key) }

        if t == String.self { return same(try string(at: position, path, key), as: T.self) }
        if t == Int.self { return same(try integer(Int.self, at: position, path, key), as: T.self) }
        if t == Double.self { return same(try double(at: position, path, key), as: T.self) }
        if t == Bool.self { return same(try bool(at: position, path, key), as: T.self) }
        if t == Date.self {
            guard case let .value(.date(d)) = tape.base[position] else { throw mismatch() }
            return same(d, as: T.self)
        }
        if t == UUID.self {
            switch tape.base[position] {
            case let .value(.uuid(u)): return same(u, as: T.self)
            case let .string(s): if let u = parseUUID(s) { return same(u, as: T.self) }
            default: break
            }
            throw mismatch()
        }
        if t == Keyword.self {
            switch tape.base[position] {
            case let .value(.keyword(k)): return same(k, as: T.self)
            case let .string(s): return same(Keyword(s), as: T.self)
            default: throw mismatch()
            }
        }
        if t == Int64.self { return same(try integer(Int64.self, at: position, path, key), as: T.self) }
        if t == Int32.self { return same(try integer(Int32.self, at: position, path, key), as: T.self) }
        if t == Int16.self { return same(try integer(Int16.self, at: position, path, key), as: T.self) }
        if t == Int8.self { return same(try integer(Int8.self, at: position, path, key), as: T.self) }
        if t == UInt.self { return same(try integer(UInt.self, at: position, path, key), as: T.self) }
        if t == UInt64.self { return same(try integer(UInt64.self, at: position, path, key), as: T.self) }
        if t == UInt32.self { return same(try integer(UInt32.self, at: position, path, key), as: T.self) }
        if t == UInt16.self { return same(try integer(UInt16.self, at: position, path, key), as: T.self) }
        if t == UInt8.self { return same(try integer(UInt8.self, at: position, path, key), as: T.self) }
        if t == Float.self { return same(Float(try double(at: position, path, key)), as: T.self) }
        if t == TransitValue.self { return same(tape.value(at: position), as: T.self) }

        // The rarer types are converted from the value.
        if t == Data.self {
            guard case let .value(.bytes(d)) = tape.base[position] else { throw mismatch() }
            return same(d, as: T.self)
        }
        if t == URL.self {
            switch tape.base[position] {
            case let .value(.uri(u)): if let url = u.url { return same(url, as: T.self) }
            case let .string(s): if let url = URL(string: s) { return same(url, as: T.self) }
            default: break
            }
            throw mismatch()
        }
        if t == Decimal.self {
            let text: String
            switch tape.base[position] {
            case let .value(.bigDecimal(b)): text = b.description
            case let .int(i): text = String(i)
            case let .value(.bigInt(b)): text = b.description
            case let .double(d): return same(Decimal(d), as: T.self)
            default: throw mismatch()
            }
            guard let d = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { throw mismatch() }
            return same(d, as: T.self)
        }
        if t == Symbol.self {
            switch tape.base[position] {
            case let .value(.symbol(s)): return same(s, as: T.self)
            case let .string(s): return same(Symbol(s), as: T.self)
            default: throw mismatch()
            }
        }
        if t == BigInt.self {
            switch tape.base[position] {
            case let .value(.bigInt(b)): return same(b, as: T.self)
            case let .int(i): return same(BigInt(i), as: T.self)
            default: throw mismatch()
            }
        }
        if t == BigDecimal.self {
            switch tape.base[position] {
            case let .value(.bigDecimal(b)): return same(b, as: T.self)
            case let .int(i): return same(BigDecimal(String(i))!, as: T.self)
            default: throw mismatch()
            }
        }
        if t == TransitURI.self {
            switch tape.base[position] {
            case let .value(.uri(u)): return same(u, as: T.self)
            case let .string(s): return same(TransitURI(s), as: T.self)
            default: throw mismatch()
            }
        }
        if t == Ratio.self {
            guard case let .value(.ratio(r)) = tape.base[position] else { throw mismatch() }
            return same(r, as: T.self)
        }
        if t == Link.self {
            guard case let .value(.link(l)) = tape.base[position] else { throw mismatch() }
            return same(l, as: T.self)
        }
        if t == TaggedValue.self {
            guard case let .value(.tagged(tv)) = tape.base[position] else { throw mismatch() }
            return same(tv, as: T.self)
        }

        let here = path.appending(key)
        // Only a map can be a dictionary, so other values skip the
        // conformance check, which costs a lookup in the runtime's tables.
        if case .container(.map, _, _) = tape.base[position], let collection = collectionType(T.self) {
            return try collection.decodeTransit(at: position, self, here) as! T
        }
        return try T(from: _TransitDecoder(context: self, path: here, position: position))
    }

    /// `T.self as? TransitCollectionDecodable.Type`, remembered per type.
    private var collectionTypes: [ObjectIdentifier: TransitCollectionDecodable.Type?] = [:]

    private func collectionType<T>(_ type: T.Type) -> TransitCollectionDecodable.Type? {
        let id = ObjectIdentifier(type)
        if let known = collectionTypes[id] { return known }
        let collection = type as? TransitCollectionDecodable.Type
        collectionTypes[id] = collection
        return collection
    }

    // Conversions for the primitive types, shared by `nativeValue` and the
    // containers' non-generic `decode` methods.

    func mismatch(_ type: Any.Type, at position: Int, _ path: CodingPathNode, _ key: CodingKey?) -> DecodingError {
        let codingPath = path.appending(key).path
        if tape.isNull(at: position) {
            return .valueNotFound(type, .init(codingPath: codingPath, debugDescription: "Expected \(type) but found null"))
        }
        return .typeMismatch(type, .init(codingPath: codingPath,
                                         debugDescription: "Expected \(type) but found \(tape.kindName(at: position))"))
    }

    @inline(__always)
    func string(at position: Int, _ path: CodingPathNode, _ key: CodingKey?) throws -> String {
        switch tape.base[position] {
        case let .string(s): return s
        case let .value(.keyword(k)): return k.rawValue
        default: throw mismatch(String.self, at: position, path, key)
        }
    }

    @inline(__always)
    func bool(at position: Int, _ path: CodingPathNode, _ key: CodingKey?) throws -> Bool {
        guard case let .bool(b) = tape.base[position] else { throw mismatch(Bool.self, at: position, path, key) }
        return b
    }

    @inline(__always)
    func integer<I: FixedWidthInteger>(_: I.Type, at position: Int, _ path: CodingPathNode, _ key: CodingKey?) throws -> I {
        if case let .int(i) = tape.base[position], let v = I(exactly: i) { return v }
        return try integerSlow(I.self, at: position, path, key)
    }

    private func integerSlow<I: FixedWidthInteger>(_: I.Type, at position: Int, _ path: CodingPathNode, _ key: CodingKey?) throws -> I {
        switch tape.base[position] {
        case let .int(i): if let v = I(exactly: i) { return v }
        case let .value(.bigInt(b)): if let v = I(b.description) { return v }
        case let .double(d): if let v = I(exactly: d) { return v }
        default: throw mismatch(I.self, at: position, path, key)
        }
        throw DecodingError.dataCorrupted(.init(codingPath: path.appending(key).path,
                                                debugDescription: "\(tape.value(at: position)) does not fit in \(I.self)"))
    }

    @inline(__always)
    func double(at position: Int, _ path: CodingPathNode, _ key: CodingKey?) throws -> Double {
        switch tape.base[position] {
        case let .double(d): return d
        case let .int(i): return Double(i)
        case let .value(.bigDecimal(b)): if let d = b.doubleValue { return d }
        case let .value(.bigInt(b)): if let d = Double(b.description) { return d }
        default: break
        }
        throw mismatch(Double.self, at: position, path, key)
    }

    /// `T` is known to be `U`: a reinterpretation, unlike `as!`, which costs a
    /// runtime cast when this code is not specialized.
    @inline(__always)
    private func same<U, T>(_ v: U, as _: T.Type) -> T { unsafeBitCast(v, to: T.self) }

}

extension TransitDecoder.KeyDecodingStrategy {
    var isKebabCase: Bool {
        if case .kebabCase = self { return true }
        return false
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }
}

/// Maps with keys of any type, which `Dictionary`'s own `Decodable` cannot read.
protocol TransitCollectionDecodable {
    static func decodeTransit(at position: Int, _ context: DecodingContext, _ path: CodingPathNode) throws -> Any
}

extension Dictionary: TransitCollectionDecodable where Key: Decodable, Value: Decodable {
    static func decodeTransit(at position: Int, _ context: DecodingContext, _ path: CodingPathNode) throws -> Any {
        let tape = context.tape
        guard case let .container(.map, count, _) = tape[position] else {
            throw DecodingError.typeMismatch(Self.self, .init(codingPath: path.path,
                                                              debugDescription: "Expected a map but found \(tape.kindName(at: position))"))
        }
        var out = [Key: Value](minimumCapacity: count)
        var p = position + 1
        for _ in 0..<count {
            let v = p + tape.span(at: p)
            let key = TransitCodingKey(mapKey: tape.value(at: p))
            out[try context.decode(Key.self, at: p, path: path, key: key)] = try context.decode(Value.self, at: v, path: path, key: key)
            p = v + tape.span(at: v)
        }
        return out
    }
}

struct _TransitDecoder: Decoder {
    let context: DecodingContext
    let path: CodingPathNode
    let position: Int

    var codingPath: [CodingKey] { path.path }
    var userInfo: [CodingUserInfoKey: Any] { context.userInfo }

    /// The value this decoder reads, as a ``TransitValue``.
    var value: TransitValue { context.tape.value(at: position) }

    private func mismatch(_ type: Any.Type, _ expected: String) -> DecodingError {
        if context.tape.isNull(at: position) {
            return .valueNotFound(type, .init(codingPath: codingPath, debugDescription: "Expected \(expected) but found null"))
        }
        return .typeMismatch(type, .init(codingPath: codingPath,
                                         debugDescription: "Expected \(expected) but found \(context.tape.kindName(at: position))"))
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case let .container(.map, count, _) = context.tape[position] else { throw mismatch([String: Any].self, "a map") }
        return KeyedDecodingContainer(TransitKeyedDecodingContainer<Key>(context: context, path: path, start: position, count: count))
    }

    func unkeyedContainer() throws -> UnkeyedDecodingContainer {
        guard case let .container(kind, count, _) = context.tape[position], kind != .map else {
            throw mismatch([Any].self, "an array, list or set")
        }
        return TransitUnkeyedDecodingContainer(context: context, path: path, start: position, count: count)
    }

    func singleValueContainer() throws -> SingleValueDecodingContainer {
        TransitSingleValueDecodingContainer(context: context, path: path, position: position)
    }
}

struct TransitKeyedDecodingContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let context: DecodingContext
    let path: CodingPathNode
    /// The position of the map.
    let start: Int
    let count: Int
    /// For large maps; small ones are searched.
    private let index: [TransitValue: Int]?
    private let depth: Int

    init(context: DecodingContext, path: CodingPathNode, start: Int, count: Int) {
        self.context = context
        self.path = path
        self.start = start
        self.count = count
        depth = path.depth
        index = count > DecodingContext.indexThreshold ? context.index(mapAt: start, count: count) : nil
    }

    var codingPath: [CodingKey] { path.path }

    var allKeys: [Key] {
        let tape = context.tape
        var keys: [Key] = []
        var p = start + 1
        for _ in 0..<count {
            if let name = context.name(at: p), let key = Key(stringValue: name) { keys.append(key) }
            p += tape.span(at: p)
            p += tape.span(at: p)
        }
        return keys
    }

    @inline(__always)
    private func find(_ key: CodingKey) -> Int? {
        context.lookup(key, start: start, count: count, depth: depth, index: index)
    }

    func contains(_ key: Key) -> Bool { find(key) != nil }

    @inline(__always)
    private func position(_ key: Key) throws -> Int {
        guard let p = find(key) else {
            throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "No value for key \(key.stringValue)"))
        }
        return p
    }

    func decodeNil(forKey key: Key) throws -> Bool { context.tape.isNull(at: try position(key)) }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try context.decode(type, at: position(key), path: path, key: key)
    }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try context.bool(at: position(key), path, key) }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try context.string(at: position(key), path, key) }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try context.double(at: position(key), path, key) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { Float(try context.double(at: position(key), path, key)) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try context.integer(Int.self, at: position(key), path, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try context.integer(Int8.self, at: position(key), path, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try context.integer(Int16.self, at: position(key), path, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try context.integer(Int32.self, at: position(key), path, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try context.integer(Int64.self, at: position(key), path, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try context.integer(UInt.self, at: position(key), path, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try context.integer(UInt8.self, at: position(key), path, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try context.integer(UInt16.self, at: position(key), path, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try context.integer(UInt32.self, at: position(key), path, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try context.integer(UInt64.self, at: position(key), path, key) }

    // One lookup instead of the three of the default implementations.
    @inline(__always)
    private func present(_ key: Key) -> Int? {
        guard let p = find(key), !context.tape.isNull(at: p) else { return nil }
        return p
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let p = present(key) else { return nil }
        return try context.decode(type, at: p, path: path, key: key)
    }
    func decodeIfPresent(_ type: Bool.Type, forKey key: Key) throws -> Bool? {
        guard let p = present(key) else { return nil }
        return try context.bool(at: p, path, key)
    }
    func decodeIfPresent(_ type: String.Type, forKey key: Key) throws -> String? {
        guard let p = present(key) else { return nil }
        return try context.string(at: p, path, key)
    }
    func decodeIfPresent(_ type: Double.Type, forKey key: Key) throws -> Double? {
        guard let p = present(key) else { return nil }
        return try context.double(at: p, path, key)
    }
    func decodeIfPresent(_ type: Float.Type, forKey key: Key) throws -> Float? {
        guard let p = present(key) else { return nil }
        return Float(try context.double(at: p, path, key))
    }
    func decodeIfPresent(_ type: Int.Type, forKey key: Key) throws -> Int? {
        guard let p = present(key) else { return nil }
        return try context.integer(Int.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: Int8.Type, forKey key: Key) throws -> Int8? {
        guard let p = present(key) else { return nil }
        return try context.integer(Int8.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: Int16.Type, forKey key: Key) throws -> Int16? {
        guard let p = present(key) else { return nil }
        return try context.integer(Int16.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: Int32.Type, forKey key: Key) throws -> Int32? {
        guard let p = present(key) else { return nil }
        return try context.integer(Int32.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: Int64.Type, forKey key: Key) throws -> Int64? {
        guard let p = present(key) else { return nil }
        return try context.integer(Int64.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: UInt.Type, forKey key: Key) throws -> UInt? {
        guard let p = present(key) else { return nil }
        return try context.integer(UInt.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: UInt8.Type, forKey key: Key) throws -> UInt8? {
        guard let p = present(key) else { return nil }
        return try context.integer(UInt8.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: UInt16.Type, forKey key: Key) throws -> UInt16? {
        guard let p = present(key) else { return nil }
        return try context.integer(UInt16.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: UInt32.Type, forKey key: Key) throws -> UInt32? {
        guard let p = present(key) else { return nil }
        return try context.integer(UInt32.self, at: p, path, key)
    }
    func decodeIfPresent(_ type: UInt64.Type, forKey key: Key) throws -> UInt64? {
        guard let p = present(key) else { return nil }
        return try context.integer(UInt64.self, at: p, path, key)
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> {
        try _TransitDecoder(context: context, path: path.appending(key), position: position(key)).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> UnkeyedDecodingContainer {
        try _TransitDecoder(context: context, path: path.appending(key), position: position(key)).unkeyedContainer()
    }

    func superDecoder() throws -> Decoder {
        let p = find(TransitCodingKey.super) ?? context.nullPosition
        return _TransitDecoder(context: context, path: path.appending(TransitCodingKey.super), position: p)
    }

    func superDecoder(forKey key: Key) throws -> Decoder {
        _TransitDecoder(context: context, path: path.appending(key), position: find(key) ?? context.nullPosition)
    }
}

struct TransitUnkeyedDecodingContainer: UnkeyedDecodingContainer {
    let context: DecodingContext
    let path: CodingPathNode
    let count: Int?
    private(set) var currentIndex = 0
    /// The position of the current element.
    private var position: Int

    init(context: DecodingContext, path: CodingPathNode, start: Int, count: Int) {
        self.context = context
        self.path = path
        self.count = count
        position = start + 1
    }

    var codingPath: [CodingKey] { path.path }
    var isAtEnd: Bool { currentIndex >= count! }

    private var currentKey: TransitCodingKey { TransitCodingKey(index: currentIndex) }

    @inline(__always)
    private mutating func advance() {
        position += context.tape.span(at: position)
        currentIndex += 1
    }

    @inline(__always)
    private func current(_ type: Any.Type) throws -> Int {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(type, .init(codingPath: path.appending(currentKey).path,
                                                          debugDescription: "Unkeyed container is at end"))
        }
        return position
    }

    mutating func decodeNil() throws -> Bool {
        guard context.tape.isNull(at: try current(Any?.self)) else { return false }
        advance()
        return true
    }

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let v = try context.decode(type, at: current(type), path: path, key: currentKey)
        advance()
        return v
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool {
        let v = try context.bool(at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: String.Type) throws -> String {
        let v = try context.string(at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: Double.Type) throws -> Double {
        let v = try context.double(at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: Float.Type) throws -> Float {
        let v = Float(try context.double(at: current(type), path, currentKey))
        advance()
        return v
    }
    mutating func decode(_ type: Int.Type) throws -> Int {
        let v = try context.integer(Int.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: Int8.Type) throws -> Int8 {
        let v = try context.integer(Int8.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: Int16.Type) throws -> Int16 {
        let v = try context.integer(Int16.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: Int32.Type) throws -> Int32 {
        let v = try context.integer(Int32.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: Int64.Type) throws -> Int64 {
        let v = try context.integer(Int64.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: UInt.Type) throws -> UInt {
        let v = try context.integer(UInt.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 {
        let v = try context.integer(UInt8.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 {
        let v = try context.integer(UInt16.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 {
        let v = try context.integer(UInt32.self, at: current(type), path, currentKey)
        advance()
        return v
    }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 {
        let v = try context.integer(UInt64.self, at: current(type), path, currentKey)
        advance()
        return v
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws -> KeyedDecodingContainer<NestedKey> {
        let c = try _TransitDecoder(context: context, path: path.appending(currentKey), position: current(type)).container(keyedBy: type)
        advance()
        return c
    }

    mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer {
        let c = try _TransitDecoder(context: context, path: path.appending(currentKey), position: current([Any].self)).unkeyedContainer()
        advance()
        return c
    }

    mutating func superDecoder() throws -> Decoder {
        let d = _TransitDecoder(context: context, path: path.appending(currentKey), position: try current(Any.self))
        advance()
        return d
    }
}

struct TransitSingleValueDecodingContainer: SingleValueDecodingContainer {
    let context: DecodingContext
    let path: CodingPathNode
    let position: Int

    var codingPath: [CodingKey] { path.path }

    func decodeNil() -> Bool { context.tape.isNull(at: position) }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try context.decode(type, at: position, path: path, key: nil)
    }
    func decode(_ type: Bool.Type) throws -> Bool { try context.bool(at: position, path, nil) }
    func decode(_ type: String.Type) throws -> String { try context.string(at: position, path, nil) }
    func decode(_ type: Double.Type) throws -> Double { try context.double(at: position, path, nil) }
    func decode(_ type: Float.Type) throws -> Float { Float(try context.double(at: position, path, nil)) }
    func decode(_ type: Int.Type) throws -> Int { try context.integer(Int.self, at: position, path, nil) }
    func decode(_ type: Int8.Type) throws -> Int8 { try context.integer(Int8.self, at: position, path, nil) }
    func decode(_ type: Int16.Type) throws -> Int16 { try context.integer(Int16.self, at: position, path, nil) }
    func decode(_ type: Int32.Type) throws -> Int32 { try context.integer(Int32.self, at: position, path, nil) }
    func decode(_ type: Int64.Type) throws -> Int64 { try context.integer(Int64.self, at: position, path, nil) }
    func decode(_ type: UInt.Type) throws -> UInt { try context.integer(UInt.self, at: position, path, nil) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try context.integer(UInt8.self, at: position, path, nil) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try context.integer(UInt16.self, at: position, path, nil) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try context.integer(UInt32.self, at: position, path, nil) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try context.integer(UInt64.self, at: position, path, nil) }
}
