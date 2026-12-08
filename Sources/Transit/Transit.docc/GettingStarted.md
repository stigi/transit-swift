# Getting Started

Write and read ``TransitValue``s.

## Overview

A ``TransitValue`` can be written as a literal. Keys of a map can be any
value; Clojure code usually uses keywords:

```swift
import Transit

let todo: TransitValue = [
    .keyword("todo/title"): "Buy milk",
    .keyword("todo/done"): false,
    .keyword("todo/tags"): .set([.keyword("errand")]),
    .keyword("todo/due"): .date(Date()),
]
let data = try TransitWriter(format: .json).write(todo)
// ["^ ","~:todo/title","Buy milk","~:todo/done",false,...]
```

Read it back with a ``TransitReader`` and look inside with the accessors:

```swift
let value = try TransitReader(format: .json).read(data)
value[keyword: "todo/title"]?.stringValue   // "Buy milk"
value[keyword: "todo/tags"]?.setValue       // [:errand]
```

### Choosing an encoding

``TransitFormat/json`` is the usual choice on the wire. It caches repeated
keys and keywords, so it is compact, and any JSON parser can read it.
``TransitFormat/msgpack`` is smaller and faster still.
``TransitFormat/jsonVerbose`` writes maps as JSON objects and dates as
strings, for people to read. A reader for ``TransitFormat/json`` also reads
JSON-Verbose.

Send ``TransitFormat/mimeType`` in the `Accept` and `Content-Type` headers
of HTTP requests.

### Values without a fixed shape

Integers that don't fit in `Int64` are read as ``TransitValue/bigInt(_:)``.
Values with a tag no handler knows arrive as ``TransitValue/tagged(_:)``,
and writing them produces the same Transit again, so data you don't model
survives a roundtrip.

### Streams

``TransitWriter/writeAll(_:)`` and ``TransitReader/readAll(_:)`` handle a
series of top-level values. ``TransitReader/readPrefix(_:)`` decodes the
first value in a buffer and reports how many bytes it used. If the buffer
holds only part of a value, it throws ``TransitError/unexpectedEndOfInput``:
append the next bytes from the network and try again.

### Untrusted input

Malformed input throws a ``TransitError``; it never crashes the reader.
Nesting is limited to ``TransitReader/maxDepth`` levels (512 by default)
and ``TransitDecoder/maxDepth`` levels (256), which keeps the recursion
within the 512 KB stack of a Dispatch thread in optimized builds. Sizes
declared in MessagePack headers are checked against the input before
memory is reserved. Set ``TransitReader/validatesNames`` to reject keywords and
symbols that break the EDN rules.
