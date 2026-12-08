import Foundation
import Transit
import XCTest

/// The Codable bridge on 5,000 records shaped like `PerformanceTests.records`,
/// next to Foundation's `JSONEncoder` and `JSONDecoder` on the same structs.
/// Run optimized:
///
///     swift test -c release --filter CodablePerformanceTests
final class CodablePerformanceTests: XCTestCase {
    struct Owner: Codable {
        var id: Int
        var name: String
    }

    struct Todo: Codable {
        var id: UUID
        var title: String
        var done: Bool
        var priority: Int
        var estimate: Double
        var createdAt: Date
        var tags: Set<Keyword>
        var owner: Owner
    }

    static let todos: [Todo] = {
        var rng = SplitMix64(seed: 99)
        let tags: [Keyword] = ["tag/urgent", "tag/later", "tag/home", "tag/work", "tag/errand"]
        return (0..<5000).map { (i: Int) -> Todo in
            let tagCount = Int(rng.next() % 4)
            var todoTags = Set<Keyword>()
            for _ in 0..<tagCount { todoTags.insert(tags[Int(rng.next() % 5)]) }
            let created = Date(timeIntervalSince1970: Double(1_600_000_000 + i * 60))
            return Todo(
                id: UUID(),
                title: "Todo item number \(i) with some text",
                done: i % 3 == 0,
                priority: Int(rng.next() % 5),
                estimate: Double(rng.next() % 10_000) / 100,
                createdAt: created,
                tags: todoTags,
                owner: Owner(id: Int(rng.next() % 1000), name: "User \(rng.next() % 1000)")
            )
        }
    }()

    func testTransitEncodeJSON() throws {
        let encoder = TransitEncoder(keyEncodingStrategy: .kebabCaseKeyword)
        measure { _ = try! encoder.encode(Self.todos) }
    }

    func testTransitDecodeJSON() throws {
        let data = try TransitEncoder(keyEncodingStrategy: .kebabCaseKeyword).encode(Self.todos)
        let decoder = TransitDecoder(keyDecodingStrategy: .kebabCase)
        measure { _ = try! decoder.decode([Todo].self, from: data) }
    }

    func testFoundationJSONEncoder() throws {
        let encoder = JSONEncoder()
        measure { _ = try! encoder.encode(Self.todos) }
    }

    func testFoundationJSONDecoder() throws {
        let data = try JSONEncoder().encode(Self.todos)
        let decoder = JSONDecoder()
        measure { _ = try! decoder.decode([Todo].self, from: data) }
    }

    /// Prints records per second for each coder.
    func testCodableThroughputReport() throws {
        let n = Double(Self.todos.count)
        var lines = ["", "Codable throughput (thousand records/s, best of 5)", String(repeating: "-", count: 56),
                     "coder                          size    encode    decode"]
        func row(_ name: String, _ data: Data, encode: () throws -> Void, decode: () throws -> Void) rethrows {
            let e = Self.best { try! encode() }
            let d = Self.best { try! decode() }
            lines.append(name.padding(toLength: 28, withPad: " ", startingAt: 0)
                + String(format: "%6dK %9.0f %9.0f", data.count / 1000, n / e / 1000, n / d / 1000))
        }
        for format in TransitFormat.allCases {
            let encoder = TransitEncoder(format: format, keyEncodingStrategy: .kebabCaseKeyword)
            let decoder = TransitDecoder(format: format, keyDecodingStrategy: .kebabCase)
            let data = try encoder.encode(Self.todos)
            try row("TransitEncoder \(format.rawValue)", data,
                    encode: { _ = try encoder.encode(Self.todos) },
                    decode: { _ = try decoder.decode([Todo].self, from: data) })
        }
        let jsonEncoder = JSONEncoder()
        let jsonDecoder = JSONDecoder()
        let json = try jsonEncoder.encode(Self.todos)
        try row("JSONEncoder (Foundation)", json,
                encode: { _ = try jsonEncoder.encode(Self.todos) },
                decode: { _ = try jsonDecoder.decode([Todo].self, from: json) })

        // Where the time goes in the Transit coders: values <-> TransitValue tree, tree <-> bytes.
        lines += ["", "Phases, JSON (thousand records/s)", String(repeating: "-", count: 56)]
        let encoder = TransitEncoder(keyEncodingStrategy: .kebabCaseKeyword)
        let decoder = TransitDecoder(keyDecodingStrategy: .kebabCase)
        let tree = try encoder.encodeToTransitValue(Self.todos)
        let bytes = try encoder.encode(Self.todos)
        let writer = TransitWriter(format: .json)
        let reader = TransitReader(format: .json)
        func phase(_ name: String, _ block: () throws -> Void) rethrows {
            let t = Self.best { try! block() }
            lines.append(name.padding(toLength: 40, withPad: " ", startingAt: 0) + String(format: "%9.0f", n / t / 1000))
        }
        try phase("encode: records -> TransitValue") { _ = try encoder.encodeToTransitValue(Self.todos) }
        try phase("encode: TransitValue -> bytes") { _ = try writer.write(tree) }
        try phase("decode: bytes -> TransitValue") { _ = try reader.read(bytes) }
        try phase("decode: TransitValue -> records") { _ = try decoder.decode([Todo].self, from: tree) }
        print(lines.joined(separator: "\n") + "\n")
    }

    private static func best(of runs: Int = 5, _ block: () -> Void) -> TimeInterval {
        var best = TimeInterval.infinity
        for _ in 0..<runs {
            let start = DispatchTime.now().uptimeNanoseconds
            block()
            best = min(best, TimeInterval(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
        }
        return best
    }
}
