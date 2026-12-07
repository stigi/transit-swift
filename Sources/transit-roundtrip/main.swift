import Foundation
import Transit

// Reads Transit values from stdin and writes each one back to stdout as soon
// as it is complete. This is the `roundtrip` protocol transit-format's
// bin/verify uses to test an implementation: it sends one value at a time
// and waits for the answer.
//
// Usage: transit-roundtrip json|json-verbose|msgpack

let arguments = CommandLine.arguments
let format: TransitFormat
switch arguments.count > 1 ? arguments[1] : "json" {
case "json": format = .json
case "json-verbose": format = .jsonVerbose
case "msgpack": format = .msgpack
default:
    FileHandle.standardError.write(Data("usage: transit-roundtrip json|json-verbose|msgpack\n".utf8))
    exit(2)
}

let reader = TransitReader(format: format)
let writer = TransitWriter(format: format)
let input = FileHandle.standardInput
let output = FileHandle.standardOutput
var buffer = Data()

func fail(_ error: Error) -> Never {
    FileHandle.standardError.write(Data("transit-roundtrip: \(error)\n".utf8))
    exit(1)
}

while true {
    let chunk = input.availableData
    let atEOF = chunk.isEmpty
    buffer.append(chunk)

    // Answer every complete value in the buffer.
    while true {
        do {
            let (value, used) = try reader.readPrefix(buffer)
            output.write(try writer.write(value))
            buffer = buffer.subdata(in: (buffer.startIndex + used)..<buffer.endIndex)
        } catch TransitError.unexpectedEndOfInput {
            break // wait for more input
        } catch {
            fail(error)
        }
    }

    if atEOF {
        if !buffer.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            fail(TransitError.unexpectedEndOfInput)
        }
        exit(0)
    }
}
