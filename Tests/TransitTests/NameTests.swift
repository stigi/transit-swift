import Foundation
@testable import Transit
import XCTest

final class NameValidationTests: XCTestCase {
    func testValidKeywords() {
        for k in ["a", "abc", "user/name", "a.b.c/d-e", "*earmuffs*", "a?", "-a", "+", "-", ".", ".a",
                  "<=>", "a:b", "a#", "a1", "ns/a:b", "über", "名前", "_", "a/b.c", "!$%&="] {
            XCTAssertTrue(Keyword.isValid(k), k)
            XCTAssertTrue(Keyword(k).isValid, k)
        }
    }

    func testInvalidKeywords() {
        for k in ["", "1", "1a", "-1", "+1", ".1", ":a", "#a", "a b", "a/b/c", "/", "/a", "a/", "a//",
                  "a/1", "a,b", "a\"b", "a(b", "a[b", "a{b", "a\\b", "a@b", "a^b", "a~b", "a;b", "a'b", "a\nb"] {
            XCTAssertFalse(Keyword.isValid(k), k)
        }
    }

    func testSymbolRules() {
        for s in ["a", "clojure.core/map", "/", "clojure.core//", "-", "+", "nil?", "true-ish", "a/nil"] {
            XCTAssertTrue(Symbol.isValid(s), s)
        }
        for s in ["", "nil", "true", "false", "1a", "-1x", "a b", ":a", "a/b/c", "/a", "a/", "//"] {
            XCTAssertFalse(Symbol.isValid(s), s)
        }
    }

    func testValidatingInitializers() throws {
        XCTAssertEqual(try Keyword(validating: "user/name"), Keyword("user/name"))
        XCTAssertThrowsError(try Keyword(validating: "a b")) {
            XCTAssertEqual($0 as? TransitError, .invalidKeyword("a b"))
        }
        XCTAssertEqual(try Symbol(validating: "inc"), Symbol("inc"))
        XCTAssertThrowsError(try Symbol(validating: "nil")) {
            XCTAssertEqual($0 as? TransitError, .invalidSymbol("nil"))
        }
    }

    func testReaderAcceptsAnyNameByDefault() throws {
        let v = try TransitReader().read(#"["~:a b","~$1x"]"#)
        XCTAssertEqual(v, [.keyword("a b"), .symbol("1x")])
    }

    func testReaderValidatesNamesWhenAsked() throws {
        for format in TransitFormat.allCases {
            let reader = TransitReader(format: format, validatesNames: true)
            let lenient = TransitWriter(format: format)
            XCTAssertEqual(try reader.read(lenient.write([TransitValue.keyword("ok/name"), .symbol("ok")])),
                           [.keyword("ok/name"), .symbol("ok")])
            XCTAssertThrowsError(try reader.read(lenient.write([TransitValue.keyword("a b")]))) {
                XCTAssertEqual($0 as? TransitError, .invalidKeyword("a b"), "\(format)")
            }
            // As a map key and through the cache.
            let keyed: TransitValue = [.map([.keyword("1abc"): 1]), .map([.keyword("1abc"): 2])]
            XCTAssertThrowsError(try reader.read(lenient.write(keyed))) {
                XCTAssertEqual($0 as? TransitError, .invalidKeyword("1abc"), "\(format)")
            }
            XCTAssertThrowsError(try reader.read(lenient.write([TransitValue.symbol("false")]))) {
                XCTAssertEqual($0 as? TransitError, .invalidSymbol("false"), "\(format)")
            }
        }
    }

    func testWriterValidatesNamesWhenAsked() throws {
        for format in TransitFormat.allCases {
            let strict = TransitWriter(format: format, validatesNames: true)
            XCTAssertNoThrow(try strict.write([TransitValue.keyword("a/b"): TransitValue.symbol("c")]))
            XCTAssertThrowsError(try strict.write([TransitValue.keyword(""): 1])) {
                XCTAssertEqual($0 as? TransitError, .invalidKeyword(""), "\(format)")
            }
            XCTAssertThrowsError(try strict.write(TransitValue.set([.symbol("a b")]))) {
                XCTAssertEqual($0 as? TransitError, .invalidSymbol("a b"), "\(format)")
            }
            XCTAssertNoThrow(try TransitWriter(format: format).write(TransitValue.keyword("")))
        }
    }
}

final class NameDecodingTests: XCTestCase {
    func testDecodeKeywordsAndSymbols() throws {
        let reader = TransitReader()
        XCTAssertEqual(try reader.read(Keyword.self, from: Data(#"["~#'","~:a/b"]"#.utf8)), "a/b")
        XCTAssertEqual(try reader.read([Keyword].self, from: Data(#"["~:a","~:b"]"#.utf8)), ["a", "b"])
        XCTAssertEqual(try reader.read(Set<Symbol>.self, from: Data(#"["~#set",["~$x","~$y"]]"#.utf8)), ["x", "y"])
        XCTAssertEqual(try reader.read([Keyword: Int].self, from: Data(#"["^ ","~:a",1,"~:b",2]"#.utf8)),
                       ["a": 1, "b": 2])
        XCTAssertEqual(try reader.read(Keyword?.self, from: Data(#"["~#'",null]"#.utf8)), nil)
    }

    func testDecodeRejectsOtherTypes() {
        let reader = TransitReader()
        XCTAssertThrowsError(try reader.read(Keyword.self, from: Data(#"["~#'","a"]"#.utf8)))
        XCTAssertThrowsError(try reader.read(Keyword.self, from: Data(#"["~#'","~$a"]"#.utf8)))
        XCTAssertThrowsError(try reader.read(Symbol.self, from: Data(#"["~#'","~:a"]"#.utf8)))
    }

    func testRoundtripThroughConvertible() throws {
        let original: [Keyword: [Symbol]] = ["fns": ["inc", "clojure.core/map"]]
        for format in TransitFormat.allCases {
            let data = try TransitWriter(format: format).write(original)
            XCTAssertEqual(try TransitReader(format: format).read([Keyword: [Symbol]].self, from: data), original)
        }
    }
}

final class KeywordInterningTests: XCTestCase {
    func testEqualKeywordsShareStorage() throws {
        let a = Keyword("intern/test")
        let b = Keyword(namespace: "intern", name: "test")
        let c: Keyword = "intern/test"
        let read = try TransitReader().read(#"["~#'","~:intern/test"]"#).keywordValue
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, c)
        XCTAssertEqual(a, read)
        XCTAssertEqual(a.hashValue, read?.hashValue)
        XCTAssertNotEqual(a, Keyword("intern/other"))
        XCTAssertEqual(read?.namespace, "intern")
        XCTAssertEqual(read?.name, "test")
    }

    func testStorageIsFreedWhenUnused() {
        let name = "interning/\(UUID().uuidString)"
        do {
            let k = Keyword(name)
            KeywordTable.shared.purge()
            XCTAssertTrue(KeywordTable.shared.hasEntry(name))
            XCTAssertEqual(k.rawValue, name)
        }
        KeywordTable.shared.purge()
        XCTAssertFalse(KeywordTable.shared.hasEntry(name))
        // Interning again after the purge works.
        let again = Keyword(name)
        XCTAssertEqual(again.rawValue, name)
        XCTAssertTrue(KeywordTable.shared.hasEntry(name))
    }

    func testReadingUntrustedInputDoesNotGrowTheTable() throws {
        // Each round reads keywords no one keeps. The table purges as it
        // grows, so it stays bounded rather than holding every keyword seen.
        for round in 0..<20 {
            let prefix = "flood-\(round)-\(UUID().uuidString)-"
            let keys = (0..<1000).map { TransitValue.keyword(Keyword("\(prefix)\($0)")) }
            let data = try TransitWriter().write(TransitValue.array(keys))
            _ = try TransitReader().read(data)
        }
        XCTAssertLessThan(KeywordTable.shared.count, 12_000)
    }

    func testConcurrentInterningAndPurging() {
        let names = (0..<64).map { "concurrent/k\($0)" }
        DispatchQueue.concurrentPerform(iterations: 8) { worker in
            for round in 0..<5_000 {
                let name = names[(round * 7 + worker) % names.count]
                let a = Keyword(name)
                if round % 100 == 0 { KeywordTable.shared.purge() }
                let b = Keyword(name)
                if a != b || a.rawValue != name || a.name != String(name.dropFirst("concurrent/".count)) {
                    XCTFail("interning broke for \(name)")
                }
                // Unique names make the table grow and purge while others intern.
                _ = Keyword("concurrent/\(worker)/\(round)")
            }
        }
        KeywordTable.shared.purge()
        for name in names { XCTAssertFalse(KeywordTable.shared.hasEntry(name), name) }
    }
}
