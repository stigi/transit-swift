import Foundation

// MARK: - Public API

/// Encodes `Encodable` values as Transit.
///
/// ```swift
/// struct Todo: Codable {
///     var id: UUID
///     var title: String
///     var dueDate: Date?
///     var tags: Set<Keyword>
/// }
///
/// let encoder = TransitEncoder(keyEncodingStrategy: .kebabCaseKeyword)
/// let data = try encoder.encode(todo)
/// // ["^ ","~:id","~u5a2cbea3-...","~:title","Buy milk","~:due-date","~m...","~:tags",["~#set",[...]]]
/// ```
///
/// Types that Transit has a native representation for are written as such
/// rather than through their own `Codable` conformance: `Date` (point in
/// time), `UUID`, `Data` (bytes), `URL` (URI), `Decimal` (big decimal),
/// `Set` (set), `Dictionary` (map with keys of any type), and ``Keyword``,
/// ``Symbol``, ``BigInt``, ``BigDecimal``, ``TransitURI``, ``Ratio``, ``Link``,
/// ``TaggedValue`` and ``TransitValue``.
///
/// The properties of a struct or class become the keys of a map, written
/// according to ``keyEncodingStrategy``. The keys of a `Dictionary` are data,
/// not names, and are written as values: `[String: Int]` gets string keys.
public struct TransitEncoder: Sendable {
    /// How the coding keys of structs and classes are written.
    public enum KeyEncodingStrategy: Sendable {
        /// As keywords with the property name: `:dueDate`. The default.
        case keyword
        /// As keywords in kebab case, as is usual in Clojure: `:due-date`.
        case kebabCaseKeyword
        /// As strings with the property name: `"dueDate"`.
        case string
        /// As the value the closure returns for the property name.
        case custom(@Sendable (_ key: String) -> TransitValue)
    }

    public var format: TransitFormat
    public var keyEncodingStrategy: KeyEncodingStrategy
    /// Passed on to ``TransitWriter/validatesNames``.
    public var validatesNames: Bool
    /// Available to `encode(to:)` implementations as `encoder.userInfo`.
    public var userInfo: [CodingUserInfoKey: any Sendable]

    public init(
        format: TransitFormat = .json,
        keyEncodingStrategy: KeyEncodingStrategy = .keyword,
        validatesNames: Bool = false,
        userInfo: [CodingUserInfoKey: any Sendable] = [:]
    ) {
        self.format = format
        self.keyEncodingStrategy = keyEncodingStrategy
        self.validatesNames = validatesNames
        self.userInfo = userInfo
    }

    /// Encodes `value` as one top-level Transit value.
    ///
    /// Properties are written in the order `encode(to:)` encodes them, so
    /// the output is the same every time for the same value. Dictionaries and
    /// sets follow their own iteration order.
    public func encode<T: Encodable>(_ value: T) throws -> Data {
        let context = EncodingContext(keyStrategy: keyEncodingStrategy, userInfo: userInfo)
        if case .custom = keyEncodingStrategy {
            // A custom key can be composite, which changes how the whole map
            // is written, so these maps are built before they are written.
            return try TransitWriter(format: format, validatesNames: validatesNames)
                .write(context.encode(value, at: .root, key: nil))
        }
        switch format {
        case .json, .jsonVerbose:
            let s = StreamingEncoder(emitter: JSONEmitter(), format: format, validatesNames: validatesNames, context: context)
            return Data(try s.run(value))
        case .msgpack:
            let s = StreamingEncoder(emitter: MessagePackEmitter(), format: format, validatesNames: validatesNames, context: context)
            return Data(try s.run(value))
        }
    }

    /// Converts `value` to a ``TransitValue`` without writing it.
    public func encodeToTransitValue<T: Encodable>(_ value: T) throws -> TransitValue {
        try EncodingContext(keyStrategy: keyEncodingStrategy, userInfo: userInfo).encode(value, at: .root, key: nil)
    }
}

/// Decodes `Decodable` values from Transit.
///
/// Reads what ``TransitEncoder`` writes, and is lenient where Transit data
/// from other languages differs in form:
///
/// - Properties are found under a keyword or a string key with their name,
///   as selected by ``keyDecodingStrategy``.
/// - `String` accepts keywords, so `enum Status: String, Codable` reads
///   `:active`. ``Keyword`` and ``Symbol`` accept strings.
/// - Arrays accept lists and sets; integers accept big integers and doubles
///   that fit exactly; floating-point numbers accept integers and big decimals.
/// - `UUID` and `URL` accept strings.
public struct TransitDecoder: Sendable {
    /// How the coding keys of structs and classes are found in a map.
    public enum KeyDecodingStrategy: Sendable {
        /// Under a keyword or a string with the property name: `:dueDate` or `"dueDate"`. The default.
        case automatic
        /// Under a keyword or a string with the name in kebab case: `:due-date` or `"due-date"`.
        case kebabCase
        /// Under the key the closure returns for the property name.
        case custom(@Sendable (_ key: String) -> TransitValue)
    }

    public var format: TransitFormat
    public var keyDecodingStrategy: KeyDecodingStrategy
    /// Passed on to ``TransitReader/validatesNames``.
    public var validatesNames: Bool
    /// Available to `init(from:)` implementations as `decoder.userInfo`.
    public var userInfo: [CodingUserInfoKey: any Sendable]

    public init(
        format: TransitFormat = .json,
        keyDecodingStrategy: KeyDecodingStrategy = .automatic,
        validatesNames: Bool = false,
        userInfo: [CodingUserInfoKey: any Sendable] = [:]
    ) {
        self.format = format
        self.keyDecodingStrategy = keyDecodingStrategy
        self.validatesNames = validatesNames
        self.userInfo = userInfo
    }

    /// Reads one top-level Transit value and decodes it as `T`.
    public func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let value = try TransitReader(format: format, validatesNames: validatesNames).read(data)
        return try decode(type, from: value)
    }

    /// Decodes `T` from a value already read, for example with a ``TransitReader``
    /// that has custom handlers.
    public func decode<T: Decodable>(_ type: T.Type, from value: TransitValue) throws -> T {
        try DecodingContext(keyStrategy: keyDecodingStrategy, userInfo: userInfo)
            .decode(type, from: value, at: .root, key: nil)
    }
}

// MARK: - Keys and paths

struct TransitCodingKey: CodingKey {
    private enum Storage {
        case name(String)
        case int(Int)
        case index(Int)
        case mapKey(TransitValue)
    }

    private let storage: Storage

    init(stringValue: String) { storage = .name(stringValue) }
    init(intValue: Int) { storage = .int(intValue) }
    /// An element of an array or set: "Index 3".
    init(index: Int) { storage = .index(index) }
    /// The key of a dictionary entry, described when the path is shown.
    init(mapKey: TransitValue) { storage = .mapKey(mapKey) }

    var stringValue: String {
        switch storage {
        case let .name(s): return s
        case let .int(i): return String(i)
        case let .index(i): return "Index \(i)"
        case let .mapKey(.string(s)): return s
        case let .mapKey(.keyword(k)): return k.rawValue
        case let .mapKey(v): return v.description
        }
    }

    var intValue: Int? {
        switch storage {
        case let .int(i), let .index(i): return i
        case let .mapKey(.int(i)): return Int(exactly: i)
        default: return nil
        }
    }

    static let `super` = TransitCodingKey(stringValue: "super")
}

/// A coding path as a linked list. Building it costs one small allocation
/// per nested struct or collection; it becomes an array only when someone
/// asks for `codingPath`, which is rare outside of errors.
///
/// Nodes are immutable. Only `root`, which holds no key, is shared between
/// coders, so it is safe to share across threads although `CodingKey` is not
/// `Sendable`.
final class CodingPathNode: @unchecked Sendable {
    let parent: CodingPathNode?
    let key: CodingKey?

    static let root = CodingPathNode(parent: nil, key: nil)

    private init(parent: CodingPathNode?, key: CodingKey?) {
        self.parent = parent
        self.key = key
    }

    func appending(_ key: CodingKey?) -> CodingPathNode {
        guard let key else { return self }
        return CodingPathNode(parent: self, key: key)
    }

    var path: [CodingKey] {
        var keys: [CodingKey] = []
        var node: CodingPathNode? = self
        while let n = node, let k = n.key {
            keys.append(k)
            node = n.parent
        }
        return keys.reversed()
    }
}

/// `dueDate` → `due-date`, `userID` → `user-id`, `URLValue` → `url-value`.
func kebabCase(_ name: String) -> String {
    let scalars = Array(name.unicodeScalars)
    guard scalars.contains(where: isUpper) else { return name }
    var out = String.UnicodeScalarView()
    for (i, c) in scalars.enumerated() {
        if isUpper(c) {
            if i > 0 {
                let prev = scalars[i - 1]
                let nextIsLower = i + 1 < scalars.count && isLower(scalars[i + 1])
                if isLower(prev) || isDigit(prev) || (isUpper(prev) && nextIsLower) {
                    out.append("-")
                }
            }
            out.append(Unicode.Scalar(c.value + 32)!)
        } else {
            out.append(c)
        }
    }
    return String(out)
}

/// `due-date` → `dueDate`, for `allKeys` under ``TransitDecoder/KeyDecodingStrategy/kebabCase``.
func camelCase(_ name: String) -> String {
    guard name.contains("-") else { return name }
    var out = ""
    var upperNext = false
    for c in name {
        if c == "-" && !out.isEmpty {
            upperNext = true
        } else if upperNext {
            out += c.uppercased()
            upperNext = false
        } else {
            out.append(c)
        }
    }
    return out
}

private func isUpper(_ c: Unicode.Scalar) -> Bool { c >= "A" && c <= "Z" }
private func isLower(_ c: Unicode.Scalar) -> Bool { c >= "a" && c <= "z" }
private func isDigit(_ c: Unicode.Scalar) -> Bool { c >= "0" && c <= "9" }

// MARK: - Encoding

/// State for one call to ``TransitEncoder/encode(_:)``.
final class EncodingContext {
    let keyStrategy: TransitEncoder.KeyEncodingStrategy
    let userInfo: [CodingUserInfoKey: Any]
    /// Wire keys by property name, so each name is converted and interned once.
    private var keyCache: [String: TransitValue] = [:]

    init(keyStrategy: TransitEncoder.KeyEncodingStrategy, userInfo: [CodingUserInfoKey: Any]) {
        self.keyStrategy = keyStrategy
        self.userInfo = userInfo
    }

    func key(_ key: CodingKey) -> TransitValue {
        let name = key.stringValue
        if let cached = keyCache[name] { return cached }
        let value: TransitValue
        switch keyStrategy {
        case .keyword: value = .keyword(Keyword(name))
        case .kebabCaseKeyword: value = .keyword(Keyword(kebabCase(name)))
        case .string: value = .string(name)
        case let .custom(f): value = f(name)
        }
        keyCache[name] = value
        return value
    }

    /// Encodes `value`, found at `key` below `path`.
    func encode<T: Encodable>(_ value: T, at path: CodingPathNode, key: CodingKey?) throws -> TransitValue {
        if let native = try nativeTransitValue(value, path, key) { return native }
        let here = path.appending(key)
        if let collection = value as? TransitCollectionEncodable {
            return try collection.encodeTransit(self, here)
        }
        let encoder = _TransitEncoder(context: self, path: here, node: EncodingNode())
        try value.encode(to: encoder)
        return encoder.node.resolve()
    }

    /// Values with a Transit representation of their own. Checked by type
    /// identity, which is much cheaper than casting.
    func nativeTransitValue<T>(_ value: T, _ path: CodingPathNode, _ key: CodingKey?) throws -> TransitValue? {
        let t = T.self
        if t == String.self { return .string(value as! String) }
        if t == Int.self { return .int(Int64(value as! Int)) }
        if t == Double.self { return .double(value as! Double) }
        if t == Bool.self { return .bool(value as! Bool) }
        if t == Int64.self { return .int(value as! Int64) }
        if t == Int32.self { return .int(Int64(value as! Int32)) }
        if t == Int16.self { return .int(Int64(value as! Int16)) }
        if t == Int8.self { return .int(Int64(value as! Int8)) }
        if t == UInt.self { return unsigned(UInt64(value as! UInt)) }
        if t == UInt64.self { return unsigned(value as! UInt64) }
        if t == UInt32.self { return .int(Int64(value as! UInt32)) }
        if t == UInt16.self { return .int(Int64(value as! UInt16)) }
        if t == UInt8.self { return .int(Int64(value as! UInt8)) }
        if t == Float.self { return .double(Double(value as! Float)) }
        if t == Date.self { return .date(value as! Date) }
        if t == UUID.self { return .uuid(value as! UUID) }
        if t == Data.self { return .bytes(value as! Data) }
        if t == URL.self { return .uri(TransitURI(value as! URL)) }
        if t == Decimal.self {
            let d = value as! Decimal
            guard !d.isNaN else {
                throw EncodingError.invalidValue(d, .init(codingPath: path.appending(key).path,
                                                          debugDescription: "Decimal NaN has no Transit representation"))
            }
            return .bigDecimal(BigDecimal(d))
        }
        if t == Keyword.self { return .keyword(value as! Keyword) }
        if t == Symbol.self { return .symbol(value as! Symbol) }
        if t == BigInt.self { return .bigInt(value as! BigInt) }
        if t == BigDecimal.self { return .bigDecimal(value as! BigDecimal) }
        if t == TransitURI.self { return .uri(value as! TransitURI) }
        if t == Ratio.self { return .ratio(value as! Ratio) }
        if t == TransitValue.self { return value as? TransitValue }
        if let convertible = value as? TransitNativeValue { return convertible.transitValue }
        return nil
    }

    private func unsigned(_ v: UInt64) -> TransitValue {
        if let i = Int64(exactly: v) { return .int(i) }
        return .bigInt(BigInt(v))
    }
}

/// Library types written as themselves rather than through `Codable`.
protocol TransitNativeValue: TransitValueConvertible {}
extension Link: TransitNativeValue {}
extension TaggedValue: TransitNativeValue {}

/// Collections with a Transit representation: sets and maps with keys of any type.
protocol TransitCollectionEncodable {
    func encodeTransit(_ context: EncodingContext, _ path: CodingPathNode) throws -> TransitValue
    func streamTransit<E: Emitter>(_ s: StreamingEncoder<E>, _ path: CodingPathNode) throws
}

extension Set: TransitCollectionEncodable where Element: Encodable {
    func encodeTransit(_ context: EncodingContext, _ path: CodingPathNode) throws -> TransitValue {
        var out = Set<TransitValue>(minimumCapacity: count)
        for (i, e) in enumerated() {
            out.insert(try context.encode(e, at: path, key: TransitCodingKey(index: i)))
        }
        return .set(out)
    }

    func streamTransit<E: Emitter>(_ s: StreamingEncoder<E>, _ path: CodingPathNode) throws {
        try streamTransitSet(s, path)
    }
}

extension Dictionary: TransitCollectionEncodable where Key: Encodable, Value: Encodable {
    func encodeTransit(_ context: EncodingContext, _ path: CodingPathNode) throws -> TransitValue {
        var out = [TransitValue: TransitValue](minimumCapacity: count)
        for (k, v) in self {
            let key = try context.encode(k, at: path, key: nil)
            out[key] = try context.encode(v, at: path, key: TransitCodingKey(mapKey: key))
        }
        return .map(out)
    }

    func streamTransit<E: Emitter>(_ s: StreamingEncoder<E>, _ path: CodingPathNode) throws {
        try streamTransitMap(s, path)
    }
}

/// What an encoder or container has written so far. Values are stored
/// directly; nested containers, which are filled after they are created,
/// are kept as child nodes and resolved at the end.
final class EncodingNode {
    enum Kind { case empty, single, map, array }

    var kind = Kind.empty
    var single: TransitValue = .null
    var map: [TransitValue: TransitValue] = [:]
    var mapChildren: [(key: TransitValue, node: EncodingNode)] = []
    var array: [TransitValue] = []
    var arrayChildren: [(index: Int, node: EncodingNode)] = []

    func resolve() -> TransitValue {
        switch kind {
        case .empty:
            return .map([:])
        case .single:
            return single
        case .map:
            for (key, node) in mapChildren { map[key] = node.resolve() }
            return .map(map)
        case .array:
            for (index, node) in arrayChildren { array[index] = node.resolve() }
            return .array(array)
        }
    }

    func becomeMap() {
        if kind != .map {
            kind = .map
            map.removeAll()
            mapChildren.removeAll()
        }
    }

    func becomeArray() {
        if kind != .array {
            kind = .array
            array.removeAll()
            arrayChildren.removeAll()
        }
    }

    func childForKey(_ key: TransitValue) -> EncodingNode {
        let child = EncodingNode()
        map[key] = .null
        mapChildren.append((key, child))
        return child
    }

    func appendChild() -> EncodingNode {
        let child = EncodingNode()
        arrayChildren.append((array.count, child))
        array.append(.null)
        return child
    }
}

struct _TransitEncoder: Encoder, TransitValueEncoder {
    let context: EncodingContext
    let path: CodingPathNode
    let node: EncodingNode

    var codingPath: [CodingKey] { path.path }
    var userInfo: [CodingUserInfoKey: Any] { context.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        node.becomeMap()
        return KeyedEncodingContainer(TransitKeyedEncodingContainer(context: context, path: path, node: node))
    }

    func unkeyedContainer() -> UnkeyedEncodingContainer {
        node.becomeArray()
        return TransitUnkeyedEncodingContainer(context: context, path: path, node: node)
    }

    func singleValueContainer() -> SingleValueEncodingContainer {
        TransitSingleValueEncodingContainer(context: context, path: path, node: node)
    }

    func encodeTransitValue(_ value: TransitValue) throws {
        node.kind = .single
        node.single = value
    }
}

struct TransitKeyedEncodingContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let context: EncodingContext
    let path: CodingPathNode
    let node: EncodingNode

    var codingPath: [CodingKey] { path.path }

    private func set(_ value: TransitValue, _ key: Key) { node.map[context.key(key)] = value }

    mutating func encodeNil(forKey key: Key) throws { set(.null, key) }
    mutating func encode(_ value: Bool, forKey key: Key) throws { set(.bool(value), key) }
    mutating func encode(_ value: String, forKey key: Key) throws { set(.string(value), key) }
    mutating func encode(_ value: Double, forKey key: Key) throws { set(.double(value), key) }
    mutating func encode(_ value: Float, forKey key: Key) throws { set(.double(Double(value)), key) }
    mutating func encode(_ value: Int, forKey key: Key) throws { set(.int(Int64(value)), key) }
    mutating func encode(_ value: Int8, forKey key: Key) throws { set(.int(Int64(value)), key) }
    mutating func encode(_ value: Int16, forKey key: Key) throws { set(.int(Int64(value)), key) }
    mutating func encode(_ value: Int32, forKey key: Key) throws { set(.int(Int64(value)), key) }
    mutating func encode(_ value: Int64, forKey key: Key) throws { set(.int(value), key) }
    mutating func encode(_ value: UInt8, forKey key: Key) throws { set(.int(Int64(value)), key) }
    mutating func encode(_ value: UInt16, forKey key: Key) throws { set(.int(Int64(value)), key) }
    mutating func encode(_ value: UInt32, forKey key: Key) throws { set(.int(Int64(value)), key) }
    mutating func encode(_ value: UInt, forKey key: Key) throws { try encodeGeneric(value, key) }
    mutating func encode(_ value: UInt64, forKey key: Key) throws { try encodeGeneric(value, key) }

    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws { try encodeGeneric(value, key) }

    private func encodeGeneric<T: Encodable>(_ value: T, _ key: Key) throws {
        set(try context.encode(value, at: path, key: key), key)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
        let child = node.childForKey(context.key(key))
        child.becomeMap()
        return KeyedEncodingContainer(TransitKeyedEncodingContainer<NestedKey>(context: context, path: path.appending(key), node: child))
    }

    mutating func nestedUnkeyedContainer(forKey key: Key) -> UnkeyedEncodingContainer {
        let child = node.childForKey(context.key(key))
        child.becomeArray()
        return TransitUnkeyedEncodingContainer(context: context, path: path.appending(key), node: child)
    }

    mutating func superEncoder() -> Encoder {
        let child = node.childForKey(context.key(TransitCodingKey.super))
        return _TransitEncoder(context: context, path: path.appending(TransitCodingKey.super), node: child)
    }

    mutating func superEncoder(forKey key: Key) -> Encoder {
        let child = node.childForKey(context.key(key))
        return _TransitEncoder(context: context, path: path.appending(key), node: child)
    }
}

struct TransitUnkeyedEncodingContainer: UnkeyedEncodingContainer {
    let context: EncodingContext
    let path: CodingPathNode
    let node: EncodingNode

    var codingPath: [CodingKey] { path.path }
    var count: Int { node.array.count }

    private var nextKey: TransitCodingKey { TransitCodingKey(index: count) }

    mutating func encodeNil() throws { node.array.append(.null) }
    mutating func encode(_ value: Bool) throws { node.array.append(.bool(value)) }
    mutating func encode(_ value: String) throws { node.array.append(.string(value)) }
    mutating func encode(_ value: Double) throws { node.array.append(.double(value)) }
    mutating func encode(_ value: Float) throws { node.array.append(.double(Double(value))) }
    mutating func encode(_ value: Int) throws { node.array.append(.int(Int64(value))) }
    mutating func encode(_ value: Int8) throws { node.array.append(.int(Int64(value))) }
    mutating func encode(_ value: Int16) throws { node.array.append(.int(Int64(value))) }
    mutating func encode(_ value: Int32) throws { node.array.append(.int(Int64(value))) }
    mutating func encode(_ value: Int64) throws { node.array.append(.int(value)) }
    mutating func encode(_ value: UInt8) throws { node.array.append(.int(Int64(value))) }
    mutating func encode(_ value: UInt16) throws { node.array.append(.int(Int64(value))) }
    mutating func encode(_ value: UInt32) throws { node.array.append(.int(Int64(value))) }

    mutating func encode<T: Encodable>(_ value: T) throws {
        node.array.append(try context.encode(value, at: path, key: nextKey))
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        let childPath = path.appending(nextKey)
        let child = node.appendChild()
        child.becomeMap()
        return KeyedEncodingContainer(TransitKeyedEncodingContainer<NestedKey>(context: context, path: childPath, node: child))
    }

    mutating func nestedUnkeyedContainer() -> UnkeyedEncodingContainer {
        let childPath = path.appending(nextKey)
        let child = node.appendChild()
        child.becomeArray()
        return TransitUnkeyedEncodingContainer(context: context, path: childPath, node: child)
    }

    mutating func superEncoder() -> Encoder {
        let childPath = path.appending(nextKey)
        return _TransitEncoder(context: context, path: childPath, node: node.appendChild())
    }
}

struct TransitSingleValueEncodingContainer: SingleValueEncodingContainer {
    let context: EncodingContext
    let path: CodingPathNode
    let node: EncodingNode

    var codingPath: [CodingKey] { path.path }

    private func set(_ value: TransitValue) {
        node.kind = .single
        node.single = value
    }

    mutating func encodeNil() throws { set(.null) }
    mutating func encode(_ value: Bool) throws { set(.bool(value)) }
    mutating func encode(_ value: String) throws { set(.string(value)) }
    mutating func encode(_ value: Double) throws { set(.double(value)) }
    mutating func encode(_ value: Float) throws { set(.double(Double(value))) }
    mutating func encode(_ value: Int) throws { set(.int(Int64(value))) }
    mutating func encode(_ value: Int8) throws { set(.int(Int64(value))) }
    mutating func encode(_ value: Int16) throws { set(.int(Int64(value))) }
    mutating func encode(_ value: Int32) throws { set(.int(Int64(value))) }
    mutating func encode(_ value: Int64) throws { set(.int(value)) }
    mutating func encode(_ value: UInt8) throws { set(.int(Int64(value))) }
    mutating func encode(_ value: UInt16) throws { set(.int(Int64(value))) }
    mutating func encode(_ value: UInt32) throws { set(.int(Int64(value))) }

    mutating func encode<T: Encodable>(_ value: T) throws {
        set(try context.encode(value, at: path, key: nil))
    }
}

// MARK: - Decoding

/// State for one call to `TransitDecoder.decode`.
final class DecodingContext {
    let keyStrategy: TransitDecoder.KeyDecodingStrategy
    let userInfo: [CodingUserInfoKey: Any]

    /// The wire keys a property name may be stored under.
    private enum WireKeys {
        /// A keyword (nil when no such keyword exists, so no map can hold
        /// it) or else a string.
        case names(keyword: TransitValue?, string: TransitValue)
        case custom(TransitValue)
    }

    /// Wire keys by property name, so each name is converted and looked up
    /// once. Caching a missing keyword is safe: every keyword in the input
    /// exists for as long as the input does.
    private var keyCache: [String: WireKeys] = [:]

    init(keyStrategy: TransitDecoder.KeyDecodingStrategy, userInfo: [CodingUserInfoKey: Any]) {
        self.keyStrategy = keyStrategy
        self.userInfo = userInfo
    }

    private func wireKeys(_ name: String) -> WireKeys {
        if let cached = keyCache[name] { return cached }
        let keys: WireKeys
        switch keyStrategy {
        case .automatic, .kebabCase:
            let wire = keyStrategy.isKebabCase ? kebabCase(name) : name
            keys = .names(keyword: Keyword.existing(wire).map(TransitValue.keyword), string: .string(wire))
        case let .custom(f):
            keys = .custom(f(name))
        }
        keyCache[name] = keys
        return keys
    }

    /// The value stored under `key` in `map`.
    func lookup(_ key: CodingKey, in map: [TransitValue: TransitValue]) -> TransitValue? {
        switch wireKeys(key.stringValue) {
        case let .names(keyword, string):
            if let keyword, let v = map[keyword] { return v }
            return map[string]
        case let .custom(k):
            return map[k]
        }
    }

    /// The property name for a key read from the wire, for `allKeys`.
    func name(of key: TransitValue) -> String? {
        let name: String
        switch key {
        case let .keyword(k): name = k.rawValue
        case let .string(s): name = s
        default: return nil
        }
        return keyStrategy.isKebabCase ? camelCase(name) : name
    }

    /// Decodes a `T` from `value`, found at `key` below `path`.
    func decode<T: Decodable>(_ type: T.Type, from value: TransitValue, at path: CodingPathNode, key: CodingKey?) throws -> T {
        if let native = try nativeValue(type, value, path, key) { return native }
        let here = path.appending(key)
        if let collection = T.self as? TransitCollectionDecodable.Type {
            return try collection.decodeTransit(from: value, self, here) as! T
        }
        return try T(from: _TransitDecoder(context: self, path: here, value: value))
    }

    // Conversions for the primitive types, shared by `nativeValue` and the
    // containers' non-generic `decode` methods.

    func mismatch(_ type: Any.Type, _ value: TransitValue, _ path: CodingPathNode, _ key: CodingKey?) -> DecodingError {
        let codingPath = path.appending(key).path
        if value.isNull {
            return .valueNotFound(type, .init(codingPath: codingPath, debugDescription: "Expected \(type) but found null"))
        }
        return .typeMismatch(type, .init(codingPath: codingPath, debugDescription: "Expected \(type) but found \(value.kindName)"))
    }

    @inline(__always)
    func string(_ value: TransitValue, _ path: CodingPathNode, _ key: CodingKey?) throws -> String {
        switch value {
        case let .string(s): return s
        case let .keyword(k): return k.rawValue
        default: throw mismatch(String.self, value, path, key)
        }
    }

    @inline(__always)
    func bool(_ value: TransitValue, _ path: CodingPathNode, _ key: CodingKey?) throws -> Bool {
        guard case let .bool(b) = value else { throw mismatch(Bool.self, value, path, key) }
        return b
    }

    @inline(__always)
    func integer<I: FixedWidthInteger>(_: I.Type, _ value: TransitValue, _ path: CodingPathNode, _ key: CodingKey?) throws -> I {
        if case let .int(i) = value, let v = I(exactly: i) { return v }
        return try integerSlow(I.self, value, path, key)
    }

    private func integerSlow<I: FixedWidthInteger>(_: I.Type, _ value: TransitValue, _ path: CodingPathNode, _ key: CodingKey?) throws -> I {
        switch value {
        case let .int(i): if let v = I(exactly: i) { return v }
        case let .bigInt(b): if let v = I(b.description) { return v }
        case let .double(d): if let v = I(exactly: d) { return v }
        default: throw mismatch(I.self, value, path, key)
        }
        throw DecodingError.dataCorrupted(.init(codingPath: path.appending(key).path,
                                                debugDescription: "\(value) does not fit in \(I.self)"))
    }

    @inline(__always)
    func double(_ value: TransitValue, _ path: CodingPathNode, _ key: CodingKey?) throws -> Double {
        switch value {
        case let .double(d): return d
        case let .int(i): return Double(i)
        case let .bigDecimal(b): if let d = b.doubleValue { return d }
        case let .bigInt(b): if let d = Double(b.description) { return d }
        default: break
        }
        throw mismatch(Double.self, value, path, key)
    }

    /// `T` is known to be `U`: a reinterpretation, unlike `as!`, which costs a
    /// runtime cast when this code is not specialized.
    @inline(__always)
    private func same<U, T>(_ v: U, as _: T.Type) -> T { unsafeBitCast(v, to: T.self) }

    private func nativeValue<T>(_ type: T.Type, _ value: TransitValue, _ path: CodingPathNode, _ key: CodingKey?) throws -> T? {
        let t = T.self
        func mismatch() -> DecodingError { self.mismatch(T.self, value, path, key) }

        if t == String.self { return same(try string(value, path, key), as: T.self) }
        if t == Int.self { return same(try integer(Int.self, value, path, key), as: T.self) }
        if t == Double.self { return same(try double(value, path, key), as: T.self) }
        if t == Bool.self { return same(try bool(value, path, key), as: T.self) }
        if t == Date.self {
            guard case let .date(d) = value else { throw mismatch() }
            return same(d, as: T.self)
        }
        if t == UUID.self {
            switch value {
            case let .uuid(u): return same(u, as: T.self)
            case let .string(s): if let u = parseUUID(s) { return same(u, as: T.self) }
            default: break
            }
            throw mismatch()
        }
        if t == Int64.self { return same(try integer(Int64.self, value, path, key), as: T.self) }
        if t == Int32.self { return same(try integer(Int32.self, value, path, key), as: T.self) }
        if t == Int16.self { return same(try integer(Int16.self, value, path, key), as: T.self) }
        if t == Int8.self { return same(try integer(Int8.self, value, path, key), as: T.self) }
        if t == UInt.self { return same(try integer(UInt.self, value, path, key), as: T.self) }
        if t == UInt64.self { return same(try integer(UInt64.self, value, path, key), as: T.self) }
        if t == UInt32.self { return same(try integer(UInt32.self, value, path, key), as: T.self) }
        if t == UInt16.self { return same(try integer(UInt16.self, value, path, key), as: T.self) }
        if t == UInt8.self { return same(try integer(UInt8.self, value, path, key), as: T.self) }
        if t == Float.self { return same(Float(try double(value, path, key)), as: T.self) }
        if t == Data.self {
            guard case let .bytes(d) = value else { throw mismatch() }
            return same(d, as: T.self)
        }
        if t == URL.self {
            switch value {
            case let .uri(u): if let url = u.url { return same(url, as: T.self) }
            case let .string(s): if let url = URL(string: s) { return same(url, as: T.self) }
            default: break
            }
            throw mismatch()
        }
        if t == Decimal.self {
            let text: String
            switch value {
            case let .bigDecimal(b): text = b.description
            case let .int(i): text = String(i)
            case let .bigInt(b): text = b.description
            case let .double(d): return same(Decimal(d), as: T.self)
            default: throw mismatch()
            }
            guard let d = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { throw mismatch() }
            return same(d, as: T.self)
        }
        if t == Keyword.self {
            switch value {
            case let .keyword(k): return same(k, as: T.self)
            case let .string(s): return same(Keyword(s), as: T.self)
            default: throw mismatch()
            }
        }
        if t == Symbol.self {
            switch value {
            case let .symbol(s): return same(s, as: T.self)
            case let .string(s): return same(Symbol(s), as: T.self)
            default: throw mismatch()
            }
        }
        if t == BigInt.self {
            switch value {
            case let .bigInt(b): return same(b, as: T.self)
            case let .int(i): return same(BigInt(i), as: T.self)
            default: throw mismatch()
            }
        }
        if t == BigDecimal.self {
            switch value {
            case let .bigDecimal(b): return same(b, as: T.self)
            case let .int(i): return same(BigDecimal(String(i))!, as: T.self)
            default: throw mismatch()
            }
        }
        if t == TransitURI.self {
            switch value {
            case let .uri(u): return same(u, as: T.self)
            case let .string(s): return same(TransitURI(s), as: T.self)
            default: throw mismatch()
            }
        }
        if t == Ratio.self {
            guard case let .ratio(r) = value else { throw mismatch() }
            return same(r, as: T.self)
        }
        if t == TransitValue.self { return same(value, as: T.self) }
        if t == Link.self {
            guard case let .link(l) = value else { throw mismatch() }
            return same(l, as: T.self)
        }
        if t == TaggedValue.self {
            guard case let .tagged(tv) = value else { throw mismatch() }
            return same(tv, as: T.self)
        }
        return nil
    }
}

extension TransitDecoder.KeyDecodingStrategy {
    var isKebabCase: Bool {
        if case .kebabCase = self { return true }
        return false
    }
}

/// Maps with keys of any type, which `Dictionary`'s own `Decodable` cannot read.
protocol TransitCollectionDecodable {
    static func decodeTransit(from value: TransitValue, _ context: DecodingContext, _ path: CodingPathNode) throws -> Any
}

extension Dictionary: TransitCollectionDecodable where Key: Decodable, Value: Decodable {
    static func decodeTransit(from value: TransitValue, _ context: DecodingContext, _ path: CodingPathNode) throws -> Any {
        guard case let .map(m) = value else {
            throw DecodingError.typeMismatch(Self.self, .init(codingPath: path.path, debugDescription: "Expected a map but found \(value.kindName)"))
        }
        var out = [Key: Value](minimumCapacity: m.count)
        for (k, v) in m {
            let key = TransitCodingKey(mapKey: k)
            out[try context.decode(Key.self, from: k, at: path, key: key)] = try context.decode(Value.self, from: v, at: path, key: key)
        }
        return out
    }
}

struct _TransitDecoder: Decoder {
    let context: DecodingContext
    let path: CodingPathNode
    let value: TransitValue

    var codingPath: [CodingKey] { path.path }
    var userInfo: [CodingUserInfoKey: Any] { context.userInfo }

    private func mismatch(_ type: Any.Type, _ expected: String) -> DecodingError {
        if value.isNull {
            return .valueNotFound(type, .init(codingPath: codingPath, debugDescription: "Expected \(expected) but found null"))
        }
        return .typeMismatch(type, .init(codingPath: codingPath, debugDescription: "Expected \(expected) but found \(value.kindName)"))
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case let .map(m) = value else { throw mismatch([String: Any].self, "a map") }
        return KeyedDecodingContainer(TransitKeyedDecodingContainer(context: context, path: path, map: m))
    }

    func unkeyedContainer() throws -> UnkeyedDecodingContainer {
        switch value {
        case let .array(a), let .list(a):
            return TransitUnkeyedDecodingContainer(context: context, path: path, elements: a)
        case let .set(s):
            return TransitUnkeyedDecodingContainer(context: context, path: path, elements: Array(s))
        default:
            throw mismatch([Any].self, "an array, list or set")
        }
    }

    func singleValueContainer() throws -> SingleValueDecodingContainer {
        TransitSingleValueDecodingContainer(context: context, path: path, value: value)
    }
}

struct TransitKeyedDecodingContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let context: DecodingContext
    let path: CodingPathNode
    let map: [TransitValue: TransitValue]

    var codingPath: [CodingKey] { path.path }

    var allKeys: [Key] {
        map.keys.compactMap { context.name(of: $0).flatMap(Key.init(stringValue:)) }
    }

    func contains(_ key: Key) -> Bool { context.lookup(key, in: map) != nil }

    private func value(_ key: Key) throws -> TransitValue {
        guard let v = context.lookup(key, in: map) else {
            throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "No value for key \(key.stringValue)"))
        }
        return v
    }

    func decodeNil(forKey key: Key) throws -> Bool { try value(key).isNull }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try decodeGeneric(type, key) }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try context.bool(value(key), path, key) }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try context.string(value(key), path, key) }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try context.double(value(key), path, key) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { Float(try context.double(value(key), path, key)) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try context.integer(Int.self, value(key), path, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try context.integer(Int8.self, value(key), path, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try context.integer(Int16.self, value(key), path, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try context.integer(Int32.self, value(key), path, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try context.integer(Int64.self, value(key), path, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try context.integer(UInt.self, value(key), path, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try context.integer(UInt8.self, value(key), path, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try context.integer(UInt16.self, value(key), path, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try context.integer(UInt32.self, value(key), path, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try context.integer(UInt64.self, value(key), path, key) }

    // One lookup instead of the three of the default implementations.
    @inline(__always)
    private func present(_ key: Key) -> TransitValue? {
        guard let v = context.lookup(key, in: map), !v.isNull else { return nil }
        return v
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let v = present(key) else { return nil }
        return try context.decode(type, from: v, at: path, key: key)
    }
    func decodeIfPresent(_ type: Bool.Type, forKey key: Key) throws -> Bool? {
        guard let v = present(key) else { return nil }
        return try context.bool(v, path, key)
    }
    func decodeIfPresent(_ type: String.Type, forKey key: Key) throws -> String? {
        guard let v = present(key) else { return nil }
        return try context.string(v, path, key)
    }
    func decodeIfPresent(_ type: Double.Type, forKey key: Key) throws -> Double? {
        guard let v = present(key) else { return nil }
        return try context.double(v, path, key)
    }
    func decodeIfPresent(_ type: Float.Type, forKey key: Key) throws -> Float? {
        guard let v = present(key) else { return nil }
        return Float(try context.double(v, path, key))
    }
    func decodeIfPresent(_ type: Int.Type, forKey key: Key) throws -> Int? {
        guard let v = present(key) else { return nil }
        return try context.integer(Int.self, v, path, key)
    }
    func decodeIfPresent(_ type: Int8.Type, forKey key: Key) throws -> Int8? {
        guard let v = present(key) else { return nil }
        return try context.integer(Int8.self, v, path, key)
    }
    func decodeIfPresent(_ type: Int16.Type, forKey key: Key) throws -> Int16? {
        guard let v = present(key) else { return nil }
        return try context.integer(Int16.self, v, path, key)
    }
    func decodeIfPresent(_ type: Int32.Type, forKey key: Key) throws -> Int32? {
        guard let v = present(key) else { return nil }
        return try context.integer(Int32.self, v, path, key)
    }
    func decodeIfPresent(_ type: Int64.Type, forKey key: Key) throws -> Int64? {
        guard let v = present(key) else { return nil }
        return try context.integer(Int64.self, v, path, key)
    }
    func decodeIfPresent(_ type: UInt.Type, forKey key: Key) throws -> UInt? {
        guard let v = present(key) else { return nil }
        return try context.integer(UInt.self, v, path, key)
    }
    func decodeIfPresent(_ type: UInt8.Type, forKey key: Key) throws -> UInt8? {
        guard let v = present(key) else { return nil }
        return try context.integer(UInt8.self, v, path, key)
    }
    func decodeIfPresent(_ type: UInt16.Type, forKey key: Key) throws -> UInt16? {
        guard let v = present(key) else { return nil }
        return try context.integer(UInt16.self, v, path, key)
    }
    func decodeIfPresent(_ type: UInt32.Type, forKey key: Key) throws -> UInt32? {
        guard let v = present(key) else { return nil }
        return try context.integer(UInt32.self, v, path, key)
    }
    func decodeIfPresent(_ type: UInt64.Type, forKey key: Key) throws -> UInt64? {
        guard let v = present(key) else { return nil }
        return try context.integer(UInt64.self, v, path, key)
    }

    private func decodeGeneric<T: Decodable>(_ type: T.Type, _ key: Key) throws -> T {
        try context.decode(type, from: value(key), at: path, key: key)
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> {
        try _TransitDecoder(context: context, path: path.appending(key), value: value(key)).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> UnkeyedDecodingContainer {
        try _TransitDecoder(context: context, path: path.appending(key), value: value(key)).unkeyedContainer()
    }

    func superDecoder() throws -> Decoder {
        let v = context.lookup(TransitCodingKey.super, in: map) ?? .null
        return _TransitDecoder(context: context, path: path.appending(TransitCodingKey.super), value: v)
    }

    func superDecoder(forKey key: Key) throws -> Decoder {
        _TransitDecoder(context: context, path: path.appending(key), value: context.lookup(key, in: map) ?? .null)
    }
}

struct TransitUnkeyedDecodingContainer: UnkeyedDecodingContainer {
    let context: DecodingContext
    let path: CodingPathNode
    let elements: [TransitValue]
    private(set) var currentIndex = 0

    init(context: DecodingContext, path: CodingPathNode, elements: [TransitValue]) {
        self.context = context
        self.path = path
        self.elements = elements
    }

    var codingPath: [CodingKey] { path.path }
    var count: Int? { elements.count }
    var isAtEnd: Bool { currentIndex >= elements.count }

    private var currentKey: TransitCodingKey { TransitCodingKey(index: currentIndex) }

    private func current(_ type: Any.Type) throws -> TransitValue {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(type, .init(codingPath: path.appending(currentKey).path,
                                                          debugDescription: "Unkeyed container is at end"))
        }
        return elements[currentIndex]
    }

    mutating func decodeNil() throws -> Bool {
        guard try current(Any?.self).isNull else { return false }
        currentIndex += 1
        return true
    }

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let v = try context.decode(type, from: current(type), at: path, key: currentKey)
        currentIndex += 1
        return v
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool {
        let v = try context.bool(current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: String.Type) throws -> String {
        let v = try context.string(current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: Double.Type) throws -> Double {
        let v = try context.double(current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: Float.Type) throws -> Float {
        let v = Float(try context.double(current(type), path, currentKey))
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: Int.Type) throws -> Int {
        let v = try context.integer(Int.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: Int8.Type) throws -> Int8 {
        let v = try context.integer(Int8.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: Int16.Type) throws -> Int16 {
        let v = try context.integer(Int16.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: Int32.Type) throws -> Int32 {
        let v = try context.integer(Int32.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: Int64.Type) throws -> Int64 {
        let v = try context.integer(Int64.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: UInt.Type) throws -> UInt {
        let v = try context.integer(UInt.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 {
        let v = try context.integer(UInt8.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 {
        let v = try context.integer(UInt16.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 {
        let v = try context.integer(UInt32.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 {
        let v = try context.integer(UInt64.self, current(type), path, currentKey)
        currentIndex += 1
        return v
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws -> KeyedDecodingContainer<NestedKey> {
        let c = try _TransitDecoder(context: context, path: path.appending(currentKey), value: current(type)).container(keyedBy: type)
        currentIndex += 1
        return c
    }

    mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer {
        let c = try _TransitDecoder(context: context, path: path.appending(currentKey), value: current([Any].self)).unkeyedContainer()
        currentIndex += 1
        return c
    }

    mutating func superDecoder() throws -> Decoder {
        let d = _TransitDecoder(context: context, path: path.appending(currentKey), value: try current(Any.self))
        currentIndex += 1
        return d
    }
}

struct TransitSingleValueDecodingContainer: SingleValueDecodingContainer {
    let context: DecodingContext
    let path: CodingPathNode
    let value: TransitValue

    var codingPath: [CodingKey] { path.path }

    func decodeNil() -> Bool { value.isNull }

    func decode<T: Decodable>(_ type: T.Type) throws -> T { try decodeGeneric(type) }
    func decode(_ type: Bool.Type) throws -> Bool { try context.bool(value, path, nil) }
    func decode(_ type: String.Type) throws -> String { try context.string(value, path, nil) }
    func decode(_ type: Double.Type) throws -> Double { try context.double(value, path, nil) }
    func decode(_ type: Float.Type) throws -> Float { Float(try context.double(value, path, nil)) }
    func decode(_ type: Int.Type) throws -> Int { try context.integer(Int.self, value, path, nil) }
    func decode(_ type: Int8.Type) throws -> Int8 { try context.integer(Int8.self, value, path, nil) }
    func decode(_ type: Int16.Type) throws -> Int16 { try context.integer(Int16.self, value, path, nil) }
    func decode(_ type: Int32.Type) throws -> Int32 { try context.integer(Int32.self, value, path, nil) }
    func decode(_ type: Int64.Type) throws -> Int64 { try context.integer(Int64.self, value, path, nil) }
    func decode(_ type: UInt.Type) throws -> UInt { try context.integer(UInt.self, value, path, nil) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try context.integer(UInt8.self, value, path, nil) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try context.integer(UInt16.self, value, path, nil) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try context.integer(UInt32.self, value, path, nil) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try context.integer(UInt64.self, value, path, nil) }

    private func decodeGeneric<T: Decodable>(_ type: T.Type) throws -> T {
        try context.decode(type, from: value, at: path, key: nil)
    }
}

// MARK: - Codable conformances of the library's types

// Keyword, Symbol, BigInt, BigDecimal and TransitURI are written as strings
// by other encoders (JSONEncoder, PropertyListEncoder, ...). The Transit
// coders never call these: they handle the types natively.

extension Keyword: Codable {
    public init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

extension Symbol: Codable {
    public init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

extension TransitURI: Codable {
    public init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

extension BigInt: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let v = BigInt(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid integer \(s)")
        }
        self = v
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

extension BigDecimal: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let v = BigDecimal(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid decimal \(s)")
        }
        self = v
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

extension Ratio: Codable {
    /// Other coders read and write a ratio as the string `"1/3"`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let n = BigInt(String(parts[0])), let d = BigInt(String(parts[1])),
              let r = Ratio(numerator: n, denominator: d)
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid ratio \(s)") }
        self = r
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

// TransitValue, Link and TaggedValue can be properties of Codable types,
// but only the Transit coders can write and read them.

private func transitOnlyEncode(_ value: TransitValue, _ encoder: Encoder) throws {
    if let e = encoder as? TransitValueEncoder {
        try e.encodeTransitValue(value)
        return
    }
    throw EncodingError.invalidValue(value, .init(codingPath: encoder.codingPath,
                                                  debugDescription: "Transit values can only be encoded with TransitEncoder"))
}

private func transitOnlyDecode(_ decoder: Decoder) throws -> TransitValue {
    if let d = decoder as? _TransitDecoder { return d.value }
    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                            debugDescription: "Transit values can only be decoded with TransitDecoder"))
}

extension TransitValue: Codable {
    public init(from decoder: Decoder) throws { self = try transitOnlyDecode(decoder) }
    public func encode(to encoder: Encoder) throws { try transitOnlyEncode(self, encoder) }
}

extension Link: Codable {
    public init(from decoder: Decoder) throws {
        let v = try transitOnlyDecode(decoder)
        guard case let .link(l) = v else {
            throw DecodingError.typeMismatch(Link.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected a link but found \(v.kindName)"))
        }
        self = l
    }

    public func encode(to encoder: Encoder) throws { try transitOnlyEncode(.link(self), encoder) }
}

extension TaggedValue: Codable {
    public init(from decoder: Decoder) throws {
        let v = try transitOnlyDecode(decoder)
        guard case let .tagged(t) = v else {
            throw DecodingError.typeMismatch(TaggedValue.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected a tagged value but found \(v.kindName)"))
        }
        self = t
    }

    public func encode(to encoder: Encoder) throws { try transitOnlyEncode(.tagged(self), encoder) }
}
