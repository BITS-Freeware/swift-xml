# Changelog

## v0.1.0

The first release: a pure-Swift, streaming XML 1.0 and Namespaces parser
held to the W3C XML Conformance Test Suite (2001 cases, all passing), with:

- A pull parser (`XMLParser.next()`), a push parser (`XMLParser.parse(_:)`),
  and a value-typed document tree (`Document`, `TreeNode`).
- Namespace well-formedness enforcement and resolution to (namespace URI,
  local name) on names and attributes.
- DTD support: internal and external subsets through one reader, element,
  attribute-list, entity, and notation declarations, content models (kept,
  not validated), default and fixed attribute values, and internal general
  and parameter entities with the expansion rules of §4.4 and §4.5.
- Entity replacement text parsed as content (not spliced raw), with the
  entity limits of the Fixed choices so a billion-laughs document fails fast.
- External entities through an opt-in resolver; the default configuration
  never fetches one.
- A serializer with options for indentation, the XML declaration,
  empty-element style, and canonical XML 1.0 output.
- `Codable` support (`XMLEncoder`, `XMLDecoder`): structs, enums,
  optionals, arrays, `Date` and `Data`, with errors carrying the element
  path.
- A benchmark (`XMLBench`) parsing a generated 50 MB document with the pull,
  push, and tree APIs; see `docs/PERF.md`.

No dependencies outside the Swift standard library and Foundation. Works on
macOS, iOS and Linux.