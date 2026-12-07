import Foundation
@testable import Transit
import XCTest

final class RatioTests: XCTestCase {
    private func ratio(_ n: Int64, _ d: Int64) -> TransitValue { .ratio(Ratio(n, d)!) }

    func testIntegerInitializerReducesAndNormalizesSign() {
        XCTAssertEqual(Ratio(2, 4)?.description, "1/2")
        XCTAssertEqual(Ratio(-6, 4)?.description, "-3/2")
        XCTAssertEqual(Ratio(6, -4)?.description, "-3/2")
        XCTAssertEqual(Ratio(-6, -4)?.description, "3/2")
        XCTAssertEqual(Ratio(0, -5)?.description, "0/1")
        XCTAssertEqual(Ratio(Int64.min, Int64.min)?.description, "1/1")
        XCTAssertEqual(Ratio(Int64.min, 3)?.description, "-9223372036854775808/3")
        XCTAssertNil(Ratio(1, 0))
    }

    func testBigComponentsAreKeptButSignMoves() {
        let n = BigInt("123456789012345678901234567890")!
        let r = Ratio(numerator: n, denominator: BigInt(-4))!
        XCTAssertEqual(r.numerator, n.negated)
        XCTAssertEqual(r.denominator, BigInt(4))
        XCTAssertEqual(Ratio(numerator: BigInt(2), denominator: BigInt(4))?.description, "2/4", "not reduced")
        XCTAssertNotEqual(Ratio(numerator: BigInt(2), denominator: BigInt(4)), Ratio(1, 2))
        XCTAssertNil(Ratio(numerator: BigInt(1), denominator: BigInt(0)))
    }

    func testConversions() {
        XCTAssertEqual(Ratio(1, 4)!.doubleValue, 0.25)
        XCTAssertEqual(Ratio(-1, 3)!.doubleValue, -1.0 / 3, accuracy: 1e-15)
        XCTAssertEqual(Ratio(1, 8)!.decimalValue, Decimal(string: "0.125"))
        XCTAssertEqual(BigInt(5).negated, BigInt(-5))
        XCTAssertEqual(BigInt(0).negated, BigInt(0))
    }

    func testWritesWhatClojureWrites() throws {
        // transit-clj writes both components as BigIntegers ("~n").
        XCTAssertEqual(try TransitWriter().writeString(ratio(1, 3)), #"["~#ratio",["~n1","~n3"]]"#)
        XCTAssertEqual(try TransitWriter().writeString([ratio(-22, 7)]), #"[["~#ratio",["~n-22","~n7"]]]"#)
        XCTAssertEqual(try TransitWriter(format: .jsonVerbose).writeString(ratio(1, 3)), #"{"~#ratio":["~n1","~n3"]}"#)
        XCTAssertEqual(ratio(1, 3).description, "1/3")
    }

    func testReadsEveryFormAndRoundtrips() throws {
        let values: [TransitValue] = [
            ratio(1, 3),
            [ratio(-22, 7), ratio(1, 3), ratio(1, 3)],
            [ratio(1, 2): .keyword("half")],
            .set([ratio(1, 2), ratio(2, 3)]),
            .ratio(Ratio(numerator: BigInt("99999999999999999999999")!, denominator: BigInt("7")!)!),
        ]
        for format in TransitFormat.allCases {
            for v in values {
                let data = try TransitWriter(format: format).write(v)
                XCTAssertEqual(try TransitReader(format: format).read(data), v, "\(format) \(v)")
            }
        }
        // Ratio map keys take the cmap form.
        XCTAssertTrue(try TransitWriter().writeString([ratio(1, 2): 1]).contains("~#cmap"))
        // Integer components that are not big integers are accepted too.
        XCTAssertEqual(try TransitReader().read(#"["~#ratio",[1,3]]"#), ratio(1, 3))
    }

    func testInvalidRepresentations() {
        for json in [#"["~#ratio",[1,0]]"#, #"["~#ratio",[1]]"#, #"["~#ratio",[1,2,3]]"#,
                     #"["~#ratio",["a","b"]]"#, #"["~#ratio",[1.5,2]]"#, #"["~#ratio","1/3"]"#] {
            XCTAssertThrowsError(try TransitReader().read(json), json) {
                guard case let TransitError.invalidRepresentation(tag, _) = $0 else { return XCTFail("\($0)") }
                XCTAssertEqual(tag, "ratio")
            }
        }
    }

    func testCustomHandlerStillTakesPrecedence() throws {
        let reader = TransitReader(handlers: ["ratio": { rep in .string("custom \(rep)") }])
        XCTAssertEqual(try reader.read(#"["~#ratio",["~n1","~n3"]]"#), .string("custom [1N 3N]"))
    }

    func testConvertibleAndCodable() throws {
        let r = Ratio(3, 4)!
        XCTAssertEqual(try Ratio(transitValue: r.transitValue), r)
        XCTAssertThrowsError(try Ratio(transitValue: 0.75))

        struct Recipe: Codable, Equatable { var flour: Ratio; var sugar: Ratio? }
        let recipe = Recipe(flour: Ratio(2, 3)!, sugar: nil)
        for format in TransitFormat.allCases {
            let data = try TransitEncoder(format: format).encode(recipe)
            XCTAssertEqual(try TransitDecoder(format: format).decode(Recipe.self, from: data), recipe)
        }
        XCTAssertEqual(try TransitEncoder().encodeToTransitValue(recipe), [.keyword("flour"): ratio(2, 3)])

        // Other coders use the string form.
        let json = try JSONEncoder().encode(recipe)
        XCTAssertEqual(String(decoding: json, as: UTF8.self), #"{"flour":"2\/3"}"#)
        XCTAssertEqual(try JSONDecoder().decode(Recipe.self, from: json), recipe)
        XCTAssertThrowsError(try JSONDecoder().decode(Recipe.self, from: Data(#"{"flour":"2/0"}"#.utf8)))
    }
}
