import Foundation

/// What a parser makes of the values it reads. The parsers handle the wire
/// format, the cache and tags; a builder decides what to build:
///
/// - ``TreeBuilder`` builds ``TransitValue``s, for ``TransitReader``.
/// - ``TapeBuilder`` writes a flat ``Tape`` of tokens, which
///   ``TransitDecoder`` decodes from without building a tree.
///
/// Containers are reported in order: `beginArray`, then each element as it
/// is parsed, then `endArray`. A tagged value is reported as `beginTagged`,
/// its rep, then `endTagged`.
protocol ValueBuilder {
    associatedtype Node
    associatedtype ArrayState
    associatedtype MapState
    associatedtype TagState

    mutating func null() -> Node
    mutating func bool(_ b: Bool) -> Node
    mutating func int(_ i: Int64) -> Node
    mutating func double(_ d: Double) -> Node
    /// Any other value: strings, extension scalars, bytes, big integers.
    mutating func value(_ v: TransitValue) -> Node

    mutating func beginArray(capacity: Int) -> ArrayState
    mutating func append(_ element: Node, to state: inout ArrayState)
    mutating func endArray(_ state: ArrayState) -> Node

    mutating func beginMap(capacity: Int) -> MapState
    mutating func append(key: Node, value: Node, to state: inout MapState)
    mutating func endMap(_ state: MapState) -> Node

    mutating func beginTagged() -> TagState
    mutating func endTagged(_ tag: String, _ state: TagState, rep: Node, decoder: ValueDecoder) throws -> Node
}

// MARK: - Trees

/// Builds ``TransitValue``s.
struct TreeBuilder: ValueBuilder {
    /// Entries of the maps being built, innermost last. Each map is built
    /// once its size is known, rather than growing a dictionary entry by entry.
    private var pairs: [(TransitValue, TransitValue)] = []

    @inline(__always) func null() -> TransitValue { .null }
    @inline(__always) func bool(_ b: Bool) -> TransitValue { .bool(b) }
    @inline(__always) func int(_ i: Int64) -> TransitValue { .int(i) }
    @inline(__always) func double(_ d: Double) -> TransitValue { .double(d) }
    @inline(__always) func value(_ v: TransitValue) -> TransitValue { v }

    @inline(__always)
    func beginArray(capacity: Int) -> [TransitValue] {
        var elements: [TransitValue] = []
        if capacity > 0 { elements.reserveCapacity(capacity) }
        return elements
    }

    @inline(__always)
    func append(_ element: TransitValue, to state: inout [TransitValue]) { state.append(element) }

    @inline(__always)
    func endArray(_ state: [TransitValue]) -> TransitValue { .array(state) }

    @inline(__always)
    func beginMap(capacity: Int) -> Int { pairs.count }

    @inline(__always)
    mutating func append(key: TransitValue, value: TransitValue, to state: inout Int) {
        pairs.append((key, value))
    }

    mutating func endMap(_ start: Int) -> TransitValue {
        var m = [TransitValue: TransitValue](minimumCapacity: pairs.count - start)
        for i in start..<pairs.count { m[pairs[i].0] = pairs[i].1 }
        pairs.removeSubrange(start...)
        return .map(m)
    }

    @inline(__always) func beginTagged() {}

    func endTagged(_ tag: String, _ state: Void, rep: TransitValue, decoder: ValueDecoder) throws -> TransitValue {
        try decoder.decodeTagged(tag, rep)
    }
}

// MARK: - Tapes

/// One entry of a ``Tape``.
enum Token {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    /// Any other scalar: keywords, dates, UUIDs, tagged values, ...
    case value(TransitValue)
    /// An array, list, set or map, followed by its `count` elements (maps:
    /// key, value, key, value, ...). `span` is the number of tokens it
    /// takes, itself included, so the next value starts `span` tokens on.
    case container(ContainerKind, count: Int, span: Int)
}

enum ContainerKind: UInt8 {
    case array, list, set, map
}

/// A value read as a flat sequence of tokens, in the order of the input.
/// Decoding from it costs no tree: a map is a range of tokens, searched in
/// place, and scalars that are not shared need no allocation.
///
/// The storage is managed by hand so that decoders can read tokens without
/// bounds checks or copies of the array; it lives as long as the tape.
final class Tape {
    private(set) var base: UnsafeMutablePointer<Token>
    private(set) var count = 0
    private var capacity: Int

    init(capacity: Int) {
        self.capacity = max(capacity, 16)
        base = .allocate(capacity: self.capacity)
    }

    deinit {
        base.deinitialize(count: count)
        base.deallocate()
    }

    @inline(__always)
    func append(_ token: Token) {
        if count == capacity { grow() }
        (base + count).initialize(to: token)
        count += 1
    }

    private func grow() {
        let bigger = UnsafeMutablePointer<Token>.allocate(capacity: capacity * 2)
        bigger.moveInitialize(from: base, count: count)
        base.deallocate()
        base = bigger
        capacity *= 2
    }

    /// Removes the tokens from `start` on.
    func truncate(to start: Int) {
        (base + start).deinitialize(count: count - start)
        count = start
    }

    @inline(__always)
    subscript(position: Int) -> Token {
        get { base[position] }
        set { base[position] = newValue }
    }

    /// The number of tokens the value at `position` takes.
    @inline(__always)
    func span(at position: Int) -> Int {
        if case let .container(_, _, span) = base[position] { return span }
        return 1
    }

    /// The value at `position` as a ``TransitValue``.
    func value(at position: Int) -> TransitValue {
        switch base[position] {
        case .null: return .null
        case let .bool(b): return .bool(b)
        case let .int(i): return .int(i)
        case let .double(d): return .double(d)
        case let .string(s): return .string(s)
        case let .value(v): return v
        case let .container(kind, count, _):
            var p = position + 1
            if kind == .map {
                var m = [TransitValue: TransitValue](minimumCapacity: count)
                for _ in 0..<count {
                    let k = value(at: p)
                    p += span(at: p)
                    m[k] = value(at: p)
                    p += span(at: p)
                }
                return .map(m)
            }
            var elements: [TransitValue] = []
            elements.reserveCapacity(count)
            for _ in 0..<count {
                elements.append(value(at: p))
                p += span(at: p)
            }
            switch kind {
            case .array: return .array(elements)
            case .list: return .list(elements)
            default: return .set(Set(elements))
            }
        }
    }

    /// Appends `value`, flattening any containers in it.
    func appendFlattened(_ value: TransitValue) {
        func container(_ kind: ContainerKind, _ elements: [TransitValue]) {
            let start = count
            append(.container(kind, count: elements.count, span: 0))
            for e in elements { appendFlattened(e) }
            self[start] = .container(kind, count: elements.count, span: count - start)
        }
        switch value {
        case .null: append(.null)
        case let .bool(b): append(.bool(b))
        case let .int(i): append(.int(i))
        case let .double(d): append(.double(d))
        case let .string(s): append(.string(s))
        case let .array(a): container(.array, a)
        case let .list(l): container(.list, l)
        case let .set(s): container(.set, Array(s))
        case let .map(m):
            let start = count
            append(.container(.map, count: m.count, span: 0))
            for (k, v) in m {
                appendFlattened(k)
                appendFlattened(v)
            }
            self[start] = .container(.map, count: m.count, span: count - start)
        default: append(.value(value))
        }
    }

    /// The Transit type at `position`, for error messages: "a keyword", "a map", ...
    func kindName(at position: Int) -> String {
        switch base[position] {
        case let .container(kind, _, _):
            switch kind {
            case .array: return "an array"
            case .list: return "a list"
            case .set: return "a set"
            case .map: return "a map"
            }
        default: return value(at: position).kindName
        }
    }

    @inline(__always)
    func isNull(at position: Int) -> Bool {
        switch base[position] {
        case .null, .value(.null): return true
        default: return false
        }
    }
}

/// Writes a ``Tape``.
struct TapeBuilder: ValueBuilder {
    struct ContainerState {
        let start: Int
        var count = 0
    }

    let tape: Tape

    @inline(__always) func null() { tape.append(.null) }
    @inline(__always) func bool(_ b: Bool) { tape.append(.bool(b)) }
    @inline(__always) func int(_ i: Int64) { tape.append(.int(i)) }
    @inline(__always) func double(_ d: Double) { tape.append(.double(d)) }

    @inline(__always)
    func value(_ v: TransitValue) {
        switch v {
        case let .string(s): tape.append(.string(s))
        case .keyword: tape.append(.value(v))
        default: tape.appendFlattened(v)
        }
    }

    @inline(__always)
    func beginArray(capacity: Int) -> ContainerState {
        let start = tape.count
        tape.append(.container(.array, count: 0, span: 0))
        return ContainerState(start: start)
    }

    @inline(__always)
    func append(_ element: Void, to state: inout ContainerState) { state.count += 1 }

    @inline(__always)
    func endArray(_ state: ContainerState) {
        tape[state.start] = .container(.array, count: state.count, span: tape.count - state.start)
    }

    @inline(__always)
    func beginMap(capacity: Int) -> ContainerState {
        let start = tape.count
        tape.append(.container(.map, count: 0, span: 0))
        return ContainerState(start: start)
    }

    @inline(__always)
    func append(key: Void, value: Void, to state: inout ContainerState) { state.count += 1 }

    @inline(__always)
    func endMap(_ state: ContainerState) {
        tape[state.start] = .container(.map, count: state.count, span: tape.count - state.start)
    }

    /// Where the rep starts.
    @inline(__always) func beginTagged() -> Int { tape.count }

    func endTagged(_ tag: String, _ start: Int, rep: Void, decoder: ValueDecoder) throws {
        // Sets, lists, composite-key maps and quotes stay on the tape as
        // they are, only marked; everything else becomes a scalar.
        if !decoder.hasHandler(for: tag), case let .container(.array, count, span) = tape[start] {
            switch tag {
            case "set":
                tape[start] = .container(.set, count: count, span: span)
                return
            case "list":
                tape[start] = .container(.list, count: count, span: span)
                return
            case "cmap" where count % 2 == 0:
                tape[start] = .container(.map, count: count / 2, span: span)
                return
            case "'":
                return
            default:
                break
            }
        }
        if tag == "'" && !decoder.hasHandler(for: tag) { return }
        let rep = tape.value(at: start)
        tape.truncate(to: start)
        tape.appendFlattened(try decoder.decodeTagged(tag, rep))
    }
}
