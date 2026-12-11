// XMLParserText.swift
// swift-xml
//
// Character data, whitespace runs, CDATA sections, comments, and
// processing instructions, split out of XMLParser.swift (roadmap
// M9 step 5).

import Foundation

extension XMLParser {
    // MARK: - Text

    func readText() throws -> XMLEvent {
        var text = ""
        while true {
            // Text runs to the end of the buffered input: a dry window ends
            // the run, and the next `next()` call continues it (text is not a
            // token, so a pause must not split it into two events).
            scanner.window.ensure(upto: scanner.index)
            guard let c = scanner.peek() else {
                // A dry window with more input to come is a pause: the text
                // run continues after more input arrives, and the rewind to
                // the run's start makes the re-read exact (text is never
                // split into two events).
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                break
            }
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
            // Line-end normalization (§2.11): a CRLF pair and a lone CR each
            // become a single LF in the text content. Inside an entity frame
            // the text is replacement text, not source: a CR there came from
            // a character reference in the DTD value and is preserved
            // (valid-sa-068).
            if c == 0x0D, entityStack.isEmpty {
                scanner.advance()
                if scanner.peek() == 0x0A { scanner.advance() }
                text.unicodeScalars.append(xmlScalar(0x0A))
                continue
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

    /// Whether `c` is XML whitespace (space, tab, CR, LF).
    func isWhitespace(_ c: UInt32?) -> Bool {
        guard let c else { return false }
        return c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A
    }

    /// Read a run of inter-element whitespace and emit it as a single text
    /// event (canonical XML: ignorable white space is significant).
    func readWhitespaceRun() throws -> XMLEvent {
        var text = ""
        while let c = scanner.peek(), isWhitespace(c) {
            // Line-end normalization (§2.11): a CRLF pair and a lone CR each
            // become a single LF. Inside an entity frame the text is
            // replacement text; a CR there is preserved (valid-sa-068).
            if c == 0x0D, entityStack.isEmpty {
                scanner.advance()
                if scanner.peek() == 0x0A { scanner.advance() }
                text.unicodeScalars.append(xmlScalar(0x0A))
                continue
            }
            text.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return .text(text)
    }

    // MARK: - CDATA

    func readCDATA() throws -> XMLEvent {
        let content = try scanner.readCDATA()
        return .cdata(content)
    }

    func readComment() throws -> XMLEvent {
        let content = try scanner.readComment()
        return .comment(content)
    }

    func readPI() throws -> XMLEvent {
        // The PI-target colon rule is a namespace well-formedness rule; it
        // applies only when namespace processing does (NAMESPACE='yes').
        let (target, text) = try scanner.readPI(allowPIColon: !config.namespaceAware)
        return .processingInstruction(target: target, text: text)
    }
}
