import Foundation
@testable import Transit
import XCTest

final class MessagePackTests: XCTestCase {
    private let writer = TransitWriter(format: .msgpack)
    private let reader = TransitReader(format: .msgpack)

    private func roundtrip(_ v: TransitValue, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try reader.read(writer.write(v)), v, file: file, line: line)
    }

    func testIntegerWidthBoundaries() throws {
        let boundaries: [Int64] = [
            0, 1, 127, 128, 255, 256, 65535, 65536, 4_294_967_295, 4_294_967_296, .max,
            -1, -32, -33, -128, -129, -32768, -32769, -2_147_483_648, -2_147_483_649, .min,
        ]
        for i in boundaries { try roundtrip([.int(i)]) }
    }

    func testIntegerEncodingIsSmallest() throws {
        func encoded(_ i: Int64) throws -> [UInt8] { Array(try writer.write([.int(i)]).dropFirst()) }
        XCTAssertEqual(try encoded(127), [0x7F])
        XCTAssertEqual(try encoded(128), [0xCC, 0x80])
        XCTAssertEqual(try encoded(256), [0xCD, 0x01, 0x00])
        XCTAssertEqual(try encoded(65536), [0xCE, 0x00, 0x01, 0x00, 0x00])
        XCTAssertEqual(try encoded(-32), [0xE0])
        XCTAssertEqual(try encoded(-33), [0xD0, 0xDF])
        XCTAssertEqual(try encoded(-129), [0xD1, 0xFF, 0x7F])
        XCTAssertEqual(try encoded(-32769), [0xD2, 0xFF, 0xFF, 0x7F, 0xFF])
        XCTAssertEqual(try encoded(.min).first, 0xD3)
    }

    func testStringAndContainerHeaderSizes() throws {
        for length in [0, 31, 32, 255, 256, 65535, 65536] {
            try roundtrip([.string(String(repeating: "x", count: length))])
        }
        for count in [15, 16, 65535, 65536] {
            try roundtrip(.array(Array(repeating: 1, count: count)))
            var m: [TransitValue: TransitValue] = [:]
            for i in 0..<count { m[.int(Int64(i))] = .int(Int64(i)) }
            try roundtrip(.map(m))
        }
    }

    func testReadsTypesTheWriterDoesNotProduce() throws {
        // float32
        XCTAssertEqual(try reader.read(Data([0x91, 0xCA, 0x3F, 0xC0, 0x00, 0x00])), [1.5])
        // bin 8
        XCTAssertEqual(try reader.read(Data([0x91, 0xC4, 0x02, 0xAB, 0xCD])), [.bytes(Data([0xAB, 0xCD]))])
        // uint64 above Int64.max
        XCTAssertEqual(try reader.read(Data([0x91, 0xCF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])),
                       [.bigInt(BigInt("18446744073709551615")!)])
        // str 8 holding a short string
        XCTAssertEqual(try reader.read(Data([0x91, 0xD9, 0x01, 0x61])), ["a"])
        // A map encoded as "^ " array also works in MessagePack.
        XCTAssertEqual(try reader.read(Data([0x93, 0xA2, 0x5E, 0x20, 0xA1, 0x61, 0x01])), ["a": 1])
    }

    func testCachingWorksInMessagePack() throws {
        let kw = TransitValue.keyword("abcd")
        let bytes = [UInt8](try writer.write([kw, kw]))
        XCTAssertEqual(bytes, [0x92, 0xA6] + Array("~:abcd".utf8) + [0xA2] + Array("^0".utf8))
        XCTAssertEqual(try reader.read(Data(bytes)), [kw, kw])
    }

    func testMalformedInput() {
        let inputs: [[UInt8]] = [
            [], [0x92, 0x01], [0xCD, 0x01], [0xA5, 0x61], [0xC1], [0xD4, 0x00, 0x00],
            [0xDD, 0xFF, 0xFF, 0xFF, 0xFF], // array claiming 4 billion elements
            [0xDF, 0xFF, 0xFF, 0xFF, 0xFF],
            [0xDB, 0xFF, 0xFF, 0xFF, 0xFF],
            [0xC6, 0xFF, 0xFF, 0xFF, 0xFF], // these four trapped on 32-bit Int before
            [0xDD, 0x80, 0x00, 0x00, 0x00], [0xC6, 0x7F, 0xFF, 0xFF, 0xFF], // 2^31, 2^31 - 1
            [0x91, 0xA2, 0x5E, 0x30], // cache code with nothing cached
        ]
        for input in inputs {
            XCTAssertThrowsError(try reader.read(Data(input)), "\(input)")
        }
    }

    func testTrailingBytesAreRejectedByReadButReadByReadAll() throws {
        XCTAssertThrowsError(try reader.read(Data([0x90, 0x90])))
        XCTAssertEqual(try reader.readAll(Data([0x90, 0x90])), [[], []])
    }

    func testDeepNestingIsLimited() {
        XCTAssertThrowsError(try reader.read(Data(repeating: 0x91, count: 100_000))) {
            XCTAssertEqual($0 as? TransitError, .nestingTooDeep(limit: 512))
        }
    }
}
