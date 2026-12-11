// XMLEvent.swift
// swift-xml
//
// The pull event model. A parser produces a sequence of these events.

/// A single attribute on an element start tag.
public struct XMLAttribute: Equatable {
    /// The attribute name (as written: `prefix:local` or `local`).
    public let name: String
    /// The attribute value (entities and character references resolved).
    public let value: String
    /// The namespace URI the attribute is in, resolved from its prefix and
    /// the in-scope declarations. Empty for an unprefixed attribute (an
    /// unprefixed attribute is in no namespace, even when a default
    /// namespace is in scope). `nil` when namespace processing does not
    /// apply.
    public let namespaceURI: String?
    /// The local part of the attribute name (after the colon, or the whole
    /// name when unprefixed). `nil` when namespace processing does not apply.
    public let localName: String?

    public init(name: String, value: String) {
        self.name = name
        self.value = value
        self.namespaceURI = nil
        self.localName = nil
    }

    public init(name: String, value: String, namespaceURI: String?, localName: String?) {
        self.name = name
        self.value = value
        self.namespaceURI = namespaceURI
        self.localName = localName
    }
}

/// A single event emitted by the pull parser.
public enum XMLEvent: Equatable {
    /// The document is about to begin.
    case documentStart
    /// The document has ended.
    case documentEnd

    /// A start tag. `name` is the element name (as written); `attributes`
    /// is the normalized attribute list in document order.
    case elementStart(name: String, attributes: [XMLAttribute])

    /// A start tag with its namespace resolved. `namespaceURI` is the URI
    /// the element name's prefix is bound to (empty for an unprefixed
    /// element in no namespace, or when a default namespace is in scope and
    /// the element is unprefixed); `localName` is the name after the colon.
    /// `nil` namespaceURI/localName when namespace processing does not apply.
    case elementStartResolved(name: String, namespaceURI: String?, localName: String?,
                              attributes: [XMLAttribute])
    /// An end tag.
    case elementEnd(name: String)

    /// Character data (text) between markup.
    case text(String)
    /// The contents of a CDATA section.
    case cdata(String)
    /// The contents of a comment (without the delimiters).
    case comment(String)
    /// A processing instruction. `target` is the PI target; `text` is the
    /// data between the target and `?>` (leading/trailing whitespace kept).
    case processingInstruction(target: String, text: String)

    /// A reference to a general entity by name (resolved in M3).
    case entityRef(name: String)
    /// A character reference (already resolved to a character).
    case charRef(UInt32)

    /// The start of a DOCTYPE declaration (M3).
    case doctypeStart(name: String)
    /// The end of a DOCTYPE declaration (M3).
    case doctypeEnd
}
