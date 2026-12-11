// Codable.swift
// swift-xml
//
// `XMLEncoder` and `XMLDecoder` (roadmap M6, options in M9): Codable
// structs over the document tree. A struct's properties map to child
// elements by default; the `nodeStrategy` option maps a key to an
// attribute; `textContentKey` maps a key to the element's character data;
// arrays map to repeated child elements; `[String: T]` dictionaries map to
// one child element per entry (keys sorted by default, so output is
// deterministic); optionals are omitted when nil. `Date` and `Data` go
// through the configured strategies. Errors carry the element path where
// the failure occurred.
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
    /// The encoding options: node strategies, the text-content key, and the
    /// Date and Data strategies.
    public let options: XMLEncodeOptions

    public init(rootName: String = "root", options: XMLEncodeOptions = XMLEncodeOptions()) {
        self.rootName = rootName
        self.options = options
    }

    /// Encode a value to an XML element string.
    public func encode<T: Encodable>(_ value: T) throws -> String {
        let builder = _TreeBuilder(rootName: rootName)
        builder.push(rootName)
        let container = _EncoderContainer(builder: builder, options: options, path: [])
        try value.encode(to: container)
        let node = builder.pop()
        return Serializer.serialize(Document(prolog: [], root: node),
                                    options: SerializeOptions(xmlDeclaration: false))
    }
}

/// One frame of the tree being built.
struct _Frame {
    enum Kind {
        /// A mapped element: its children are the encoded value.
        case element
        /// The frame standing in for a dictionary's entries: its children
        /// are the `<key>` elements.
        case dictionary
        /// The frame standing in for an array's items: its children are the
        /// repeated `<item>` elements.
        case array
    }
    var name: String
    var attributes: [XMLAttribute] = []
    var children: [TreeNode] = []
    var kind: Kind = .element
}

/// Builds the root element tree. A class so the Codable containers can
/// mutate it through a reference.
final class _TreeBuilder {
    let rootName: String
    private var stack: [_Frame] = []

    init(rootName: String) {
        self.rootName = rootName
    }

    private var top: _Frame {
        get { stack[stack.count - 1] }
        set { stack[stack.count - 1] = newValue }
    }

    /// Append a child node to the frame currently being filled.
    func append(_ node: TreeNode) {
        guard !stack.isEmpty else { return }
        top.children.append(node)
    }

    /// Open a new frame with the given name.
    func push(_ name: String, kind: _Frame.Kind = .element) {
        stack.append(_Frame(name: name, kind: kind))
    }

    /// Close the innermost frame and attach it to its parent, returning it.
    /// Popping the last frame returns the root.
    @discardableResult
    func pop() -> TreeNode {
        let done = stack.removeLast()
        let node = TreeNode.element(name: done.name, attributes: done.attributes,
                                    children: done.children)
        if !stack.isEmpty {
            stack[stack.count - 1].children.append(node)
        }
        return node
    }

    /// Set an attribute on the frame currently being filled.
    func setAttribute(_ name: String, _ value: String) {
        top.attributes.append(XMLAttribute(name: name, value: value))
    }
}

/// An `Encoder` over the tree builder.
final class _EncoderContainer: Encoder {
    let builder: _TreeBuilder
    let options: XMLEncodeOptions
    var codingPath: [CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    init(builder: _TreeBuilder, options: XMLEncodeOptions, path: [CodingKey]) {
        self.builder = builder
        self.options = options
        self.codingPath = path
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        KeyedEncodingContainer(_KeyedContainer(container: self))
    }

    func unkeyedContainer() -> UnkeyedEncodingContainer {
        _UnkeyedContainer(container: self)
    }

    func singleValueContainer() -> SingleValueEncodingContainer {
        _SingleContainer(container: self)
    }
}

/// A keyed container: each key becomes a child element, an attribute, or
/// the element's text content, according to the options.
struct _KeyedContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let container: _EncoderContainer
    var codingPath: [CodingKey] { container.codingPath }

    private var builder: _TreeBuilder { container.builder }
    private var options: XMLEncodeOptions { container.options }

    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        // A dictionary: one child element per entry, keys in the configured
        // order. The property's element frame stands in for the dictionary,
        // so the entries become the property element's children.
        if let dict = value as? any _DictionaryEncoding {
            builder.push(key.stringValue, kind: .dictionary)
            defer { builder.pop() }
            let entries = dict.xmlEntries
            let ordered: [(String, Any)]
            switch options.dictionaryKeyOrder {
            case .sorted:
                ordered = entries.sorted { $0.0 < $1.0 }
            case .insertion:
                ordered = entries
            }
            for (entryKey, entryValue) in ordered {
                builder.push(entryKey)
                defer { builder.pop() }
                // The entry value is `Any`; call `encode(to:)` on it through
                // the `Encodable` existential (its requirement takes no
                // generic parameter, so the call is allowed). A value whose
                // dynamic type is not Encodable is rendered as text.
                if let encodable = entryValue as? any Encodable {
                    try encodable.encode(to: _EncoderContainer(builder: builder,
                                                               options: options,
                                                               path: codingPath + [key]))
                } else {
                    builder.append(.text(String(describing: entryValue)))
                }
            }
            return
        }
        // An attribute-mapped key: the value becomes an attribute on the
        // element being built.
        if options.nodeStrategy[key.stringValue] == .attribute {
            builder.setAttribute(key.stringValue, try _attributeText(value, options: options))
            return
        }
        // The text-content key: the value becomes the element's character
        // data rather than a child element.
        if options.textContentKey == key.stringValue {
            builder.append(.text(try _scalarText(value, options: options)))
            return
        }
        // Date and Data always go through the single-value container so the
        // configured strategy renders them, whether the key is a plain
        // property or a dictionary entry (a dictionary entry arrives here
        // with its dynamic type Date or Data).
        if value is Date || value is Data {
            builder.push(key.stringValue)
            defer { builder.pop() }
            var single = _SingleContainer(container: _EncoderContainer(builder: builder,
                                                                      options: options,
                                                                      path: codingPath + [key]))
            try single.encode(value)
            return
        }
        // Default: a child element named after the key.
        builder.push(key.stringValue)
        defer { builder.pop() }
        try value.encode(to: _EncoderContainer(builder: builder, options: options,
                                              path: codingPath + [key]))
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
        builder.push(key.stringValue)
        return KeyedEncodingContainer(_KeyedContainer<NestedKey>(
            container: _EncoderContainer(builder: builder, options: options,
                                         path: codingPath + [key])))
    }
    mutating func nestedUnkeyedContainer(forKey key: Key) -> UnkeyedEncodingContainer {
        builder.push(key.stringValue, kind: .array)
        return _UnkeyedContainer(container: _EncoderContainer(builder: builder,
                                                              options: options,
                                                              path: codingPath + [key]))
    }
    mutating func encodeNil(forKey key: Key) throws {
        // An optional nil: omit the child element.
    }
    mutating func superEncoder() -> Encoder { container }
    mutating func superEncoder(forKey key: Key) -> Encoder {
        builder.push(key.stringValue)
        return _EncoderContainer(builder: builder, options: options, path: codingPath + [key])
    }
}

/// An unkeyed container: arrays become repeated `item` elements.
struct _UnkeyedContainer: UnkeyedEncodingContainer {
    let container: _EncoderContainer
    var codingPath: [CodingKey] { container.codingPath }
    var count: Int = 0

    private var builder: _TreeBuilder { container.builder }

    mutating func encode<T: Encodable>(_ value: T) throws {
        count += 1
        builder.push("item")
        defer { builder.pop() }
        try value.encode(to: _EncoderContainer(builder: builder, options: container.options,
                                              path: codingPath))
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        builder.push("item")
        return KeyedEncodingContainer(_KeyedContainer<NestedKey>(
            container: _EncoderContainer(builder: builder, options: container.options,
                                         path: codingPath)))
    }
    mutating func nestedUnkeyedContainer() -> UnkeyedEncodingContainer {
        builder.push("item", kind: .array)
        return _UnkeyedContainer(container: _EncoderContainer(builder: builder,
                                                              options: container.options,
                                                              path: codingPath))
    }
    mutating func encodeNil() throws {
        // An optional nil: omit the item.
    }
    mutating func superEncoder() -> Encoder { container }
}

/// A single-value container: a scalar becomes text content.
struct _SingleContainer: SingleValueEncodingContainer {
    let container: _EncoderContainer
    var codingPath: [CodingKey] { container.codingPath }

    mutating func encode<T: Encodable>(_ value: T) throws {
        container.builder.append(.text(try _scalarText(value, options: container.options)))
    }
    mutating func encodeNil() throws {
        // An optional nil: omit the value.
    }
}

/// Render a scalar as text, honouring the Date and Data strategies.
func _scalarText<T>(_ value: T, options: XMLEncodeOptions = XMLEncodeOptions()) throws -> String {
    if let date = value as? Date {
        return _encodeDate(date, strategy: options.dateEncodingStrategy)
    }
    if let data = value as? Data {
        return _encodeData(data, strategy: options.dataEncodingStrategy)
    }
    if let s = value as? String { return s }
    if let i = value as? Int { return String(i) }
    if let d = value as? Double { return String(d) }
    if let b = value as? Bool { return b ? "true" : "false" }
    if let raw = value as? any RawRepresentable, let rawValue = raw.rawValue as? CustomStringConvertible {
        return rawValue.description
    }
    return String(describing: value)
}

/// Render a value as an attribute's text. A Date or Data attribute uses the
/// configured strategy.
func _attributeText<T>(_ value: T, options: XMLEncodeOptions = XMLEncodeOptions()) throws -> String {
    if let date = value as? Date {
        return _encodeDate(date, strategy: options.dateEncodingStrategy)
    }
    if let data = value as? Data {
        return _encodeData(data, strategy: options.dataEncodingStrategy)
    }
    return try _scalarText(value, options: options)
}

/// The entries of a `[String: Value]` dictionary, in the order the
/// dictionary holds them. The encoder applies the configured key order.
protocol _DictionaryEncoding {
    var xmlEntries: [(key: String, value: Any)] { get }
}

extension Dictionary: _DictionaryEncoding where Key == String {
    var xmlEntries: [(key: String, value: Any)] {
        map { ($0, $1 as Any) }
    }
}