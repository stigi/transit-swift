import Foundation

/// A type that can be written as Transit.
///
/// Conform your own types to write them with ``TransitWriter``. A custom
/// extension type usually returns a ``TaggedValue``:
///
/// ```swift
/// struct Point: TransitValueConvertible {
///     var x, y: Int64
///     var transitValue: TransitValue {
///         .tagged(TaggedValue(tag: "point", rep: [.int(x), .int(y)]))
///     }
/// }
/// ```
public protocol TransitValueConvertible {
    var transitValue: TransitValue { get }
}

/// A type that can be built from a decoded ``TransitValue``.
public protocol TransitValueDecodable {
    init(transitValue: TransitValue) throws
}

extension TransitValue: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { self }
    public init(transitValue: TransitValue) { self = transitValue }
}

private func mismatch(_ type: Any.Type, _ value: TransitValue) -> TransitError {
    .conversionFailed("Cannot convert \(value) to \(type)")
}

extension Bool: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .bool(self) }
    public init(transitValue v: TransitValue) throws {
        guard let b = v.boolValue else { throw mismatch(Bool.self, v) }
        self = b
    }
}

extension String: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .string(self) }
    public init(transitValue v: TransitValue) throws {
        guard let s = v.stringValue else { throw mismatch(String.self, v) }
        self = s
    }
}

extension Double: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .double(self) }
    public init(transitValue v: TransitValue) throws {
        guard let d = v.doubleValue else { throw mismatch(Double.self, v) }
        self = d
    }
}

extension Float: TransitValueConvertible {
    public var transitValue: TransitValue { .double(Double(self)) }
}

extension Int: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .int(Int64(self)) }
    public init(transitValue v: TransitValue) throws {
        guard let i = v.intValue else { throw mismatch(Int.self, v) }
        self = i
    }
}

extension Int64: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .int(self) }
    public init(transitValue v: TransitValue) throws {
        guard let i = v.int64Value else { throw mismatch(Int64.self, v) }
        self = i
    }
}

extension Int32: TransitValueConvertible {
    public var transitValue: TransitValue { .int(Int64(self)) }
}

extension UInt64: TransitValueConvertible {
    /// Values above `Int64.max` are written as arbitrary-precision integers.
    public var transitValue: TransitValue {
        if let i = Int64(exactly: self) { return .int(i) }
        return .bigInt(BigInt(self))
    }
}

extension Date: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .date(self) }
    public init(transitValue v: TransitValue) throws {
        guard let d = v.dateValue else { throw mismatch(Date.self, v) }
        self = d
    }
}

extension UUID: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .uuid(self) }
    public init(transitValue v: TransitValue) throws {
        guard let u = v.uuidValue else { throw mismatch(UUID.self, v) }
        self = u
    }
}

extension Data: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .bytes(self) }
    public init(transitValue v: TransitValue) throws {
        guard let d = v.bytesValue else { throw mismatch(Data.self, v) }
        self = d
    }
}

extension URL: TransitValueConvertible {
    public var transitValue: TransitValue { .uri(TransitURI(self)) }
}

extension Decimal: TransitValueConvertible {
    public var transitValue: TransitValue { .bigDecimal(BigDecimal(self)) }
}

extension Keyword: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .keyword(self) }
    public init(transitValue v: TransitValue) throws {
        guard let k = v.keywordValue else { throw mismatch(Keyword.self, v) }
        self = k
    }
}

extension Symbol: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .symbol(self) }
    public init(transitValue v: TransitValue) throws {
        guard let s = v.symbolValue else { throw mismatch(Symbol.self, v) }
        self = s
    }
}

extension Ratio: TransitValueConvertible, TransitValueDecodable {
    public var transitValue: TransitValue { .ratio(self) }
    public init(transitValue v: TransitValue) throws {
        guard let r = v.ratioValue else { throw mismatch(Ratio.self, v) }
        self = r
    }
}

extension Link: TransitValueConvertible {
    public var transitValue: TransitValue { .link(self) }
}

extension TaggedValue: TransitValueConvertible {
    public var transitValue: TransitValue { .tagged(self) }
}

extension Optional: TransitValueConvertible where Wrapped: TransitValueConvertible {
    public var transitValue: TransitValue { self?.transitValue ?? .null }
}

extension Optional: TransitValueDecodable where Wrapped: TransitValueDecodable {
    public init(transitValue v: TransitValue) throws {
        self = v.isNull ? nil : try Wrapped(transitValue: v)
    }
}

extension Array: TransitValueConvertible where Element: TransitValueConvertible {
    public var transitValue: TransitValue { .array(map(\.transitValue)) }
}

extension Array: TransitValueDecodable where Element: TransitValueDecodable {
    /// Accepts arrays and lists.
    public init(transitValue v: TransitValue) throws {
        guard let elements = v.arrayValue else { throw mismatch(Array.self, v) }
        self = try elements.map(Element.init(transitValue:))
    }
}

extension Set: TransitValueConvertible where Element: TransitValueConvertible {
    public var transitValue: TransitValue { .set(Set<TransitValue>(map(\.transitValue))) }
}

extension Set: TransitValueDecodable where Element: TransitValueDecodable {
    public init(transitValue v: TransitValue) throws {
        guard let elements = v.setValue else { throw mismatch(Set.self, v) }
        self = Set(try elements.map(Element.init(transitValue:)))
    }
}

extension Dictionary: TransitValueConvertible where Key: TransitValueConvertible, Value: TransitValueConvertible {
    public var transitValue: TransitValue {
        var m: [TransitValue: TransitValue] = [:]
        m.reserveCapacity(count)
        for (k, v) in self { m[k.transitValue] = v.transitValue }
        return .map(m)
    }
}

extension Dictionary: TransitValueDecodable where Key: TransitValueDecodable, Value: TransitValueDecodable {
    public init(transitValue v: TransitValue) throws {
        guard let m = v.mapValue else { throw mismatch(Dictionary.self, v) }
        self.init(minimumCapacity: m.count)
        for (k, v) in m { self[try Key(transitValue: k)] = try Value(transitValue: v) }
    }
}
