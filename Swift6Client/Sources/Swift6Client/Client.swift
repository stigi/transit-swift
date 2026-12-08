import Foundation
import Transit

// Shared coders, as apps keep them.
let sharedEncoder = TransitEncoder(keyEncodingStrategy: .kebabCaseKeyword)
let sharedDecoder = TransitDecoder(keyDecodingStrategy: .kebabCase)
let sharedReader = TransitReader(handlers: ["point": { $0 }])
let sharedWriter = TransitWriter(format: .msgpack)
let customKeys = TransitEncoder(keyEncodingStrategy: .custom { .keyword(Keyword("app/" + $0)) })

struct Todo: Codable, Sendable {
    var id: UUID
    var title: String
    var tags: Set<Keyword>
    var extra: TransitValue
}

actor Store {
    private var values: [Keyword: TransitValue] = [:]
    func put(_ key: Keyword, _ value: TransitValue) { values[key] = value }
    func get(_ key: Keyword) -> TransitValue? { values[key] }
}

/// Every public value type crosses isolation boundaries.
func roundtrip(_ todos: [Todo], store: Store) async throws -> [Todo] {
    let data = try sharedEncoder.encode(todos)
    let value = try await Task.detached { try sharedReader.read(data) }.value
    await store.put("todos", value)
    let symbols: [Symbol] = ["a/b"]
    let others: (BigInt, BigDecimal, Ratio?, TransitURI, Link, TaggedValue, TransitFormat, [Symbol]) =
        (BigInt(1), BigDecimal("1.5")!, Ratio(1, 3), "urn:x", Link(href: "https://a", rel: "self"),
         TaggedValue(tag: "p", rep: 1), .json, symbols)
    _ = await Task.detached { others }.value
    _ = try sharedWriter.write(value)
    _ = try customKeys.encode(todos)
    let errors: [TransitError] = [.unexpectedEndOfInput]
    _ = await Task.detached { errors }.value
    let decoder = sharedDecoder
    return try await Task.detached { try decoder.decode([Todo].self, from: data) }.value
}
