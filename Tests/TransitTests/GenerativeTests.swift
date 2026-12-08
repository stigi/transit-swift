import Foundation
import Transit
import XCTest

/// Randomized roundtrip tests, the counterpart of transit-format's
/// `bin/verify -gen`. A fixed seed keeps failures reproducible.
final class GenerativeTests: XCTestCase {
    func testRandomValuesRoundtripInEveryFormat() throws {
        var gen = ValueGenerator(seed: 1)
        for iteration in 0..<1500 {
            let value = gen.value(depth: 4)
            for format in TransitFormat.allCases {
                let data = try TransitWriter(format: format).write(value)
                let back = try TransitReader(format: format).read(data)
                if back != value {
                    XCTFail("iteration \(iteration), \(format): \(value)\n  read back: \(back)")
                    return
                }
            }
        }
    }

    func testRandomValuesConvertBetweenFormats() throws {
        var gen = ValueGenerator(seed: 2)
        for _ in 0..<300 {
            let value = gen.value(depth: 3)
            var current = value
            for format in [TransitFormat.msgpack, .jsonVerbose, .json, .msgpack] {
                current = try TransitReader(format: format).read(TransitWriter(format: format).write(current))
            }
            XCTAssertEqual(current, value)
        }
    }

    func testJSONOutputIsValidJSON() throws {
        var gen = ValueGenerator(seed: 3)
        for _ in 0..<500 {
            let value = gen.value(depth: 3)
            for format in [TransitFormat.json, .jsonVerbose] {
                let data = try TransitWriter(format: format).write(value)
                XCTAssertNoThrow(try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
                                 String(decoding: data, as: UTF8.self))
            }
        }
    }

    func testHeavyCacheUseAcrossRollover() throws {
        // Thousands of distinct cacheable keys, repeated, nested in maps: the
        // writer and reader caches must stay in step through several wraps.
        var gen = SplitMix64(seed: 4)
        var maps: [TransitValue] = []
        for _ in 0..<300 {
            var m: [TransitValue: TransitValue] = [:]
            for _ in 0..<20 {
                let k = Int(gen.next() % 5000)
                m[.keyword(Keyword("ns\(k % 7)/key\(k)"))] = .symbol(Symbol("sym\(gen.next() % 3000)"))
                m[.string("string-key-\(k)")] = .int(Int64(k))
            }
            maps.append(.map(m))
        }
        let value = TransitValue.array(maps)
        for format in TransitFormat.allCases {
            XCTAssertEqual(try TransitReader(format: format).read(TransitWriter(format: format).write(value)), value, "\(format)")
        }
    }

    func testRandomGarbageNeverCrashesTheReader() {
        // The readers must reject garbage with an error, not crash.
        var gen = SplitMix64(seed: 5)
        var valueGen = ValueGenerator(seed: 6)
        for _ in 0..<2000 {
            for format in [TransitFormat.json, .msgpack] {
                var bytes = [UInt8](try! TransitWriter(format: format).write(valueGen.value(depth: 2)))
                // Corrupt a valid encoding: flip, drop or insert a few bytes.
                for _ in 0...(gen.next() % 3) where !bytes.isEmpty {
                    let i = Int(gen.next() % UInt64(bytes.count))
                    switch gen.next() % 3 {
                    case 0: bytes[i] ^= UInt8(truncatingIfNeeded: gen.next() | 1)
                    case 1: bytes.remove(at: i)
                    default: bytes.insert(UInt8(truncatingIfNeeded: gen.next()), at: i)
                    }
                }
                // The Codable decoder parses into a tape instead of a tree:
                // it must accept and reject exactly what the reader does.
                let read = try? TransitReader(format: format).read(Data(bytes))
                let decoded = try? TransitDecoder(format: format).decode(TransitValue.self, from: Data(bytes))
                XCTAssertEqual(read, decoded, "\(format): \(bytes)")
            }
        }
    }

    func testDecoderAgreesWithReader() throws {
        // TransitDecoder reads onto a tape, with its own handling of sets,
        // lists, composite keys and quotes; decoding a TransitValue from it
        // must give what TransitReader gives.
        var gen = ValueGenerator(seed: 7)
        for iteration in 0..<1000 {
            let value = gen.value(depth: 4)
            for format in TransitFormat.allCases {
                let data = try TransitWriter(format: format).write(value)
                let decoded = try TransitDecoder(format: format).decode(TransitValue.self, from: data)
                if decoded != value {
                    XCTFail("iteration \(iteration), \(format): \(value)\n  decoded: \(decoded)")
                    return
                }
            }
            XCTAssertEqual(try TransitDecoder().decode(TransitValue.self, from: value), value)
        }
    }
}

/// Generates random ``TransitValue``s covering every case.
struct ValueGenerator {
    private var rng: SplitMix64

    init(seed: UInt64) { rng = SplitMix64(seed: seed) }

    private mutating func int(_ n: Int) -> Int { Int(rng.next() % UInt64(n)) }
    private mutating func bool() -> Bool { rng.next() & 1 == 0 }

    mutating func value(depth: Int) -> TransitValue {
        if depth <= 0 || int(3) == 0 { return scalar() }
        return composite(depth: depth - 1)
    }

    mutating func scalar() -> TransitValue {
        switch int(19) {
        case 0: return .null
        case 1: return .bool(bool())
        case 2: return .int(interestingInt())
        case 3: return .double(interestingDouble())
        case 4, 5: return .string(string())
        case 6: return .bytes(Data((0..<int(20)).map { _ in UInt8(truncatingIfNeeded: rng.next()) }))
        case 7: return .keyword(Keyword(name()))
        case 8: return .symbol(Symbol(name()))
        case 9: return .bigInt(BigInt((bool() ? "-" : "") + String(rng.next()) + String(rng.next()))!)
        case 10: return .bigDecimal(BigDecimal("\(Int64(bitPattern: rng.next()) % 100_000).\(rng.next() % 1000)")!)
        case 11:
            // Years 0001 to 9999, so the RFC 3339 form of verbose mode applies.
            let ms = -62_135_596_800_000 + Int64(rng.next() % (253_402_300_799_999 + 62_135_596_800_000))
            return .date(TransitDate.date(millis: ms))
        case 12: return .uuid(UUID())
        case 13: return .uri(TransitURI("https://example.com/\(name())?q=\(int(100))"))
        case 14: return .char(["a", "~", "^", "é", "🎉", "\"", "\n", " "][int(8)])
        case 15: return .keyword(Keyword(["a", "abcd", "ns/name", "x/y", "long-keyword-name"][int(5)]))
        case 16: return .tagged(TaggedValue(tag: ["X", "Y"][int(2)], rep: .string(string())))
        case 17: return .double([.nan, .infinity, -.infinity, -0.0][int(4)])
        default: return .string(["~", "^", "`", "^ ", "~#tag", "^0", "~:kw", "abcd"][int(8)] + string())
        }
    }

    mutating func composite(depth: Int) -> TransitValue {
        let count = int(6)
        switch int(8) {
        case 0: return .array((0..<count).map { _ in value(depth: depth) })
        case 1: return .list((0..<count).map { _ in value(depth: depth) })
        case 2: return .set(Set((0..<count).map { _ in value(depth: depth) }))
        case 3:
            // Map with scalar keys only, which takes the "^ " / object form.
            var m: [TransitValue: TransitValue] = [:]
            for _ in 0..<count { m[scalar()] = value(depth: depth) }
            return .map(m)
        case 4:
            // Map with any keys, which may need the cmap form.
            var m: [TransitValue: TransitValue] = [:]
            for _ in 0..<count { m[value(depth: depth)] = value(depth: depth) }
            return .map(m)
        case 5:
            return .link(Link(href: TransitURI("http://x/\(name())"), rel: name(),
                              name: bool() ? name() : nil, prompt: bool() ? string() : nil,
                              render: bool() ? .image : nil))
        case 6:
            // Clojure writes ratios in lowest terms; random big components need not be.
            return .ratio(Ratio(numerator: BigInt((bool() ? "-" : "") + String(rng.next()) + String(rng.next()))!,
                                denominator: BigInt(1 + rng.next() % 1_000_000))!)
        default:
            return .tagged(TaggedValue(tag: ["point", "my/tag", "q", "Z"][int(4)], rep: value(depth: depth)))
        }
    }

    // Spelled out with explicit types: the literal form takes Swift 6.0 too long to type-check.
    private static let edgeInts: [Int64] = {
        let p53: Int64 = 1 << 53
        let p31: Int64 = 1 << 31
        return [Int64.max, Int64.min, p53, -p53, p53 - 1, p31, -p31 - 1]
    }()

    private mutating func interestingInt() -> Int64 {
        switch int(5) {
        case 0: return Int64(int(300)) - 150
        case 1: return Self.edgeInts[int(Self.edgeInts.count)]
        default: return Int64(bitPattern: rng.next()) >> int(64)
        }
    }

    private mutating func interestingDouble() -> Double {
        switch int(4) {
        case 0:
            let d = Double(bitPattern: rng.next())
            return d.isFinite ? d : 1.5
        case 1: return Double(Int64(bitPattern: rng.next()) % 1_000_000) / 1000
        case 2: return [Double.leastNonzeroMagnitude, .greatestFiniteMagnitude, 1e-7, 1e7, 0.1, 123456789.0][int(6)]
        default: return Double(int(1000))
        }
    }

    private mutating func string() -> String {
        let alphabet: [String] = ["a", "b", "z", "0", " ", "~", "^", "`", "#", "\"", "\\", "/", "\n", "\t", "\u{01}",
                                  "é", "ß", "詹", "🎉", "\u{2028}", "\u{FEFF}"]
        return (0..<int(12)).map { _ in alphabet[int(alphabet.count)] }.joined()
    }

    private mutating func name() -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz-")
        let n = 1 + int(8)
        let base = String((0..<n).map { _ in letters[int(26)] })
        return bool() ? base : "ns.\(letters[int(26)])/\(base)"
    }
}
