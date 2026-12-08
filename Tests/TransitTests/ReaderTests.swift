import Foundation
@testable import Transit
import XCTest

final class ReaderTests: XCTestCase {
    private func read(_ s: String, _ reader: TransitReader = TransitReader()) throws -> TransitValue {
        try reader.read(s)
    }
    private func kw(_ s: String) -> TransitValue { .keyword(Keyword(s)) }

    // MARK: Ground types

    func testGroundTypes() throws {
        XCTAssertEqual(try read(#"[null,true,false,1,-1,1.5,"s"]"#), [nil, true, false, 1, -1, 1.5, "s"])
        XCTAssertEqual(try read("[1.0, 1e2, 1E-2, -0.0]"), [1.0, 100.0, 0.01, -0.0])
        XCTAssertEqual(try read("[9223372036854775807, -9223372036854775808]"), [.int(.max), .int(.min)])
        XCTAssertEqual(try read("[9223372036854775808]"), [.bigInt(BigInt("9223372036854775808")!)])
    }

    func testQuotedTopLevelScalars() throws {
        XCTAssertEqual(try read(#"["~#'","hello"]"#), "hello")
        XCTAssertEqual(try read(#"{"~#'":1}"#), 1)
        XCTAssertEqual(try read(#"["~#'",null]"#), nil)
    }

    func testBareTopLevelScalarsAreAccepted() throws {
        XCTAssertEqual(try read("1"), 1)
        XCTAssertEqual(try read(#""~:a""#), kw("a"))
    }

    func testScalarExtensionTypes() throws {
        let v = try read(#"["~:a/b","~$sym","~i123","~?t","~?f","~_","~d1.5","~f1.25","~n99","~zNaN","~zINF","~z-INF","~cx","~rhttp://a.b","~u5a2cbea3-e8c6-428b-b525-21239370dd55","~bAAEC/w==","~m1000","~t1970-01-01T00:00:01.000Z"]"#)
        XCTAssertEqual(v, [
            kw("a/b"), .symbol("sym"), 123, true, false, nil, 1.5,
            .bigDecimal(BigDecimal("1.25")!), .bigInt(BigInt("99")!),
            .double(.nan), .double(.infinity), .double(-.infinity),
            .char("x"), .uri("http://a.b"),
            .uuid(UUID(uuidString: "5a2cbea3-e8c6-428b-b525-21239370dd55")!),
            .bytes(Data([0, 1, 2, 255])),
            .date(Date(timeIntervalSince1970: 1)), .date(Date(timeIntervalSince1970: 1)),
        ])
    }

    func testHugeIntegerInStringFormBecomesBigInt() throws {
        XCTAssertEqual(try read(#"["~i18446744073709551616"]"#), [.bigInt(BigInt("18446744073709551616")!)])
    }

    func testEscapedStrings() throws {
        XCTAssertEqual(try read(#"["~~a","~^a","~`a","~","^","a~"]"#), ["~a", "^a", "`a", "~", "^", "a~"])
    }

    func testJSONEscapes() throws {
        XCTAssertEqual(try read(#"["a\"b\\c\/d\n\r\t\b\f"]"#), ["a\"b\\c/d\n\r\t\u{08}\u{0C}"])
        XCTAssertEqual(try read(#"["\u00e9\u8a79\ud83c\udf89"]"#), ["é詹🎉"])
        // Escapes inside transit-encoded strings are decoded before the tag is read.
        XCTAssertEqual(try read(#"["\u007e:kw"]"#), [kw("kw")])
    }

    // MARK: Composites

    func testComposites() throws {
        XCTAssertEqual(try read(#"["~#list",[1,2]]"#), .list([1, 2]))
        XCTAssertEqual(try read(#"["~#set",[1,2,2]]"#), .set([1, 2]))
        XCTAssertEqual(try read(#"["^ ","~:a",1,"b",[2]]"#), [kw("a"): 1, "b": [2]])
        XCTAssertEqual(try read(#"{"~:a":1,"b":[2]}"#), [kw("a"): 1, "b": [2]])
        XCTAssertEqual(try read(#"["~#cmap",[[1],2,null,3]]"#), [[1]: 2, nil: 3])
        XCTAssertEqual(try read(#"["^ "]"#), [:])
        XCTAssertEqual(try read("{}"), [:])
        XCTAssertEqual(try read("[]"), [])
    }

    func testMapKeysInStringForm() throws {
        XCTAssertEqual(try read(#"["^ ","~i1","a","~?t","b","~_","c","~d1.5","d"]"#), [1: "a", true: "b", nil: "c", 1.5: "d"])
    }

    func testLink() throws {
        let v = try read(#"["~#link",["^ ","href","~rhttp://x","rel","self","render","image","name","n","prompt","p"]]"#)
        XCTAssertEqual(v, .link(Link(href: "http://x", rel: "self", name: "n", prompt: "p", render: .image)))
    }

    func testUUIDAsTwoLongs() throws {
        let v = try read(#"["~#u",[6497777973583037067,-5393868542025081515]]"#)
        XCTAssertEqual(v, .uuid(UUID(uuidString: "5a2cbea3-e8c6-428b-b525-21239370dd55")!))
    }

    func testDateInTaggedForms() throws {
        XCTAssertEqual(try read(#"["~#m",1000]"#), .date(Date(timeIntervalSince1970: 1)))
        XCTAssertEqual(try read(#"["~#m","1000"]"#), .date(Date(timeIntervalSince1970: 1)))
        XCTAssertEqual(try read(#"["~#t","1970-01-01T00:00:01Z"]"#), .date(Date(timeIntervalSince1970: 1)))
    }

    func testVerboseTaggedMapIsOnlyTaggedWithOneEntry() throws {
        // A map whose first key is a tag but has more entries is invalid.
        XCTAssertThrowsError(try read(#"{"~#set":[1],"a":2}"#))
        // A tag-looking key that was escaped is just a string.
        XCTAssertEqual(try read(#"{"~~#set":[1]}"#), ["~#set": [1]])
    }

    // MARK: Unknown tags

    func testUnknownTagsBecomeTaggedValuesAndRoundtrip() throws {
        let v = try read(#"[["~#point",[1,2]],"~Xfoo",{"~#circle":[0,5]}]"#)
        XCTAssertEqual(v, [
            .tagged(TaggedValue(tag: "point", rep: [1, 2])),
            .tagged(TaggedValue(tag: "X", rep: "foo")),
            .tagged(TaggedValue(tag: "circle", rep: [0, 5])),
        ])
        XCTAssertEqual(try TransitWriter().writeString(v), #"[["~#point",[1,2]],"~Xfoo",["~#circle",[0,5]]]"#)
    }

    func testRatio() throws {
        XCTAssertEqual(try read(#"["~#ratio",["~n1","~n3"]]"#), .ratio(Ratio(1, 3)!))
    }

    func testNonASCIITagCharacter() throws {
        XCTAssertEqual(try read(#"["~éabc"]"#), [.tagged(TaggedValue(tag: "é", rep: "abc"))])
    }

    // MARK: Handlers

    func testCustomReadHandler() throws {
        let reader = TransitReader(handlers: [
            "point": { rep in
                guard let xy = rep.arrayValue, xy.count == 2 else { throw TransitError.conversionFailed("point") }
                return [.keyword("x"): xy[0], .keyword("y"): xy[1]]
            },
        ])
        XCTAssertEqual(try reader.read(#"["~#point",[1,2]]"#), [kw("x"): 1, kw("y"): 2])
    }

    func testCustomScalarHandlerReceivesStringRep() throws {
        let reader = TransitReader(handlers: ["X": { rep in .string(rep.stringValue!.uppercased()) }])
        XCTAssertEqual(try reader.read(#"["~Xabc"]"#), ["ABC"])
    }

    func testCustomHandlersOverrideExtensionTypes() throws {
        let reader = TransitReader(handlers: ["set": { rep in .list(rep.arrayValue ?? []) }])
        XCTAssertEqual(try reader.read(#"["~#set",[1]]"#), .list([1]))
    }

    func testHandlersForGroundTypesAreIgnored() throws {
        let reader = TransitReader(handlers: ["i": { _ in "nope" }, "'": { _ in "nope" }])
        XCTAssertEqual(try reader.read(#"["~i1",["~#'",2]]"#), [1, 2])
        XCTAssertNil(reader.handlers["i"])

        var later = TransitReader()
        later.handlers = ["i": { _ in "nope" }, "point": { $0 }]
        XCTAssertEqual(Set(later.handlers.keys), ["point"])
    }

    func testDefaultHandler() throws {
        let reader = TransitReader(defaultHandler: { tag, rep in ["unknown": .string(tag), "rep": rep] })
        XCTAssertEqual(try reader.read(#"["~#foo",1]"#), ["unknown": "foo", "rep": 1])
    }

    func testHandlerErrorsPropagate() {
        struct Boom: Error {}
        let reader = TransitReader(handlers: ["foo": { _ in throw Boom() }])
        XCTAssertThrowsError(try reader.read(#"["~#foo",1]"#)) { XCTAssertTrue($0 is Boom) }
    }

    // MARK: Caching

    func testCacheCodes() throws {
        XCTAssertEqual(try read(#"["~:abcd","^0","~$efgh","^1","^0"]"#), [kw("abcd"), kw("abcd"), .symbol("efgh"), .symbol("efgh"), kw("abcd")])
        XCTAssertEqual(try read(#"[["^ ","abcd",1],["^ ","^0",2]]"#), [["abcd": 1], ["abcd": 2]])
        XCTAssertEqual(try read(#"[["~#set",[1]],["^0",[2]]]"#), [.set([1]), .set([2])])
    }

    func testMapKeysAreCachedButValuesAreNot() throws {
        // "abcd" as a value is not cached, so ^0 is the key "efgh".
        XCTAssertEqual(try read(#"[["^ ","efgh","abcd"],"^0"]"#), [["efgh": "abcd"], "efgh"])
    }

    func testTwoCharacterCacheCodes() throws {
        var elements: [String] = []
        for i in 0..<50 { elements.append("\"~:k\(String(format: "%03d", i))\"") }
        elements.append("\"^10\"") // index 1 * 44 + 0 = 44
        let v = try read("[" + elements.joined(separator: ",") + "]")
        XCTAssertEqual(v[50], kw("k044"))
    }

    func testInvalidCacheCodeThrows() {
        XCTAssertThrowsError(try read(#"["^0"]"#)) { XCTAssertEqual($0 as? TransitError, .invalidCacheCode("^0")) }
        XCTAssertThrowsError(try read(#"["^!"]"#))
    }

    func testCacheIsResetPerTopLevelValue() throws {
        let values = try TransitReader().readAll(Data(#"["~:abcd","^0"] ["~:efgh","^0"]"#.utf8))
        XCTAssertEqual(values, [[kw("abcd"), kw("abcd")], [kw("efgh"), kw("efgh")]])
    }

    // MARK: Streams and whitespace

    func testWhitespaceIsAllowedEverywhere() throws {
        XCTAssertEqual(try read(" \n[ \"^ \" ,\t\"~:a\" , 1 ]\r\n "), [kw("a"): 1])
    }

    func testReadAllWithEmptyInput() throws {
        XCTAssertEqual(try TransitReader().readAll(Data()), [])
        XCTAssertEqual(try TransitReader().readAll(Data("  \n".utf8)), [])
    }

    func testReadPrefixForStreaming() throws {
        for format in TransitFormat.allCases {
            let reader = TransitReader(format: format)
            let stream = try TransitWriter(format: format).writeAll([[.keyword("abcd"): 1], [2, 3]])
            let (first, used) = try reader.readPrefix(stream)
            XCTAssertEqual(first, [.keyword("abcd"): 1], "\(format)")
            let (second, _) = try reader.readPrefix(stream.subdata(in: used..<stream.count))
            XCTAssertEqual(second, [2, 3], "\(format)")
            // Every strict prefix of a value is incomplete, never wrong.
            let one = try TransitWriter(format: format).write([.keyword("abcd"): [1.5, "text"]])
            for cut in 0..<one.count {
                XCTAssertThrowsError(try reader.readPrefix(one.prefix(cut)), "\(format) cut at \(cut)") {
                    XCTAssertEqual($0 as? TransitError, .unexpectedEndOfInput, "\(format) cut at \(cut)")
                }
            }
        }
    }

    func testTrailingDataIsRejected() {
        XCTAssertThrowsError(try read("[1] [2]"))
    }

    // MARK: Malformed input

    func testMalformedJSON() {
        let inputs = ["", "[", "[1,", "[1 2]", "{\"a\" 1}", "{1:2}", "\"abc", "tru", "nul", "-", "1.", "1e", "[1,]",
                      "\"\\x\"", "\"\\u12\"", "\"\\ud800\"", "\"a\u{01}\"", "]", "{\"a\":1,}"]
        for input in inputs {
            XCTAssertThrowsError(try read(input), "should reject \(input.debugDescription)")
        }
    }

    func testInvalidRepresentations() {
        for input in [#"["~iabc"]"#, #"["~dxyz"]"#, #"["~zFOO"]"#, #"["~uxyz"]"#, #"["~t2014"]"#, #"["~m1.5"]"#,
                      #"["~cab"]"#, #"["~fxyz"]"#, #"["~nxyz"]"#, #"["~#set",1]"#, #"["~#cmap",[1]]"#, #"["~#u",[1]]"#,
                      #"["~#link",[]]"#] {
            XCTAssertThrowsError(try read(input), input) { error in
                XCTAssertTrue(error is TransitError, "\(error)")
            }
        }
    }

    func testDeepNestingIsLimited() {
        let deep = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        XCTAssertNoThrow(try TransitReader(maxDepth: 100).read(deep))
        XCTAssertThrowsError(try TransitReader(maxDepth: 99).read(deep)) {
            XCTAssertEqual($0 as? TransitError, .nestingTooDeep(limit: 99))
        }
        // Hostile input does not crash with the default limit.
        let hostile = String(repeating: "[", count: 100_000)
        XCTAssertThrowsError(try TransitReader().read(hostile))
    }

    func testErrorDescriptions() {
        XCTAssertEqual(TransitError.malformedInput("x", offset: 3).description, "Malformed input at byte 3: x")
        XCTAssertEqual(TransitError.invalidCacheCode("^0").description, "Invalid cache code ^0")
    }

    // MARK: Decodable

    func testReadDecodable() throws {
        let data = Data(#"["^ ","a",[1,2],"b",[3]]"#.utf8)
        let decoded = try TransitReader().read([String: [Int]].self, from: data)
        XCTAssertEqual(decoded, ["a": [1, 2], "b": [3]])
    }
}
