# ``Transit``

Read and write Transit, the data format of Clojure and ClojureScript
services, in JSON, JSON-Verbose and MessagePack.

## Overview

[Transit](https://github.com/cognitect/transit-format) carries the values
Clojure programs use: keywords, symbols, sets, lists, maps with any kind of
key, dates, UUIDs, big numbers and extension types of your own. This
package implements version 0.8 of the format and passes transit-format's
own verifier, the harness used to test the official implementations.

There are two ways to use it:

- ``TransitReader`` and ``TransitWriter`` work with ``TransitValue``, an
  enum with one case per Transit type. Use them when the data has no fixed
  shape, or to see every detail of it.
- ``TransitEncoder`` and ``TransitDecoder`` convert your `Codable` types,
  like Foundation's `JSONEncoder` and `JSONDecoder`. They work on bytes
  directly and are faster than Foundation's JSON coders.

```swift
struct Todo: Codable {
    var id: UUID
    var title: String
    var tags: Set<Keyword>
}

let data = try TransitEncoder(keyEncodingStrategy: .kebabCaseKeyword).encode(todo)
let todo = try TransitDecoder(keyDecodingStrategy: .kebabCase).decode(Todo.self, from: data)
```

Every public type is `Sendable`. Readers, writers and coders keep no state
between calls, so one instance can be shared across threads.

## Topics

### Essentials

- <doc:GettingStarted>
- ``TransitReader``
- ``TransitWriter``
- ``TransitFormat``
- ``TransitValue``

### Codable

- <doc:UsingCodable>
- ``TransitEncoder``
- ``TransitDecoder``

### Keywords and Symbols

- ``Keyword``
- ``Symbol``

### Extension Types

- <doc:ExtensionTypes>
- ``TransitValueConvertible``
- ``TransitValueDecodable``
- ``TaggedValue``
- ``TransitReadHandler``
- ``TransitDefaultReadHandler``

### Values

- ``BigInt``
- ``BigDecimal``
- ``Ratio``
- ``TransitURI``
- ``Link``
- ``TransitDate``

### Errors

- ``TransitError``
