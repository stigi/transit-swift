# transit-swift

[![CI](https://github.com/stigi/transit-swift/actions/workflows/ci.yml/badge.svg)](https://github.com/stigi/transit-swift/actions/workflows/ci.yml)

A Swift implementation of [Transit](https://github.com/cognitect/transit-format)
0.8 for iOS, macOS, tvOS, watchOS and Linux. It reads and writes all three
encodings: JSON, JSON-Verbose and MessagePack.

It has no dependencies beyond Foundation and passes transit-format's own
verifier, the harness used to test the official implementations.

## Installation

Add the package to `Package.swift` (Swift 5.9 or later):

```swift
dependencies: [
    .package(url: "https://github.com/stigi/transit-swift.git", from: "0.2.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "Transit", package: "transit-swift"),
    ]),
]
```

In Xcode, use File › Add Package Dependencies… with the same URL.

## Documentation

The package has a DocC catalog with articles on getting started, Codable
and extension types. In Xcode, choose Product › Build Documentation.

## Usage

```swift
import Transit

// Writing
let todo: TransitValue = [
    .keyword("todo/title"): "Buy milk",
    .keyword("todo/done"): false,
    .keyword("todo/tags"): .set([.keyword("errand")]),
    .keyword("todo/due"): .date(Date()),
]
let data = try TransitWriter(format: .json).write(todo)
// ["^ ","~:todo/title","Buy milk","~:todo/done",false,...]

// Reading
let value = try TransitReader(format: .json).read(data)
value[keyword: "todo/title"]?.stringValue   // "Buy milk"
value[keyword: "todo/tags"]?.setValue       // [:errand]
```

Set the HTTP `Accept` and `Content-Type` headers with `TransitFormat.mimeType`.

### Values

`TransitValue` is an enum with one case per Transit type:

| Transit | Case | Swift payload |
|---|---|---|
| null, boolean, integer, float, string, bytes | `.null` `.bool` `.int` `.double` `.string` `.bytes` | `Bool`, `Int64`, `Double`, `String`, `Data` |
| array, map | `.array` `.map` | `[TransitValue]`, `[TransitValue: TransitValue]` |
| keyword, symbol | `.keyword` `.symbol` | `Keyword`, `Symbol` (with `namespace` and `name`) |
| big integer, big decimal | `.bigInt` `.bigDecimal` | `BigInt`, `BigDecimal` (exact decimal strings) |
| point in time | `.date` | `Date`, with millisecond precision |
| uuid, uri, char | `.uuid` `.uri` `.char` | `UUID`, `TransitURI`, `Character` |
| list, set | `.list` `.set` | `[TransitValue]`, `Set<TransitValue>` |
| link | `.link` | `Link` |
| ratio (Clojure) | `.ratio` | `Ratio`: numerator and denominator as `BigInt` |
| anything else | `.tagged` | `TaggedValue(tag:rep:)` |

Values are `Hashable` and `Sendable`, and can be written as literals.
Integers that don't fit in `Int64`, such as `~i` strings or large JSON
numbers, are read as `.bigInt`. `NaN` equals `NaN`, so values that contain
it can be compared and used as dictionary keys.

### Keywords and symbols

Keywords are interned: equal keywords share one storage object, so comparing
and hashing them is a pointer comparison, and `namespace` and `name` are split
once. As the intern table grows, it drops the keywords nothing else refers
to, so keywords read from untrusted input don't accumulate.

Any text is accepted by default, as in Clojure. `Keyword.isValid(_:)`,
`Symbol.isValid(_:)` and `init(validating:)` check names against the EDN
rules, and `TransitReader(validatesNames: true)` and
`TransitWriter(validatesNames: true)` reject names that break them:

```swift
try Keyword(validating: "user/name")   // :user/name
try Keyword(validating: "1st")         // throws TransitError.invalidKeyword
let tags = try reader.read([Keyword].self, from: data)
```

### Codable

`TransitEncoder` and `TransitDecoder` work with any `Codable` type:

```swift
struct Todo: Codable {
    var id: UUID
    var title: String
    var dueDate: Date?
    var tags: Set<Keyword>
}

let data = try TransitEncoder(keyEncodingStrategy: .kebabCaseKeyword).encode(todo)
// ["^ ","~:id","~u5a2cbea3-...","~:title","Buy milk","~:tags",["~#set",["~:errand"]]]
let todo = try TransitDecoder(keyDecodingStrategy: .kebabCase).decode(Todo.self, from: data)
```

- Properties become keyword keys by default (`:dueDate`); `.kebabCaseKeyword`
  writes `:due-date`, as Clojure code expects, and `.string` writes strings.
- `Date`, `UUID`, `Data`, `URL`, `Decimal`, `Set` and the library's own types (including `Ratio`)
  are written as their Transit types, not through their `Codable` form.
  `Dictionary` becomes a map whose keys keep their type: `[UUID: String]`
  has UUID keys, and `[String: Int]` has string keys.
- The decoder accepts keywords or strings as property keys, keywords for
  `String` (so `enum Status: String, Codable` reads `:active`), lists and
  sets for arrays, and integers for floating-point numbers.
- `TransitValue`, `Link` and `TaggedValue` can be properties, so a struct can
  carry parts it doesn't model.
- `encode(_:)` writes straight to bytes, in the order `encode(to:)` encodes
  properties, so a struct always produces the same output.
  `encodeToTransitValue(_:)` returns a `TransitValue` instead.
- `decode(_:from:)` decodes straight from the bytes, without building a
  `TransitValue` tree. To use custom read handlers, read with a
  `TransitReader` and call `decode(_:from:)` with the value.
- `userInfo` values must be `Sendable`, as in Foundation's recent coders.

### Extension types

When a value has a tag with no read handler, the reader returns it as
`.tagged`. Writing it back produces the same Transit, so unknown data
survives a roundtrip. To write your own types, conform them to
`TransitValueConvertible`. To read them back, conform to
`TransitValueDecodable`, or register a read handler:

```swift
struct Point: TransitValueConvertible, TransitValueDecodable {
    var x, y: Int64
    var transitValue: TransitValue { .tagged(TaggedValue(tag: "point", rep: [.int(x), .int(y)])) }
    init(transitValue v: TransitValue) throws { ... }
}

try TransitWriter().write([Point(x: 1, y: 2)])            // [["~#point",[1,2]]]
try TransitReader().read([Point].self, from: data)

// Or convert while reading:
let reader = TransitReader(handlers: ["point": { rep in ... }])
```

A tag of one Unicode scalar with a string rep is written in string form
(`"~Xrep"`), unless the tag is `~`, `^`, `` ` `` or `#`, which would read
back as something else. Any other tag is written as `["~#tag", rep]`.

### Streams

`writeAll` and `readAll` handle a series of top-level values. `readPrefix`
decodes the first value in a buffer and reports how many bytes it used. If
the buffer holds only part of a value, it throws `.unexpectedEndOfInput`,
so you can read values from a socket as they arrive.

## How it works

- **No intermediate tree.** Each reader is a byte-level parser that decodes
  Transit as it goes: cache codes, tags and escapes are resolved directly on
  UTF-8 bytes, and Swift `String`s are only created for actual values. The
  parsers are generic over what they build: `TransitReader` gets
  `TransitValue`s, while `TransitDecoder` gets a flat tape of tokens and
  decodes from it in place, searching each map from where the last key was
  found. `TransitEncoder` writes bytes as `encode(to:)` runs.
- **Matches the reference output.** Caching follows the specification,
  doubles are formatted like Java's `Double.toString`, and MessagePack integer
  map keys are written natively. For every exemplar without unordered
  collections, the output is byte-for-byte what transit-java writes.
- **Safe on hostile input.** Nesting depth is limited (`maxDepth`, default
  512 for `TransitReader` and 256 for `TransitDecoder`, whose recursive
  `init(from:)` calls need more stack), so optimized builds stay within the
  512 KB stacks of Dispatch threads. Sizes declared in MessagePack headers are
  checked against the input before memory is reserved. Malformed input throws
  `TransitError` and never crashes: a test corrupts thousands of encodings, and
  `bin/fuzz` runs libFuzzer on the readers and the decoder.
- **Thread-safe.** Readers, writers and the Codable coders are immutable
  value types, and every public type is `Sendable`, so they can be shared
  in Swift 6 code. Each top-level value gets a fresh cache.

## Tests

```sh
swift test                                                      # everything (debug)
swift test --filter TransitTests                                # functional tests only
swift test -c release --filter TransitPerformanceTests          # performance, optimized
bin/verify                                                      # transit-format's verifier
docker run --rm -v "$PWD":/src -w /src swift:latest bin/fuzz 300  # libFuzzer, 5 minutes
```

`Tests/TransitTests` contains 173 tests:

- **Exemplars** (`ExemplarTests`): all 67 files from `transit-format/examples/0.8/simple` in all three encodings,
  checked against values rebuilt independently from `exemplar.clj`. Also roundtrip,
  cross-format conversion, byte-exact output against transit-java, and the 53 KB real-world `example.json`.
- **Writer and reader** (`WriterTests`, `ReaderTests`, `MessagePackTests`): quoting, escaping, the 2^53 limit,
  map key forms, cmap, cache codes and the rollover at 1,936 entries, handlers, unknown tags, streaming,
  integer widths and header sizes, and malformed input.
- **Support** (`SupportTests`): cache codes, RFC 3339 dates (checked against `ISO8601DateFormatter`),
  big numbers, keywords, and the convertible protocols.
- **Names** (`NameTests`): keyword and symbol validation in the reader and writer, decoding, and
  interning, including concurrent interning and purging and a bounded table on untrusted input.
- **Double formatting** (`DoubleFormattingTests`): the allocation-free formatter against a
  reference built on `description`, on 350,000 doubles of every magnitude.
- **Ratios** (`RatioTests`): reduction and signs, the form transit-clj writes, every encoding,
  cmap keys, invalid representations, and the Codable bridge.
- **Codable** (`CodableTests`): roundtrips in every format and key strategy, the Transit types
  each Swift type becomes, Clojure-shaped input, coding paths in errors, inheritance, and `userInfo`.
  `StreamingEncoderTests` checks that writing straight to bytes gives the same values as building
  a tree, including nested containers filled out of order and exact MessagePack headers.
  `TapeDecoderTests` covers decoding from the tape: keys in any order, keyword and string keys,
  large maps, and sets, lists, cmaps and quotes.
- **Generative** (`GenerativeTests`): thousands of random values covering every case, roundtripped through
  every format and converted between them, and decoded with `TransitDecoder` to the same values
  `TransitReader` reads. A fuzz test corrupts valid encodings and checks that both reject or accept
  each one alike.

`bin/verify` runs transit-format's `transit.verify` through `bin/roundtrip`,
the same way the official libraries are tested. It needs `../transit-format`
and the Clojure CLI, but not Maven. Current result: every exemplar, every
corner case and 300 generated forms roundtrip in json, json-verbose and msgpack.

`bin/fuzz` checks more than crashes: whatever the reader accepts must
roundtrip in every format, and `TransitDecoder` must accept exactly what
`TransitReader` does, with the same value. It found two bugs before 0.2.0;
their inputs seed the corpus in `Fuzz/regressions`.

CI runs the functional tests on macOS, the iOS simulator and Linux (Swift 5.9,
6.0 and the latest release), builds for iOS, tvOS, watchOS (including 32-bit
arm64_32) and visionOS, builds the documentation, fuzzes for three minutes,
and runs `bin/verify`, which fails the build on any failed roundtrip.

### Performance

`testThroughputReport` prints this table. Numbers below are from an Apple
Silicon Mac in release mode; `JSONSerialization` parses the same bytes
without any Transit decoding, for reference.

```
data set   format        size      read     write   JSONSerialization
example    json            53K       197       173                 202
example    msgpack         34K       141       131
records    json           1.0M       187       191                 182
records    msgpack        695K       133       177
numbers    json           3.3M       331       331                 246
numbers    msgpack        1.6M       398       683
strings    json           1.5M       442       610                 233
strings    msgpack        1.3M       601       827
```

(MB/s. `records` holds 5,000 typical API records with keyword keys, UUIDs,
dates and sets.)

`testCodableThroughputReport` compares the Codable bridge with Foundation's
`JSONEncoder` and `JSONDecoder` on the same 5,000 records as structs
(thousand records/s):

```
coder                          size    encode    decode
TransitEncoder json           1028K       418       665
TransitEncoder json-verbose   1366K       395       469
TransitEncoder msgpack         695K       494       654
JSONEncoder (Foundation)      1099K       374       403
```

Both coders work on bytes directly: neither builds a `TransitValue` tree.

## Layout

```
Sources/Transit/
  TransitValue.swift       the value enum: equality, accessors, literals
  Names.swift              Keyword (interned), Symbol, EDN name validation
  Types.swift              BigInt, BigDecimal, TransitURI, Link, TaggedValue
  Writer.swift             TransitWriter and the write flow (Marshaler)
  Emitters.swift           JSON and MessagePack output, double formatting
  Reader.swift             TransitReader and the read flow (tags, handlers)
  JSONParser.swift         streaming JSON parser
  MessagePackParser.swift  streaming MessagePack parser
  Builders.swift           what the parsers build: TransitValue trees or token tapes
  Cache.swift              cache codes, read and write caches
  TransitDate.swift        millisecond and RFC 3339 date conversion
  Convertible.swift        TransitValueConvertible / TransitValueDecodable
  Transit.docc             documentation catalog and articles
  Codable.swift            TransitEncoder / TransitDecoder, tree encoder
  StreamingEncoder.swift   TransitEncoder.encode writing straight to bytes
  Decoding.swift           TransitDecoder.decode reading from a token tape
Sources/transit-roundtrip  stdin→stdout roundtrip tool for bin/verify
Fuzz/                      libFuzzer target for bin/fuzz, and past findings
Tests/Exemplars            copy of transit-format's examples/0.8
```

## Changes

See [CHANGELOG.md](CHANGELOG.md).

## License

MIT; see [LICENSE](LICENSE).

The test files in `Tests/Exemplars` are copied from
[transit-format](https://github.com/cognitect/transit-format), © 2014
Cognitect Inc, and are licensed under
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); see
[Tests/Exemplars/LICENSE](Tests/Exemplars/LICENSE).
