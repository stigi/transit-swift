import Foundation

/// A value that can be represented in Transit.
///
/// `TransitValue` mirrors the Transit semantic types one-to-one: every ground
/// and built-in extension type of the specification has its own case.
/// Values with a tag the reader does not know arrive as ``tagged(_:)`` and
/// are written back unchanged, so unknown data roundtrips.
// Every case is indirect on purpose: a value is then one pointer, and copying
// it is one retain. Without `indirect` the enum is a large multi-payload
// value whose copies switch on the case to retain the payload; reading and
// decoding ran about three times slower that way.
public indirect enum TransitValue: Sendable {
    // Ground types
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case bytes(Data)
    case array([TransitValue])
    case map([TransitValue: TransitValue])

    // Built-in extension types
    case keyword(Keyword)
    case symbol(Symbol)
    case bigInt(BigInt)
    case bigDecimal(BigDecimal)
    case date(Date)
    case uuid(UUID)
    case uri(TransitURI)
    case char(Character)
    case list([TransitValue])
    case set(Set<TransitValue>)
    case link(Link)
    /// A ratio of two integers, as Clojure writes them (tag `ratio`).
    case ratio(Ratio)

    /// A value whose tag has no read handler, or a custom extension value
    /// built by the application.
    case tagged(TaggedValue)
}

// MARK: - Equatable & Hashable

extension TransitValue: Hashable {
    // Map keys are nearly always keywords or strings, so those are handled
    // first, in a function small enough to stay cheap; the full switch needs
    // a large stack frame.
    @inline(__always)
    public static func == (lhs: TransitValue, rhs: TransitValue) -> Bool {
        if case let .keyword(a) = lhs, case let .keyword(b) = rhs { return a == b }
        if case let .string(a) = lhs, case let .string(b) = rhs { return a == b }
        return equalSlow(lhs, rhs)
    }

    @inline(never)
    private static func equalSlow(_ lhs: TransitValue, _ rhs: TransitValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case let (.bool(a), .bool(b)): return a == b
        case let (.int(a), .int(b)): return a == b
        // NaN equals NaN so that values containing it can be compared and
        // used as dictionary keys or set members.
        case let (.double(a), .double(b)): return a == b || (a.isNaN && b.isNaN)
        case let (.string(a), .string(b)): return a == b
        case let (.bytes(a), .bytes(b)): return a == b
        case let (.array(a), .array(b)): return a == b
        case let (.map(a), .map(b)): return a == b
        case let (.keyword(a), .keyword(b)): return a == b
        case let (.symbol(a), .symbol(b)): return a == b
        case let (.bigInt(a), .bigInt(b)): return a == b
        case let (.bigDecimal(a), .bigDecimal(b)): return a == b
        case let (.date(a), .date(b)): return a == b
        case let (.uuid(a), .uuid(b)): return a == b
        case let (.uri(a), .uri(b)): return a == b
        case let (.char(a), .char(b)): return a == b
        case let (.list(a), .list(b)): return a == b
        case let (.set(a), .set(b)): return a == b
        case let (.link(a), .link(b)): return a == b
        case let (.ratio(a), .ratio(b)): return a == b
        case let (.tagged(a), .tagged(b)): return a == b
        default: return false
        }
    }

    @inline(__always)
    public func hash(into hasher: inout Hasher) {
        if case let .keyword(v) = self {
            hasher.combine(8)
            hasher.combine(v)
        } else {
            hashSlow(into: &hasher)
        }
    }

    @inline(never)
    private func hashSlow(into hasher: inout Hasher) {
        switch self {
        case .null: hasher.combine(0)
        case let .bool(v): hasher.combine(1); hasher.combine(v)
        case let .int(v): hasher.combine(2); hasher.combine(v)
        case let .double(v): hasher.combine(3); hasher.combine(v.isNaN ? Double.nan : v)
        case let .string(v): hasher.combine(4); hasher.combine(v)
        case let .bytes(v): hasher.combine(5); hasher.combine(v)
        case let .array(v): hasher.combine(6); hasher.combine(v)
        case let .map(v): hasher.combine(7); hasher.combine(v)
        case let .keyword(v): hasher.combine(8); hasher.combine(v)
        case let .symbol(v): hasher.combine(9); hasher.combine(v)
        case let .bigInt(v): hasher.combine(10); hasher.combine(v)
        case let .bigDecimal(v): hasher.combine(11); hasher.combine(v)
        case let .date(v): hasher.combine(12); hasher.combine(v)
        case let .uuid(v): hasher.combine(13); hasher.combine(v)
        case let .uri(v): hasher.combine(14); hasher.combine(v)
        case let .char(v): hasher.combine(15); hasher.combine(v)
        case let .list(v): hasher.combine(16); hasher.combine(v)
        case let .set(v): hasher.combine(17); hasher.combine(v)
        case let .link(v): hasher.combine(18); hasher.combine(v)
        case let .ratio(v): hasher.combine(20); hasher.combine(v)
        case let .tagged(v): hasher.combine(19); hasher.combine(v)
        }
    }
}

// MARK: - Convenience accessors

extension TransitValue {
    public var isNull: Bool { if case .null = self { return true }; return false }

    /// The Transit type, for error messages: "a keyword", "a map", ...
    var kindName: String {
        switch self {
        case .null: return "null"
        case .bool: return "a boolean"
        case .int: return "an integer"
        case .double: return "a float"
        case .string: return "a string"
        case .bytes: return "bytes"
        case .array: return "an array"
        case .map: return "a map"
        case .keyword: return "a keyword"
        case .symbol: return "a symbol"
        case .bigInt: return "a big integer"
        case .bigDecimal: return "a big decimal"
        case .date: return "a point in time"
        case .uuid: return "a UUID"
        case .uri: return "a URI"
        case .char: return "a character"
        case .list: return "a list"
        case .set: return "a set"
        case .link: return "a link"
        case .ratio: return "a ratio"
        case let .tagged(t): return "a value tagged \(t.tag)"
        }
    }

    public var boolValue: Bool? { if case let .bool(v) = self { return v }; return nil }

    /// The value as an `Int64`, for `.int` and for `.bigInt` values that fit.
    public var int64Value: Int64? {
        switch self {
        case let .int(v): return v
        case let .bigInt(v): return v.int64Value
        default: return nil
        }
    }

    /// The value as an `Int`, for integer values that fit.
    public var intValue: Int? { int64Value.flatMap { Int(exactly: $0) } }

    /// The value as a `Double`, for `.double` and `.int` values.
    public var doubleValue: Double? {
        switch self {
        case let .double(v): return v
        case let .int(v): return Double(v)
        default: return nil
        }
    }

    public var stringValue: String? { if case let .string(v) = self { return v }; return nil }
    public var bytesValue: Data? { if case let .bytes(v) = self { return v }; return nil }
    public var keywordValue: Keyword? { if case let .keyword(v) = self { return v }; return nil }
    public var symbolValue: Symbol? { if case let .symbol(v) = self { return v }; return nil }
    public var dateValue: Date? { if case let .date(v) = self { return v }; return nil }
    public var uuidValue: UUID? { if case let .uuid(v) = self { return v }; return nil }
    public var uriValue: TransitURI? { if case let .uri(v) = self { return v }; return nil }
    public var charValue: Character? { if case let .char(v) = self { return v }; return nil }
    public var linkValue: Link? { if case let .link(v) = self { return v }; return nil }
    public var ratioValue: Ratio? { if case let .ratio(v) = self { return v }; return nil }
    public var taggedValue: TaggedValue? { if case let .tagged(v) = self { return v }; return nil }
    public var mapValue: [TransitValue: TransitValue]? { if case let .map(v) = self { return v }; return nil }
    public var setValue: Set<TransitValue>? { if case let .set(v) = self { return v }; return nil }

    /// The elements of an `.array` or `.list`.
    public var arrayValue: [TransitValue]? {
        switch self {
        case let .array(v), let .list(v): return v
        default: return nil
        }
    }

    /// Looks up `key` in a `.map`. Returns `nil` for other cases or a missing key.
    public subscript(key: TransitValue) -> TransitValue? {
        guard case let .map(m) = self else { return nil }
        return m[key]
    }

    /// Looks up the keyword `key` (without the leading colon) in a `.map`.
    public subscript(keyword key: String) -> TransitValue? {
        self[.keyword(Keyword(key))]
    }

    /// Returns the element at `index` of an `.array` or `.list`, or `nil`.
    public subscript(index: Int) -> TransitValue? {
        guard let elements = arrayValue, elements.indices.contains(index) else { return nil }
        return elements[index]
    }
}

// MARK: - Literals

extension TransitValue: ExpressibleByNilLiteral {
    public init(nilLiteral: ()) { self = .null }
}

extension TransitValue: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension TransitValue: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int64) { self = .int(value) }
}

extension TransitValue: ExpressibleByFloatLiteral {
    public init(floatLiteral value: Double) { self = .double(value) }
}

extension TransitValue: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
}

extension TransitValue: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: TransitValue...) { self = .array(elements) }
}

extension TransitValue: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (TransitValue, TransitValue)...) {
        self = .map(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}

// MARK: - Description

extension TransitValue: CustomStringConvertible {
    /// An EDN-like rendering, for debugging.
    public var description: String {
        switch self {
        case .null: return "nil"
        case let .bool(v): return String(v)
        case let .int(v): return String(v)
        case let .double(v): return String(v)
        case let .string(v): return String(reflecting: v)
        case let .bytes(v): return "#bytes \"\(v.base64EncodedString())\""
        case let .array(v): return "[" + v.map(\.description).joined(separator: " ") + "]"
        case let .list(v): return "(" + v.map(\.description).joined(separator: " ") + ")"
        case let .set(v): return "#{" + v.map(\.description).joined(separator: " ") + "}"
        case let .map(v): return "{" + v.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + "}"
        case let .keyword(v): return ":" + v.rawValue
        case let .symbol(v): return v.rawValue
        case let .bigInt(v): return v.description + "N"
        case let .bigDecimal(v): return v.description + "M"
        case let .date(v): return "#inst \"\(TransitDate.rfc3339(millis: TransitDate.millis(v)))\""
        case let .uuid(v): return "#uuid \"\(v.uuidString.lowercased())\""
        case let .uri(v): return "#uri \"\(v.rawValue)\""
        case let .char(v): return "\\" + String(v)
        case let .link(v): return "#link \(v)"
        case let .ratio(v): return v.description
        case let .tagged(v): return "#\(v.tag) \(v.rep)"
        }
    }
}
