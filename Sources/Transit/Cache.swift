/// Cache codes, as defined in the "Caching" section of the specification.
enum CacheCode {
    static let digits = 44
    static let baseChar: UInt8 = 48
    /// 44 * 44: the number of distinct one- and two-digit codes.
    static let size = digits * digits
    static let minCacheableLength = 4

    static func code(for index: Int) -> String {
        let hi = index / digits
        let lo = index % digits
        if hi == 0 {
            return String(decoding: [UInt8(ascii: "^"), UInt8(lo) + baseChar], as: UTF8.self)
        }
        return String(decoding: [UInt8(ascii: "^"), UInt8(hi) + baseChar, UInt8(lo) + baseChar], as: UTF8.self)
    }

    /// Decodes the digits that follow `^`. Returns nil if they are not a valid code.
    @inline(__always)
    static func index<C: Collection>(digits code: C) -> Int? where C.Element == UInt8 {
        var it = code.makeIterator()
        guard let first = it.next(), first >= baseChar, first < baseChar + UInt8(digits) else { return nil }
        guard let second = it.next() else { return Int(first - baseChar) }
        guard second >= baseChar, second < baseChar + UInt8(digits), it.next() == nil else { return nil }
        return Int(first - baseChar) * digits + Int(second - baseChar)
    }

    /// Whether a string as written on the wire is a cache candidate.
    @inline(__always)
    static func isCacheable<C: Collection>(_ utf8: C, asMapKey: Bool) -> Bool where C.Element == UInt8 {
        guard utf8.count >= minCacheableLength else { return false }
        if asMapKey { return true }
        var it = utf8.makeIterator()
        guard it.next() == UInt8(ascii: "~"), let second = it.next() else { return false }
        return second == UInt8(ascii: "#") || second == UInt8(ascii: ":") || second == UInt8(ascii: "$")
    }
}

/// Write-side cache: maps strings already written to their cache code.
struct WriteCache {
    private var codes: [String: String] = [:]
    private var index = 0

    /// Returns the string to emit: the original on first sight, its code afterwards.
    @inline(__always)
    mutating func cache(_ s: String, asMapKey: Bool) -> String {
        guard CacheCode.isCacheable(s.utf8, asMapKey: asMapKey) else { return s }
        if let code = codes[s] { return code }
        if index == CacheCode.size {
            codes.removeAll(keepingCapacity: true)
            index = 0
        }
        codes[s] = CacheCode.code(for: index)
        index += 1
        return s
    }
}

/// Read-side cache: the decoded values of cacheable strings, by index.
struct ReadCache {
    private var entries: [ParsedString] = []
    private var index = 0

    init() { entries.reserveCapacity(64) }

    @inline(__always)
    mutating func add(_ value: ParsedString) {
        if index == CacheCode.size { index = 0 }
        if index < entries.count {
            entries[index] = value
        } else {
            entries.append(value)
        }
        index += 1
    }

    @inline(__always)
    func lookup(_ i: Int) -> ParsedString? {
        i < index ? entries[i] : nil
    }
}

/// The meaning of a string read from the wire.
enum ParsedString {
    case value(TransitValue)
    /// `"~#tag"`: the first element of a tagged array or the key of a tagged map.
    case tag(String)
    /// `"^ "`: the first element of an array that encodes a map.
    case mapMarker
}
