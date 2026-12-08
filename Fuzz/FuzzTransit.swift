import Foundation

// A libFuzzer target, compiled together with the library's sources (see
// bin/fuzz), so it is one module and can reach internal API.
//
// Each input is read as JSON and as MessagePack. Beyond "doesn't crash",
// it checks properties that must hold for any input:
//
// - What the reader accepts roundtrips: written and read back in every
//   format, it is the same value.
// - The Codable decoder, which parses onto a tape instead of a tree,
//   accepts exactly what the reader accepts, with the same value.
// - Decoding a Codable type from the input fails cleanly or succeeds.

private struct Record: Codable {
    var id: Int?
    var name: String?
    var tags: Set<Keyword>?
    var when: Date?
    var uuid: UUID?
    var nested: [Record]?
    var scores: [String: Double]?
    var any: TransitValue?
}

private func check(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String) {
    if !condition() {
        FileHandle.standardError.write(Data("fuzz check failed: \(message())\n".utf8))
        abort()
    }
}

@_cdecl("LLVMFuzzerTestOneInput")
public func fuzz(_ start: UnsafeRawPointer, _ count: Int) -> CInt {
    let data = Data(bytes: start, count: count)
    for format in [TransitFormat.json, .msgpack] {
        let read = try? TransitReader(format: format, maxDepth: 64).read(data)
        let decoded = try? TransitDecoder(format: format, maxDepth: 64).decode(TransitValue.self, from: data)
        check(read == decoded, "\(format): reader \(String(describing: read)) but decoder \(String(describing: decoded))")
        if let read {
            for out in TransitFormat.allCases {
                guard let written = try? TransitWriter(format: out).write(read) else {
                    // Only names that are invalid in string form can't be written.
                    continue
                }
                let back = try? TransitReader(format: out).read(written)
                check(back == read, "\(format) -> \(out): \(read) came back as \(String(describing: back))")
            }
        }
        _ = try? TransitDecoder(format: format).decode(Record.self, from: data)
        _ = try? TransitDecoder(format: format, keyDecodingStrategy: .kebabCase).decode([Record].self, from: data)
        _ = try? TransitReader(format: format).readAll(data)
    }
    return 0
}
