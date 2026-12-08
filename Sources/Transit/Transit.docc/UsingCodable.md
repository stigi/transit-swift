# Using Codable

Convert your own types to and from Transit.

## Overview

``TransitEncoder`` and ``TransitDecoder`` work with any `Codable` type. The
properties of a struct or class become the keys of a map:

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

### Keys

Properties become keyword keys by default (`:dueDate`).
``TransitEncoder/KeyEncodingStrategy/kebabCaseKeyword`` writes `:due-date`,
as Clojure code expects, and ``TransitEncoder/KeyEncodingStrategy/string``
writes strings. The decoder finds a property under a keyword or a string
key, so it reads data from either.

### Types

`Date`, `UUID`, `Data`, `URL`, `Decimal`, `Set`, and this package's own
types such as ``Keyword`` and ``Ratio`` are written as their Transit types,
not through their `Codable` form. A `Dictionary` becomes a map whose keys
keep their type: `[UUID: String]` has UUID keys.

The decoder is lenient where Clojure data calls for it: `String` accepts
keywords, so `enum Status: String, Codable` reads `:active`; arrays accept
lists and sets; integers accept big integers and doubles that fit exactly.

A property can be a ``TransitValue``, ``Link`` or ``TaggedValue``, so a type
can carry parts of the data it doesn't model.

### Performance

Both coders work on bytes directly. The encoder writes as `encode(to:)`
runs, so a struct always produces the same bytes, in the order its
properties are encoded. The decoder parses the input into a flat sequence
of tokens and decodes from it in place, without building ``TransitValue``s.

To decode with custom read handlers, read with a ``TransitReader`` and pass
the value to ``TransitDecoder/decode(_:from:)-(_,TransitValue)``.
