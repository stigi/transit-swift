# Changelog

## 0.2.0

Faster Codable coders, Swift 6 support, documentation and fuzzing.

### Breaking changes

- `TransitEncoder.userInfo` and `TransitDecoder.userInfo` are now
  `[CodingUserInfoKey: any Sendable]`, as in Foundation's recent coders, so
  that the coders can be `Sendable`. Values that aren't `Sendable` no longer
  compile.
- `TransitEncoder.encode(_:)` writes properties in the order `encode(to:)`
  encodes them, so the same value always produces the same bytes. Before,
  the order was a dictionary's and varied between runs. Readers aren't
  affected; only code that compares encoded bytes is.
- `TransitFormat.jsonVerbose.rawValue` is `"json-verbose"`, the name the
  specification uses, instead of `"jsonVerbose"`.
- The package no longer offers the `transit-roundtrip` executable as a
  product. It only served `bin/verify`.
- Tagged values whose tag is a tilde, caret, backtick or `#`, or more than
  one Unicode scalar, are written as `["~#tag", rep]` instead of `"~Xrep"`,
  which read back as something else.

### Migration

- If you put values in `userInfo` that aren't `Sendable`, wrap them in a
  `Sendable` type, or mark a class `@unchecked Sendable` if you make it safe
  yourself.
- If you parse `TransitFormat` from a string, accept `"json-verbose"`.

### Added

- Swift 6 language mode: every public type is `Sendable`, so readers,
  writers and coders can be shared as globals and across tasks.
- `TransitDecoder.maxDepth`, 256 by default: decoding recursive types takes
  more stack than reading, and this keeps hostile input from overflowing a
  512 KB Dispatch thread.
- `TransitReader` and `TransitWriter` options are `var`, like the coders'.
- A DocC catalog with articles on getting started, Codable and extension
  types, and a `.spi.yml` for the Swift Package Index.
- `bin/fuzz`, a libFuzzer target for the readers and the decoder.
- CI builds for iOS, tvOS, watchOS (including 32-bit arm64_32) and visionOS,
  runs the tests on the iOS simulator, builds the documentation and fuzzes.

### Performance

Thousand records per second on 5,000 typical records (Apple Silicon):

| Coder | 0.1.0 encode | 0.2.0 encode | 0.1.0 decode | 0.2.0 decode |
|---|---|---|---|---|
| JSON | 308 | 418 | 283 | 665 |
| MessagePack | 344 | 494 | 352 | 654 |
| Foundation's `JSONEncoder`/`JSONDecoder` | | 374 | | 403 |

- `TransitEncoder` writes bytes as `encode(to:)` runs, without building a
  `TransitValue` tree.
- `TransitDecoder` parses onto a flat tape of tokens and decodes from it in
  place, also without a tree.
- Keywords no longer use weak references, which made each retain and release
  slow. This also speeds up `TransitReader` on JSON-Verbose, by 20 to 30%.

### Fixed

- Reading a `~t` date with a very long year crashed. Found by fuzzing.
- Writing or describing a date beyond about 292 million years crashed; such
  dates are now clamped.
- On 32-bit watchOS, MessagePack lengths of 2^31 or more crashed the reader
  instead of throwing.
- Release notes no longer include the tag's signature.

## 0.1.0

First release of a Swift implementation of Transit 0.8.

- Reads and writes JSON, JSON-Verbose and MessagePack, including the
  read/write cache, cmap and every scalar and tagged type in the spec.
- Codable bridge: `TransitEncoder` and `TransitDecoder`, with keyword,
  kebab-case keyword, string and custom key strategies.
- Interned keywords, optional EDN name validation, and a native `Ratio` type
  compatible with Clojure's ratios.
- Supports iOS 13, macOS 10.15, tvOS 13, watchOS 6 and Linux; Swift 5.9 or
  later.
- Passes transit-format's verifier (exemplars, corner cases and generated
  forms) in all three encodings.
