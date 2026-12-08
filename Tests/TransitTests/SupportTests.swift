import Foundation
@testable import Transit
import XCTest

final class CacheCodeTests: XCTestCase {
    func testCodesMatchSpecification() {
        XCTAssertEqual(CacheCode.code(for: 0), "^0")
        XCTAssertEqual(CacheCode.code(for: 43), "^[")
        XCTAssertEqual(CacheCode.code(for: 44), "^10")
        XCTAssertEqual(CacheCode.code(for: 1935), "^[[")
    }

    func testEveryCodeRoundtrips() {
        for i in 0..<CacheCode.size {
            let code = CacheCode.code(for: i)
            XCTAssertEqual(CacheCode.index(digits: Array(code.utf8.dropFirst())), i)
        }
    }

    func testInvalidCodes() {
        XCTAssertNil(CacheCode.index(digits: Array("".utf8)))
        XCTAssertNil(CacheCode.index(digits: Array("\\".utf8))) // 92: one past the last digit
        XCTAssertNil(CacheCode.index(digits: Array("/".utf8)))  // 47: one before the first
        XCTAssertNil(CacheCode.index(digits: Array("000".utf8)))
    }

    func testCacheability() {
        XCTAssertTrue(CacheCode.isCacheable(Array("~:abc".utf8), asMapKey: false))
        XCTAssertTrue(CacheCode.isCacheable(Array("~$abc".utf8), asMapKey: false))
        XCTAssertTrue(CacheCode.isCacheable(Array("~#abc".utf8), asMapKey: false))
        XCTAssertFalse(CacheCode.isCacheable(Array("~:a".utf8), asMapKey: false))
        XCTAssertFalse(CacheCode.isCacheable(Array("abcd".utf8), asMapKey: false))
        XCTAssertFalse(CacheCode.isCacheable(Array("~iabcd".utf8), asMapKey: false))
        XCTAssertTrue(CacheCode.isCacheable(Array("abcd".utf8), asMapKey: true))
        XCTAssertFalse(CacheCode.isCacheable(Array("abc".utf8), asMapKey: true))
    }

    func testWriteCacheWrapsAndRestarts() {
        var cache = WriteCache()
        for i in 0..<CacheCode.size { _ = cache.cache("~:k\(i)xx", asMapKey: false) }
        XCTAssertEqual(cache.cache("~:k0xx", asMapKey: false), "^0")
        // Entry 1937 clears the cache.
        XCTAssertEqual(cache.cache("~:new!", asMapKey: false), "~:new!")
        XCTAssertEqual(cache.cache("~:k0xx", asMapKey: false), "~:k0xx")
        XCTAssertEqual(cache.cache("~:new!", asMapKey: false), "^0")
    }
}

final class TransitDateTests: XCTestCase {
    func testFormatting() {
        XCTAssertEqual(TransitDate.rfc3339(millis: 0), "1970-01-01T00:00:00.000Z")
        XCTAssertEqual(TransitDate.rfc3339(millis: -6_106_017_600_000), "1776-07-04T12:00:00.000Z")
        XCTAssertEqual(TransitDate.rfc3339(millis: 951_782_400_000), "2000-02-29T00:00:00.000Z")
        XCTAssertEqual(TransitDate.rfc3339(millis: -1), "1969-12-31T23:59:59.999Z")
        XCTAssertEqual(TransitDate.rfc3339(millis: 253_402_300_799_999), "9999-12-31T23:59:59.999Z")
    }

    func testParsing() {
        XCTAssertEqual(TransitDate.millis(rfc3339: "1970-01-01T00:00:00.000Z"), 0)
        XCTAssertEqual(TransitDate.millis(rfc3339: "1985-04-12T23:20:50.52Z"), 482_196_050_520)
        XCTAssertEqual(TransitDate.millis(rfc3339: "1985-04-12T23:20:50.523456Z"), 482_196_050_523)
        XCTAssertEqual(TransitDate.millis(rfc3339: "1985-04-12T23:20:50Z"), 482_196_050_000)
        XCTAssertEqual(TransitDate.millis(rfc3339: "1996-12-19T16:39:57-08:00"), 851_042_397_000)
        XCTAssertEqual(TransitDate.millis(rfc3339: "1996-12-20T00:39:57+00:00"), 851_042_397_000)
        XCTAssertEqual(TransitDate.millis(rfc3339: "1996-12-20T01:39:57+0100"), 851_042_397_000)
        XCTAssertEqual(TransitDate.millis(rfc3339: "1776-07-04T12:00:00.000-00:00"), -6_106_017_600_000)
        XCTAssertEqual(TransitDate.millis(rfc3339: "2014-04-07"), 1_396_828_800_000)
        XCTAssertEqual(TransitDate.millis(rfc3339: "2014-04-07t22:17:17z"), 1_396_909_037_000)
    }

    func testRejectsInvalid() {
        for s in ["", "2014", "2014-13-01", "2014-01-32", "2014-01-01T25:00:00Z", "2014-01-01T00:00", "2014-01-01T00:00:00.Z",
                  "2014-01-01T00:00:00X", "2014-01-01T00:00:00Z ", "14-01-01"] {
            XCTAssertNil(TransitDate.millis(rfc3339: s), s)
        }
    }

    func testFormatParseRoundtripAcrossCenturies() {
        var generator = SplitMix64(seed: 42)
        for _ in 0..<10_000 {
            // Years 0001 to 9999.
            let ms = Int64(bitPattern: generator.next()) % 253_402_300_799_999
            let clamped = max(ms, -62_135_596_800_000)
            let text = TransitDate.rfc3339(millis: clamped)
            XCTAssertEqual(TransitDate.millis(rfc3339: text), clamped, text)
        }
    }

    func testAgreesWithFoundation() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var generator = SplitMix64(seed: 7)
        for _ in 0..<1000 {
            let ms = Int64(generator.next() % 4_102_444_800_000) // 1970 to 2100
            let date = TransitDate.date(millis: ms)
            XCTAssertEqual(TransitDate.rfc3339(millis: ms), formatter.string(from: date))
            XCTAssertEqual(TransitDate.millis(date), ms)
        }
    }
    func testDatesOutOfRangeDoNotCrash() throws {
        // Found by fuzzing: a long year overflowed while parsing.
        for text in ["177614974415984448765951-07-01", "9999999999-01-01T00:00:00Z", "-999999999999-01-01",
                     "292278994-08-17T07:12:55.808Z"] {
            XCTAssertNil(TransitDate.millis(rfc3339: text), text)
            XCTAssertThrowsError(try TransitReader().read(#"["~t\#(text)"]"#), text)
        }
        XCTAssertEqual(TransitDate.millis(rfc3339: "292278994-08-17T07:12:55.807Z"), .max)
        XCTAssertEqual(TransitDate.millis(rfc3339: "+275760-09-13T00:00:00Z"), 8_640_000_000_000_000)

        // Dates beyond Int64 milliseconds are clamped when written.
        XCTAssertEqual(TransitDate.millis(Date(timeIntervalSince1970: 1e300)), .max)
        XCTAssertEqual(TransitDate.millis(Date(timeIntervalSince1970: -1e300)), .min)
        XCTAssertEqual(TransitDate.millis(Date(timeIntervalSince1970: .nan)), 0)
        for format in TransitFormat.allCases {
            XCTAssertNoThrow(try TransitWriter(format: format).write(.date(Date(timeIntervalSince1970: 1e300))))
        }
        _ = TransitValue.date(Date(timeIntervalSince1970: -1e300)).description
    }
}

final class TypeTests: XCTestCase {
    func testKeywordNamespace() {
        XCTAssertEqual(Keyword("user/name").namespace, "user")
        XCTAssertEqual(Keyword("user/name").name, "name")
        XCTAssertNil(Keyword("name").namespace)
        XCTAssertEqual(Keyword(namespace: "a.b", name: "c").rawValue, "a.b/c")
        XCTAssertNil(Symbol("/").namespace)
        XCTAssertEqual(Symbol("/").name, "/")
        XCTAssertEqual(Symbol("clojure.core//").namespace, "clojure.core")
        XCTAssertEqual(Symbol("clojure.core//").name, "/")
    }

    func testBigInt() {
        XCTAssertEqual(BigInt("+007")?.description, "7")
        XCTAssertEqual(BigInt("-0")?.description, "0")
        XCTAssertEqual(BigInt("-0012")?.description, "-12")
        XCTAssertEqual(BigInt("-12"), BigInt(-12))
        XCTAssertNil(BigInt(""))
        XCTAssertNil(BigInt("-"))
        XCTAssertNil(BigInt("1.5"))
        XCTAssertEqual(BigInt("9223372036854775807")?.int64Value, .max)
        XCTAssertNil(BigInt("9223372036854775808")?.int64Value)
    }

    func testBigDecimal() {
        for valid in ["1", "-1.5", "+2.", ".5", "1e10", "1.5E-3"] { XCTAssertNotNil(BigDecimal(valid), valid) }
        for invalid in ["", ".", "e5", "1e", "1.5.5", "abc", "1 "] { XCTAssertNil(BigDecimal(invalid), invalid) }
        XCTAssertEqual(BigDecimal("1.25")?.decimalValue, Decimal(string: "1.25"))
        XCTAssertNotEqual(BigDecimal("1.50"), BigDecimal("1.5"))
    }

    func testNaNEqualsItselfInValues() {
        let nan = TransitValue.double(.nan)
        XCTAssertEqual(nan, nan)
        XCTAssertEqual(Set([nan, nan]).count, 1)
        XCTAssertEqual(TransitValue.double(0.0), .double(-0.0))
        XCTAssertEqual(Set([TransitValue.double(0.0), .double(-0.0)]).count, 1)
    }

    func testDistinctCasesAreNotEqual() {
        XCTAssertNotEqual(TransitValue.int(1), .double(1))
        XCTAssertNotEqual(TransitValue.array([1]), .list([1]))
        XCTAssertNotEqual(TransitValue.string("a"), .keyword("a"))
        XCTAssertNotEqual(TransitValue.keyword("a"), .symbol("a"))
    }

    func testAccessors() {
        let v: TransitValue = [.keyword("a"): [1, 2], "s": "str"]
        XCTAssertEqual(v[keyword: "a"]?[1], 2)
        XCTAssertNil(v[keyword: "a"]?[5])
        XCTAssertEqual(v["s"]?.stringValue, "str")
        XCTAssertNil(v["missing"])
        XCTAssertEqual(TransitValue.int(3).doubleValue, 3)
        XCTAssertEqual(TransitValue.bigInt(BigInt(5)).intValue, 5)
        XCTAssertEqual(TransitValue.list([1]).arrayValue, [1])
        XCTAssertTrue(TransitValue.null.isNull)
    }

    func testDescription() {
        let v: TransitValue = [.keyword("a"), .symbol("b"), "c", .list([1]), .char("x"), .bigInt(BigInt(1)), nil]
        XCTAssertEqual(v.description, #"[:a b "c" (1) \x 1N nil]"#)
    }

    func testLinkRep() {
        let link = Link(href: "http://x", rel: "r", name: "n", render: .link)
        XCTAssertEqual(Link(rep: link.rep), link)
        XCTAssertNil(Link(rep: ["rel": "r"]))
        XCTAssertEqual(Link(rep: ["href": "http://x", "rel": "r"])?.href, "http://x")
    }
}

final class ConvertibleTests: XCTestCase {
    struct Point: TransitValueConvertible, TransitValueDecodable, Equatable {
        var x: Int64
        var y: Int64
        init(x: Int64, y: Int64) { self.x = x; self.y = y }
        var transitValue: TransitValue { .tagged(TaggedValue(tag: "point", rep: [.int(x), .int(y)])) }
        init(transitValue v: TransitValue) throws {
            guard let t = v.taggedValue, t.tag == "point", let xy = t.rep.arrayValue, xy.count == 2,
                  let x = xy[0].int64Value, let y = xy[1].int64Value
            else { throw TransitError.conversionFailed("point") }
            self.init(x: x, y: y)
        }
    }

    func testCustomTypeRoundtrip() throws {
        let points = [Point(x: 1, y: 2), Point(x: -3, y: 4)]
        for format in TransitFormat.allCases {
            let data = try TransitWriter(format: format).write(points)
            XCTAssertEqual(try TransitReader(format: format).read([Point].self, from: data), points)
        }
        XCTAssertEqual(try TransitWriter().writeString(Point(x: 1, y: 2).transitValue), #"["~#point",[1,2]]"#)
    }

    func testStandardTypes() throws {
        let date = Date(timeIntervalSince1970: 1)
        let uuid = UUID()
        let value: [String: TransitValue] = [
            "bool": true.transitValue, "int": 1.transitValue, "int64": Int64(2).transitValue,
            "double": 1.5.transitValue, "string": "s".transitValue, "date": date.transitValue,
            "uuid": uuid.transitValue, "data": Data([1]).transitValue,
            "url": URL(string: "http://x")!.transitValue, "optional": Optional<Int>.none.transitValue,
            "set": Set([1, 2]).transitValue, "huge": UInt64.max.transitValue,
        ]
        let back = try TransitReader().read(TransitWriter().write(value))
        XCTAssertEqual(try Bool(transitValue: back["bool"]!), true)
        XCTAssertEqual(try Int(transitValue: back["int"]!), 1)
        XCTAssertEqual(try Int64(transitValue: back["int64"]!), 2)
        XCTAssertEqual(try Double(transitValue: back["double"]!), 1.5)
        XCTAssertEqual(try String(transitValue: back["string"]!), "s")
        XCTAssertEqual(try Date(transitValue: back["date"]!), date)
        XCTAssertEqual(try UUID(transitValue: back["uuid"]!), uuid)
        XCTAssertEqual(try Data(transitValue: back["data"]!), Data([1]))
        XCTAssertEqual(back["url"]?.uriValue?.url, URL(string: "http://x"))
        XCTAssertEqual(try Int?(transitValue: back["optional"]!), nil)
        XCTAssertEqual(try Set<Int>(transitValue: back["set"]!), [1, 2])
        XCTAssertEqual(back["huge"], .bigInt(BigInt("18446744073709551615")!))
    }

    func testConversionErrors() {
        XCTAssertThrowsError(try Int(transitValue: "x"))
        XCTAssertThrowsError(try [Int](transitValue: ["x"]))
        XCTAssertThrowsError(try [String: Int](transitValue: [1, 2]))
    }
}

/// A small deterministic random number generator, so failures reproduce.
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
