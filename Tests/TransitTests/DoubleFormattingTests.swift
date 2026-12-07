import Foundation
@testable import Transit
import XCTest

/// Checks the allocation-free formatter against a straightforward one built
/// on `description`, on doubles of every magnitude.
final class DoubleFormattingTests: XCTestCase {
    /// The original implementation: rearranges the digits of `description`.
    private func reference(_ d: Double) -> String {
        if d == 0 { return d.sign == .minus ? "-0.0" : "0.0" }
        var digits: [Character] = []
        var exponent = 0
        var negative = false
        var seenPoint = false
        let text = d.description
        let parts = text.split(separator: "e")
        for c in parts[0] {
            switch c {
            case "-": negative = true
            case ".": seenPoint = true
            default:
                digits.append(c)
                if !seenPoint { exponent += 1 }
            }
        }
        if parts.count == 2 { exponent += Int(parts[1].replacingOccurrences(of: "+", with: ""))! }
        while digits.count > 1 && digits.first == "0" { digits.removeFirst(); exponent -= 1 }
        while digits.count > 1 && digits.last == "0" { digits.removeLast() }
        let s = String(digits)
        let scientific = exponent - 1
        var out = negative ? "-" : ""
        if scientific >= -3 && scientific < 7 {
            if exponent <= 0 {
                out += "0." + String(repeating: "0", count: -exponent) + s
            } else if exponent >= s.count {
                out += s + String(repeating: "0", count: exponent - s.count) + ".0"
            } else {
                out += s.prefix(exponent) + "." + s.dropFirst(exponent)
            }
        } else {
            out += s.prefix(1) + "." + (s.count > 1 ? String(s.dropFirst()) : "0") + "E\(scientific)"
        }
        return out
    }

    private func check(_ d: Double, file: StaticString = #filePath, line: UInt = #line) {
        let formatted = formatDouble(d)
        XCTAssertEqual(formatted, reference(d), "\(d)", file: file, line: line)
        XCTAssertEqual(Double(formatted), d, "\(d) must roundtrip", file: file, line: line)
    }

    func testRandomBitPatterns() {
        var rng = SplitMix64(seed: 2024)
        var checked = 0
        while checked < 200_000 {
            let d = Double(bitPattern: rng.next())
            guard d.isFinite else { continue }
            check(d)
            checked += 1
        }
    }

    func testEveryPowerOfTenAndItsNeighbours() {
        for e in -324...308 {
            guard let d = Double("1e\(e)"), d.isFinite else { continue }
            for v in [d, d.nextUp, d.nextDown, -d, d * 1.5, d * 9.999999] where v.isFinite && v != 0 {
                check(v)
            }
        }
    }

    func testTypicalValues() {
        var rng = SplitMix64(seed: 7)
        for _ in 0..<50_000 {
            check(Double(Int64(bitPattern: rng.next()) % 10_000_000) / 997)   // long fractions
            check(Double(rng.next() % 1_000_000) / 100)                         // prices
            check(Double(Int64(bitPattern: rng.next()) >> (rng.next() % 64)))   // whole numbers
        }
        for d in [1.0, -1.0, 9_999_999, -9_999_999, 10_000_000, 1e7.nextDown, 0.001, 0.001.nextDown,
                  Double.leastNonzeroMagnitude, Double.leastNormalMagnitude, Double.greatestFiniteMagnitude,
                  -Double.greatestFiniteMagnitude, 2.0.squareRoot(), .pi, 1 / 3.0] {
            check(d)
        }
    }

    func testFormattingDoesNotDependOnLocale() {
        // write(to:) is locale-independent; this guards against a switch to
        // a formatter that is not.
        XCTAssertEqual(formatDouble(1234.5), "1234.5")
    }
}
