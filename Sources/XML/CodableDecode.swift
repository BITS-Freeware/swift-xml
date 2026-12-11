// CodableDecode.swift
// swift-xml
//
// The decoding half of the Codable bridge (roadmap M6, options in M9).
// `XMLDecoder` parses a document, builds the tree, and decodes the root
// element into a Codable type. A struct's properties come from child
// elements named after the properties, or from attributes when the
// `nodeStrategy` option says so, or from the element's text when the
// `textContentKey` option says so; an array comes from repeated `item`
// child elements; a `[String: T]` dictionary comes from the element's
// child elements, one per entry (the element name is the key). `Date` and
// `Data` go through the configured strategies.

import Foundation

/// Decode a Codable value from an XML document.
public struct XMLDecoder {
    /// The decoding options: node strategies, the text-content key, and the
    /// Date and Data strategies.
    public let options: XMLDecodeOptions

    public init(options: XMLDecodeOptions = XMLDecodeOptions()) {
        self.options = options
    }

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
        return try doc.root.decode(as: type, options: options)
    }
}

/// A factory for decoding a `[String: Value]` dictionary from the element
/// tree: each entry is one child element of the dictionary's element, the
/// element's name the key and its content the value.
protocol _DictionaryDecodable {
    static func _xmlMake(fromEntries entries: [(key: String, value: TreeNode)],
                         options: XMLDecodeOptions) throws -> Self
}

extension Dictionary: _DictionaryDecodable where Key == String, Value: Decodable {
    static func _xmlMake(fromEntries entries: [(key: String, value: TreeNode)],
                         options: XMLDecodeOptions) throws -> [String: Value] {
        var out = [String: Value]()
        for (key, node) in entries {
            out[key] = try node.decode(as: Value.self, options: options)
        }
        return out
    }
}

extension TreeNode {
    /// Decode this node into `T`. `Date` and `Data` are decoded from the
    /// node's text through the configured strategies before Foundation's
    /// own (epoch-differing) implementations get a chance: Foundation's
    /// `Date` Codable uses `timeIntervalSinceReferenceDate`, and its `Data`
    /// Codable hard-codes base64, neither of which the strategies can
    /// reach from inside `T(from:)`.
    func decode<T: Decodable>(as type: T.Type, options: XMLDecodeOptions = XMLDecodeOptions()) throws -> T {
        if type == Date.self {
            let text = textContent.trimmingCharacters(in: .whitespaces)
            if let date = _decodeDate(text, strategy: options.dateDecodingStrategy),
               let d = date as? T {
                return d
            }
            throw XMLCodingError(path: [name ?? ""], message: "cannot decode Date from \"\(textContent)\"")
        }
        if type == Data.self {
            let text = textContent.trimmingCharacters(in: .whitespaces)
            if let data = _decodeData(text, strategy: options.dataDecodingStrategy),
               let d = data as? T {
                return d
            }
            throw XMLCodingError(path: [name ?? ""], message: "cannot decode Data from \"\(textContent)\"")
        }
        let container = _XMLDecodingContainer(node: self, options: options)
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
    let options: XMLDecodeOptions
    var codingPath: [CodingKey] = []
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        KeyedDecodingContainer(_XMLKeyedDecodingContainer<Key>(node: node, options: options))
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
        _XMLSingleValueDecodingContainer(node: node, text: node.textContent, options: options)
    }
}

/// A keyed decoding container: each key is looked up among child elements
/// or attributes, according to the options.
struct _XMLKeyedDecodingContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let node: TreeNode
    let options: XMLDecodeOptions
    var codingPath: [CodingKey] = []

    private var childrenByName: [String: [TreeNode]] { node.childrenByName }
    private var elementName: String { node.name ?? "" }

    private var attributes: [String: String] {
        guard case .element(_, let attrs, _) = node else { return [:] }
        var out: [String: String] = [:]
        for a in attrs { out[a.name] = a.value }
        return out
    }

    var allKeys: [Key] {
        var names = Set(childrenByName.keys)
        for (name, strategy) in options.nodeStrategy where strategy == .attribute {
            names.insert(name)
        }
        if let tck = options.textContentKey { names.insert(tck) }
        return names.compactMap { Key(stringValue: $0) }
    }

    func contains(_ key: Key) -> Bool {
        if let strategy = options.nodeStrategy[key.stringValue], strategy == .attribute {
            return attributes[key.stringValue] != nil
        }
        if options.textContentKey == key.stringValue {
            return true
        }
        return childrenByName[key.stringValue] != nil
    }

    func decodeNil(forKey key: Key) throws -> Bool {
        // There is no nil marker in the element-oriented mapping; an
        // element is either present or missing.
        !contains(key)
    }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        // An attribute-mapped key: the value comes from the element's
        // attributes.
        if let strategy = options.nodeStrategy[key.stringValue], strategy == .attribute {
            guard let text = attributes[key.stringValue] else {
                throw XMLCodingError(path: [elementName, key.stringValue],
                                     message: "missing attribute \(key.stringValue)")
            }
            return try _decodeScalar(type, from: text, path: [elementName, key.stringValue],
                                     options: options)
        }
        // The text-content key: the value comes from the element's text.
        if options.textContentKey == key.stringValue {
            return try _decodeScalar(type, from: node.textContent,
                                     path: [elementName, key.stringValue], options: options)
        }
        // A dictionary: the element's child elements are the entries, each
        // child's name the key and its content the value.
        if let factory = type as? any _DictionaryDecodable.Type {
            guard let children = childrenByName[key.stringValue], let first = children.first else {
                throw XMLCodingError(path: [elementName, key.stringValue],
                                     message: "missing element <\(key.stringValue)>")
            }
            var entries: [(String, TreeNode)] = []
            for entryKey in first.childrenByName.keys.sorted() {
                if let group = first.childrenByName[entryKey], let v = group.first {
                    entries.append((entryKey, v))
                }
            }
            guard let result = try factory._xmlMake(fromEntries: entries, options: options) as? T else {
                throw XMLCodingError(path: [elementName, key.stringValue],
                                     message: "cannot build \(type) from the element's children")
            }
            return result
        }
        guard let children = childrenByName[key.stringValue], let first = children.first else {
            throw XMLCodingError(path: [elementName, key.stringValue],
                                 message: "missing element <\(key.stringValue)>")
        }
        return try first.decode(as: type, options: options)
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard contains(key) else { return nil }
        return try decode(type, forKey: key)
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

/// Decode a scalar from text, honouring the Date and Data strategies.
func _decodeScalar<T: Decodable>(_ type: T.Type, from text: String,
                                 path: [String],
                                 options: XMLDecodeOptions = XMLDecodeOptions()) throws -> T {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    if type == String.self, let s = trimmed as? T { return s }
    if type == Int.self, let i = Int(trimmed) as? T { return i }
    if type == Double.self, let d = Double(trimmed) as? T { return d }
    if type == UInt8.self, let u = UInt8(trimmed) as? T { return u }
    if type == Bool.self {
        if trimmed == "true", let b = true as? T { return b }
        if trimmed == "false", let b = false as? T { return b }
    }
    if type == Date.self {
        if let date = _decodeDate(trimmed, strategy: options.dateDecodingStrategy),
           let d = date as? T {
            return d
        }
        throw XMLCodingError(path: path, message: "cannot decode Date from \"\(text)\"")
    }
    if type == Data.self {
        if let data = _decodeData(trimmed, strategy: options.dataDecodingStrategy),
           let d = data as? T {
            return d
        }
        throw XMLCodingError(path: path, message: "cannot decode Data from \"\(text)\"")
    }
    throw XMLCodingError(path: path, message: "cannot decode \(type) from text \"\(text)\"")
}

/// A single-value decoding container over an element's text.
struct _XMLSingleValueDecodingContainer: SingleValueDecodingContainer {
    let node: TreeNode
    let text: String
    let options: XMLDecodeOptions
    var codingPath: [CodingKey] = []

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try _decodeScalar(type, from: text, path: codingPath.map { $0.stringValue },
                          options: options)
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