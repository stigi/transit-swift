import Foundation
@testable import Transit
import XCTest

final class WriterTests: XCTestCase {
    private func json(_ v: TransitValue) throws -> String { try TransitWriter(format: .json).writeString(v) }
    private func verbose(_ v: TransitValue) throws -> String { try TransitWriter(format: .jsonVerbose).writeString(v) }
    private func kw(_ s: String) -> TransitValue { .keyword(Keyword(s)) }

    // MARK: Top-level quoting

    func testScalarsAreQuotedAtTopLevel() throws {
        XCTAssertEqual(try json(nil), #"["~#'",null]"#)
        XCTAssertEqual(try json(true), #"["~#'",true]"#)
        XCTAssertEqual(try json(42), #"["~#'",42]"#)
        XCTAssertEqual(try json("hi"), #"["~#'","hi"]"#)
        XCTAssertEqual(try json(kw("k")), #"["~#'","~:k"]"#)
        XCTAssertEqual(try verbose("hi"), #"{"~#'":"hi"}"#)
        XCTAssertEqual(try json(.tagged(TaggedValue(tag: "X", rep: "abc"))), #"["~#'","~Xabc"]"#)
    }

    func testCompositesAreNotQuoted() throws {
        XCTAssertEqual(try json([1, 2]), "[1,2]")
        XCTAssertEqual(try json(.list([1])), #"["~#list",[1]]"#)
        XCTAssertEqual(try json(.set([1])), #"["~#set",[1]]"#)
        XCTAssertEqual(try json([:]), #"["^ "]"#)
        XCTAssertEqual(try verbose([:]), "{}")
        XCTAssertEqual(try json(.tagged(TaggedValue(tag: "point", rep: [1, 2]))), #"["~#point",[1,2]]"#)
    }

    // MARK: Scalars

    func testStringEscaping() throws {
        XCTAssertEqual(try json(["~a", "^a", "`a", "a~", "#a", "", "^ "]), ##"["~~a","~^a","~`a","a~","#a","","~^ "]"##)
    }

    func testJSONStringEscaping() throws {
        XCTAssertEqual(try json(["quote\"back\\slash"]), #"["quote\"back\\slash"]"#)
        XCTAssertEqual(try json(["\n\r\t\u{08}\u{0C}\u{01}\u{1F}"]), #"["\n\r\t\b\f\u0001\u001f"]"#)
        // Non-ASCII is written as UTF-8, not escaped.
        XCTAssertEqual(try json(["詹姆斯 🎉"]), #"["詹姆斯 🎉"]"#)
    }

    func testIntegers() throws {
        let max = Int64(1) << 53 - 1
        XCTAssertEqual(try json([0, -1, .int(max), .int(-max)]), "[0,-1,9007199254740991,-9007199254740991]")
        // Beyond 2^53 - 1 JavaScript loses precision, so they become strings.
        XCTAssertEqual(try json([.int(max + 1), .int(-max - 1)]), #"["~i9007199254740992","~i-9007199254740992"]"#)
        XCTAssertEqual(try json([.int(.max), .int(.min)]), #"["~i9223372036854775807","~i-9223372036854775808"]"#)
        XCTAssertEqual(try json([.bigInt(BigInt("123456789012345678901234567890")!)]), #"["~n123456789012345678901234567890"]"#)
    }

    func testDoubles() throws {
        XCTAssertEqual(try json([1.5, -0.0, 0.0, 100.0, 1e7, 1e-3, 1e-4, 4e11, 6.626e-34]),
                       "[1.5,-0.0,0.0,100.0,1.0E7,0.001,1.0E-4,4.0E11,6.626E-34]")
        XCTAssertEqual(try json([.double(.nan), .double(.infinity), .double(-.infinity)]), #"["~zNaN","~zINF","~z-INF"]"#)
        XCTAssertEqual(try json([.bigDecimal(BigDecimal("1.50")!)]), #"["~f1.50"]"#)
    }

    func testDoubleFormattingMatchesJava() {
        let cases: [(Double, String)] = [
            (1, "1.0"), (-1, "-1.0"), (0.1, "0.1"), (0.001, "0.001"), (0.0001, "1.0E-4"),
            (1234567, "1234567.0"), (12345678, "1.2345678E7"), (1e21, "1.0E21"), (123.456, "123.456"),
            // Java prints "4.9E-324"; "5.0E-324" is the shortest that roundtrips.
            (Double.leastNonzeroMagnitude, "5.0E-324"), (Double.greatestFiniteMagnitude, "1.7976931348623157E308"),
            (0.30000000000000004, "0.30000000000000004"), (2.998e8, "2.998E8"), (9999999, "9999999.0"),
        ]
        for (d, expected) in cases {
            XCTAssertEqual(formatDouble(d), expected, "\(d)")
            XCTAssertEqual(Double(formatDouble(d)), d, "\(d) must roundtrip")
        }
    }

    func testOtherScalars() throws {
        let u = UUID(uuidString: "5a2cbea3-e8c6-428b-b525-21239370dd55")!
        XCTAssertEqual(try json([
            .symbol("clojure.core/map"),
            .uri("http://example.com/?a=b"),
            .char("x"),
            .uuid(u),
            .bytes(Data([0, 1, 2, 255])),
            .date(TransitDate.date(millis: 1_396_909_037_000)),
        ]), #"["~$clojure.core/map","~rhttp://example.com/?a=b","~cx","~u5a2cbea3-e8c6-428b-b525-21239370dd55","~bAAEC/w==","~m1396909037000"]"#)
    }

    func testVerboseWritesDatesAsRFC3339() throws {
        XCTAssertEqual(try verbose([.date(TransitDate.date(millis: 482_196_050_520))]), #"["~t1985-04-12T23:20:50.520Z"]"#)
    }

    // MARK: Maps

    func testMapWithStringableKeys() throws {
        XCTAssertEqual(try json([kw("a"): 1]), #"["^ ","~:a",1]"#)
        XCTAssertEqual(try verbose([kw("a"): 1]), #"{"~:a":1}"#)
        XCTAssertEqual(try json(["a": 1]), #"["^ ","a",1]"#)
    }

    func testScalarMapKeysUseStringForm() throws {
        XCTAssertEqual(try json([nil: 1]), #"["^ ","~_",1]"#)
        XCTAssertEqual(try json([true: 1]), #"["^ ","~?t",1]"#)
        XCTAssertEqual(try json([false: 1]), #"["^ ","~?f",1]"#)
        XCTAssertEqual(try json([42: 1]), #"["^ ","~i42",1]"#)
        XCTAssertEqual(try json([1.5: 1]), #"["^ ","~d1.5",1]"#)
        XCTAssertEqual(try verbose([42: 1]), #"{"~i42":1}"#)
        XCTAssertEqual(try json([.date(TransitDate.date(millis: 5)): 1]), #"["^ ","~m5",1]"#)
        XCTAssertEqual(try json([.tagged(TaggedValue(tag: "X", rep: "y")): 1]), #"["^ ","~Xy",1]"#)
    }

    func testCompositeKeysUseCmap() throws {
        XCTAssertEqual(try json([[1, 2]: "v"]), #"["~#cmap",[[1,2],"v"]]"#)
        XCTAssertEqual(try verbose([[1, 2]: "v"]), #"{"~#cmap":[[1,2],"v"]}"#)
        XCTAssertEqual(try json([.list([1]): "v"]), #"["~#cmap",[["~#list",[1]],"v"]]"#)
        // Keys of a cmap are written as values: a null key is plain null.
        let mixed = try json([nil: 1, [1]: 2])
        XCTAssertTrue(mixed.hasPrefix(#"["~#cmap",["#), mixed)
        XCTAssertTrue(mixed.contains("null,1"), mixed)
    }

    func testLinks() throws {
        let link = Link(href: "http://example.com", rel: "self")
        let out = try verbose(.link(link))
        XCTAssertTrue(out.hasPrefix(#"{"~#link":{"#), out)
        XCTAssertTrue(out.contains(#""href":"~rhttp://example.com""#), out)
        XCTAssertTrue(out.contains(#""rel":"self""#), out)
        XCTAssertEqual(try TransitReader().read(json(.link(link))), .link(link))
    }

    // MARK: Caching

    func testKeywordsSymbolsAndTagsAreCached() throws {
        XCTAssertEqual(try json([kw("abcd"), kw("abcd"), .symbol("efgh"), .symbol("efgh")]), #"["~:abcd","^0","~$efgh","^1"]"#)
        XCTAssertEqual(try json([.set([1]), .set([2])]), #"[["~#set",[1]],["^0",[2]]]"#)
    }

    func testCacheThreshold() throws {
        // Cacheable means 4+ characters including the tag: "~:a" is not, "~:ab" is.
        XCTAssertEqual(try json([kw("a"), kw("a")]), #"["~:a","~:a"]"#)
        XCTAssertEqual(try json([kw("ab"), kw("ab")]), #"["~:ab","^0"]"#)
    }

    func testStringValuesAreNotCachedButMapKeysAre() throws {
        XCTAssertEqual(try json(["abcd", "abcd"]), #"["abcd","abcd"]"#)
        XCTAssertEqual(try json([["abcd": 1], ["abcd": 2]]), #"[["^ ","abcd",1],["^ ","^0",2]]"#)
        // Short keys are not cached.
        XCTAssertEqual(try json([["abc": 1], ["abc": 2]]), #"[["^ ","abc",1],["^ ","abc",2]]"#)
    }

    func testCacheIsResetPerTopLevelValue() throws {
        let writer = TransitWriter(format: .json)
        let value: TransitValue = [kw("abcd"), kw("abcd")]
        XCTAssertEqual(try writer.writeString(value), try writer.writeString(value))
        let stream = String(decoding: try writer.writeAll([value, value]), as: UTF8.self)
        XCTAssertEqual(stream, "[\"~:abcd\",\"^0\"]\n[\"~:abcd\",\"^0\"]\n")
    }

    func testVerboseDoesNotCache() throws {
        XCTAssertEqual(try verbose([kw("abcd"), kw("abcd")]), #"["~:abcd","~:abcd"]"#)
    }

    func testCacheCodesRollOverAfter1936Entries() throws {
        let keywords = (0..<1937).map { kw(String(format: "k%04d", $0)) }
        let out = try json(.array(keywords + keywords))
        let strings = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String])
        XCTAssertEqual(strings[0], "~:k0000")
        XCTAssertEqual(strings[1935], "~:k1935")
        // The 1937th entry wraps: the cache is cleared and k1936 takes index 0.
        XCTAssertEqual(strings[1936], "~:k1936")
        XCTAssertEqual(strings[1937], "~:k0000", "cleared, so written again in full")
        XCTAssertEqual(strings[1938], "~:k0001")
        XCTAssertEqual(try TransitReader().read(Data(out.utf8)), .array(keywords + keywords))
    }

    // MARK: MessagePack specifics

    func testMessagePackUsesNativeTypes() throws {
        let writer = TransitWriter(format: .msgpack)
        XCTAssertEqual([UInt8](try writer.write([1, true, nil])), [0x93, 0x01, 0xC3, 0xC0])
        XCTAssertEqual([UInt8](try writer.write([kw("a"): 1])), [0x81, 0xA3] + Array("~:a".utf8) + [0x01])
        // Integer keys stay integers.
        XCTAssertEqual([UInt8](try writer.write([1: 2])), [0x81, 0x01, 0x02])
        // Large integers stay integers: MessagePack holds 64 bits.
        XCTAssertEqual([UInt8](try writer.write([.int(.max)])), [0x91, 0xCF, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
    }

    func testMessagePackWritesUUIDsAndDatesAsTaggedArrays() throws {
        let writer = TransitWriter(format: .msgpack)
        let u = UUID(uuidString: "00000000-0000-0001-0000-000000000002")!
        XCTAssertEqual([UInt8](try writer.write([.uuid(u)])), [0x91, 0x92, 0xA3] + Array("~#u".utf8) + [0x92, 0x01, 0x02])
        XCTAssertEqual([UInt8](try writer.write([.date(TransitDate.date(millis: 7))])), [0x91, 0x92, 0xA3] + Array("~#m".utf8) + [0x07])
        // As map keys they use string form.
        XCTAssertEqual(try TransitReader(format: .msgpack).read(writer.write([.uuid(u): 1])), [.uuid(u): 1])
    }

    // MARK: Errors

    func testEmptyTagIsRejected() {
        XCTAssertThrowsError(try json(.tagged(TaggedValue(tag: "", rep: 1)))) { error in
            XCTAssertEqual(error as? TransitError, .invalidTag(""))
        }
    }

    func testWriteStringRejectsMessagePack() {
        XCTAssertThrowsError(try TransitWriter(format: .msgpack).writeString([1]))
    }

    func testMimeTypes() {
        XCTAssertEqual(TransitFormat.json.mimeType, "application/transit+json")
        XCTAssertEqual(TransitFormat.jsonVerbose.mimeType, "application/transit+json")
        XCTAssertEqual(TransitFormat.msgpack.mimeType, "application/transit+msgpack")
    }

    func testTaggedValuesWhoseStringFormWouldReadBackDifferently() throws {
        // Found by fuzzing: "~~x" reads back as the string "~x", and a tag of
        // one Character but two Unicode scalars reads back as a different tag.
        for tag in ["~", "^", "`", "#", "🇩🇪", "é\u{301}", "X", "é"] {
            let value = TransitValue.tagged(TaggedValue(tag: tag, rep: "rep"))
            for format in TransitFormat.allCases {
                let back = try TransitReader(format: format).read(TransitWriter(format: format).write([value]))
                XCTAssertEqual(back, [value], "\(tag) in \(format)")
            }
        }
        XCTAssertEqual(try TransitWriter().writeString([.tagged(TaggedValue(tag: "~", rep: "x"))]), #"[["~#~","x"]]"#)
        XCTAssertEqual(try TransitWriter().writeString([.tagged(TaggedValue(tag: "X", rep: "x"))]), #"["~Xx"]"#)
    }

    func testFormatNamesMatchTheSpecification() {
        XCTAssertEqual(TransitFormat.allCases.map(\.rawValue), ["json", "json-verbose", "msgpack"])
        XCTAssertEqual(TransitFormat(rawValue: "json-verbose"), .jsonVerbose)
    }
}
