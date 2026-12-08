import Foundation

/// Date helpers: milliseconds since the epoch (tag `m`) and RFC 3339 strings (tag `t`).
///
/// Dates are converted by hand rather than with `ISO8601DateFormatter`:
/// it is faster, needs no locale or time zone, and works for any year.
public enum TransitDate {
    /// Milliseconds since 1970-01-01T00:00:00Z, rounded to the nearest
    /// millisecond. Dates beyond what `Int64` milliseconds can hold, about
    /// 292 million years either way, are clamped to its range.
    public static func millis(_ date: Date) -> Int64 {
        let ms = (date.timeIntervalSince1970 * 1000).rounded()
        // 2^63, the first double above Int64.max.
        if ms >= 9_223_372_036_854_775_808.0 { return .max }
        if ms < -9_223_372_036_854_775_808.0 { return .min }
        if ms.isNaN { return 0 }
        return Int64(ms)
    }

    public static func date(millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }

    /// Formats as `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`, as the other Transit implementations do.
    public static func rfc3339(millis: Int64) -> String {
        let msPerDay: Int64 = 86_400_000
        let days = floorDiv(millis, msPerDay)
        // Not millis - days * msPerDay, which overflows near Int64.min.
        var msOfDay = (millis % msPerDay + msPerDay) % msPerDay
        let (y, m, d) = civil(fromDays: days)
        let hour = msOfDay / 3_600_000; msOfDay %= 3_600_000
        let minute = msOfDay / 60_000; msOfDay %= 60_000
        let second = msOfDay / 1000
        let ms = msOfDay % 1000

        var out: [UInt8] = []
        out.reserveCapacity(24)
        if y < 0 { out.append(UInt8(ascii: "-")) }
        pad(&out, abs(y), 4)
        out.append(UInt8(ascii: "-")); pad(&out, m, 2)
        out.append(UInt8(ascii: "-")); pad(&out, d, 2)
        out.append(UInt8(ascii: "T")); pad(&out, hour, 2)
        out.append(UInt8(ascii: ":")); pad(&out, minute, 2)
        out.append(UInt8(ascii: ":")); pad(&out, second, 2)
        out.append(UInt8(ascii: ".")); pad(&out, ms, 3)
        out.append(UInt8(ascii: "Z"))
        return String(decoding: out, as: UTF8.self)
    }

    /// Parses RFC 3339 timestamps such as `1985-04-12T23:20:50.52Z` or
    /// `2014-04-07T22:17:17.000-05:00`. The time and offset are optional.
    public static func millis(rfc3339 string: String) -> Int64? {
        var s = string
        return s.withUTF8 { parse(UnsafeBufferPointer(rebasing: $0[...])) }
    }

    static func parse(_ b: UnsafeBufferPointer<UInt8>) -> Int64? {
        var i = 0
        let n = b.count

        func digits(_ count: Int) -> Int64? {
            guard i + count <= n else { return nil }
            var v: Int64 = 0
            for _ in 0..<count {
                let c = b[i]
                guard c >= 0x30, c <= 0x39 else { return nil }
                v = v * 10 + Int64(c - 0x30)
                i += 1
            }
            return v
        }
        func expect(_ c: UInt8) -> Bool {
            guard i < n, b[i] == c else { return false }
            i += 1
            return true
        }

        var negativeYear = false
        if i < n, b[i] == UInt8(ascii: "-") || b[i] == UInt8(ascii: "+") {
            negativeYear = b[i] == UInt8(ascii: "-")
            i += 1
        }
        var yearDigits = 0
        while i + yearDigits < n, b[i + yearDigits] >= 0x30, b[i + yearDigits] <= 0x39 { yearDigits += 1 }
        // Twelve digits can't overflow here; years that large overflow the
        // milliseconds below, which is checked.
        guard yearDigits >= 4, yearDigits <= 12, var year = digits(yearDigits) else { return nil }
        if negativeYear { year = -year }
        guard expect(UInt8(ascii: "-")), let month = digits(2), (1...12).contains(month),
              expect(UInt8(ascii: "-")), let day = digits(2), (1...31).contains(day)
        else { return nil }

        var ms: Int64 = 0
        if i < n, b[i] == UInt8(ascii: "T") || b[i] == UInt8(ascii: "t") || b[i] == UInt8(ascii: " ") {
            i += 1
            guard let hour = digits(2), hour < 24, expect(UInt8(ascii: ":")),
                  let minute = digits(2), minute < 60, expect(UInt8(ascii: ":")),
                  let second = digits(2), second <= 60
            else { return nil }
            ms = ((hour * 60 + minute) * 60 + second) * 1000
            if i < n, b[i] == UInt8(ascii: ".") || b[i] == UInt8(ascii: ",") {
                i += 1
                var fraction: Int64 = 0
                var scale = 0
                while i < n, b[i] >= 0x30, b[i] <= 0x39 {
                    if scale < 3 {
                        fraction = fraction * 10 + Int64(b[i] - 0x30)
                        scale += 1
                    }
                    i += 1
                }
                guard scale > 0 else { return nil }
                while scale < 3 { fraction *= 10; scale += 1 }
                ms += fraction
            }
            if i < n {
                switch b[i] {
                case UInt8(ascii: "Z"), UInt8(ascii: "z"):
                    i += 1
                case UInt8(ascii: "+"), UInt8(ascii: "-"):
                    let sign: Int64 = b[i] == UInt8(ascii: "+") ? 1 : -1
                    i += 1
                    guard let oh = digits(2) else { return nil }
                    _ = expect(UInt8(ascii: ":"))
                    guard let om = digits(2) else { return nil }
                    ms -= sign * (oh * 60 + om) * 60_000
                default:
                    return nil
                }
            }
        }
        guard i == n else { return nil }
        let (dayMillis, o1) = days(fromCivil: year, month, day).multipliedReportingOverflow(by: 86_400_000)
        let (total, o2) = dayMillis.addingReportingOverflow(ms)
        return o1 || o2 ? nil : total
    }

    // Howard Hinnant's algorithms: http://howardhinnant.github.io/date_algorithms.html
    static func days(fromCivil year: Int64, _ month: Int64, _ day: Int64) -> Int64 {
        let y = month <= 2 ? year - 1 : year
        let era = floorDiv(y, 400)
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func civil(fromDays days: Int64) -> (Int64, Int64, Int64) {
        let z = days + 719_468
        let era = floorDiv(z, 146_097)
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }

    private static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }

    private static func pad(_ out: inout [UInt8], _ value: Int64, _ width: Int) {
        var digits: [UInt8] = []
        var v = value
        repeat {
            digits.append(UInt8(v % 10) + 0x30)
            v /= 10
        } while v > 0
        if digits.count < width { out.append(contentsOf: repeatElement(0x30, count: width - digits.count)) }
        out.append(contentsOf: digits.reversed())
    }
}
