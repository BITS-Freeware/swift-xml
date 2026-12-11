// Codable.swift
// swift-xml
//
// `XMLEncoder` and `XMLDecoder` (roadmap M6): Codable structs over the
// document tree. A struct's properties map to child elements by default;
// arrays map to repeated child elements; optionals are omitted when nil.
// Errors carry the element path where the failure occurred.
//
// The mapping is element-oriented: every property is a child element whose
// name is the property name, and a scalar property's element carries the
// scalar as its text. This keeps the encoding unambiguous and round-trips
// through the tree. The tree is built with a reference-semantics builder so
// the Codable containers can mutate it through Swift's value-type Encoder
// protocol.

import Foundation

/// An error encoding or decoding an XML document, with the element path
/// where the failure occurred.
public struct XMLCodingError: Error, CustomStringConvertible {
    /// The path of element names from the root to where the failure occurred.
    public let path: [String]
    /// A human-readable description.
    public let message: String

    public init(path: [String], message: String) {
        self.path = path
        self.message = message
    }

    public var description: String {
        let where_ = path.isEmpty ? "" : " at <" + path.joined(separator: "/") + ">"
        return "XMLCodingError\(where_): \(message)"
    }
}

/// Encode a Codable value to an XML element string.
public struct XMLEncoder {
    /// The root element name. Default `"root"`.
    public let rootName: String

    public init(rootName: String = "root") {
        self.rootName = rootName
    }

    /// Encode a value to an XML element string.
    public func encode<T: Encodable>(_ value: T) throws -> String {
        let builder = _TreeBuilder(rootName: rootName)
        builder.push(rootName)
        try value.encode(to: _Container(builder: builder, path: []))
        let node = builder.pop()
        return Serializer.serialize(Document(prolog: [], root: node),
                                    options: SerializeOptions(xmlDeclaration: false))
    }
}

/// Builds the root element tree. A class so the Codable containers (value
/// types) can mutate it through a reference.
final class _TreeBuilder {
    let rootName: String
    private var stack: [(name: String, children: [TreeNode])] = []

    init(rootName: String) {
        self.rootName = rootName
    }

    func append(_ node: TreeNode) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1].children.append(node)
    }

    func push(_ name: String) {
        stack.append((name: name, children: []))
    }

    /// Close the innermost container and return it as a node, attached to
    /// its parent. Popping the last container returns the root.
    @discardableResult
    func pop() -> TreeNode {
        let done = stack.removeLast()
        let node = TreeNode.element(name: done.name, attributes: [], children: done.children)
        if !stack.isEmpty {
            stack[stack.count - 1].children.append(node)
        }
        return node
    }
}

/// An `Encoder` over the tree builder.
struct _Container: Encoder {
    let builder: _TreeBuilder
    var codingPath: [CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    init(builder: _TreeBuilder, path: [CodingKey]) {
        self.builder = builder
        self.codingPath = path
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        KeyedEncodingContainer(_KeyedContainer(builder: builder, codingPath: codingPath))
    }

    func unkeyedContainer() -> UnkeyedEncodingContainer {
        _UnkeyedContainer(builder: builder, codingPath: codingPath)
    }

    func singleValueContainer() -> SingleValueEncodingContainer {
        _SingleContainer(builder: builder, codingPath: codingPath)
    }
}

/// A keyed container: each key becomes a child element.
struct _KeyedContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let builder: _TreeBuilder
    var codingPath: [CodingKey]

    func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        builder.push(key.stringValue)
        defer { builder.pop() }
        try value.encode(to: _Container(builder: builder, path: codingPath + [key]))
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
        fatalError("nested containers are not supported")
    }
    func nestedUnkeyedContainer(forKey key: Key) -> UnkeyedEncodingContainer {
        fatalError("nested unkeyed containers are not supported")
    }
    func encodeNil(forKey key: Key) throws {
        // An optional nil: omit the child element.
    }
    func superEncoder() -> Encoder { fatalError("superEncoder not supported") }
    func superEncoder(forKey key: Key) -> Encoder { fatalError("superEncoder not supported") }
}

/// An unkeyed container: arrays become repeated `item` elements.
struct _UnkeyedContainer: UnkeyedEncodingContainer {
    let builder: _TreeBuilder
    var codingPath: [CodingKey]
    var count: Int = 0

    mutating func encode<T: Encodable>(_ value: T) throws {
        count += 1
        builder.push("item")
        defer { builder.pop() }
        try value.encode(to: _Container(builder: builder, path: codingPath))
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        fatalError("nested containers are not supported")
    }
    mutating func nestedUnkeyedContainer() -> UnkeyedEncodingContainer {
        fatalError("nested unkeyed containers are not supported")
    }
    mutating func encodeNil() throws {
        // An optional nil: omit the item.
    }
    mutating func superEncoder() -> Encoder { fatalError("superEncoder not supported") }
}

/// A single-value container: a scalar becomes text content.
struct _SingleContainer: SingleValueEncodingContainer {
    let builder: _TreeBuilder
    var codingPath: [CodingKey]

    mutating func encode<T: Encodable>(_ value: T) throws {
        builder.append(.text(_scalarText(value)))
    }
    mutating func encodeNil() throws {
        // An optional nil: omit the value.
    }
}

/// Render a scalar as text.
func _scalarText<T>(_ value: T) -> String {
    if let s = value as? String { return s }
    if let i = value as? Int { return String(i) }
    if let d = value as? Double { return String(d) }
    if let b = value as? Bool { return b ? "true" : "false" }
    return String(describing: value)
}