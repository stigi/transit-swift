import Foundation

/// The low-level output a ``Marshaler`` drives: JSON text or MessagePack bytes.
protocol Emitter {
    var bytes: [UInt8] { get }
    mutating func emitNull()
    mutating func emitBool(_ b: Bool)
    mutating func emitInt(_ i: Int64)
    mutating func emitDouble(_ d: Double)
    mutating func emitString(_ s: String)
    mutating func beginArray(count: Int)
    mutating func endArray()
    mutating func beginMap(count: Int)
    mutating func endMap()
    /// An array or map whose size is known only at its end, for writing
    /// straight from `Encodable` values. `begin` returns a token for `end`.
    mutating func beginArrayUncounted() -> Int
    mutating func endArrayUncounted(_ token: Int, count: Int)
    mutating func beginMapUncounted() -> Int
    mutating func endMapUncounted(_ token: Int, count: Int)
    /// Separates top-level values in a stream.
    mutating func endTopLevelValue()
}

// MARK: - JSON

struct JSONEmitter: Emitter {
    private(set) var bytes: [UInt8] = []
    /// One entry per open container: number of items emitted so far, and
    /// whether it is an object (where items alternate between key and value).
    private var counts: [Int] = []
    private var isObject: [Bool] = []

    init(capacity: Int = 256) {
        bytes.reserveCapacity(capacity)
        counts.reserveCapacity(16)
        isObject.reserveCapacity(16)
    }

    @inline(__always)
    private mutating func separator() {
        guard let n = counts.last else { return }
        if n > 0 {
            if isObject[isObject.count - 1] {
                bytes.append(n & 1 == 1 ? UInt8(ascii: ":") : UInt8(ascii: ","))
            } else {
                bytes.append(UInt8(ascii: ","))
            }
        }
        counts[counts.count - 1] = n + 1
    }

    mutating func emitNull() {
        separator()
        bytes.append(contentsOf: [0x6E, 0x75, 0x6C, 0x6C]) // null
    }

    mutating func emitBool(_ b: Bool) {
        separator()
        if b {
            bytes.append(contentsOf: [0x74, 0x72, 0x75, 0x65]) // true
        } else {
            bytes.append(contentsOf: [0x66, 0x61, 0x6C, 0x73, 0x65]) // false
        }
    }

    mutating func emitInt(_ i: Int64) {
        separator()
        appendDecimal(&bytes, i)
    }

    mutating func emitDouble(_ d: Double) {
        separator()
        appendDouble(&bytes, d)
    }

    mutating func emitString(_ s: String) {
        separator()
        bytes.append(UInt8(ascii: "\""))
        var s = s
        s.withUTF8 { utf8 in
            var start = 0
            for i in 0..<utf8.count {
                let c = utf8[i]
                if c >= 0x20 && c != UInt8(ascii: "\"") && c != UInt8(ascii: "\\") { continue }
                if start < i { bytes.append(contentsOf: UnsafeBufferPointer(rebasing: utf8[start..<i])) }
                start = i + 1
                bytes.append(UInt8(ascii: "\\"))
                switch c {
                case UInt8(ascii: "\""): bytes.append(UInt8(ascii: "\""))
                case UInt8(ascii: "\\"): bytes.append(UInt8(ascii: "\\"))
                case 0x0A: bytes.append(UInt8(ascii: "n"))
                case 0x0D: bytes.append(UInt8(ascii: "r"))
                case 0x09: bytes.append(UInt8(ascii: "t"))
                case 0x08: bytes.append(UInt8(ascii: "b"))
                case 0x0C: bytes.append(UInt8(ascii: "f"))
                default:
                    let hex: [UInt8] = Array("0123456789abcdef".utf8)
                    bytes.append(contentsOf: [UInt8(ascii: "u"), 0x30, 0x30, hex[Int(c >> 4)], hex[Int(c & 0xF)]])
                }
            }
            if start < utf8.count { bytes.append(contentsOf: UnsafeBufferPointer(rebasing: utf8[start...])) }
        }
        bytes.append(UInt8(ascii: "\""))
    }

    mutating func beginArray(count: Int) {
        separator()
        bytes.append(UInt8(ascii: "["))
        counts.append(0)
        isObject.append(false)
    }

    mutating func endArray() {
        counts.removeLast()
        isObject.removeLast()
        bytes.append(UInt8(ascii: "]"))
    }

    mutating func beginMap(count: Int) {
        separator()
        bytes.append(UInt8(ascii: "{"))
        counts.append(0)
        isObject.append(true)
    }

    mutating func endMap() {
        counts.removeLast()
        isObject.removeLast()
        bytes.append(UInt8(ascii: "}"))
    }

    mutating func beginArrayUncounted() -> Int { beginArray(count: 0); return 0 }
    mutating func endArrayUncounted(_ token: Int, count: Int) { endArray() }
    mutating func beginMapUncounted() -> Int { beginMap(count: 0); return 0 }
    mutating func endMapUncounted(_ token: Int, count: Int) { endMap() }

    mutating func endTopLevelValue() {
        bytes.append(UInt8(ascii: "\n"))
    }
}

@inline(__always)
func appendDecimal(_ bytes: inout [UInt8], _ i: Int64) {
    if i >= 0 && i < 10 {
        bytes.append(UInt8(i) + 0x30)
        return
    }
    // Work with the magnitude as UInt64 so Int64.min does not overflow.
    var magnitude = i.magnitude
    var buffer: (UInt64, UInt64, UInt64) = (0, 0, 0) // 24 bytes: enough for 20 digits and a sign
    withUnsafeMutableBytes(of: &buffer) { raw in
        var pos = raw.count
        repeat {
            pos -= 1
            raw[pos] = UInt8(magnitude % 10) + 0x30
            magnitude /= 10
        } while magnitude > 0
        if i < 0 {
            pos -= 1
            raw[pos] = UInt8(ascii: "-")
        }
        bytes.append(contentsOf: UnsafeRawBufferPointer(rebasing: raw[pos...]))
    }
}

// MARK: - MessagePack

struct MessagePackEmitter: Emitter {
    private(set) var bytes: [UInt8] = []

    init(capacity: Int = 256) {
        bytes.reserveCapacity(capacity)
    }

    mutating func emitNull() { bytes.append(0xC0) }

    mutating func emitBool(_ b: Bool) { bytes.append(b ? 0xC3 : 0xC2) }

    mutating func emitInt(_ i: Int64) {
        switch i {
        case 0...0x7F:
            bytes.append(UInt8(i))
        case -32 ..< 0:
            bytes.append(UInt8(bitPattern: Int8(i)))
        case 0x80...0xFF:
            bytes.append(0xCC); bytes.append(UInt8(i))
        case 0x100...0xFFFF:
            bytes.append(0xCD); appendBigEndian(UInt16(i))
        case 0x10000...0xFFFF_FFFF:
            bytes.append(0xCE); appendBigEndian(UInt32(i))
        case 0x1_0000_0000...:
            bytes.append(0xCF); appendBigEndian(UInt64(i))
        case Int64(Int8.min) ..< -32:
            bytes.append(0xD0); bytes.append(UInt8(bitPattern: Int8(i)))
        case Int64(Int16.min) ..< Int64(Int8.min):
            bytes.append(0xD1); appendBigEndian(UInt16(bitPattern: Int16(i)))
        case Int64(Int32.min) ..< Int64(Int16.min):
            bytes.append(0xD2); appendBigEndian(UInt32(bitPattern: Int32(i)))
        default:
            bytes.append(0xD3); appendBigEndian(UInt64(bitPattern: i))
        }
    }

    mutating func emitDouble(_ d: Double) {
        bytes.append(0xCB)
        appendBigEndian(d.bitPattern)
    }

    mutating func emitString(_ s: String) {
        let utf8 = s.utf8
        let n = utf8.count
        switch n {
        case 0...31: bytes.append(0xA0 | UInt8(n))
        case 32...0xFF: bytes.append(0xD9); bytes.append(UInt8(n))
        case 0x100...0xFFFF: bytes.append(0xDA); appendBigEndian(UInt16(n))
        default: bytes.append(0xDB); appendBigEndian(UInt32(n))
        }
        bytes.append(contentsOf: utf8)
    }

    mutating func beginArray(count: Int) {
        switch count {
        case 0...15: bytes.append(0x90 | UInt8(count))
        case 16...0xFFFF: bytes.append(0xDC); appendBigEndian(UInt16(count))
        default: bytes.append(0xDD); appendBigEndian(UInt32(count))
        }
    }

    mutating func endArray() {}

    mutating func beginMap(count: Int) {
        switch count {
        case 0...15: bytes.append(0x80 | UInt8(count))
        case 16...0xFFFF: bytes.append(0xDE); appendBigEndian(UInt16(count))
        default: bytes.append(0xDF); appendBigEndian(UInt32(count))
        }
    }

    mutating func endMap() {}

    // The header goes in front of the elements, so a one-byte fix header is
    // reserved and fixed up at the end. Containers of 16 or more elements
    // need a longer header and move their contents to make room, which keeps
    // the output identical to writing with the count known.
    mutating func beginArrayUncounted() -> Int { bytes.append(0x90); return bytes.count - 1 }
    mutating func beginMapUncounted() -> Int { bytes.append(0x80); return bytes.count - 1 }

    mutating func endArrayUncounted(_ token: Int, count: Int) {
        patchHeader(at: token, count: count, fix: 0x90, size16: 0xDC, size32: 0xDD)
    }

    mutating func endMapUncounted(_ token: Int, count: Int) {
        patchHeader(at: token, count: count, fix: 0x80, size16: 0xDE, size32: 0xDF)
    }

    private mutating func patchHeader(at token: Int, count: Int, fix: UInt8, size16: UInt8, size32: UInt8) {
        if count <= 15 {
            bytes[token] = fix | UInt8(count)
        } else if count <= 0xFFFF {
            let n = UInt16(count).bigEndian
            withUnsafeBytes(of: n) { bytes.replaceSubrange(token..<(token + 1), with: [size16, $0[0], $0[1]]) }
        } else {
            let n = UInt32(count).bigEndian
            withUnsafeBytes(of: n) { bytes.replaceSubrange(token..<(token + 1), with: [size32, $0[0], $0[1], $0[2], $0[3]]) }
        }
    }

    mutating func endTopLevelValue() {}

    @inline(__always)
    private mutating func appendBigEndian<T: FixedWidthInteger>(_ v: T) {
        withUnsafeBytes(of: v.bigEndian) { bytes.append(contentsOf: $0) }
    }
}

// MARK: - Double formatting

/// Formats a finite double like Java's `Double.toString` (JDK 19+): the
/// shortest digits that roundtrip, in plain notation for magnitudes in
/// [10^-3, 10^7) and as `d.dddE±n` otherwise. The result always contains a
/// `.`, so readers keep it a double. Matching the reference implementation
/// makes our output byte-identical to its, and shorter than `description`
/// for large values ("4.0E11" rather than "400000000000.0").
func formatDouble(_ d: Double) -> String {
    var bytes: [UInt8] = []
    bytes.reserveCapacity(24)
    appendDouble(&bytes, d)
    return String(decoding: bytes, as: UTF8.self)
}

/// Appends `d` formatted as by ``formatDouble(_:)``, without allocating.
func appendDouble(_ out: inout [UInt8], _ d: Double) {
    if d == 0 {
        if d.sign == .minus { out.append(UInt8(ascii: "-")) }
        out.append(contentsOf: [0x30, UInt8(ascii: "."), 0x30]) // 0.0
        return
    }
    // Whole numbers in the plain range are common and need no digit search.
    if d.magnitude < 1e7 && d == d.rounded(.towardZero) {
        appendDecimal(&out, Int64(d))
        out.append(contentsOf: [UInt8(ascii: "."), 0x30])
        return
    }

    // Swift's formatter yields the shortest roundtripping digits; only the
    // layout differs. Its output looks like "123.45", "1e-05" or "1.5e+20".
    var text = ASCIIBuffer()
    d.write(to: &text)

    withUnsafeTemporaryAllocation(of: UInt8.self, capacity: ASCIIBuffer.capacity) { digits in
        var count = 0
        var exponent = 0 // value = 0.DIGITS x 10^exponent
        var negative = false
        text.withBytes { chars in
            var seenPoint = false
            var i = 0
            if chars[0] == UInt8(ascii: "-") {
                negative = true
                i = 1
            }
            while i < chars.count {
                let c = chars[i]
                i += 1
                if c == UInt8(ascii: ".") {
                    seenPoint = true
                } else if c == UInt8(ascii: "e") || c == UInt8(ascii: "E") {
                    var sign = 1
                    var e = 0
                    while i < chars.count {
                        let x = chars[i]
                        i += 1
                        if x == UInt8(ascii: "-") { sign = -1 } else if x != UInt8(ascii: "+") { e = e * 10 + Int(x &- 0x30) }
                    }
                    exponent += sign * e
                } else {
                    digits[count] = c
                    count += 1
                    if !seenPoint { exponent += 1 }
                }
            }
        }

        // Normalize: no leading or trailing zeros.
        var start = 0
        while start < count - 1 && digits[start] == 0x30 { start += 1 }
        exponent -= start
        var end = count
        while end - start > 1 && digits[end - 1] == 0x30 { end -= 1 }
        let n = end - start
        func append(_ range: Range<Int>) {
            out.append(contentsOf: UnsafeMutableBufferPointer(rebasing: digits[range]))
        }

        if negative { out.append(UInt8(ascii: "-")) }
        let scientific = exponent - 1 // value = D.DDD x 10^scientific
        if scientific >= -3 && scientific < 7 {
            if exponent <= 0 {
                out.append(contentsOf: [0x30, UInt8(ascii: ".")])
                out.append(contentsOf: repeatElement(0x30, count: -exponent))
                append(start..<end)
            } else if exponent >= n {
                append(start..<end)
                out.append(contentsOf: repeatElement(0x30, count: exponent - n))
                out.append(contentsOf: [UInt8(ascii: "."), 0x30])
            } else {
                append(start..<(start + exponent))
                out.append(UInt8(ascii: "."))
                append((start + exponent)..<end)
            }
        } else {
            out.append(digits[start])
            out.append(UInt8(ascii: "."))
            if n > 1 {
                append((start + 1)..<end)
            } else {
                out.append(0x30)
            }
            out.append(UInt8(ascii: "E"))
            appendDecimal(&out, Int64(scientific))
        }
    }
}

/// Collects the ASCII output of `Double.write(to:)` on the stack. The
/// standard library formats into a stack buffer and hands it over through
/// `_writeASCII`, so no string is created.
struct ASCIIBuffer: TextOutputStream {
    static let capacity = 40

    private var storage: (UInt64, UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0, 0)
    private(set) var count = 0

    mutating func write(_ string: String) {
        var s = string
        s.withUTF8 { _writeASCII($0) }
    }

    mutating func _writeASCII(_ buffer: UnsafeBufferPointer<UInt8>) {
        withUnsafeMutableBytes(of: &storage) { raw in
            for b in buffer where count < ASCIIBuffer.capacity {
                raw[count] = b
                count += 1
            }
        }
    }

    func withBytes<R>(_ body: (UnsafeBufferPointer<UInt8>) -> R) -> R {
        withUnsafeBytes(of: storage) { raw in
            body(UnsafeBufferPointer(rebasing: raw.bindMemory(to: UInt8.self)[..<count]))
        }
    }
}
