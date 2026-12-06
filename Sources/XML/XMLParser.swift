// XMLParser.swift
// swift-xml
//
// The pull parser. It decodes the input, then produces a sequence of
// XMLEvent values on demand. It enforces the well-formedness constraints
// that do not require a DTD.

import Foundation

/// Configuration limits for the parser. Defaults are safe: they make
/// pathological documents (e.g. "billion laughs") fail fast.
public struct XMLParserConfig {
    /// Maximum element nesting depth.
    public var maxNestingDepth: Int
    /// Maximum number of attributes on a single element.
    public var maxAttributes: Int
    /// Maximum length of a single name (element or attribute).
    public var maxNameLength: Int
    /// Maximum total size of the decoded document, in scalars.
    public var maxDocumentSize: Int

    public init(
        maxNestingDepth: Int = 1000,
        maxAttributes: Int = 1000,
        maxNameLength: Int = 256,
        maxDocumentSize: Int = 100_000_000
    ) {
        self.maxNestingDepth = maxNestingDepth
        self.maxAttributes = maxAttributes
        self.maxNameLength = maxNameLength
        self.maxDocumentSize = maxDocumentSize
    }
}

/// The pull parser. Create one per document and call `next()` until it
/// returns `nil`.
public final class XMLParser {
    private var scanner: Scanner
    private let config: XMLParserConfig
    private var elementStack: [String] = []
    private var pending: [XMLEvent] = []
    private var phase: Phase = .prolog
    private var started = false
    private var trailingChecked = false

    private enum Phase {
        case prolog
        case body
        case done
    }

    /// Create a parser over raw document bytes.
    public init(bytes: [UInt8], config: XMLParserConfig = XMLParserConfig()) throws {
        let encoding = try Encoding.detectValidated(from: bytes)
        let doc = try encoding.decode(bytes)
        if doc.scalars.count > config.maxDocumentSize {
            throw XMLParserError(code: .limitExceeded, line: 1, column: 1,
                                  byteOffset: 0, message: "document exceeds maxDocumentSize")
        }
        self.scanner = Scanner(doc)
        self.config = config
    }

    /// Return the next event, or `nil` when the document is complete.
    public func next() throws -> XMLEvent? {
        if !pending.isEmpty { return pending.removeFirst() }
        if phase == .done {
            if !trailingChecked {
                trailingChecked = true
                try skipTrailing()
            }
            return nil
        }
        if !started {
            started = true
            try skipXMLDeclIfPresent()
        }
        switch phase {
        case .prolog: return try nextInProlog()
        case .body: return try nextInBody()
        case .done: return nil
        }
    }

    /// Push (callback) API: feed every event to `handler` until the
    /// document is complete. Throws on the first error.
    public func parse(_ handler: (XMLEvent) throws -> Void) throws {
        while let event = try next() {
            try handler(event)
        }
    }

    /// Parse the whole document and return the sequence of events.
    public func events() throws -> [XMLEvent] {
        var out: [XMLEvent] = []
        while let event = try next() {
            out.append(event)
        }
        return out
    }

    // MARK: - Prolog

    private func skipXMLDeclIfPresent() throws {
        // The XML declaration, if present, must start at byte 0 and its target
        // must be exactly `xml` followed by whitespace. A PI such as
        // `<?xml-stylesheet ...?>` has a non-whitespace char after `xml` and is
        // not a declaration.
        if scanner.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) {
            let after = scanner.peekAt(5)
            if after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D {
                try scanner.readXMLDecl()
            }
        }
    }

    private func nextInProlog() throws -> XMLEvent? {
        scanner.skipWhitespace()
        if scanner.atEnd {
            throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "no root element")
        }
        if scanner.peek() == 0x3C, scanner.peekAt(1) == 0x21 {
            if scanner.matches([0x3C, 0x21, 0x44, 0x4F, 0x43, 0x54, 0x59, 0x50, 0x45]) {
                // DOCTYPE: not supported until M3.
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "DOCTYPE not yet supported (M3)")
            }
            if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) {
                return try readComment()
            }
        }
        if scanner.peek() == 0x3C, scanner.peekAt(1) == 0x3F {
            // A `<?xml ...?>` that is not at byte 0 is not a declaration; the
            // target `xml` is reserved and such a PI is not well-formed.
            if scanner.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) {
                let after = scanner.peekAt(5)
                if after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D || after == 0x3F {
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset, message: "XML declaration not at start of document")
                }
            }
            return try readPI()
        }
        // The root element start tag.
        let tag = try readStartTag()
        if tag.selfClosing {
            phase = .done
            pending.append(.elementEnd(name: tag.name))
        } else {
            phase = .body
            elementStack.append(tag.name)
        }
        return .elementStart(name: tag.name, attributes: tag.attributes)
    }

    // MARK: - Body

    private func nextInBody() throws -> XMLEvent? {
        scanner.skipWhitespace()
        guard let c = scanner.peek() else {
            throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "unexpected end of document")
        }
        switch c {
        case 0x3C: // '<'
            if scanner.peekAt(1) == 0x2F { // '</'
                return try readEndTag()
            }
            if scanner.peekAt(1) == 0x21 {
                if scanner.matches([0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B]) {
                    return try readCDATA()
                }
                if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) {
                    return try readComment()
                }
            }
            if scanner.peekAt(1) == 0x3F { // '<?'
                return try readPI()
            }
            // Element start tag.
            let tag = try readStartTag()
            if tag.selfClosing {
                pending.append(.elementEnd(name: tag.name))
            } else {
                if elementStack.count >= config.maxNestingDepth {
                    throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset, message: "nesting depth exceeded")
                }
                elementStack.append(tag.name)
            }
            return .elementStart(name: tag.name, attributes: tag.attributes)
        case 0x3F: // '?' — not allowed in content
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "? not allowed in content")
        case 0x26: // '&'
            return try readEntityOrCharRef()
        default:
            return try readText()
        }
    }

    // MARK: - Tags

    private func readStartTag() throws -> (name: String, attributes: [XMLAttribute], selfClosing: Bool) {
        guard scanner.peek() == 0x3C else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected <")
        }
        scanner.advance() // consume '<'
        let name = try readName()
        var attrs: [XMLAttribute] = []
        var seen: Set<String> = []
        var selfClosing = false
        while true {
            scanner.skipWhitespace()
            guard let c = scanner.peek() else {
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unterminated start tag")
            }
            if c == 0x3E { // '>'
                scanner.advance()
                break
            }
            if c == 0x2F { // '/'
                scanner.advance()
                guard scanner.peek() == 0x3E else {
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset, message: "expected > after / in start tag")
                }
                scanner.advance()
                selfClosing = true
                break
            }
            // Attribute.
            let attrName = try readName()
            if seen.contains(attrName) {
                throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "duplicate attribute \(attrName)")
            }
            seen.insert(attrName)
            if attrs.count >= config.maxAttributes {
                throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "too many attributes")
            }
            scanner.skipWhitespace()
            guard scanner.peek() == 0x3D else { // '='
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "expected = in attribute")
            }
            scanner.advance()
            scanner.skipWhitespace()
            let value = try readAttributeValue()
            attrs.append(XMLAttribute(name: attrName, value: value))
            // Whitespace is required between attributes (S+ in the Att spec).
            // The next token must be whitespace, `>` or `/`; a name-start char
            // directly after an attribute value is not well-formed.
            if let n = scanner.peek(), Productions.isNameStartChar(n) {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "whitespace required between attributes")
            }
        }
        return (name, attrs, selfClosing)
    }

    private func readEndTag() throws -> XMLEvent {
        scanner.advance() // '<'
        scanner.advance() // '/'
        let name = try readName()
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected > in end tag")
        }
        scanner.advance()
        guard let top = elementStack.last, top == name else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "mismatched end tag \(name)")
        }
        elementStack.removeLast()
        if elementStack.isEmpty {
            phase = .done
        }
        return .elementEnd(name: name)
    }

    /// After the root end tag only whitespace, comments and PIs may remain.
    private func skipTrailing() throws {
        while true {
            scanner.skipWhitespace()
            if scanner.atEnd { return }
            if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) {
                try scanner.skipComment()
                continue
            }
            if scanner.peek() == 0x3C, scanner.peekAt(1) == 0x3F {
                // Validate the PI (rejects the reserved target `xml`, which
                // would otherwise be a misplaced XML declaration).
                _ = try scanner.readPI()
                continue
            }
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "content after root element")
        }
    }

    // MARK: - Names

    private func readName() throws -> String {
        guard let first = scanner.peek(), Productions.isNameStartChar(first) else {
            throw XMLParserError(code: .badNameStart, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "invalid name start character")
        }
        var name = ""
        while let c = scanner.peek() {
            if name.isEmpty {
                if !Productions.isNameStartChar(c) { break }
            } else {
                if !Productions.isNameChar(c) { break }
            }
            name.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
            if name.count > config.maxNameLength {
                throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "name too long")
            }
        }
        guard !name.isEmpty else {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "empty name")
        }
        return name
    }

    // MARK: - Attribute values

    private func readAttributeValue() throws -> String {
        guard let quote = scanner.peek(), quote == 0x22 || quote == 0x27 else { // '"' or '\''
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected quoted attribute value")
        }
        scanner.advance() // consume opening quote
        var value = ""
        while true {
            guard let c = scanner.peek() else {
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unterminated attribute value")
            }
            if c == quote {
                scanner.advance()
                break
            }
            if c == 0x3C { // '<'
                throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "< not allowed in attribute value")
            }
            if c == 0x26 { // '&'
                let resolved = try readEntityOrCharRefValue()
                for v in resolved { value.unicodeScalars.append(xmlScalar(v)) }
                continue
            }
            // Line-end normalization.
            if c == 0x0D {
                scanner.advance()
                if scanner.peek() == 0x0A { scanner.advance() }
                value.append(" ")
                continue
            }
            if c == 0x0A {
                scanner.advance()
                value.append(" ")
                continue
            }
            // Char production: attribute values must contain only legal XML
            // characters.
            guard Productions.isChar(c) else {
                throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "illegal character in attribute value")
            }
            value.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return value
    }

    // MARK: - Text

    private func readText() throws -> XMLEvent {
        var text = ""
        while let c = scanner.peek() {
            if c == 0x3C { break } // '<'
            if c == 0x26 { break } // '&' — handled as its own event
            // Char production: every character in text must be a legal XML
            // character (rejects C0 controls, DEL, FFFE/FFFF, ...).
            guard Productions.isChar(c) else {
                throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "illegal character in text")
            }
            // A literal ']]>' sequence is not well-formed in text.
            if c == 0x5D && scanner.peekAt(1) == 0x5D && scanner.peekAt(2) == 0x3E { // ']]>'
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "literal ']]>' not allowed in text")
            }
            text.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        guard !text.isEmpty else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "empty text")
        }
        return .text(text)
    }

    // MARK: - CDATA

    private func readCDATA() throws -> XMLEvent {
        let content = try scanner.readCDATA()
        return .cdata(content)
    }

    private func readComment() throws -> XMLEvent {
        let content = try scanner.readComment()
        return .comment(content)
    }

    private func readPI() throws -> XMLEvent {
        let (target, text) = try scanner.readPI()
        return .processingInstruction(target: target, text: text)
    }

    // MARK: - Entities and character references

    /// Read an entity or character reference in a text or attribute context.
    /// Returns the resolved characters. Predefined entities and character
    /// references are resolved; any other entity reference is an error
    /// (undefined without a DTD).
    private func readEntityOrCharRefValue() throws -> [UInt32] {
        guard scanner.peek() == 0x26 else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected &")
        }
        if scanner.matches([0x26, 0x23]) { // '&#'
            scanner.advance() // consume '&'
            let v = try scanner.readCharRef()
            return [v]
        }
        // Named entity reference.
        scanner.advance() // consume '&'
        var name = ""
        while let c = scanner.peek() {
            if c == 0x3B { break } // ';'
            name.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        guard scanner.peek() == 0x3B else {
            throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "missing ; in entity reference")
        }
        scanner.advance() // consume ';'
        switch name {
        case "lt": return [0x3C]
        case "gt": return [0x3E]
        case "amp": return [0x26]
        case "apos": return [0x27]
        case "quot": return [0x22]
        default:
            throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "undefined entity \(name)")
        }
    }

    /// Read an entity or character reference as a standalone event.
    private func readEntityOrCharRef() throws -> XMLEvent {
        if scanner.matches([0x26, 0x23]) {
            scanner.advance()
            let v = try scanner.readCharRef()
            return .charRef(v)
        }
        scanner.advance()
        var name = ""
        while let c = scanner.peek() {
            if c == 0x3B { break }
            name.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        guard scanner.peek() == 0x3B else {
            throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "missing ; in entity reference")
        }
        scanner.advance()
        switch name {
        case "lt": return .text("<")
        case "gt": return .text(">")
        case "amp": return .text("&")
        case "apos": return .text("'")
        case "quot": return .text("\"")
        default:
            throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "undefined entity \(name)")
        }
    }
}
