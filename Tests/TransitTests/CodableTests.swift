import Foundation
@testable import Transit
import XCTest

private struct Owner: Codable, Equatable {
    var id: Int
    var name: String
}

private enum Status: String, Codable {
    case open, done
}

private enum Shape: Codable, Equatable {
    case circle(radius: Double)
    case rect(width: Double, height: Double)
    case none
}

private struct Todo: Codable, Equatable {
    var id: UUID
    var title: String
    var done: Bool
    var priority: Int8
    var estimate: Double
    var ratio: Float
    var dueDate: Date?
    var createdAt: Date
    var homepage: URL
    var attachment: Data
    var price: Decimal
    var status: Status
    var tags: Set<Keyword>
    var fn: Symbol
    var counts: [Int]
    var scores: [String: Int]
    var byID: [UUID: String]
    var byNumber: [Int: [String]]
    var owner: Owner
    var shape: Shape
    var nested: [[Owner?]]
    var big: BigInt
    var huge: UInt64
    var extra: TransitValue
}

private func sampleTodo() -> Todo {
    Todo(
        id: UUID(uuidString: "5A2CBEA3-E8C6-428B-B525-21239370DD55")!,
        title: "Buy milk",
        done: false,
        priority: -3,
        estimate: 1.5,
        ratio: 0.25,
        dueDate: nil,
        createdAt: Date(timeIntervalSince1970: 1_700_000_000.123),
        homepage: URL(string: "https://example.com/a?b=c")!,
        attachment: Data([0, 1, 2, 255]),
        price: Decimal(string: "12.34")!,
        status: .open,
        tags: ["errand", "tag/home"],
        fn: "clojure.core/inc",
        counts: [1, 2, 3],
        scores: ["a": 1, "b": 2],
        byID: [UUID(uuidString: "00000000-0000-0000-0000-000000000001")!: "one"],
        byNumber: [1: ["x"], 2: []],
        owner: Owner(id: 7, name: "Ada"),
        shape: .rect(width: 2, height: 3),
        nested: [[Owner(id: 1, name: "a"), nil], []],
        big: BigInt("123456789012345678901234567890")!,
        huge: UInt64.max,
        extra: [.keyword("anything"): .list([1, .char("c")])]
    )
}

final class CodableTests: XCTestCase {
    private func kw(_ s: String) -> TransitValue { .keyword(Keyword(s)) }

    func testRoundtripInEveryFormat() throws {
        let todo = sampleTodo()
        for format in TransitFormat.allCases {
            for (enc, dec) in [
                (TransitEncoder.KeyEncodingStrategy.keyword, TransitDecoder.KeyDecodingStrategy.automatic),
                (.kebabCaseKeyword, .kebabCase),
                (.string, .automatic),
            ] {
                let data = try TransitEncoder(format: format, keyEncodingStrategy: enc).encode(todo)
                let back = try TransitDecoder(format: format, keyDecodingStrategy: dec).decode(Todo.self, from: data)
                XCTAssertEqual(back, todo, "\(format) \(enc)")
            }
        }
    }

    func testNativeRepresentations() throws {
        let value = try TransitEncoder().encodeToTransitValue(sampleTodo())
        XCTAssertEqual(value[keyword: "id"], .uuid(UUID(uuidString: "5A2CBEA3-E8C6-428B-B525-21239370DD55")!))
        XCTAssertEqual(value[keyword: "priority"], .int(-3))
        XCTAssertEqual(value[keyword: "ratio"], .double(0.25))
        XCTAssertNil(value[keyword: "dueDate"], "nil optionals are left out")
        XCTAssertEqual(value[keyword: "createdAt"], .date(Date(timeIntervalSince1970: 1_700_000_000.123)))
        XCTAssertEqual(value[keyword: "homepage"], .uri("https://example.com/a?b=c"))
        XCTAssertEqual(value[keyword: "attachment"], .bytes(Data([0, 1, 2, 255])))
        XCTAssertEqual(value[keyword: "price"], .bigDecimal(BigDecimal("12.34")!))
        XCTAssertEqual(value[keyword: "status"], "open")
        XCTAssertEqual(value[keyword: "tags"], .set([kw("errand"), kw("tag/home")]))
        XCTAssertEqual(value[keyword: "fn"], .symbol("clojure.core/inc"))
        XCTAssertEqual(value[keyword: "counts"], [1, 2, 3])
        XCTAssertEqual(value[keyword: "scores"], ["a": 1, "b": 2], "dictionary keys are data: strings stay strings")
        XCTAssertEqual(value[keyword: "byID"], [.uuid(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!): "one"])
        XCTAssertEqual(value[keyword: "byNumber"], [1: ["x"], 2: []])
        XCTAssertEqual(value[keyword: "owner"], [kw("id"): 7, kw("name"): "Ada"])
        XCTAssertEqual(value[keyword: "shape"], [kw("rect"): [kw("width"): 2.0, kw("height"): 3.0]])
        XCTAssertEqual(value[keyword: "nested"], [[[kw("id"): 1, kw("name"): "a"], nil], []])
        XCTAssertEqual(value[keyword: "big"], .bigInt(BigInt("123456789012345678901234567890")!))
        XCTAssertEqual(value[keyword: "huge"], .bigInt(BigInt(UInt64.max)))
        XCTAssertEqual(value[keyword: "extra"], [kw("anything"): .list([1, .char("c")])])
    }

    func testKeyEncodingStrategies() throws {
        struct S: Codable { var dueDate = 1; var userID = 2; var url = 3 }
        func keys(_ strategy: TransitEncoder.KeyEncodingStrategy) throws -> Set<TransitValue> {
            Set(try TransitEncoder(keyEncodingStrategy: strategy).encodeToTransitValue(S()).mapValue!.keys)
        }
        XCTAssertEqual(try keys(.keyword), [kw("dueDate"), kw("userID"), kw("url")])
        XCTAssertEqual(try keys(.kebabCaseKeyword), [kw("due-date"), kw("user-id"), kw("url")])
        XCTAssertEqual(try keys(.string), ["dueDate", "userID", "url"])
        XCTAssertEqual(try keys(.custom { .keyword(Keyword("my.ns/" + $0)) }), [kw("my.ns/dueDate"), kw("my.ns/userID"), kw("my.ns/url")])
    }

    func testWritesExpectedJSON() throws {
        struct S: Codable { var title = "x" }
        XCTAssertEqual(String(decoding: try TransitEncoder().encode(S()), as: UTF8.self), #"["^ ","~:title","x"]"#)
        XCTAssertEqual(String(decoding: try TransitEncoder().encode(42), as: UTF8.self), #"["~#'",42]"#)
        XCTAssertEqual(String(decoding: try TransitEncoder().encode([Keyword("a")]), as: UTF8.self), #"["~:a"]"#)
        XCTAssertEqual(String(decoding: try TransitEncoder(format: .jsonVerbose, keyEncodingStrategy: .string).encode(S()), as: UTF8.self),
                       #"{"title":"x"}"#)
    }

    func testKebabCase() {
        let cases = ["dueDate": "due-date", "userID": "user-id", "URLValue": "url-value", "url": "url",
                     "a1B": "a1-b", "already-kebab": "already-kebab", "X": "x", "createdAtUTC": "created-at-utc",
                     "snake_case": "snake_case"]
        for (from, to) in cases { XCTAssertEqual(kebabCase(from), to, from) }
        XCTAssertEqual(camelCase("due-date"), "dueDate")
        XCTAssertEqual(camelCase("-leading"), "-leading")
    }

    func testDecodesClojureShapedData() throws {
        struct Account: Decodable, Equatable {
            var accountID: Int
            var displayName: String
            var status: Status
            var roles: [String]
            var balance: Double
            var nickname: String?
            var flags: Set<Keyword>
        }
        // Written as Clojure would: kebab-case keyword keys, keyword enum
        // values, a list, an integer where Swift wants a Double, extra keys.
        let json = #"["^ ","~:account-id",42,"~:display-name","Ada","~:status","~:done","~:roles",["~#list",["admin","~:dev"]],"~:balance",100,"~:flags",["~#set",["~:a"]],"~:ignored",true]"#
        let account = try TransitDecoder(keyDecodingStrategy: .kebabCase).decode(Account.self, from: Data(json.utf8))
        XCTAssertEqual(account, Account(accountID: 42, displayName: "Ada", status: .done, roles: ["admin", "dev"],
                                        balance: 100, nickname: nil, flags: ["a"]))
    }

    func testAutomaticKeysMatchKeywordsAndStrings() throws {
        let decoder = TransitDecoder()
        XCTAssertEqual(try decoder.decode(Owner.self, from: [kw("id"): 1, kw("name"): "a"]), Owner(id: 1, name: "a"))
        XCTAssertEqual(try decoder.decode(Owner.self, from: ["id": 1, "name": "a"]), Owner(id: 1, name: "a"))
        XCTAssertEqual(try decoder.decode(Owner.self, from: [kw("id"): 1, "name": "a"]), Owner(id: 1, name: "a"))
    }

    func testCustomKeyDecoding() throws {
        let decoder = TransitDecoder(keyDecodingStrategy: .custom { .keyword(Keyword("owner/" + $0)) })
        let value: TransitValue = [kw("owner/id"): 3, kw("owner/name"): "b"]
        XCTAssertEqual(try decoder.decode(Owner.self, from: value), Owner(id: 3, name: "b"))
    }

    func testAllKeys() throws {
        struct Keys: Decodable {
            var names: [String]
            struct AnyKey: CodingKey {
                var stringValue: String
                var intValue: Int? { nil }
                init(stringValue: String) { self.stringValue = stringValue }
                init?(intValue: Int) { nil }
            }
            init(from decoder: Decoder) throws {
                names = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue).sorted()
            }
        }
        let value: TransitValue = [kw("due-date"): 1, "plain": 2, 3: 4]
        XCTAssertEqual(try TransitDecoder().decode(Keys.self, from: value).names, ["due-date", "plain"])
        XCTAssertEqual(try TransitDecoder(keyDecodingStrategy: .kebabCase).decode(Keys.self, from: value).names, ["dueDate", "plain"])
    }

    func testLenientScalars() throws {
        let d = TransitDecoder()
        XCTAssertEqual(try d.decode(String.self, from: kw("a/b")), "a/b")
        XCTAssertEqual(try d.decode(Keyword.self, from: "a"), "a")
        XCTAssertEqual(try d.decode(Symbol.self, from: "s"), "s")
        XCTAssertEqual(try d.decode(Int.self, from: .bigInt(BigInt(12))), 12)
        XCTAssertEqual(try d.decode(Int.self, from: .double(3)), 3)
        XCTAssertEqual(try d.decode(Double.self, from: .int(3)), 3)
        XCTAssertEqual(try d.decode(Double.self, from: .bigDecimal(BigDecimal("1.25")!)), 1.25)
        XCTAssertEqual(try d.decode(Float.self, from: .double(0.5)), 0.5)
        XCTAssertEqual(try d.decode(UInt64.self, from: .bigInt(BigInt(UInt64.max))), UInt64.max)
        XCTAssertEqual(try d.decode(UUID.self, from: "00000000-0000-0000-0000-000000000002"),
                       UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        XCTAssertEqual(try d.decode(URL.self, from: "https://a.b"), URL(string: "https://a.b"))
        XCTAssertEqual(try d.decode(Decimal.self, from: .int(5)), 5)
        XCTAssertEqual(try d.decode([Int].self, from: .set([1])), [1])
        XCTAssertEqual(try d.decode([Keyword: Int].self, from: [kw("a"): 1]), ["a": 1])
        XCTAssertEqual(try d.decode([String: Int].self, from: [kw("a"): 1, "b": 2]), ["a": 1, "b": 2])
        XCTAssertEqual(try d.decode(Int?.self, from: .null), nil)
    }

    func testErrorsCarryTheCodingPath() throws {
        let d = TransitDecoder()
        let missing: TransitValue = [kw("owner"): [kw("id"): 1]]
        struct Wrapper: Decodable { var owner: Owner }
        XCTAssertThrowsError(try d.decode(Wrapper.self, from: missing)) { error in
            guard case let DecodingError.keyNotFound(key, context) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(key.stringValue, "name")
            XCTAssertEqual(context.codingPath.map(\.stringValue), ["owner"])
        }
        XCTAssertThrowsError(try d.decode(Wrapper.self, from: [kw("owner"): [kw("id"): "x", kw("name"): "n"]])) { error in
            guard case let DecodingError.typeMismatch(_, context) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(context.codingPath.map(\.stringValue), ["owner", "id"])
            XCTAssertTrue(context.debugDescription.contains("a string"), context.debugDescription)
        }
        XCTAssertThrowsError(try d.decode(Wrapper.self, from: [kw("owner"): [kw("id"): nil, kw("name"): "n"]])) { error in
            guard case DecodingError.valueNotFound = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try d.decode(Int8.self, from: 300)) { error in
            guard case DecodingError.dataCorrupted = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try d.decode([Int].self, from: [1, "two"])) { error in
            guard case let DecodingError.typeMismatch(_, context) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(context.codingPath.map(\.intValue), [1])
        }
        XCTAssertThrowsError(try d.decode(Owner.self, from: [1, 2]))
        XCTAssertThrowsError(try TransitEncoder().encode(Decimal.nan))
    }

    func testClassInheritance() throws {
        class Base: Codable {
            var id = 0
        }
        final class Child: Base {
            var name = ""
            enum CodingKeys: String, CodingKey { case name }
            override init() { super.init() }
            required init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                name = try c.decode(String.self, forKey: .name)
                try super.init(from: c.superDecoder())
            }
            override func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(name, forKey: .name)
                try super.encode(to: c.superEncoder())
            }
        }
        let child = Child()
        child.id = 5
        child.name = "c"
        let value = try TransitEncoder().encodeToTransitValue(child)
        XCTAssertEqual(value, [kw("name"): "c", kw("super"): [kw("id"): 5]])
        let back = try TransitDecoder().decode(Child.self, from: value)
        XCTAssertEqual(back.id, 5)
        XCTAssertEqual(back.name, "c")
    }

    func testUserInfo() throws {
        let key = P.key
        struct P: Codable {
            static let key = CodingUserInfoKey(rawValue: "prefix")!
            var s: String
            init(s: String) { self.s = s }
            init(from decoder: Decoder) throws {
                s = (decoder.userInfo[P.key] as! String) + (try decoder.singleValueContainer().decode(String.self))
            }
            func encode(to encoder: Encoder) throws {
                var c = encoder.singleValueContainer()
                try c.encode((encoder.userInfo[P.key] as! String) + s)
            }
        }
        let value = try TransitEncoder(userInfo: [key: ">"]).encodeToTransitValue(P(s: "a"))
        XCTAssertEqual(value, ">a")
        XCTAssertEqual(try TransitDecoder(userInfo: [key: "<"]).decode(P.self, from: value).s, "<>a")
    }

    func testEmptyTypeEncodesAsEmptyMap() throws {
        struct Empty: Codable {}
        XCTAssertEqual(try TransitEncoder().encodeToTransitValue(Empty()), .map([:]))
        XCTAssertNoThrow(try TransitDecoder().decode(Empty.self, from: .map([:])))
    }

    func testValidatesNames() throws {
        struct S: Codable { var k: Keyword }
        XCTAssertThrowsError(try TransitEncoder(validatesNames: true).encode(S(k: "1x")))
        XCTAssertNoThrow(try TransitEncoder().encode(S(k: "1x")))
    }

    func testLibraryTypesWithOtherCoders() throws {
        struct S: Codable, Equatable { var k: Keyword; var s: Symbol; var b: BigInt; var d: BigDecimal; var u: TransitURI }
        let s = S(k: "a/b", s: "c", b: BigInt("99999999999999999999")!, d: BigDecimal("1.50")!, u: "urn:x")
        let json = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(S.self, from: json), s)
        XCTAssertTrue(String(decoding: json, as: UTF8.self).contains(#""k":"a\/b""#))

        struct V: Codable { var v: TransitValue }
        XCTAssertThrowsError(try JSONEncoder().encode(V(v: 1)))
        XCTAssertThrowsError(try JSONDecoder().decode(V.self, from: Data(#"{"v":1}"#.utf8)))
    }

    func testLinksAndTaggedValuesAsProperties() throws {
        struct S: Codable, Equatable { var link: Link; var point: TaggedValue }
        let s = S(link: Link(href: "https://a", rel: "self"), point: TaggedValue(tag: "point", rep: [1, 2]))
        for format in TransitFormat.allCases {
            let data = try TransitEncoder(format: format).encode(s)
            XCTAssertEqual(try TransitDecoder(format: format).decode(S.self, from: data), s)
        }
    }

    func testAgreesWithConvertibleRoundtrip() throws {
        // A value written through the Codable bridge reads back the same
        // through the TransitValue API, and vice versa.
        let owner = Owner(id: 9, name: "z")
        let viaCodable = try TransitEncoder().encode(owner)
        let read = try TransitReader().read(viaCodable)
        XCTAssertEqual(read, [kw("id"): 9, kw("name"): "z"])
        XCTAssertEqual(try TransitDecoder().decode(Owner.self, from: TransitWriter().write(read)), owner)
    }
}
