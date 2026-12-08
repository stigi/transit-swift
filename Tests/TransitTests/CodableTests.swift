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

/// `TransitEncoder.encode` writes straight to bytes; `encodeToTransitValue`
/// builds a tree. Both must produce the same value for everything.
final class StreamingEncoderTests: XCTestCase {
    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private enum K: String, CodingKey { case a, b, x, y }
    private func kw(_ s: String) -> TransitValue { .keyword(Keyword(s)) }

    /// Streams `value` in every format and key strategy and checks that the
    /// bytes read back as the tree encoder's value.
    private func assertMatchesTree<T: Encodable>(_ value: T, file: StaticString = #filePath, line: UInt = #line) throws {
        let strategies: [TransitEncoder.KeyEncodingStrategy] = [.keyword, .kebabCaseKeyword, .string]
        for format in TransitFormat.allCases {
            for strategy in strategies {
                let encoder = TransitEncoder(format: format, keyEncodingStrategy: strategy)
                let tree = try encoder.encodeToTransitValue(value)
                let streamed = try TransitReader(format: format).read(encoder.encode(value))
                XCTAssertEqual(streamed, tree, "\(format) \(strategy)", file: file, line: line)
            }
        }
    }

    func testMatchesTreeEncoder() throws {
        try assertMatchesTree(sampleTodo())
        try assertMatchesTree([sampleTodo(), sampleTodo()])
        try assertMatchesTree(["a": [1, 2], "b": []])
        try assertMatchesTree([[1, 2]: "composite keys make a cmap", [3]: "x"])
        try assertMatchesTree(Set([Keyword("a"), Keyword("b")]))
        try assertMatchesTree([Optional(1), nil, 3])
    }

    func testTopLevelScalarsAreQuoted() throws {
        struct Wrapper: Encodable {
            var inner: Owner
            func encode(to encoder: Encoder) throws {
                var c = encoder.singleValueContainer()
                try c.encode(inner)
            }
        }
        struct ScalarWrapper: Encodable {
            func encode(to encoder: Encoder) throws {
                var c = encoder.singleValueContainer()
                try c.encode("s")
            }
        }
        for value in [42, "s", Int?.none, Keyword("k"), Date(timeIntervalSince1970: 1), UUID(), Status.open, ScalarWrapper(),
                      Wrapper(inner: Owner(id: 1, name: "a"))] as [any Encodable] {
            try assertMatchesTree(value)
        }
        XCTAssertEqual(String(decoding: try TransitEncoder().encode(ScalarWrapper()), as: UTF8.self), #"["~#'","s"]"#)
        XCTAssertEqual(String(decoding: try TransitEncoder().encode(Status.done), as: UTF8.self), #"["~#'","done"]"#)
        XCTAssertEqual(String(decoding: try TransitEncoder().encode(Int?.none), as: UTF8.self), #"["~#'",null]"#)
    }

    func testPropertiesAreWrittenInOrder() throws {
        struct S: Encodable { var b = 1; var a = 2; var c = [3] }
        let encoder = TransitEncoder()
        XCTAssertEqual(String(decoding: try encoder.encode(S()), as: UTF8.self), #"["^ ","~:b",1,"~:a",2,"~:c",[3]]"#)
        // Without dictionaries or sets, whose order Swift varies between
        // instances, the same value gives the same bytes.
        let owners = [Owner(id: 1, name: "a"), Owner(id: 2, name: "b")]
        XCTAssertEqual(try encoder.encode(owners), try encoder.encode(owners.map { $0 }))
    }

    func testNestedContainersFilledOutOfOrder() throws {
        struct S: Encodable {
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: K.self)
                var a = c.nestedContainer(keyedBy: K.self, forKey: .a)
                var b = c.nestedUnkeyedContainer(forKey: .b)
                try c.encode(1, forKey: .x)
                try b.encode("b1")
                try a.encode(2, forKey: .x)
                try b.encode("b2")
                try c.encode("late", forKey: .y)
                var sup = c.superEncoder().container(keyedBy: K.self)
                try sup.encode(3, forKey: .x)
            }
        }
        try assertMatchesTree(S())
        XCTAssertEqual(try TransitReader().read(TransitEncoder().encode(S())),
                       [kw("a"): [kw("x"): 2], kw("b"): ["b1", "b2"], kw("x"): 1, kw("y"): "late", kw("super"): [kw("x"): 3]])
    }

    func testUnkeyedNestedContainersKeepOrder() throws {
        struct S: Encodable {
            func encode(to encoder: Encoder) throws {
                var u = encoder.unkeyedContainer()
                try u.encode(1)
                var n = u.nestedUnkeyedContainer()
                try u.encode(2)
                try n.encode("n")
                var k = u.nestedContainer(keyedBy: K.self)
                try u.encode(Owner(id: 4, name: "d"))
                try k.encode(5, forKey: .x)
                var s = u.superEncoder().singleValueContainer()
                try s.encode("sup")
                precondition(u.count == 6)
            }
        }
        try assertMatchesTree(S())
        XCTAssertEqual(try TransitReader(format: .msgpack).read(TransitEncoder(format: .msgpack).encode(S())),
                       [1, ["n"], 2, [kw("x"): 5], [kw("id"): 4, kw("name"): "d"], "sup"])
    }

    func testSubclassSharingTheContainer() throws {
        class Base: Encodable {
            var id = 1
            private enum CodingKeys: String, CodingKey { case id }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(id, forKey: .id)
            }
        }
        final class Child: Base {
            var name = "c"
            private enum CodingKeys: String, CodingKey { case name }
            override func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(name, forKey: .name)
                try super.encode(to: encoder)
            }
        }
        try assertMatchesTree(Child())
        XCTAssertEqual(try TransitReader().read(TransitEncoder().encode(Child())), [kw("name"): "c", kw("id"): 1])
    }

    /// MessagePack headers are fixed up once the size is known, including when
    /// they outgrow the one byte reserved for them; the bytes must be what
    /// the writer produces with the size known up front.
    func testMessagePackHeadersAreExact() throws {
        let writer = TransitWriter(format: .msgpack)
        let encoder = TransitEncoder(format: .msgpack)
        for n in [0, 1, 15, 16, 255, 65_535, 65_536, 70_000] {
            let ints = (0..<n).map { $0 % 300 }
            XCTAssertEqual(try encoder.encode(ints), try writer.write(.array(ints.map { .int(Int64($0)) })), "\(n)")
            let nested = [Array(0..<15), Array(0..<16), [], Array(0..<n % 40)]
            XCTAssertEqual(try encoder.encode(nested),
                           try writer.write(.array(nested.map { .array($0.map { .int(Int64($0)) }) })), "nested \(n)")
        }
    }

    func testLargeKeyedContainers() throws {
        struct Many: Encodable {
            var n: Int
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: AnyKey.self)
                for i in 0..<n { try c.encode(i, forKey: AnyKey(stringValue: "k\(i)")) }
            }
        }
        for n in [15, 16, 70_000] {
            for format in TransitFormat.allCases {
                let value = try TransitReader(format: format).read(TransitEncoder(format: format).encode(Many(n: n)))
                XCTAssertEqual(value.mapValue?.count, n, "\(format) \(n)")
                XCTAssertEqual(value[keyword: "k\(n - 1)"], .int(Int64(n - 1)))
            }
        }
    }

    func testCustomKeysStillWork() throws {
        struct S: Encodable { var a = 1; var b = 2 }
        let encoder = TransitEncoder(keyEncodingStrategy: .custom { [.string($0)] })
        let value = try TransitReader().read(encoder.encode(S()))
        XCTAssertEqual(value, .map([["a"]: 1, ["b"]: 2]), "composite custom keys make a cmap")
    }

    func testKeyNamesAreValidated() throws {
        struct S: Encodable {
            var v = 1
            enum CodingKeys: String, CodingKey { case v = "not valid" }
        }
        XCTAssertThrowsError(try TransitEncoder(validatesNames: true).encode(S()))
        XCTAssertNoThrow(try TransitEncoder().encode(S()))
    }

    func testErrorsCarryTheCodingPath() throws {
        struct Inner: Encodable { var price: Decimal }
        struct Outer: Encodable { var items: [Inner] }
        XCTAssertThrowsError(try TransitEncoder().encode(Outer(items: [Inner(price: 1), Inner(price: .nan)]))) { error in
            guard case let EncodingError.invalidValue(_, context) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(context.codingPath.map(\.stringValue), ["items", "Index 1", "price"])
        }
    }

    func testTransitValuesThroughDelegatingEncoders() throws {
        struct Delegating: Encodable {
            var value: TransitValue
            func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
        }
        try assertMatchesTree(Delegating(value: [kw("a"): .list([1])]))
        try assertMatchesTree([Delegating(value: 1), Delegating(value: .tagged(TaggedValue(tag: "p", rep: [1])))])
    }

    func testDecodeIfPresent() throws {
        struct S: Decodable { var a: Int?; var b: String?; var c: Owner? }
        let decoder = TransitDecoder()
        let s = try decoder.decode(S.self, from: [kw("a"): 1, kw("b"): .null])
        XCTAssertEqual(s.a, 1)
        XCTAssertNil(s.b, "null")
        XCTAssertNil(s.c, "missing")
        XCTAssertThrowsError(try decoder.decode(S.self, from: [kw("a"): "x"]), "present but the wrong type")
    }

    func testUUIDParsing() {
        var rng = SystemRandomNumberGenerator()
        var inputs = ["", "x", "5A2CBEA3-E8C6-428B-B525-21239370DD55", "5a2cbea3-e8c6-428b-b525-21239370dd55",
                      "5a2cbea3e8c6428bb52521239370dd55", "5a2cbea3-e8c6-428b-b525-21239370dd5", "{5a2cbea3-e8c6-428b-b525-21239370dd55}"]
        for _ in 0..<2000 {
            var chars = Array(UUID().uuidString)
            if Bool.random(using: &rng) { chars = Array(String(chars).lowercased()) }
            if Int.random(in: 0..<3, using: &rng) == 0 {
                chars[Int.random(in: 0..<chars.count, using: &rng)] = Array("0aF-gz /")[Int.random(in: 0..<8, using: &rng)]
            }
            inputs.append(String(chars))
        }
        // Foundation on Linux accepts some malformed strings (and makes up a
        // value), so the reference is the canonical form, checked by hand.
        func canonical(_ s: String) -> Bool {
            let chars = Array(s.utf8)
            return chars.count == 36 && chars.indices.allSatisfy { i in
                [8, 13, 18, 23].contains(i) ? chars[i] == UInt8(ascii: "-")
                    : (Character(Unicode.Scalar(chars[i])).isHexDigit && chars[i] < 0x80)
            }
        }
        for s in inputs {
            XCTAssertEqual(parseUUID(s), canonical(s) ? UUID(uuidString: s) : nil, s)
        }
    }
}

/// The decoder reads from a flat tape of tokens and searches maps in place,
/// starting each search where the last one ended.
final class TapeDecoderTests: XCTestCase {
    private func kw(_ s: String) -> TransitValue { .keyword(Keyword(s)) }

    private struct Record: Codable, Equatable {
        var recordID: Int
        var displayName: String
        var isActive: Bool
        var score: Double
        var note: String?
        var owner: Owner
    }

    private func decodeEverywhere<T: Decodable & Equatable>(_ type: T.Type, _ value: TransitValue, kebab: Bool = false,
                                                           file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let decoder = { (format: TransitFormat) in
            TransitDecoder(format: format, keyDecodingStrategy: kebab ? .kebabCase : .automatic)
        }
        let fromValue = try decoder(.json).decode(type, from: value)
        for format in TransitFormat.allCases {
            let data = try TransitWriter(format: format).write(value)
            XCTAssertEqual(try decoder(format).decode(type, from: data), fromValue, "\(format)", file: file, line: line)
        }
        return fromValue
    }

    func testIsKebabCaseAgreesWithKebabCase() {
        let names = ["", "a", "A", "id", "ID", "dueDate", "userID", "URLValue", "url", "a1B", "a1b2C3", "already-kebab",
                     "X", "XY", "xY", "createdAtUTC", "snake_case", "isHTTPSOnly", "näïveName", "ÄBC", "aÄb", "_privateThing",
                     "ABCdef", "abcDEF", "a-B", "version2Beta", "HTML5Parser"]
        for name in names {
            let wire = kebabCase(name)
            XCTAssertTrue(isKebabCase(wire, of: name), "\(name) -> \(wire)")
            XCTAssertFalse(isKebabCase(wire + "x", of: name), name)
            XCTAssertFalse(isKebabCase("x" + wire, of: name), name)
            if !wire.isEmpty {
                XCTAssertFalse(isKebabCase(String(wire.dropLast()), of: name), name)
            }
            if wire != name {
                XCTAssertFalse(isKebabCase(name, of: name + "Q"), name)
            }
        }
        XCTAssertFalse(isKebabCase("due-date", of: "dueDates"))
        XCTAssertFalse(isKebabCase("duedate", of: "dueDate"))
        XCTAssertFalse(isKebabCase("due-Date", of: "dueDate"))
    }

    func testKeysInAnyOrder() throws {
        let entries: [(TransitValue, TransitValue)] = [
            (kw("record-id"), 7), (kw("display-name"), "Ada"), (kw("is-active"), true), (kw("score"), 1.5),
            (kw("owner"), [kw("id"): 1, kw("name"): "o"]), (kw("unused"), [1, 2, 3]),
        ]
        let expected = Record(recordID: 7, displayName: "Ada", isActive: true, score: 1.5, note: nil, owner: Owner(id: 1, name: "o"))
        // Every rotation, forwards and backwards; maps written by the writer
        // keep their insertion order only by chance, so build arrays of
        // records to have different orders side by side.
        var records: [TransitValue] = []
        for shift in 0..<entries.count {
            let rotated = Array(entries[shift...] + entries[..<shift])
            for order in [rotated, rotated.reversed()] {
                var m: [TransitValue: TransitValue] = [:]
                for (k, v) in order { m[k] = v }
                records.append(.map(m))
                XCTAssertEqual(try decodeEverywhere(Record.self, .map(m), kebab: true), expected)
            }
        }
        XCTAssertEqual(try decodeEverywhere([Record].self, .array(records), kebab: true),
                       Array(repeating: expected, count: records.count))

        // Bytes in a known order: properties in reverse.
        let json = #"[["^ ","~:owner",["^ ","~:name","o","~:id",1],"~:score",1.5,"~:is-active",true,"~:display-name","Ada","~:record-id",7],"#
            + #"["^ ","^0",["^ ","^1","p","^2",2],"^6",8,"^4",false,"^3",2.5,"^5","Bo"]]"#
        let decoded = try TransitDecoder(keyDecodingStrategy: .kebabCase).decode([Record].self, from: Data(json.utf8))
        XCTAssertEqual(decoded, [expected, Record(recordID: 8, displayName: "Bo", isActive: false, score: 2.5, note: nil,
                                                  owner: Owner(id: 2, name: "p"))])
    }

    func testReadingAKeyTwice() throws {
        struct Twice: Decodable, Equatable {
            var a: Int, b: Int, a2: Int
            enum CodingKeys: CodingKey { case a, b }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                b = try c.decode(Int.self, forKey: .b)
                a = try c.decode(Int.self, forKey: .a)
                a2 = try c.decode(Int.self, forKey: .a)
                XCTAssertTrue(c.contains(.b))
            }
        }
        let t = try TransitDecoder().decode(Twice.self, from: Data(#"["^ ","~:a",1,"~:b",2]"#.utf8))
        XCTAssertEqual([t.a, t.b, t.a2], [1, 2, 1])
    }

    func testKeywordKeyWinsOverStringKey() throws {
        for json in [#"["^ ","name","string","~:name","keyword","~:id",1]"#, #"["^ ","~:name","keyword","name","string","~:id",1]"#] {
            XCTAssertEqual(try TransitDecoder().decode(Owner.self, from: Data(json.utf8)), Owner(id: 1, name: "keyword"), json)
        }
        XCTAssertEqual(try TransitDecoder().decode(Owner.self, from: Data(#"{"id":1,"name":"string"}"#.utf8)),
                       Owner(id: 1, name: "string"))
    }

    func testLargeMapsAreIndexed() throws {
        var m: [TransitValue: TransitValue] = [kw("record-id"): 1, "display-name": "x", kw("is-active"): false, kw("score"): 2,
                                                kw("note"): "n", kw("owner"): [kw("id"): 3, kw("name"): "y"]]
        for i in 0..<100 { m[kw("filler-\(i)")] = .int(Int64(i)) }
        XCTAssertGreaterThan(m.count, DecodingContext.indexThreshold)
        XCTAssertEqual(try decodeEverywhere(Record.self, .map(m), kebab: true),
                       Record(recordID: 1, displayName: "x", isActive: false, score: 2, note: "n", owner: Owner(id: 3, name: "y")))
        XCTAssertThrowsError(try decodeEverywhere(Record.self, .map(m)), "plain names don't match kebab-case keys")
    }

    func testCollectionsOnTheTape() throws {
        struct Bag: Codable, Equatable {
            var list: [Int]
            var set: Set<String>
            var cmap: [[Int]: String]
            var quoted: Int
            var nestedSets: [Set<Int>]
        }
        let json = #"["^ ","~:list",["~#list",[1,2]],"~:set",["~#set",["a","b"]],"~:cmap",["~#cmap",[[1,2],"x",[],"y"]],"#
            + #""~:quoted",["~#'",5],"~:nested-sets",[["^1",[1]],["^1",[]]]]"#
        let bag = try TransitDecoder(keyDecodingStrategy: .kebabCase).decode(Bag.self, from: Data(json.utf8))
        XCTAssertEqual(bag, Bag(list: [1, 2], set: ["a", "b"], cmap: [[1, 2]: "x", []: "y"], quoted: 5, nestedSets: [[1], []]))
    }

    func testNestingIsLimited() throws {
        final class Node: Decodable { var next: [Node]? }
        func nested(_ levels: Int) -> Data {
            Data((String(repeating: #"["^ ","~:next",["#, count: levels) + "]]" + String(repeating: "]]", count: levels - 1)).utf8)
        }
        // Two levels per node: the map and the array.
        XCTAssertNoThrow(try TransitDecoder().decode(Node.self, from: nested(127)))
        XCTAssertThrowsError(try TransitDecoder().decode(Node.self, from: nested(129))) { error in
            XCTAssertEqual(error as? TransitError, .nestingTooDeep(limit: 256))
        }
        XCTAssertNoThrow(try TransitDecoder(maxDepth: 300).decode(Node.self, from: nested(129)))
    }

    func testSuperDecoderForMissingKeyIsNull() throws {
        struct S: Decodable {
            var isNull: Bool
            enum CodingKeys: CodingKey { case missing }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                isNull = try c.superDecoder(forKey: .missing).singleValueContainer().decodeNil()
            }
        }
        XCTAssertTrue(try TransitDecoder().decode(S.self, from: Data(#"["^ ","~:other",1]"#.utf8)).isNull)
    }
}
