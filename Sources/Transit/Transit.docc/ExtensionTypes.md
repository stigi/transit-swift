# Extension Types

Write and read types of your own.

## Overview

Transit marks values of other types with a tag: `["~#point",[1,2]]` is a
`point` whose representation is `[1,2]`. Without a handler for the tag, the
reader returns it as ``TransitValue/tagged(_:)``, and writing it back
produces the same Transit.

To write your own types, conform them to ``TransitValueConvertible``. To
read them back, conform them to ``TransitValueDecodable``:

```swift
struct Point: TransitValueConvertible, TransitValueDecodable {
    var x, y: Int64

    var transitValue: TransitValue {
        .tagged(TaggedValue(tag: "point", rep: [.int(x), .int(y)]))
    }

    init(transitValue v: TransitValue) throws {
        guard let t = v.taggedValue, t.tag == "point",
              let x = t.rep[0]?.int64Value, let y = t.rep[1]?.int64Value
        else { throw TransitError.conversionFailed("not a point: \(v)") }
        self.x = x
        self.y = y
    }
}

try TransitWriter().write([Point(x: 1, y: 2)])     // [["~#point",[1,2]]]
try TransitReader().read([Point].self, from: data)
```

Or convert while reading, with a ``TransitReadHandler`` per tag:

```swift
let reader = TransitReader(handlers: ["point": { rep in
    .tagged(TaggedValue(tag: "point", rep: rep))
}])
```

A tag of one Unicode scalar with a string representation is written in
string form, `"~Xrep"`, unless the tag is a tilde, caret, backtick or `#`,
which would read back as something else. Any other tag is written as
`["~#tag", rep]`.
