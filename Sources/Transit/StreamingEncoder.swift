import Foundation

// Writes `Encodable` values straight to Transit bytes, for
// `TransitEncoder.encode(_:)`. `encodeToTransitValue(_:)` builds a tree with
// the encoder in Codable.swift instead; both write the same values.
//
// Containers are written while `encode(to:)` fills them. A container opens
// when an encoder is asked for it and closes when the `encode(to:)` call
// that asked returns. Nested containers and super encoders can be filled
// later and in any order, so they are built as trees and written when their
// parent closes: map entries can come in any order, and an array switches to
// trees from its first nested container on, which keeps its order.

/// State for one call to ``TransitEncoder/encode(_:)``.
final class StreamingEncoder<E: Emitter> {
    var m: Marshaler<E>
    /// Key conversion, native values, and the tree encoder for nested containers.
    let context: EncodingContext
    /// How each property name is written as a map key.
    private var keyStrings: [String: String] = [:]

    init(emitter: E, format: TransitFormat, validatesNames: Bool, context: EncodingContext) {
        m = Marshaler(emitter: emitter, format: format, validatesNames: validatesNames)
        self.context = context
    }

    func run<T: Encodable>(_ value: T) throws -> [UInt8] {
        m.beginTop()
        try encode(value, at: .root, key: nil, top: true)
        return m.emitter.bytes
    }

    /// Writes `value`, found at `key` below `path`. `top` is set for the
    /// top-level value, where scalars are quoted.
    func encode<T: Encodable>(_ value: T, at path: CodingPathNode, key: CodingKey?, top: Bool) throws {
        if let native = try context.nativeTransitValue(value, path, key) {
            try write(native, top: top)
            return
        }
        let here = path.appending(key)
        if let collection = value as? TransitCollectionEncodable {
            try collection.streamTransit(self, here)
            return
        }
        let frame = StreamFrame(path: here, top: top)
        try value.encode(to: _StreamingEncoder(s: self, frame: frame))
        try finish(frame)
    }

    @inline(__always)
    func write(_ value: TransitValue, top: Bool) throws {
        if top {
            try m.marshalTop(value, separate: false)
        } else {
            try m.marshal(value, asMapKey: false)
        }
    }

    /// Writes the map key for a property.
    @inline(__always)
    func writeKey(_ key: CodingKey) throws {
        let name = key.stringValue
        if let s = keyStrings[name] {
            m.emitKeyString(s)
            return
        }
        // Without a custom strategy, keys are keywords or strings.
        guard let s = try m.keyString(context.key(key)) else {
            preconditionFailure("TransitEncoder writes only keyword and string keys directly")
        }
        keyStrings[name] = s
        m.emitKeyString(s)
    }

    private func finish(_ frame: StreamFrame) throws {
        switch frame.state {
        case .empty:
            // Encoded nothing: an empty map, as in the tree encoder.
            try m.marshal(.map([:]), asMapKey: false)
        case .map:
            for (key, node) in frame.deferredEntries {
                try m.marshal(key, asMapKey: true)
                try m.marshal(node.resolve(), asMapKey: false)
            }
            m.endMapUncounted(frame.token, entries: frame.count + frame.deferredEntries.count)
        case .array:
            for element in frame.deferredElements {
                switch element {
                case let .value(v): try m.marshal(v, asMapKey: false)
                case let .node(n): try m.marshal(n.resolve(), asMapKey: false)
                }
            }
            m.emitter.endArrayUncounted(frame.token, count: frame.count + frame.deferredElements.count)
        case .single, .finished:
            break
        }
        frame.state = .finished
    }
}

/// The container of one value while its `encode(to:)` runs.
final class StreamFrame {
    enum State { case empty, map, array, single, finished }
    enum Deferred {
        case value(TransitValue)
        case node(EncodingNode)
    }

    var state = State.empty
    /// From the emitter's `begin…Uncounted`, for the header at the end.
    var token = 0
    /// Entries or elements written so far.
    var count = 0
    let path: CodingPathNode
    let top: Bool
    /// Map entries from nested containers and super encoders.
    var deferredEntries: [(key: TransitValue, node: EncodingNode)] = []
    /// Array elements from the first nested container on.
    var deferredElements: [Deferred] = []
    var deferring = false

    init(path: CodingPathNode, top: Bool) {
        self.path = path
        self.top = top
    }
}

/// The encoders that can take a ``TransitValue`` as is.
protocol TransitValueEncoder {
    func encodeTransitValue(_ value: TransitValue) throws
}

struct _StreamingEncoder<E: Emitter>: Encoder, TransitValueEncoder {
    let s: StreamingEncoder<E>
    let frame: StreamFrame

    var codingPath: [CodingKey] { frame.path.path }
    var userInfo: [CodingUserInfoKey: Any] { s.context.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        switch frame.state {
        case .empty:
            frame.token = s.m.beginMapUncounted()
            frame.state = .map
        case .map:
            break // a subclass and its superclass share one container
        default:
            preconditionFailure("Attempt to create a keyed container for a value that already has another kind of container")
        }
        return KeyedEncodingContainer(StreamingKeyedContainer<Key, E>(s: s, frame: frame))
    }

    func unkeyedContainer() -> UnkeyedEncodingContainer {
        switch frame.state {
        case .empty:
            frame.token = s.m.emitter.beginArrayUncounted()
            frame.state = .array
        case .array:
            break
        default:
            preconditionFailure("Attempt to create an unkeyed container for a value that already has another kind of container")
        }
        return StreamingUnkeyedContainer(s: s, frame: frame)
    }

    func singleValueContainer() -> SingleValueEncodingContainer {
        StreamingSingleValueContainer(s: s, frame: frame)
    }

    func encodeTransitValue(_ value: TransitValue) throws {
        StreamingSingleValueContainer(s: s, frame: frame).claim()
        try s.write(value, top: frame.top)
    }
}

struct StreamingKeyedContainer<Key: CodingKey, E: Emitter>: KeyedEncodingContainerProtocol {
    let s: StreamingEncoder<E>
    let frame: StreamFrame

    var codingPath: [CodingKey] { frame.path.path }

    @inline(__always)
    private func key(_ key: Key) throws {
        precondition(frame.state == .map, "Attempt to encode into a container after its value was finished")
        try s.writeKey(key)
        frame.count += 1
    }

    @inline(__always)
    private func put(_ value: TransitValue, _ key: Key) throws {
        try self.key(key)
        try s.m.marshal(value, asMapKey: false)
    }

    mutating func encodeNil(forKey key: Key) throws { try put(.null, key) }
    mutating func encode(_ value: Bool, forKey key: Key) throws { try put(.bool(value), key) }
    mutating func encode(_ value: String, forKey key: Key) throws { try put(.string(value), key) }
    mutating func encode(_ value: Double, forKey key: Key) throws { try put(.double(value), key) }
    mutating func encode(_ value: Float, forKey key: Key) throws { try put(.double(Double(value)), key) }
    mutating func encode(_ value: Int, forKey key: Key) throws { try put(.int(Int64(value)), key) }
    mutating func encode(_ value: Int8, forKey key: Key) throws { try put(.int(Int64(value)), key) }
    mutating func encode(_ value: Int16, forKey key: Key) throws { try put(.int(Int64(value)), key) }
    mutating func encode(_ value: Int32, forKey key: Key) throws { try put(.int(Int64(value)), key) }
    mutating func encode(_ value: Int64, forKey key: Key) throws { try put(.int(value), key) }
    mutating func encode(_ value: UInt8, forKey key: Key) throws { try put(.int(Int64(value)), key) }
    mutating func encode(_ value: UInt16, forKey key: Key) throws { try put(.int(Int64(value)), key) }
    mutating func encode(_ value: UInt32, forKey key: Key) throws { try put(.int(Int64(value)), key) }
    mutating func encode(_ value: UInt, forKey key: Key) throws { try encodeGeneric(value, key) }
    mutating func encode(_ value: UInt64, forKey key: Key) throws { try encodeGeneric(value, key) }

    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws { try encodeGeneric(value, key) }

    @inline(__always)
    private func encodeGeneric<T: Encodable>(_ value: T, _ key: Key) throws {
        try self.key(key)
        try s.encode(value, at: frame.path, key: key, top: false)
    }

    private func deferredNode(_ key: CodingKey) -> EncodingNode {
        precondition(frame.state == .map, "Attempt to encode into a container after its value was finished")
        let node = EncodingNode()
        frame.deferredEntries.append((s.context.key(key), node))
        return node
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
        let node = deferredNode(key)
        node.becomeMap()
        return KeyedEncodingContainer(TransitKeyedEncodingContainer<NestedKey>(context: s.context, path: frame.path.appending(key), node: node))
    }

    mutating func nestedUnkeyedContainer(forKey key: Key) -> UnkeyedEncodingContainer {
        let node = deferredNode(key)
        node.becomeArray()
        return TransitUnkeyedEncodingContainer(context: s.context, path: frame.path.appending(key), node: node)
    }

    mutating func superEncoder() -> Encoder {
        _TransitEncoder(context: s.context, path: frame.path.appending(TransitCodingKey.super),
                        node: deferredNode(TransitCodingKey.super))
    }

    mutating func superEncoder(forKey key: Key) -> Encoder {
        _TransitEncoder(context: s.context, path: frame.path.appending(key), node: deferredNode(key))
    }
}

struct StreamingUnkeyedContainer<E: Emitter>: UnkeyedEncodingContainer {
    let s: StreamingEncoder<E>
    let frame: StreamFrame

    var codingPath: [CodingKey] { frame.path.path }
    var count: Int { frame.count + frame.deferredElements.count }

    private var nextKey: TransitCodingKey { TransitCodingKey(index: count) }

    @inline(__always)
    private func put(_ value: TransitValue) throws {
        precondition(frame.state == .array, "Attempt to encode into a container after its value was finished")
        if frame.deferring {
            frame.deferredElements.append(.value(value))
        } else {
            try s.m.marshal(value, asMapKey: false)
            frame.count += 1
        }
    }

    mutating func encodeNil() throws { try put(.null) }
    mutating func encode(_ value: Bool) throws { try put(.bool(value)) }
    mutating func encode(_ value: String) throws { try put(.string(value)) }
    mutating func encode(_ value: Double) throws { try put(.double(value)) }
    mutating func encode(_ value: Float) throws { try put(.double(Double(value))) }
    mutating func encode(_ value: Int) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: Int8) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: Int16) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: Int32) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: Int64) throws { try put(.int(value)) }
    mutating func encode(_ value: UInt8) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: UInt16) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: UInt32) throws { try put(.int(Int64(value))) }

    mutating func encode<T: Encodable>(_ value: T) throws {
        precondition(frame.state == .array, "Attempt to encode into a container after its value was finished")
        if frame.deferring {
            frame.deferredElements.append(.value(try s.context.encode(value, at: frame.path, key: nextKey)))
        } else {
            try s.encode(value, at: frame.path, key: nextKey, top: false)
            frame.count += 1
        }
    }

    /// From here on, elements are kept as trees until the array ends.
    private func deferredNode() -> (EncodingNode, CodingPathNode) {
        precondition(frame.state == .array, "Attempt to encode into a container after its value was finished")
        let path = frame.path.appending(nextKey)
        let node = EncodingNode()
        frame.deferring = true
        frame.deferredElements.append(.node(node))
        return (node, path)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        let (node, path) = deferredNode()
        node.becomeMap()
        return KeyedEncodingContainer(TransitKeyedEncodingContainer<NestedKey>(context: s.context, path: path, node: node))
    }

    mutating func nestedUnkeyedContainer() -> UnkeyedEncodingContainer {
        let (node, path) = deferredNode()
        node.becomeArray()
        return TransitUnkeyedEncodingContainer(context: s.context, path: path, node: node)
    }

    mutating func superEncoder() -> Encoder {
        let (node, path) = deferredNode()
        return _TransitEncoder(context: s.context, path: path, node: node)
    }
}

struct StreamingSingleValueContainer<E: Emitter>: SingleValueEncodingContainer {
    let s: StreamingEncoder<E>
    let frame: StreamFrame

    var codingPath: [CodingKey] { frame.path.path }

    @inline(__always)
    func claim() {
        precondition(frame.state == .empty, "Attempt to encode a second value through a single value container, or into a value that already has another kind of container")
        frame.state = .single
    }

    @inline(__always)
    private func put(_ value: TransitValue) throws {
        claim()
        try s.write(value, top: frame.top)
    }

    mutating func encodeNil() throws { try put(.null) }
    mutating func encode(_ value: Bool) throws { try put(.bool(value)) }
    mutating func encode(_ value: String) throws { try put(.string(value)) }
    mutating func encode(_ value: Double) throws { try put(.double(value)) }
    mutating func encode(_ value: Float) throws { try put(.double(Double(value))) }
    mutating func encode(_ value: Int) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: Int8) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: Int16) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: Int32) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: Int64) throws { try put(.int(value)) }
    mutating func encode(_ value: UInt8) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: UInt16) throws { try put(.int(Int64(value))) }
    mutating func encode(_ value: UInt32) throws { try put(.int(Int64(value))) }

    mutating func encode<T: Encodable>(_ value: T) throws {
        claim()
        try s.encode(value, at: frame.path, key: nil, top: frame.top)
    }
}

// MARK: - Sets and dictionaries

extension Set {
    func streamTransitSet<E: Emitter>(_ s: StreamingEncoder<E>, _ path: CodingPathNode) throws where Element: Encodable {
        s.m.beginTag("set")
        s.m.emitter.beginArray(count: count)
        for (i, e) in enumerated() {
            try s.encode(e, at: path, key: TransitCodingKey(index: i), top: false)
        }
        s.m.emitter.endArray()
        s.m.endTag()
    }
}

extension Dictionary {
    func streamTransitMap<E: Emitter>(_ s: StreamingEncoder<E>, _ path: CodingPathNode) throws where Key: Encodable, Value: Encodable {
        // The keys decide the form of the map, so they are converted first.
        var keys: [TransitValue] = []
        keys.reserveCapacity(count)
        var stringable = true
        for k in self.keys {
            let key = try s.context.encode(k, at: path, key: nil)
            stringable = stringable && Marshaler<E>.isStringableKey(key)
            keys.append(key)
        }
        if stringable {
            s.m.beginMap(entries: count)
            for (key, v) in zip(keys, values) {
                try s.m.marshal(key, asMapKey: true)
                try s.encode(v, at: path, key: TransitCodingKey(mapKey: key), top: false)
            }
            s.m.endMap()
        } else {
            // Composite keys: written as a flat array of keys and values.
            s.m.beginTag("cmap")
            s.m.emitter.beginArray(count: 2 * count)
            for (key, v) in zip(keys, values) {
                try s.m.marshal(key, asMapKey: false)
                try s.encode(v, at: path, key: TransitCodingKey(mapKey: key), top: false)
            }
            s.m.emitter.endArray()
            s.m.endTag()
        }
    }
}
