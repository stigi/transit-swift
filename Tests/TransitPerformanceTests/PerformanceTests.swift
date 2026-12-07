import Foundation
import Transit
import XCTest

/// Performance tests. Run them optimized, as debug builds are many times slower:
///
///     swift test -c release --filter TransitPerformanceTests
///
/// Each `measure` block is timed by XCTest; set baselines in Xcode to catch
/// regressions. `testThroughputReport` prints MB/s for every scenario next
/// to Foundation's JSON parser on the same bytes, as a point of reference.
final class PerformanceTests: XCTestCase {
    // MARK: Data sets

    /// The real-world example from transit-format: Datomic-style entity maps,
    /// namespaced keyword keys, heavy cache use. 53 KB of JSON.
    static let example: TransitValue = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Exemplars/example.json")
        return try! TransitReader().read(Data(contentsOf: url))
    }()

    /// 5,000 records shaped like a typical API response: maps with keyword
    /// keys, UUIDs, dates, nested collections. About 2 MB of JSON.
    static let records: TransitValue = {
        var rng = SplitMix64(seed: 99)
        let tags: [TransitValue] = ["urgent", "later", "home", "work", "errand"].map { .keyword(Keyword("tag/\($0)")) }
        func kw(_ s: String) -> TransitValue { .keyword(Keyword(s)) }
        var records: [TransitValue] = []
        for i in 0..<5000 {
            var owner: [TransitValue: TransitValue] = [:]
            owner[kw("user/id")] = .int(Int64(rng.next() % 1000))
            owner[kw("user/name")] = .string("User \(rng.next() % 1000)")

            var todoTags = Set<TransitValue>()
            for _ in 0..<Int(rng.next() % 4) { todoTags.insert(tags[Int(rng.next() % 5)]) }

            var m: [TransitValue: TransitValue] = [:]
            m[kw("todo/id")] = .uuid(UUID())
            m[kw("todo/title")] = .string("Todo item number \(i) with some text")
            m[kw("todo/done")] = .bool(i % 3 == 0)
            m[kw("todo/priority")] = .int(Int64(rng.next() % 5))
            m[kw("todo/estimate")] = .double(Double(rng.next() % 10_000) / 100)
            m[kw("todo/created-at")] = .date(Date(timeIntervalSince1970: Double(1_600_000_000 + i * 60)))
            m[kw("todo/tags")] = .set(todoTags)
            m[kw("todo/owner")] = .map(owner)
            records.append(.map(m))
        }
        return .array(records)
    }()

    /// 200,000 numbers: integers and doubles of all sizes.
    static let numbers: TransitValue = {
        var rng = SplitMix64(seed: 7)
        return .array((0..<200_000).map { i -> TransitValue in
            i % 2 == 0
                ? .int(Int64(bitPattern: rng.next()) >> (rng.next() % 50))
                : .double(Double(Int64(bitPattern: rng.next()) % 10_000_000) / 997)
        })
    }()

    /// 50,000 strings with escapes, non-ASCII text and Transit-special prefixes.
    static let strings: TransitValue = {
        let samples = ["plain ascii text", "with \"quotes\" and \\slashes\\", "line\nbreaks\tand tabs",
                       "unicode: 詹姆斯 éàü 🎉🚀", "~starts with tilde", "^starts with caret", "a"]
        return .array((0..<50_000).map { .string(samples[$0 % samples.count] + " \($0)") })
    }()

    static func encoded(_ value: TransitValue, _ format: TransitFormat) -> Data {
        try! TransitWriter(format: format).write(value)
    }

    // MARK: Reading

    func testReadExampleJSON() throws {
        let data = Self.encoded(Self.example, .json)
        let reader = TransitReader(format: .json)
        measure { for _ in 0..<20 { _ = try! reader.read(data) } }
    }

    func testReadExampleJSONVerbose() throws {
        let data = Self.encoded(Self.example, .jsonVerbose)
        let reader = TransitReader(format: .json)
        measure { for _ in 0..<20 { _ = try! reader.read(data) } }
    }

    func testReadExampleMessagePack() throws {
        let data = Self.encoded(Self.example, .msgpack)
        let reader = TransitReader(format: .msgpack)
        measure { for _ in 0..<20 { _ = try! reader.read(data) } }
    }

    func testReadRecordsJSON() throws {
        let data = Self.encoded(Self.records, .json)
        let reader = TransitReader(format: .json)
        measure { _ = try! reader.read(data) }
    }

    func testReadRecordsMessagePack() throws {
        let data = Self.encoded(Self.records, .msgpack)
        let reader = TransitReader(format: .msgpack)
        measure { _ = try! reader.read(data) }
    }

    func testReadNumbersJSON() throws {
        let data = Self.encoded(Self.numbers, .json)
        let reader = TransitReader(format: .json)
        measure { _ = try! reader.read(data) }
    }

    func testReadStringsJSON() throws {
        let data = Self.encoded(Self.strings, .json)
        let reader = TransitReader(format: .json)
        measure { _ = try! reader.read(data) }
    }

    // MARK: Writing

    func testWriteExampleJSON() throws {
        let value = Self.example
        let writer = TransitWriter(format: .json)
        measure { for _ in 0..<20 { _ = try! writer.write(value) } }
    }

    func testWriteExampleJSONVerbose() throws {
        let value = Self.example
        let writer = TransitWriter(format: .jsonVerbose)
        measure { for _ in 0..<20 { _ = try! writer.write(value) } }
    }

    func testWriteExampleMessagePack() throws {
        let value = Self.example
        let writer = TransitWriter(format: .msgpack)
        measure { for _ in 0..<20 { _ = try! writer.write(value) } }
    }

    func testWriteRecordsJSON() throws {
        let value = Self.records
        let writer = TransitWriter(format: .json)
        measure { _ = try! writer.write(value) }
    }

    func testWriteRecordsMessagePack() throws {
        let value = Self.records
        let writer = TransitWriter(format: .msgpack)
        measure { _ = try! writer.write(value) }
    }

    func testWriteNumbersJSON() throws {
        let value = Self.numbers
        let writer = TransitWriter(format: .json)
        measure { _ = try! writer.write(value) }
    }

    func testWriteStringsJSON() throws {
        let value = Self.strings
        let writer = TransitWriter(format: .json)
        measure { _ = try! writer.write(value) }
    }

    // MARK: Reference point

    /// Foundation's JSON parser on the same bytes. It does less work (no
    /// Transit decoding) but shows how close the reader gets to a plain parser.
    func testFoundationJSONSerializationOnRecords() throws {
        let data = Self.encoded(Self.records, .json)
        measure { _ = try! JSONSerialization.jsonObject(with: data) }
    }

    // MARK: Concurrency

    /// Readers and writers are value types without shared state, so they scale across cores.
    func testConcurrentReads() throws {
        let data = Self.encoded(Self.example, .json)
        let reader = TransitReader(format: .json)
        measure {
            DispatchQueue.concurrentPerform(iterations: 64) { _ in _ = try! reader.read(data) }
        }
    }

    // MARK: Report

    /// Prints throughput for every scenario, for comparing runs and machines.
    func testThroughputReport() throws {
        let datasets: [(String, TransitValue)] = [
            ("example", Self.example), ("records", Self.records),
            ("numbers", Self.numbers), ("strings", Self.strings),
        ]
        var lines = ["", "Transit throughput (MB/s, best of 5)", String(repeating: "-", count: 64),
                     "data set   format        size      read     write   JSONSerialization"]
        for (name, value) in datasets {
            for format in TransitFormat.allCases {
                let data = Self.encoded(value, format)
                let reader = TransitReader(format: format)
                let writer = TransitWriter(format: format)
                let repetitions = max(1, 2_000_000 / data.count)
                let read = Self.best(of: 5) { for _ in 0..<repetitions { _ = try! reader.read(data) } }
                let write = Self.best(of: 5) { for _ in 0..<repetitions { _ = try! writer.write(value) } }
                var foundation = ""
                if format != .msgpack {
                    let t = Self.best(of: 5) { for _ in 0..<repetitions { _ = try! JSONSerialization.jsonObject(with: data) } }
                    foundation = Self.mbps(data.count * repetitions, t)
                }
                lines.append([
                    name.padding(toLength: 10, withPad: " ", startingAt: 0),
                    format.rawValue.padding(toLength: 12, withPad: " ", startingAt: 0),
                    Self.size(data.count).leftPad(6),
                    Self.mbps(data.count * repetitions, read).leftPad(9),
                    Self.mbps(data.count * repetitions, write).leftPad(9),
                    foundation.leftPad(19),
                ].joined(separator: " "))
            }
        }
        print(lines.joined(separator: "\n") + "\n")
    }

    private static func best(of runs: Int, _ block: () -> Void) -> TimeInterval {
        var best = TimeInterval.infinity
        for _ in 0..<runs {
            let start = DispatchTime.now().uptimeNanoseconds
            block()
            best = min(best, TimeInterval(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
        }
        return best
    }

    private static func mbps(_ bytes: Int, _ seconds: TimeInterval) -> String {
        String(format: "%.0f", Double(bytes) / 1_000_000 / seconds)
    }

    private static func size(_ bytes: Int) -> String {
        bytes >= 1_000_000 ? String(format: "%.1fM", Double(bytes) / 1e6) : "\(bytes / 1000)K"
    }
}

private extension String {
    func leftPad(_ n: Int) -> String { count >= n ? self : String(repeating: " ", count: n - count) + self }
}

struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
