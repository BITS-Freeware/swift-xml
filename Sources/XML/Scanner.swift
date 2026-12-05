// Scanner.swift
// swift-xml
//
// A forward-only scanner over a decoded XML document.
//
// The scanner works over the `[UInt32]` scalar array produced by the
// encoding layer. It tracks the current position in terms of:
//   - `index`:     0-based position in the scalar array
//   - `line`:      1-based line number
//   - `column`:    1-based column (1-based within the line)
//   - `byteOffset`: byte offset of the current scalar in the original
//                   byte stream
//
// Line endings are handled here (not in the encoding layer) so that
// byte offsets remain accurate: a `\r\n` pair advances the byte offset
// by the combined width of both scalars, and a lone `\r` or `\n`
// advances by its own width.

import Foundation

/// Convert a decoded scalar value to a Unicode scalar. The encoding layer
/// guarantees these are valid Unicode scalar values, so this never fails.
internal func xmlScalar(_ c: UInt32) -> Unicode.Scalar {
    Unicode.Scalar(c)!
}

/// A forward-only scanner over a decoded XML document.
public struct Scanner {
    let scalars: [UInt32]
    let encoding: Encoding

    /// 0-based position in the scalar array.
    public private(set) var index: Int
    /// 1-based line number.
    public private(set) var line: Int
    /// 1-based column.
    public private(set) var column: Int
    /// Byte offset of the current scalar in the original byte stream.
    public private(set) var byteOffset: Int

    public init(_ doc: DecodedDocument) {
        self.scalars = doc.scalars
        self.encoding = doc.encoding
        self.index = 0
        self.line = 1
        self.column = 1
        self.byteOffset = 0
    }

    /// Whether the scanner has reached the end of the document.
    public var atEnd: Bool { index >= scalars.count }

    /// The scalar at the current position, or `nil` if at end.
    public func peek() -> UInt32? {
        guard index < scalars.count else { return nil }
        return scalars[index]
    }

    /// The scalar `offset` positions ahead of the current position.
    public func peekAt(_ offset: Int) -> UInt32? {
        let i = index + offset
        guard i < scalars.count else { return nil }
        return scalars[i]
    }

    /// Consume the current scalar and advance. Returns the consumed
    /// scalar, or `nil` if at end.
    @discardableResult
    public mutating func advance() -> UInt32? {
        guard index < scalars.count else { return nil }
        let c = scalars[index]
        advancePast(c)
        return c
    }

    /// Advance past a scalar, updating line/column/byteOffset.
    private mutating func advancePast(_ c: UInt32) {
        let w = encoding.byteWidth(of: c)
        byteOffset += w
        index += 1
        if c == 0x0A { // \n
            line += 1
            column = 1
        } else if c == 0x0D { // \r
            // Check for \r\n
            if index < scalars.count, scalars[index] == 0x0A {
                byteOffset += encoding.byteWidth(of: 0x0A)
                index += 1
            }
            line += 1
            column = 1
        } else {
            column += 1
        }
    }

    /// Skip whitespace (S: #x20 | #x9 | #x0D | #x0A).
    public mutating func skipWhitespace() {
        while let c = peek() {
            if c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A {
                advance()
            } else {
                break
            }
        }
    }

    /// Check whether the next `count` scalars match `pattern`.
    public func matches(_ pattern: [UInt32]) -> Bool {
        guard pattern.count <= scalars.count - index else { return false }
        for (i, p) in pattern.enumerated() {
            if scalars[index + i] != p { return false }
        }
        return true
    }

    /// Consume `count` scalars.
    public mutating func consume(_ count: Int) {
        for _ in 0..<count {
            advance()
        }
    }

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
        while index < scalars.count {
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
        throw XMLParserError(code: .badComment, line: line, column: column,
                              byteOffset: byteOffset, message: "unterminated comment")
    }

    /// Skip a processing instruction: `<? ... ?>`.
    /// The scanner must be positioned at the `<?` of the PI.
    public mutating func skipPI() throws {
        guard matches([0x3C, 0x3F]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <?")
        }
        consume(2)
        while index < scalars.count {
            if matches([0x3F, 0x3E]) {
                consume(2)
                return
            }
            advance()
        }
        throw XMLParserError(code: .badPI, line: line, column: column,
                              byteOffset: byteOffset, message: "unterminated processing instruction")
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
        while index < scalars.count {
            if matches([0x2D, 0x2D, 0x3E]) {
                consume(3)
                return content
            }
            if matches([0x2D, 0x2D]) {
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "-- not allowed inside comment")
            }
            if let c = peek() {
                content.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
        throw XMLParserError(code: .badComment, line: line, column: column,
                              byteOffset: byteOffset, message: "unterminated comment")
    }

    /// Read a processing instruction and return its target and data.
    /// The scanner must be positioned at the `<?` of the PI.
    public mutating func readPI() throws -> (target: String, text: String) {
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
        // Skip whitespace between target and data.
        skipWhitespace()
        // Read the data up to `?>`.
        var text = ""
        while index < scalars.count {
            if matches([0x3F, 0x3E]) {
                consume(2)
                return (target, text)
            }
            if let c = peek() {
                text.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
        throw XMLParserError(code: .badPI, line: line, column: column,
                              byteOffset: byteOffset, message: "unterminated processing instruction")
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
        while index < scalars.count {
            if matches([0x5D, 0x5D, 0x3E]) {
                consume(3)
                return content
            }
            if let c = peek() {
                content.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
        throw XMLParserError(code: .badCDATA, line: line, column: column,
                              byteOffset: byteOffset, message: "unterminated CDATA section")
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
        while index < scalars.count {
            if matches([0x5D, 0x5D, 0x3E]) {
                consume(3)
                return
            }
            advance()
        }
        throw XMLParserError(code: .badCDATA, line: line, column: column,
                              byteOffset: byteOffset, message: "unterminated CDATA section")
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
        if let c = peek(), c == 0x78 || c == 0x58 { // 'x' or 'X'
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
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "missing ; in character reference")
        }
        advance() // consume ';'
        guard !digits.isEmpty else {
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "no digits in character reference")
        }
        var value: UInt32 = 0
        for d in digits {
            value = value * (hex ? 16 : 10) + d
        }
        guard Productions.isChar(value) else {
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "character reference to non-Char value")
        }
        return value
    }

    /// Skip the XML declaration: `<?xml ... ?>`.
    /// The scanner must be positioned at the `<?` of the declaration.
    public mutating func skipXMLDecl() throws {
        // We are at `<?xml`. Consume `<?xml`.
        let open: [UInt32] = [0x3C, 0x3F, 0x78, 0x6D, 0x6C]
        guard matches(open) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <?xml")
        }
        consume(open.count)
        // Skip until `?>`.
        while index < scalars.count {
            if matches([0x3F, 0x3E]) {
                consume(2)
                return
            }
            advance()
        }
        throw XMLParserError(code: .badPI, line: line, column: column,
                              byteOffset: byteOffset, message: "unterminated XML declaration")
    }

    /// Parse a hex digit. Returns nil if not a hex digit.
    private static func hexDigit(_ c: UInt32) -> UInt32? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x41...0x46: return c - 0x41 + 10
        case 0x61...0x66: return c - 0x61 + 10
        default: return nil
        }
    }
}
