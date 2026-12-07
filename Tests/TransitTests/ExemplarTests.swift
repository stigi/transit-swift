import Foundation
import Transit
import XCTest

/// Checks the codec against the exemplar files that the reference
/// implementation (transit-clj / transit-java) generates.
final class ExemplarTests: XCTestCase {
    func testAllExemplarsArePresentAndHaveExpectedValues() {
        XCTAssertEqual(Exemplars.names.count, 67, "Exemplars not found in \(Exemplars.simpleDirectory.path)")
        XCTAssertEqual(Set(Exemplars.names), Set(Exemplars.expected.keys))
    }

    func testReadsEveryExemplarInEveryFormat() throws {
        for name in Exemplars.names {
            let expected = try XCTUnwrap(Exemplars.expected[name], name)
            for format in TransitFormat.allCases {
                let value = try TransitReader(format: format).read(Exemplars.data(name, format))
                XCTAssertEqual(value, expected, "\(name) (\(format))")
            }
        }
    }

    func testJSONReaderReadsVerboseExemplars() throws {
        // A JSON reader must not care which JSON mode wrote the data.
        for name in Exemplars.names {
            let value = try TransitReader(format: .json).read(Exemplars.data(name, .jsonVerbose))
            XCTAssertEqual(value, Exemplars.expected[name], name)
        }
    }

    func testRoundtripsEveryExemplarInEveryFormat() throws {
        for name in Exemplars.names {
            for format in TransitFormat.allCases {
                let reader = TransitReader(format: format)
                let writer = TransitWriter(format: format)
                let value = try reader.read(Exemplars.data(name, format))
                let again = try reader.read(writer.write(value))
                XCTAssertEqual(again, value, "\(name) (\(format))")
            }
        }
    }

    /// Where the output order is fixed (no maps or sets with several
    /// entries), the writer must produce exactly the reference bytes.
    func testWritesSameBytesAsReferenceImplementation() throws {
        var compared = 0
        for name in Exemplars.names {
            let value = try XCTUnwrap(Exemplars.expected[name])
            guard value.hasStableEncoding else { continue }
            for format in TransitFormat.allCases {
                let written = try TransitWriter(format: format).write(value)
                let reference = try Exemplars.data(name, format)
                XCTAssertEqual(
                    written, reference,
                    "\(name) (\(format)):\n  ours: \(String(decoding: written, as: UTF8.self))\n  ref:  \(String(decoding: reference, as: UTF8.self))"
                )
                compared += 1
            }
        }
        XCTAssertGreaterThan(compared, 100)
    }

    /// For maps the order differs, but the size must match: same cache use,
    /// same escaping, same number formatting.
    func testWritesSameSizeAsReferenceImplementation() throws {
        for name in Exemplars.names {
            let value = try XCTUnwrap(Exemplars.expected[name])
            // map_1937_nested holds more cacheable keys than the cache has
            // codes. After the cache wraps, which keys get cached again
            // depends on the order they are written in, so the size does too.
            if name == "map_1937_nested" { continue }
            for format in TransitFormat.allCases {
                let written = try TransitWriter(format: format).write(value)
                let reference = try Exemplars.data(name, format)
                XCTAssertEqual(written.count, reference.count, "\(name) (\(format))")
            }
        }
    }

    func testCrossFormatConversion() throws {
        // Read in one format, write in another, read back: same value.
        for name in Exemplars.names {
            let expected = Exemplars.expected[name]
            for from in TransitFormat.allCases {
                let value = try TransitReader(format: from).read(Exemplars.data(name, from))
                for to in TransitFormat.allCases where to != from {
                    let converted = try TransitReader(format: to).read(TransitWriter(format: to).write(value))
                    XCTAssertEqual(converted, expected, "\(name): \(from) -> \(to)")
                }
            }
        }
    }

    func testLargeRealWorldExample() throws {
        let json = try Data(contentsOf: Exemplars.directory.appendingPathComponent("example.json"))
        let verbose = try Data(contentsOf: Exemplars.directory.appendingPathComponent("example.verbose.json"))
        let fromJSON = try TransitReader(format: .json).read(json)
        let fromVerbose = try TransitReader(format: .json).read(verbose)
        XCTAssertEqual(fromJSON, fromVerbose)

        let elements = try XCTUnwrap(fromJSON.arrayValue)
        XCTAssertGreaterThan(elements.count, 100)
        XCTAssertEqual(elements[0][keyword: "district/name"], "East")
        XCTAssertEqual(elements[0][keyword: "db/id"]?[keyword: "part"], .keyword("db.part/user"))

        for format in TransitFormat.allCases {
            let roundtripped = try TransitReader(format: format).read(TransitWriter(format: format).write(fromJSON))
            XCTAssertEqual(roundtripped, fromJSON, "\(format)")
        }

        // With the same caching rules, our JSON is the same size as the
        // reference (whose file ends with a newline).
        let ours = try TransitWriter(format: .json).write(fromJSON)
        XCTAssertEqual(ours.count, json.count - 1)
    }

    func testRoundtripExecutableProtocol() throws {
        // bin/verify feeds whole exemplar files, possibly holding several
        // top-level values, through `roundtrip`. readAll/writeAll implement it.
        for format in TransitFormat.allCases {
            let values = try TransitReader(format: format).readAll(Exemplars.data("map_nested", format))
            XCTAssertEqual(values, [Exemplars.expected["map_nested"]!])
            let stream = try TransitWriter(format: format).writeAll(values + values)
            XCTAssertEqual(try TransitReader(format: format).readAll(stream), values + values)
        }
    }
}
