import Foundation

/// A Transit keyword (tag `:`), e.g. `:user/name`. `rawValue` has no leading colon.
///
/// Keywords are interned: every `Keyword` with the same text shares one
/// storage object, so comparing and hashing keywords costs a pointer
/// comparison and the text, namespace and name are kept only once. Interned
/// storage is released when the last `Keyword` using it goes away, so
/// reading untrusted input cannot make the table grow without bound.
///
/// Any text is accepted, as in Clojure, where `(keyword "a b")` is a valid
/// value. Use ``init(validating:)`` or ``isValid`` to check a keyword against
/// the EDN rules, or turn on name validation in ``TransitReader`` and
/// ``TransitWriter``.
public struct Keyword: Hashable, Sendable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    private let storage: KeywordStorage

    public init(_ rawValue: String) { storage = KeywordTable.shared.intern(rawValue) }
    private init(storage: KeywordStorage) { self.storage = storage }

    /// The keyword for `rawValue` if one exists right now, without creating it.
    /// A keyword that does not exist cannot be a key in any map.
    static func existing(_ rawValue: String) -> Keyword? {
        KeywordTable.shared.existing(rawValue).map(Keyword.init(storage:))
    }
    public init(rawValue: String) { self.init(rawValue) }
    public init(stringLiteral value: String) { self.init(value) }
    public init(namespace: String?, name: String) {
        self.init(namespace.map { "\($0)/\(name)" } ?? name)
    }

    /// Creates a keyword after checking it against the EDN rules (see ``isValid(_:)``).
    /// - Throws: ``TransitError/invalidKeyword(_:)``.
    public init(validating rawValue: String) throws {
        guard Keyword.isValid(rawValue) else { throw TransitError.invalidKeyword(rawValue) }
        self.init(rawValue)
    }

    /// The text without the leading colon.
    public var rawValue: String { storage.rawValue }
    /// The part before the first `/`, if any.
    public var namespace: String? { storage.namespace }
    /// The part after the first `/`, or the whole value.
    public var name: String { storage.name }

    public var description: String { ":" + storage.rawValue }

    /// Whether this keyword follows the EDN rules (see ``isValid(_:)``).
    public var isValid: Bool { Keyword.isValid(rawValue) }

    /// Whether `rawValue` (without the colon) is a valid EDN keyword.
    ///
    /// The rules are those of EDN symbols: a name, or a namespace and a name
    /// separated by one `/`. Each part starts with a letter or one of
    /// `* + ! - _ ? $ % & = < > .`, not with a digit, and not with `-`, `+`
    /// or `.` followed by a digit. Later characters may also be digits, `:`
    /// and `#`. Non-ASCII letters are accepted. Unlike symbols, `/` on its own
    /// is not a valid keyword.
    public static func isValid(_ rawValue: String) -> Bool {
        NameRules.isValid(rawValue, keyword: true)
    }

    public static func == (lhs: Keyword, rhs: Keyword) -> Bool { lhs.storage === rhs.storage }

    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(storage)) }
}

/// A Transit symbol (tag `$`), e.g. `clojure.core/map`.
///
/// Any text is accepted. Use ``init(validating:)`` or ``isValid`` to check a
/// symbol against the EDN rules.
public struct Symbol: Hashable, Sendable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public init(namespace: String?, name: String) {
        self.rawValue = namespace.map { "\($0)/\(name)" } ?? name
    }

    /// Creates a symbol after checking it against the EDN rules (see ``isValid(_:)``).
    /// - Throws: ``TransitError/invalidSymbol(_:)``.
    public init(validating rawValue: String) throws {
        guard Symbol.isValid(rawValue) else { throw TransitError.invalidSymbol(rawValue) }
        self.rawValue = rawValue
    }

    public var namespace: String? { splitNamespace(rawValue).namespace }
    public var name: String { splitNamespace(rawValue).name }

    public var description: String { rawValue }

    /// Whether this symbol follows the EDN rules (see ``isValid(_:)``).
    public var isValid: Bool { Symbol.isValid(rawValue) }

    /// Whether `rawValue` is a valid EDN symbol: the rules of
    /// ``Keyword/isValid(_:)``, except that `/` on its own and a name of `/`
    /// (as in `clojure.core//`) are valid, and `nil`, `true` and `false` are not.
    public static func isValid(_ rawValue: String) -> Bool {
        NameRules.isValid(rawValue, keyword: false)
    }
}

func splitNamespace(_ s: String) -> (namespace: String?, name: String) {
    // "/" on its own is a valid name (clojure.core//), so only split when
    // there is something on both sides.
    guard s.utf8.count > 1, let slash = s.firstIndex(of: "/"), slash != s.startIndex else {
        return (nil, s)
    }
    let name = s[s.index(after: slash)...]
    if name.isEmpty { return (nil, s) }
    return (String(s[..<slash]), String(name))
}

// MARK: - Validation

enum NameRules {
    static func isValid(_ s: String, keyword: Bool) -> Bool {
        if s == "/" { return !keyword }
        if !keyword && (s == "nil" || s == "true" || s == "false") { return false }
        guard let slash = s.firstIndex(of: "/") else { return isValidPart(s[...]) }
        let namespace = s[..<slash]
        let name = s[s.index(after: slash)...]
        if name == "/" && !keyword { return isValidPart(namespace) }
        return isValidPart(namespace) && isValidPart(name)
    }

    private static func isValidPart(_ part: Substring) -> Bool {
        var it = part.unicodeScalars.makeIterator()
        guard let first = it.next(), !isDigit(first), isConstituent(first) else { return false }
        if let second = it.next() {
            if (first == "-" || first == "+" || first == ".") && isDigit(second) { return false }
            guard isLaterConstituent(second) else { return false }
        }
        while let c = it.next() {
            guard isLaterConstituent(c) else { return false }
        }
        return true
    }

    private static func isDigit(_ c: Unicode.Scalar) -> Bool { c >= "0" && c <= "9" }

    private static func isConstituent(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "a"..."z", "A"..."Z", "0"..."9",
             "*", "+", "!", "-", "_", "?", "$", "%", "&", "=", "<", ">", ".":
            return true
        default:
            return c.value >= 0x80 && (c.properties.isAlphabetic || c.properties.numericType != nil)
        }
    }

    private static func isLaterConstituent(_ c: Unicode.Scalar) -> Bool {
        isConstituent(c) || c == ":" || c == "#"
    }
}

// MARK: - Interning

/// The shared text of one interned keyword.
final class KeywordStorage: Sendable {
    let rawValue: String
    let namespace: String?
    let name: String

    init(_ rawValue: String) {
        self.rawValue = rawValue
        (namespace, name) = splitNamespace(rawValue)
    }
}

/// The intern table.
///
/// It holds its entries strongly and, as it grows, drops the ones no
/// `Keyword` refers to any more. So keywords read from untrusted input don't
/// accumulate: the table holds at most about twice the keywords in use.
///
/// Weak entries would free unused keywords at once, but they give every
/// keyword's storage a side table, which makes each retain and release of
/// a keyword several times slower: a fifth of the time `TransitDecoder`
/// spent decoding typical records.
final class KeywordTable: @unchecked Sendable {
    static let shared = KeywordTable()

    /// Purge when the table reaches this many entries.
    private static let minimumPurgeThreshold = 4096

    private let lock = NSLock()
    private var entries: [String: KeywordStorage] = [:]
    private var purgeThreshold = minimumPurgeThreshold

    func intern(_ rawValue: String) -> KeywordStorage {
        lock.lock()
        defer { lock.unlock() }
        if let existing = entries[rawValue] { return existing }
        if entries.count >= purgeThreshold {
            purgeLocked()
            purgeThreshold = max(Self.minimumPurgeThreshold, entries.count * 2)
        }
        let storage = KeywordStorage(rawValue)
        entries[rawValue] = storage
        return storage
    }

    func existing(_ rawValue: String) -> KeywordStorage? {
        lock.lock()
        defer { lock.unlock() }
        return entries[rawValue]
    }

    /// Drops the entries only the table refers to. A reference held by
    /// another thread counts, and new ones are only handed out under the
    /// lock, so an entry found unique stays unused.
    private func purgeLocked() {
        for key in Array(entries.keys) where isKnownUniquelyReferenced(&entries[key]!) {
            entries[key] = nil
        }
    }

    /// Drops unused entries now. For tests.
    func purge() {
        lock.lock()
        defer { lock.unlock() }
        purgeLocked()
    }

    /// Whether the table has an entry for `rawValue`. For tests.
    func hasEntry(_ rawValue: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[rawValue] != nil
    }

    /// The number of entries. For tests.
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }
}
