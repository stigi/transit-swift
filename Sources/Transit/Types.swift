import Foundation

/// A Transit keyword (tag `:`), e.g. `:user/name`. `rawValue` has no leading colon.
public struct Keyword: Hashable, Sendable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public init(namespace: String?, name: String) {
        self.rawValue = namespace.map { "\($0)/\(name)" } ?? name
    }

    /// The part before the first `/`, if any.
    public var namespace: String? { splitNamespace(rawValue).namespace }
    /// The part after the first `/`, or the whole value.
    public var name: String { splitNamespace(rawValue).name }

    public var description: String { ":" + rawValue }
}

/// A Transit symbol (tag `$`), e.g. `clojure.core/map`.
public struct Symbol: Hashable, Sendable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public init(namespace: String?, name: String) {
        self.rawValue = namespace.map { "\($0)/\(name)" } ?? name
    }

    public var namespace: String? { splitNamespace(rawValue).namespace }
    public var name: String { splitNamespace(rawValue).name }

    public var description: String { rawValue }
}

private func splitNamespace(_ s: String) -> (namespace: String?, name: String) {
    // "/" on its own is a valid name (clojure.core//), so only split when
    // there is something on both sides.
    guard s.count > 1, let slash = s.firstIndex(of: "/"), slash != s.startIndex else {
        return (nil, s)
    }
    let name = s[s.index(after: slash)...]
    if name.isEmpty { return (nil, s) }
    return (String(s[..<slash]), String(name))
}

/// An arbitrary-precision integer (tag `n`).
///
/// Swift has no built-in big integer type, so the value is kept as its
/// canonical decimal string. Use ``int64Value`` when it fits.
public struct BigInt: Hashable, Sendable, CustomStringConvertible {
    /// Canonical decimal representation: optional `-`, no leading zeros.
    public let description: String

    /// Parses a decimal integer such as `"-123"` or `"+0042"`.
    public init?(_ string: String) {
        var s = Substring(string)
        var negative = false
        if let first = s.first, first == "-" || first == "+" {
            negative = first == "-"
            s = s.dropFirst()
        }
        guard !s.isEmpty, s.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        let digits = s.drop(while: { $0 == "0" })
        if digits.isEmpty {
            description = "0"
        } else {
            description = (negative ? "-" : "") + digits
        }
    }

    public init(_ value: Int64) { description = String(value) }

    public init<T: BinaryInteger>(_ value: T) { description = String(value) }

    public var int64Value: Int64? { Int64(description) }
    public var isNegative: Bool { description.hasPrefix("-") }
}

/// An arbitrary-precision decimal (tag `f`), kept as its decimal string.
///
/// Equality compares the string, so `1.50` and `1.5` are different values,
/// like `BigDecimal` on the JVM.
public struct BigDecimal: Hashable, Sendable, CustomStringConvertible {
    public let description: String

    /// Accepts decimal numbers such as `"-1.5"`, `"10"` or `"1.2E-5"`.
    public init?(_ string: String) {
        guard BigDecimal.isValid(string) else { return nil }
        description = string
    }

    public init(_ decimal: Decimal) { description = decimal.description }

    /// Foundation's `Decimal` holds 38 significant digits; longer values lose precision.
    public var decimalValue: Decimal? { Decimal(string: description, locale: Locale(identifier: "en_US_POSIX")) }

    public var doubleValue: Double? { Double(description) }

    private static func isValid(_ s: String) -> Bool {
        var it = s.utf8.makeIterator()
        var c = it.next()
        if c == UInt8(ascii: "-") || c == UInt8(ascii: "+") { c = it.next() }
        var digits = 0
        while let d = c, d >= 0x30, d <= 0x39 { digits += 1; c = it.next() }
        if c == UInt8(ascii: ".") {
            c = it.next()
            while let d = c, d >= 0x30, d <= 0x39 { digits += 1; c = it.next() }
        }
        guard digits > 0 else { return false }
        if c == UInt8(ascii: "e") || c == UInt8(ascii: "E") {
            c = it.next()
            if c == UInt8(ascii: "-") || c == UInt8(ascii: "+") { c = it.next() }
            var exp = 0
            while let d = c, d >= 0x30, d <= 0x39 { exp += 1; c = it.next() }
            guard exp > 0 else { return false }
        }
        return c == nil
    }
}

/// A URI (tag `r`), kept as its string.
///
/// `URL` rejects some valid IRIs (for example non-ASCII host names), so the
/// string is kept as written. ``url`` converts when possible.
public struct TransitURI: Hashable, Sendable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public init(_ url: URL) { self.rawValue = url.absoluteString }

    public var url: URL? { URL(string: rawValue) }
    public var description: String { rawValue }
}

/// A hypermedia link (tag `link`), as in Collection+JSON.
public struct Link: Hashable, Sendable, CustomStringConvertible {
    public enum Render: String, Hashable, Sendable {
        case link
        case image
    }

    public var href: TransitURI
    public var rel: String
    public var name: String?
    public var prompt: String?
    public var render: Render?

    public init(href: TransitURI, rel: String, name: String? = nil, prompt: String? = nil, render: Render? = nil) {
        self.href = href
        self.rel = rel
        self.name = name
        self.prompt = prompt
        self.render = render
    }

    /// The map representation written on the wire.
    public var rep: TransitValue {
        var m: [TransitValue: TransitValue] = [
            "href": .uri(href),
            "rel": .string(rel),
        ]
        if let name { m["name"] = .string(name) }
        if let prompt { m["prompt"] = .string(prompt) }
        if let render { m["render"] = .string(render.rawValue) }
        return .map(m)
    }

    /// Builds a link from its map representation.
    public init?(rep: TransitValue) {
        guard case let .map(m) = rep else { return nil }
        let href: TransitURI
        switch m["href"] {
        case let .uri(u)?: href = u
        case let .string(s)?: href = TransitURI(s)
        default: return nil
        }
        guard let rel = m["rel"]?.stringValue else { return nil }
        self.href = href
        self.rel = rel
        self.name = m["name"]?.stringValue
        self.prompt = m["prompt"]?.stringValue
        self.render = m["render"]?.stringValue.flatMap(Render.init(rawValue:))
    }

    public var description: String { rep.description }
}

/// A tag and representation without a read handler, or an application
/// extension value.
///
/// A one-character tag with a string rep is written in string form
/// (`"~Xrep"`); every other tagged value is written as `["~#tag", rep]`.
public struct TaggedValue: Hashable, Sendable, CustomStringConvertible {
    public var tag: String
    public var rep: TransitValue

    public init(tag: String, rep: TransitValue) {
        self.tag = tag
        self.rep = rep
    }

    public var description: String { "#\(tag) \(rep)" }
}
