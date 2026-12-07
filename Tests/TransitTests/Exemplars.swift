import Foundation
import Transit

/// The exemplar files from transit-format (examples/0.8/simple), and the
/// values they encode, rebuilt in Swift from transit-format's src/exemplar.clj.
enum Exemplars {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Exemplars")

    static var simpleDirectory: URL { directory.appendingPathComponent("simple") }

    /// Names of all exemplars, e.g. "map_simple".
    static let names: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: simpleDirectory.path)) ?? []
        return files.filter { $0.hasSuffix(".edn") }.map { String($0.dropLast(4)) }.sorted()
    }()

    static func data(_ name: String, _ format: TransitFormat) throws -> Data {
        let suffix: String
        switch format {
        case .json: suffix = ".json"
        case .jsonVerbose: suffix = ".verbose.json"
        case .msgpack: suffix = ".mp"
        }
        return try Data(contentsOf: simpleDirectory.appendingPathComponent(name + suffix))
    }

    // MARK: Expected values

    static func kw(_ s: String) -> TransitValue { .keyword(Keyword(s)) }
    static func sym(_ s: String) -> TransitValue { .symbol(Symbol(s)) }

    static func rangeCentered(on n: Int64, _ m: Int64 = 5) -> [TransitValue] {
        ((n - m)...(n + m)).map { .int($0) }
    }

    /// Like `range-centered-on` for powers of two up to 2^65: values outside
    /// Int64 become big integers.
    static func interestingInts(negate: Bool) -> [TransitValue] {
        var out: [TransitValue] = []
        for exponent in 0...65 {
            for offset in -2...2 {
                // 2^exponent + offset, computed as a decimal string to avoid overflow.
                let value = pow(Decimal(2), exponent) + Decimal(offset)
                let signed = negate ? -value : value
                let text = NSDecimalNumber(decimal: signed).stringValue
                if let i = Int64(text) {
                    out.append(.int(i))
                } else {
                    out.append(.bigInt(BigInt(text)!))
                }
            }
        }
        return out
    }

    static func mapOfSize(_ n: Int) -> TransitValue {
        var m: [TransitValue: TransitValue] = [:]
        for i in 0..<n { m[kw(String(format: "key%04d", i))] = .int(Int64(i)) }
        return .map(m)
    }

    static func vectorOfKeywords(_ n: Int, _ m: Int) -> TransitValue {
        .array((0..<m).map { kw(String(format: "key%04d", $0 % n)) })
    }

    static let mapSimple: TransitValue = [kw("a"): 1, kw("b"): 2, kw("c"): 3]
    static let mapMixed: TransitValue = [kw("a"): 1, kw("b"): "a string", kw("c"): true]
    static let vectorSimple: [TransitValue] = [1, 2, 3]
    static let vectorMixed: [TransitValue] = [0, 1, 2.0, true, false, "five", kw("six"), sym("seven"), "~eight", nil]
    static let smallStrings = ["", "a", "ab", "abc", "abcd", "abcde", "abcdef"]
    static let symbols = ["a", "ab", "abc", "abcd", "abcde", "a1", "b2", "c3", "a_b"]

    static func uuid(_ s: String) -> TransitValue { .uuid(UUID(uuidString: s)!) }
    static let uuids: [TransitValue] = [
        uuid("5a2cbea3-e8c6-428b-b525-21239370dd55"),
        uuid("d1dc64fa-da79-444b-9fa4-d4412f427289"),
        uuid("501a978e-3a3e-4060-b3be-1cf2bd4b1a38"),
        uuid("b3ba141a-a776-48e4-9fae-a28ea8571f58"),
    ]
    static let uris: [TransitValue] = [
        .uri("http://example.com"),
        .uri("ftp://example.com"),
        .uri("file:///path/to/file.txt"),
        .uri("http://www.詹姆斯.com/"),
    ]

    static func date(_ ms: Int64) -> TransitValue { .date(TransitDate.date(millis: ms)) }

    static func mapsWithKeys(_ a: TransitValue, _ b: TransitValue) -> TransitValue {
        [[a: 1, b: 2], [a: 3, b: 4], [a: 5, b: 6]]
    }

    /// The value each exemplar encodes.
    static let expected: [String: TransitValue] = {
        var e: [String: TransitValue] = [
            "nil": nil,
            "true": true,
            "false": false,
            "zero": 0,
            "one": 1,
            "one_string": "hello",
            "one_keyword": kw("hello"),
            "one_symbol": sym("hello"),
            "one_date": date(946_728_000_000),
            "vector_simple": .array(vectorSimple),
            "vector_empty": [],
            "vector_mixed": .array(vectorMixed),
            "vector_nested": [.array(vectorSimple), .array(vectorMixed)],
            "small_strings": .array(smallStrings.map { .string($0) }),
            "strings_tilde": .array(smallStrings.map { .string("~" + $0) }),
            "strings_hash": .array(smallStrings.map { .string("#" + $0) }),
            "strings_hat": .array(smallStrings.map { .string("^" + $0) }),
            "small_ints": .array(rangeCentered(on: 0)),
            "ints": .array((0..<128).map { .int($0) }),
            "ints_interesting": .array(interestingInts(negate: false)),
            "ints_interesting_neg": .array(interestingInts(negate: true)),
            "doubles_small": .array((-5...5).map { .double(Double($0)) }),
            "doubles_interesting": [-3.14159, 3.14159, 4e11, 2.998e8, 6.626e-34],
            "one_uuid": uuids[0],
            "uuids": .array(uuids),
            "one_uri": uris[0],
            "uris": .array(uris),
            "dates_interesting": [date(-6_106_017_600_000), date(0), date(946_728_000_000), date(1_396_909_037_000)],
            "symbols": .array(symbols.map(sym)),
            "keywords": .array(symbols.map(kw)),
            "list_simple": .list(vectorSimple),
            "list_empty": .list([]),
            "list_mixed": .list(vectorMixed),
            "list_nested": .list([.list(vectorSimple), .list(vectorMixed)]),
            "set_simple": .set(Set(vectorSimple)),
            "set_empty": .set([]),
            "set_mixed": .set(Set(vectorMixed)),
            "set_nested": .set([.set(Set(vectorSimple)), .set(Set(vectorMixed))]),
            "map_simple": mapSimple,
            "map_mixed": mapMixed,
            "map_nested": [kw("simple"): mapSimple, kw("mixed"): mapMixed],
            "map_string_keys": ["first": 1, "second": 2, "third": 3],
            "map_numeric_keys": [1: "one", 2: "two"],
            "map_vector_keys": [[1, 1]: "one", [2, 2]: "two"],
            "map_10_items": mapOfSize(10),
            "maps_two_char_sym_keys": mapsWithKeys(sym("aa"), sym("bb")),
            "maps_three_char_sym_keys": mapsWithKeys(sym("aaa"), sym("bbb")),
            "maps_four_char_sym_keys": mapsWithKeys(sym("aaaa"), sym("bbbb")),
            "maps_two_char_keyword_keys": mapsWithKeys(kw("aa"), kw("bb")),
            "maps_three_char_keyword_keys": mapsWithKeys(kw("aaa"), kw("bbb")),
            "maps_four_char_keyword_keys": mapsWithKeys(kw("aaaa"), kw("bbbb")),
            "maps_two_char_string_keys": mapsWithKeys("aa", "bb"),
            "maps_three_char_string_keys": mapsWithKeys("aaa", "bbb"),
            "maps_four_char_string_keys": mapsWithKeys("aaaa", "bbbb"),
            "maps_unrecognized_keys": [
                .tagged(TaggedValue(tag: "abcde", rep: kw("anything"))),
                .tagged(TaggedValue(tag: "fghij", rep: kw("anything-else"))),
            ],
            "map_unrecognized_vals": [kw("key"): "~Unrecognized"],
            "vector_1935_keywords_repeated_twice": vectorOfKeywords(1935, 3870),
            "vector_1936_keywords_repeated_twice": vectorOfKeywords(1936, 3872),
            "vector_1937_keywords_repeated_twice": vectorOfKeywords(1937, 3874),
            "vector_unrecognized_vals": ["~Unrecognized"],
            "vector_special_numbers": [.double(.nan), .double(.infinity), .double(-.infinity)],
            "cmap_null_key": [nil: "null as map key", [1, 2]: "Array as key to force cmap"],
            "cmap_pathological": [
                [kw("any-value"): [["this vector makes this a cmap"]: "any value", "any string": kw("victim")]],
                [kw("victim"): kw("any-other-value")],
            ],
        ]
        for n in [10, 1935, 1936, 1937] {
            e["map_\(n)_nested"] = [kw("f"): mapOfSize(n), kw("s"): mapOfSize(n)]
        }
        return e
    }()
}

extension TransitValue {
    /// True if writing the value gives the same bytes every time: Swift
    /// dictionaries and sets iterate in an order that varies between runs.
    var hasStableEncoding: Bool {
        switch self {
        case let .map(m): return m.count <= 1 && m.allSatisfy { $0.key.hasStableEncoding && $0.value.hasStableEncoding }
        case let .set(s): return s.count <= 1 && s.allSatisfy(\.hasStableEncoding)
        case let .array(a), let .list(a): return a.allSatisfy(\.hasStableEncoding)
        case let .tagged(t): return t.rep.hasStableEncoding
        case let .link(l): return l.rep.hasStableEncoding
        default: return true
        }
    }
}
