# swift-xml

XML for Swift that behaves the same everywhere: a pure-Swift, streaming XML 1.0 and Namespaces parser held to the W3C XML Conformance Test Suite, with a lightweight document tree, a serializer, XPath-style queries, and `Codable` support. No dependencies. Works on macOS, iOS and Linux.

Status: early development. See `ROADMAP.md` and `STATUS.md`. License: MIT.

## Install

Add the package to your `Package.swift`:

```swift
 dependencies: [
     .package(url: "https://github.com/Zyniker13/Geist6", from: "0.1.0"),
 ]
// ... and in your target:
 .target(name: "YourTarget", dependencies: ["XML"])
```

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

Encode and decode structs, enums, optionals, arrays, `Date` and `Data`.

```swift
struct Person: Codable { var name: String; var age: Int }

let xml = try XMLEncoder(rootName: "person").encode(Person(name: "alice", age: 30))
let back = try XMLDecoder().decode(Person.self, from: xml)
```

A struct's properties map to child elements named after the properties; an
array maps to repeated `item` elements; errors carry the element path where
the failure occurred.

## Safety by default

External entities and external DTD subsets are never fetched unless you
supply an `externalEntityResolver`. Limits on nesting depth, attribute
count, name length, entity expansion size and count, and total size are
configurable through `XMLParserConfig`, so a billion-laughs document fails
fast.

## Performance

`swift run -c release XMLBench` parses a generated 50 MB document with the
pull, push, and tree APIs. See `docs/PERF.md` for the numbers.