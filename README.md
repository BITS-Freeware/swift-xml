# swift-xml

XML for Swift that behaves the same everywhere: a pure-Swift, streaming XML 1.0 and Namespaces parser held to the W3C XML Conformance Test Suite, with a lightweight document tree, a serializer, XPath-style queries, and `Codable` support. No dependencies. Works on macOS, iOS, and Linux.

Status: v0.2.1. See `ROADMAP.md`, `STATUS.md`, and `CHANGELOG.md`. License: MIT.

## Install

Add the package to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/BITS-Freeware/swift-xml.git", from: "0.2.1"),
],
targets: [
    .target(name: "MyTarget", dependencies: [
        .product(name: "XML", package: "swift-xml"),
    ]),
]
```

The package requires Swift 5.10 or later.

## Pull API

Ask for the next event until the document is complete. Throws on the first
error.

```swift
import XML

let xml = "<greeting>hello</greeting>"
let parser = try XMLParser(bytes: Array(xml.utf8))
while let event = try parser.next() {
    switch event {
    case .elementStart(let name, let attributes):
        print("start", name, attributes)
    case .text(let text):
        print("text", text)
    case .elementEnd(let name):
        print("end", name)
    default:
        break
    }
}
```

## Push API

Feed every event to a handler until the document is complete.

```swift
try XMLParser(bytes: Array(xml.utf8)).parse { event in
    // handle event
}
```

## Streaming (incremental) input

The parser reads bytes in chunks through a shared, refillable window, so
memory follows the input consumed, not the document size. Feed chunks as they
arrive; `next()` returns `nil` while the parser is paused waiting for more
input, and `isPaused` tells that apart from the end of the document.

```swift
let parser = XMLStreamParser()
parser.feed(chunk1)          // any byte boundaries, including mid-token
parser.feed(chunk2)
parser.finish()              // no more input
while let event = try parser.next() {
    // handle event; next() returns nil while paused — feed more and retry
}
```

`ByteSource` implementations read from an in-memory array, a `Data`, or a
file in 64 KiB chunks (`FileByteSource`); `XMLParser(source:config:)` parses
any of them. A chunk boundary can split a token, a character reference, or a
multi-byte character; the parser pauses and resumes exactly where it stopped.

## Tree

Build a value-typed document tree from the event stream.

```swift
let events = try XMLParser(bytes: Array(xml.utf8)).events()
let doc = Document(events: events)
let items = doc.query([.child("item")])
```

`TreeNode` is an `indirect enum` with `.element(name:attributes:children:)`,
`.text(String)`, `.comment(String)`, and `.processingInstruction(target:text:)`.
`Document.query` applies `QueryStep`s (`child`, `descendant`, `attribute`,
`textEquals`, `nameEquals`) left to right.

## Serializer

Serialize a tree back to XML. `SerializeOptions` controls the XML
declaration, indentation, empty-element style, and canonical output.

```swift
let out = Serializer.serialize(doc, options: SerializeOptions(canonical: true))
```

## Codable

Encode and decode structs, enums, optionals, arrays, `[String: T]`
dictionaries, `Date`, and `Data`. Options map a key to an attribute or a
child element, choose a text-content key, and pick Date and Data strategies.

```swift
struct Person: Codable { var name: String; var age: Int }

let xml = try XMLEncoder(rootName: "person").encode(Person(name: "alice", age: 30))
let back = try XMLDecoder().decode(Person.self, from: xml)

// Attributes, a text-content key, a dictionary, and Date/Data strategies:
let enc = XMLEncodeOptions(nodeStrategy: ["id": .attribute],
                           dateEncodingStrategy: .iso8601)
let xml2 = try XMLEncoder(rootName: "person", options: enc).encode(record)
```

A struct's properties map to child elements named after the properties; an
array maps to repeated `item` elements; a `[String: T]` dictionary maps to one
child element per entry (keys sorted by default, so output is deterministic);
errors carry the element path where the failure occurred.

## Safety by default

External entities and external DTD subsets are never fetched unless you
supply an `externalEntityResolver`. Limits on nesting depth, attribute
count, name length, entity expansion size and count, and total size are
configurable through `XMLParserConfig`, so a billion-laughs document fails
fast.

## Memory

The pull and push APIs take the whole document as one buffer. The streaming
API (`XMLStreamParser`, `XMLParser(source:)`) reads in chunks and keeps a
bounded live window — about one chunk's worth of decoded scalars plus the
unconsumed prefix — independent of document size. For a 50 MB document the
chunked pull/push paths use roughly 8x less memory than the whole-buffer path
(see `docs/PERF.md`); the process's resident set also reflects allocator
churn from the per-chunk decode allocations, which the platform does not
return promptly.

## Performance

`swift run -c release XMLBench` parses a generated 50 MB document with the
pull, push, stream, and tree APIs, each in a fresh child process, and records
times and memory. See `docs/PERF.md` for the numbers.