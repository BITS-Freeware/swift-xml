// XMLParserBody.swift
// swift-xml
//
// The body-content loop, split out of XMLParser.swift (roadmap
// M9 step 5): the dispatch over the constructs that may appear
// between the root element's start and end tags.

import Foundation

extension XMLParser {
    // MARK: - Body

    func nextInBody() throws -> XMLEvent {
        while true {
            // Canonical XML treats ignorable white space as significant. When
            // whitespace preservation is on, a run of inter-element whitespace
            // is emitted as a text event instead of being skipped.
            if config.preserveWhitespace, isWhitespace(scanner.peek()) {
                return try readWhitespaceRun()
            }
            scanner.skipWhitespace()
            if scanner.atEnd {
                // The current (possibly entity) input is exhausted. Resume the
                // outer context if there is one; otherwise the document ended
                // in the body, which is a well-formedness error.
                if !entityStack.isEmpty {
                    // Per §4.4.2, every element that started inside the
                    // entity must have ended inside it: the element stack must
                    // be back to the depth recorded when the entity was entered.
                    let enteredDepth = entityElementDepths.removeLast()
                    if elementStack.count != enteredDepth {
                        throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                              byteOffset: scanner.byteOffset,
                                              message: "entity content does not nest: element left open inside entity")
                    }
                    scanner = entityStack.removeLast().scanner
                    continue
                }
                // A deferred refill error is the real cause of the end of
                // input, not a truncated document.
                try scanner.checkRefillError()
                // A dry window with more input to come is a pause, not an end.
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unexpected end of document")
            }
            let c = scanner.peek()!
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
                    // A '<!' that is neither a complete CDATA nor comment open:
                    // if the buffered bytes are still a PREFIX of one of those
                    // opens (the open spans the buffered end) and the source
                    // could deliver more, pause instead of guessing an element
                    // start tag (roadmap M9 step 2). A complete non-match
                    // (e.g. '<!ELEMENT' in the body) falls through to
                    // readStartTag, which rejects it.
                    if isOpenPrefix([0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B])
                        || isOpenPrefix([0x3C, 0x21, 0x2D, 0x2D]) {
                        if scanner.window.mayHaveMore { throw XMLParserNeedInput() }
                    }
                }
                if scanner.peekAt(1) == 0x3F { // '<?'
                    return try readPI()
                }
                // Element start tag.
                let tag = try readStartTag()
                let ns = try checkNamespacesAndPushScope(name: tag.name, attributes: tag.attributes)
                if tag.selfClosing {
                    popNamespaceScope()
                    pending.append(.elementEnd(name: tag.name))
                } else {
                    if elementStack.count >= config.maxNestingDepth {
                        throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                              byteOffset: scanner.byteOffset, message: "nesting depth exceeded")
                    }
                    elementStack.append(tag.name)
                }
                return makeElementStart(tag: tag, ns: ns)
            case 0x26: // '&'
                return try readEntityOrCharRef()
            default:
                return try readText()
            }
        }
    }
}
