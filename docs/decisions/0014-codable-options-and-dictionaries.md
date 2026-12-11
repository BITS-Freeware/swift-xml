# 0014: Codable options and dictionaries (M9 step 1)

## Context

Roadmap M6 promised `XMLEncoder` and `XMLDecoder` options — a per-key
node strategy (attribute versus child element), a text-content key,
`Date` and `Data` strategies, and `[String: T]` dictionaries — but the
shipped bridge had none of them: every property was a child element, and
`Date` and `Data` went through Foundation's own Codable (which uses
`timeIntervalSinceReferenceDate` for `Date` and hard-codes base64 for
`Data`). The M9 review (ROADMAP.md) lists the gap.

## Decision

- `XMLEncodeOptions` / `XMLDecodeOptions` carry `nodeStrategy` (a
  `[String: XMLNodeStrategy]` mapping a key to `.attribute` or
  `.element`), `textContentKey`, and the Date and Data strategies
  (`.secondsSince1970` default, `.millisecondsSince1970`, `.iso8601`,
  `.custom`). `XMLEncoder(rootName:options:)` and
  `XMLDecoder(options:)` take them; the defaults preserve the v0.1.0
  behaviour exactly.
- A `[String: T]` dictionary encodes as one child element per entry,
  the entry's key the element name; `dictionaryKeyOrder` chooses sorted
  (default, deterministic) or insertion order. Decoding collects the
  element's child elements as entries through a `_DictionaryDecodable`
  factory that recovers the value type from the metatype.
- `Date` and `Data` are rendered and parsed at the container level
  (`_scalarText`, `_decodeScalar`, and a `TreeNode.decode` intercept),
  not through Foundation's `Codable` conformance, because Foundation's
  implementations hard-code the reference-date epoch and base64 and a
  strategy set on the encoder cannot reach them from inside `T(from:)`.
- Dictionary entries are type-erased through the `Encodable`/`Decodable`
  existentials; the encoder calls `encode(to:)` on the existential
  directly (no generic parameter, so the call is allowed).

## Consequences

- The encoding of every v0.1.0 model is unchanged (the defaults
  reproduce the old mapping), so the existing Codable tests pass
  untouched.
- Attribute-mapped keys and the text-content key round-trip through the
  same options on both sides; a missing attribute or element throws
  `XMLCodingError` with the element path.
- Dictionary output is deterministic by default (sorted keys); the
  insertion order is available but not deterministic across runs.
- A dictionary value type that is not `Decodable` cannot be produced by
  the factory (the conformance is constrained on `Value: Decodable`).