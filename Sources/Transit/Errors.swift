/// Errors thrown while reading or writing Transit.
public enum TransitError: Error, Equatable, CustomStringConvertible {
    /// The input is not well-formed JSON or MessagePack.
    case malformedInput(String, offset: Int)
    /// The input ended in the middle of a value.
    case unexpectedEndOfInput
    /// A cache code (`^x`) that refers to nothing read so far.
    case invalidCacheCode(String)
    /// A value is well-formed but not valid for its Transit tag, e.g. `"~ixyz"`.
    case invalidRepresentation(tag: String, rep: String)
    /// A value that cannot be written as a map key, e.g. a vector key forced
    /// into string form.
    case unencodableMapKey(String)
    /// A tagged value whose tag is empty or whose rep does not fit its tag.
    case invalidTag(String)
    /// Nesting deeper than the configured limit.
    case nestingTooDeep(limit: Int)
    /// A keyword that breaks the EDN rules, when name validation is on.
    case invalidKeyword(String)
    /// A symbol that breaks the EDN rules, when name validation is on.
    case invalidSymbol(String)
    /// A custom read handler threw, or a value could not be converted.
    case conversionFailed(String)

    public var description: String {
        switch self {
        case let .malformedInput(message, offset): return "Malformed input at byte \(offset): \(message)"
        case .unexpectedEndOfInput: return "Unexpected end of input"
        case let .invalidCacheCode(code): return "Invalid cache code \(code)"
        case let .invalidRepresentation(tag, rep): return "Invalid representation for tag \(tag): \(rep)"
        case let .unencodableMapKey(key): return "Cannot write \(key) as a map key"
        case let .invalidTag(tag): return "Invalid tag \(tag)"
        case let .nestingTooDeep(limit): return "Nesting deeper than \(limit) levels"
        case let .invalidKeyword(k): return "Invalid keyword :\(k)"
        case let .invalidSymbol(s): return "Invalid symbol \(s)"
        case let .conversionFailed(message): return "Conversion failed: \(message)"
        }
    }
}
