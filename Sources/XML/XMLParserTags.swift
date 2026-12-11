// XMLParserTags.swift
// swift-xml
//
// Start-tag, end-tag, and trailing-content reading, split out of
// XMLParser.swift (roadmap M9 step 5): the tag grammar, attribute
// parsing, and the scan of what may follow the root element.

import Foundation

extension XMLParser {
    // MARK: - Tags

    /// Whether the scalars buffered from the current position are a proper
    /// prefix of `pattern` — the construct's open spans the buffered end, so
    /// more input could still complete it. Returns false when the buffered
    /// bytes already diverge from the pattern (a complete non-match) or when
    /// the whole pattern is buffered.
    func isOpenPrefix(_ pattern: [UInt32]) -> Bool {
        guard !scanner.window.incomplete else { return false }
        for (k, p) in pattern.enumerated() {
            guard let c = scanner.peekAt(k) else {
                // The buffer ends before the pattern: a prefix so far.
                return true
            }
            if c != p {
                // The bytes diverge: not a prefix of this pattern.
                return false
            }
        }
        // The whole pattern is buffered and matched elsewhere; not a prefix.
        return false
    }

    func readStartTag() throws -> (name: String, attributes: [XMLAttribute], selfClosing: Bool) {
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
                // A dry window with more input to come is a pause, not an end.
                if scanner.window.incomplete { throw XMLParserNeedInput() }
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
                    if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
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
                if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "expected = in attribute")
            }
            scanner.advance()
            scanner.skipWhitespace()
            let value = try readAttributeValue()
            // Erratum E57: the xml:space attribute value must be "preserve"
            // or "default"; any other value is an error.
            if attrName == "xml:space", value != "preserve", value != "default" {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "xml:space value must be preserve or default")
            }
            // Attribute-value normalization (§3.3.3): for an attribute whose
            // declared type is not CDATA, runs of whitespace collapse to one
            // space and leading/trailing whitespace is removed.
            let declaredType = dtd?.attributes[name]?.first(where: { $0.attrName == attrName })?.type
            let normalized: String
            if let t = declaredType, t != "CDATA" {
                normalized = normalizeAttributeValue(value)
            } else {
                normalized = value
            }
            attrs.append(XMLAttribute(name: attrName, value: normalized))
            // Whitespace is required between attributes (S+ in the Att spec).
            // The next token must be whitespace, `>` or `/`; a name-start char
            // directly after an attribute value is not well-formed.
            if let n = scanner.peek(), Productions.isNameStartChar(n) {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "whitespace required between attributes")
            }
        }
        // Default attribute values (§3.2.2): a declared attribute the
        // element does not specify takes its DTD default. A #FIXED value
        // that a specified attribute contradicts is a validity error, not a
        // well-formedness one, so the specified value is kept in the event
        // stream (the suite's canonical OUTPUT does the same, ibm41i02).
        // A default value is normalized like a specified one (§3.3.3): for
        // a non-CDATA type, whitespace runs collapse and the ends are
        // stripped (valid-sa-096).
        if let decls = dtd?.attributes[name] {
            func normalizedDefault(_ decl: AttributeDecl) -> String {
                guard let dv = decl.defaultValue else { return "" }
                return decl.type != "CDATA" ? normalizeAttributeValue(dv) : dv
            }
            for decl in decls where !attrs.contains(where: { $0.name == decl.attrName }) {
                if decl.defaultValue != nil {
                    attrs.append(XMLAttribute(name: decl.attrName, value: normalizedDefault(decl)))
                }
            }
        }
        return (name, attrs, selfClosing)
    }

    func readEndTag() throws -> XMLEvent {
        scanner.advance() // '<'
        scanner.advance() // '/'
        let name = try readName()
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else {
            if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected > in end tag")
        }
        scanner.advance()
        guard let top = elementStack.last, top == name else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "mismatched end tag \(name)")
        }
        // Per §4.4.2, inside a parsed entity an end tag may only close an
        // element that was opened inside the entity: the element stack must
        // not drop below the depth recorded when the entity was entered.
        if let enteredDepth = entityElementDepths.last, elementStack.count <= enteredDepth {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "end tag closes an element opened outside the entity")
        }
        elementStack.removeLast()
        popNamespaceScope()
        if elementStack.isEmpty {
            phase = .done
        }
        return .elementEnd(name: name)
    }

    /// After the root end tag only whitespace, comments and PIs may remain.
    /// Trailing PIs are emitted as events (the suite's canonical form keeps
    /// them: `CanonXML ::= Pi* element Pi*`, ibm27v02); comments are dropped
    /// by the canonical writer and are not emitted here.
    func skipTrailing() throws {
        while true {
            scanner.skipWhitespace()
            if scanner.atEnd {
                // A dry window with more input to come is a pause, not the
                // end of the trailing content (roadmap M9 step 2).
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                return
            }
            if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) {
                try scanner.skipComment()
                continue
            }
            if scanner.peek() == 0x3C, scanner.peekAt(1) == 0x3F {
                // Validate the PI (rejects the reserved target `xml`, which
                // would otherwise be a misplaced XML declaration), then emit
                // it.
                let (target, text) = try scanner.readPI()
                pending.append(.processingInstruction(target: target, text: text))
                continue
            }
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "content after root element")
        }
    }
}
