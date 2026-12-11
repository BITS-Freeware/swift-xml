// CodableDecode.swift
// swift-xml
//
// The decoding half of the Codable bridge (roadmap M6). `XMLDecoder` parses
// a document, builds the tree, and decodes the root element into a
// Codable type. A struct's properties come from child elements named after
// the properties; a scalar comes from an element's text; an array comes
// from repeated `item` child elements.

import Foundation

/// Decode a Codable value from an XML document.
public struct XMLDecoder {
    public init() {}

    /// Decode a value from an XML document string.
    public func decode<T: Decodable>(_ type: T.Type, from xml: String) throws -> T {
        let events: [XMLEvent]
        do {
            let p = try XMLParser(bytes: Array(xml.utf8))
            var ev: [XMLEvent] = []
            while let e = try p.next() { ev.append(e) }
            events = ev
        } catch {
            throw XMLCodingError(path: [], message: "parse failed: \(error)")
        }
        let doc = Document(events: events)
        guard case .element = doc.root else {
            throw XMLCodingError(path: [], message: "document has no root element")
        }
        return try doc.root.decode(as: type)
    }
}

extension TreeNode {
    /// Decode this node into `T`.
    func decode<T: Decodable>(as type: T.Type) throws -> T {
        let container = _XMLDecodingContainer(node: self)
        return try T(from: container)
    }

    /// The element's children grouped by name, in document order.
    var childrenByName: [String: [TreeNode]] {
        guard case .element(_, _, let children) = self else { return [:] }
        var out: [String: [TreeNode]] = [:]
        for child in children {
            if case .element(let name, _, _) = child {
                out[name, default: []].append(child)
            }
        }
        return out
    }

    /// An element's text content (concatenation of its text children).
    var textContent: String {
        guard case .element(_, _, let children) = self else { return "" }
        var out = ""
        for child in children {
            if case .text(let t) = child { out += t }
        }
        return out
    }
}

/// A decoding container over a tree node.
struct _XMLDecodingContainer: Decoder {
    let node: TreeNode
    var codingPath: [CodingKey] = []
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        KeyedDecodingContainer(_XMLKeyedDecodingContainer<Key>(node: node))
    }

    func unkeyedContainer() throws -> UnkeyedDecodingContainer {
        // An array: its items are the repeated `item` children of this
        // element (the shape the encoder writes).
        var items: [TreeNode] = []
        for (_, group) in node.childrenByName.sorted(by: { $0.key < $1.key }) {
            items = group
        }
        return _XMLUnkeyedDecodingContainer(children: items)
    }

    func singleValueContainer() throws -> SingleValueDecodingContainer {
        _XMLSingleValueDecodingContainer(node: node, text: node.textContent)
    }
}

/// A keyed decoding container: each key is looked up among child elements.
struct _XMLKeyedDecodingContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let node: TreeNode
    var codingPath: [CodingKey] = []

    private var childrenByName: [String: [TreeNode]] { node.childrenByName }
    private var elementName: String { node.name ?? "" }

    var allKeys: [Key] {
        childrenByName.keys.compactMap { Key(stringValue: $0) }
    }

    func contains(_ key: Key) -> Bool {
        childrenByName[key.stringValue] != nil
    }

    func decodeNil(forKey key: Key) throws -> Bool {
        // There is no nil marker in the element-oriented mapping; an
        // element is either present or missing.
        childrenByName[key.stringValue] == nil
    }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        guard let children = childrenByName[key.stringValue], let first = children.first else {
            throw XMLCodingError(path: [elementName, key.stringValue],
                                 message: "missing element <\(key.stringValue)>")
        }
        return try first.decode(as: type)
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let children = childrenByName[key.stringValue], let first = children.first else {
            return nil
        }
        return try first.decode(as: type)
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> {
        throw XMLCodingError(path: codingPath.map { $0.stringValue },
                             message: "nested containers are not supported")
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> UnkeyedDecodingContainer {
        // Arrays: the repeated `item` children of the element named `key`.
        guard let children = childrenByName[key.stringValue], let first = children.first else {
            throw XMLCodingError(path: [elementName, key.stringValue],
                                 message: "missing element <\(key.stringValue)>")
        }
        return _XMLUnkeyedDecodingContainer(children: first.childrenByName["item"] ?? [])
    }

    func superDecoder() throws -> Decoder {
        throw XMLCodingError(path: codingPath.map { $0.stringValue }, message: "superDecoder not supported")
    }

    func superDecoder(forKey key: Key) throws -> Decoder {
        throw XMLCodingError(path: codingPath.map { $0.stringValue }, message: "superDecoder not supported")
    }
}

/// A single-value decoding container over an element's text.
struct _XMLSingleValueDecodingContainer: SingleValueDecodingContainer {
    let node: TreeNode
    let text: String
    var codingPath: [CodingKey] = []

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if type == String.self, let s = text as? T { return s }
        if type == Int.self, let i = Int(text.trimmingCharacters(in: .whitespaces)) as? T { return i }
        if type == Double.self, let d = Double(text.trimmingCharacters(in: .whitespaces)) as? T { return d }
        if type == UInt8.self, let u = UInt8(text.trimmingCharacters(in: .whitespaces)) as? T { return u }
        if type == Bool.self {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed == "true", let b = true as? T { return b }
            if trimmed == "false", let b = false as? T { return b }
        }
        throw XMLCodingError(path: codingPath.map { $0.stringValue },
                             message: "cannot decode \(type) from text \"\(text)\"")
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type) throws -> T? {
        try decode(type)
    }

    func decodeNil() -> Bool {
        text.isEmpty
    }
}

/// Decodes arrays of repeated `item` elements.
struct _XMLUnkeyedDecodingContainer: UnkeyedDecodingContainer {
    let children: [TreeNode]
    var index = 0
    var codingPath: [CodingKey] = []

    var count: Int? { children.count }
    var isAtEnd: Bool { index >= children.count }
    var currentIndex: Int { index }

    mutating func decodeNil() throws -> Bool {
        false
    }

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        guard !isAtEnd else {
            throw XMLCodingError(path: codingPath.map { $0.stringValue },
                                 message: "unkeyed container is at end")
        }
        defer { index += 1 }
        return try children[index].decode(as: type)
    }

    mutating func decodeIfPresent<T: Decodable>(_ type: T.Type) throws -> T? {
        try decode(type)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws -> KeyedDecodingContainer<NestedKey> {
        throw XMLCodingError(path: codingPath.map { $0.stringValue },
                             message: "nested containers are not supported")
    }

    mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer {
        throw XMLCodingError(path: codingPath.map { $0.stringValue },
                             message: "nested unkeyed containers are not supported")
    }

    mutating func superDecoder() throws -> Decoder {
        throw XMLCodingError(path: codingPath.map { $0.stringValue },
                             message: "superDecoder not supported")
    }
}