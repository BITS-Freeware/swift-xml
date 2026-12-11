// ScannerTokens.swift
// swift-xml
//
// The scanner's token readers, split out of Scanner.swift (roadmap
// M9 step 5): comments, processing instructions, CDATA sections,
// character references, and the XML / text declarations.

import Foundation

extension Scanner {
    /// Skip a comment: `<!-- ... -->`.
    /// The scanner must be positioned at the `<!` of `<!--`.
    public mutating func skipComment() throws {
        // We are at `<!--`. Consume the opening.
        guard matches([0x3C, 0x21, 0x2D, 0x2D]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <!--")
        }
        consume(4)
        // Find `-->`.
        while true {
            // Refill first: a comment may span the buffered end, and the
            // window may still have more input to deliver (a streaming feed).
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                // A dry window with more input to come is a pause, not an end.
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated comment")
            }
            if matches([0x2D, 0x2D, 0x3E]) {
                consume(3)
                return
            }
            // Check for `--` inside the comment (not allowed).
            if matches([0x2D, 0x2D]) {
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "-- not allowed inside comment")
            }
            advance()
        }
    }

    /// Skip a processing instruction: `<? ... ?>`.
    /// The scanner must be positioned at the `<?` of the PI.
    public mutating func skipPI() throws {
        guard matches([0x3C, 0x3F]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <?")
        }
        consume(2)
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badPI, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated processing instruction")
            }
            if matches([0x3F, 0x3E]) {
                consume(2)
                return
            }
            advance()
        }
    }

    /// Read a comment and return its content (between `<!--` and `-->`).
    /// The scanner must be positioned at the `<!--` of the comment.
    public mutating func readComment() throws -> String {
        guard matches([0x3C, 0x21, 0x2D, 0x2D]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <!--")
        }
        consume(4)
        var content = ""
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated comment")
            }
            if matches([0x2D, 0x2D, 0x3E]) {
                consume(3)
                return content
            }
            if matches([0x2D, 0x2D]) {
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "-- not allowed inside comment")
            }
            if let c = peek() {
                guard Productions.isChar(c) else {
                    throw XMLParserError(code: .badChar, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal character in comment")
                }
                content.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
    }

    /// Read a processing instruction and return its target and data.
    /// The scanner must be positioned at the `<?` of the PI.
    public mutating func readPI(allowPIColon: Bool = false) throws -> (target: String, text: String) {
        guard matches([0x3C, 0x3F]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <?")
        }
        consume(2)
        // Read the target (Name).
        var target = ""
        while let c = peek() {
            if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x3F { break }
            target.unicodeScalars.append(xmlScalar(c))
            advance()
        }
        guard !target.isEmpty else {
            throw XMLParserError(code: .badPI, line: line, column: column,
                                  byteOffset: byteOffset, message: "PI target must not be empty")
        }
        // The target must be a legal Name.
        guard Productions.isName(target) else {
            throw XMLParserError(code: .badName, line: line, column: column,
                                  byteOffset: byteOffset, message: "PI target is not a legal Name")
        }
        // A PI target must not contain a colon (Namespaces in XML 1.0).
        // The colon rule is a namespace well-formedness rule; when namespace
        // processing does not apply (NAMESPACE='no' cases), a colon is a
        // legal NameChar and the target is a plain Name.
        if target.contains(":") && allowPIColon == false {
            throw XMLParserError(code: .badName, line: line, column: column,
                                  byteOffset: byteOffset, message: "PI target must not contain a colon")
        }
        // The target `xml` (any case) is reserved and may not be a PI target.
        if target.lowercased() == "xml" {
            throw XMLParserError(code: .badPI, line: line, column: column,
                                  byteOffset: byteOffset, message: "PI target must not be xml")
        }
        // If there is PI data, a space is required between the target and the
        // data; `<?target?>` with no data is well-formed.
        let beforeWS = index
        skipWhitespace()
        if index == beforeWS, !matches([0x3F, 0x3E]) {
            throw XMLParserError(code: .badPI, line: line, column: column,
                                  byteOffset: byteOffset, message: "space required between PI target and data")
        }
        // Read the data up to `?>`.
        var text = ""
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badPI, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated processing instruction")
            }
            if matches([0x3F, 0x3E]) {
                consume(2)
                return (target, text)
            }
            if let c = peek() {
                guard Productions.isChar(c) else {
                    throw XMLParserError(code: .badChar, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal character in processing instruction")
                }
                text.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
    }

    /// Read a CDATA section and return its content.
    /// The scanner must be positioned at the `<!` of `<![CDATA[`.
    public mutating func readCDATA() throws -> String {
        let open: [UInt32] = [0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B]
        guard matches(open) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <![CDATA[")
        }
        consume(open.count)
        var content = ""
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badCDATA, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated CDATA section")
            }
            if matches([0x5D, 0x5D, 0x3E]) {
                consume(3)
                return content
            }
            if let c = peek() {
                guard Productions.isChar(c) else {
                    throw XMLParserError(code: .badChar, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal character in CDATA section")
                }
                content.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
    }

    /// Skip a CDATA section: `<![CDATA[ ... ]]>`.
    /// The scanner must be positioned at the `<!` of `<![CDATA[`.
    public mutating func skipCDATA() throws {
        let open: [UInt32] = [0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B]
        guard matches(open) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <![CDATA[")
        }
        consume(open.count)
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badCDATA, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated CDATA section")
            }
            if matches([0x5D, 0x5D, 0x3E]) {
                consume(3)
                return
            }
            advance()
        }
    }

    /// Read a character reference: `&#...;` or `&#x...;`.
    /// The scanner must be positioned at the `&` of the reference.
    /// Returns the referenced character value.
    public mutating func readCharRef() throws -> UInt32 {
        guard matches([0x26, 0x23]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected &#")
        }
        consume(2)
        let hex: Bool
        if let c = peek(), c == 0x78 { // 'x'
            hex = true
            advance()
        } else {
            hex = false
        }
        var digits: [UInt32] = []
        while let c = peek() {
            if c == 0x3B { // ';'
                break
            }
            let d: UInt32?
            if hex {
                d = Self.hexDigit(c)
            } else {
                d = (c >= 0x30 && c <= 0x39) ? c - 0x30 : nil
            }
            guard let d = d else {
                throw XMLParserError(code: .badCharRef, line: line, column: column,
                                      byteOffset: byteOffset, message: "invalid digit in character reference")
            }
            digits.append(d)
            advance()
        }
        guard let semi = peek(), semi == 0x3B else {
            if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "missing ; in character reference")
        }
        advance() // consume ';'
        guard !digits.isEmpty else {
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "no digits in character reference")
        }
        let base = hex ? 16 : 10
        let maxValue: UInt32 = 0x10FFFF
        var value: UInt32 = 0
        for d in digits {
            guard value <= (maxValue - UInt32(d)) / UInt32(base) else {
                throw XMLParserError(code: .badCharRef, line: line, column: column,
                                      byteOffset: byteOffset, message: "character reference out of range")
            }
            value = value * UInt32(base) + d
        }
        guard Productions.isChar(value) else {
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "character reference to non-Char value")
        }
        return value
    }
}
