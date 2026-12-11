// ScannerDecl.swift
// swift-xml
//
// The XML and text declaration readers, split out of ScannerTokens
// .swift (roadmap M9 step 5).

import Foundation

extension Scanner {
    public mutating func readXMLDecl() throws -> String {
        try readDecl(allowStandalone: true).version
    }

    /// Read the XML declaration and return both the declared version and the
    /// `standalone` pseudo-attribute value (`"yes"`/`"no"`, or `nil` if absent).
    public mutating func readXMLDeclFull() throws -> (version: String, standalone: String?) {
        try readDecl(allowStandalone: true)
    }

    /// Read and validate a *text declaration* at the start of an external
    /// entity: `<?xml ... ?>`. Per XML §4.3.3, a text declaration is like an
    /// XML declaration but must NOT contain the `standalone` pseudo-attribute.
    /// Returns the declared version (e.g. `"1.0"`).
    @discardableResult
    public mutating func readTextDecl() throws -> String {
        try readDecl(allowStandalone: false).version
    }

    /// Shared parser for the XML declaration and the text declaration.
    /// `allowStandalone` controls whether the `standalone` pseudo-attribute is
    /// permitted (XML declaration: yes; text declaration: no). Returns the
    /// declared version.
    private mutating func readDecl(allowStandalone: Bool) throws -> (version: String, standalone: String?) {
        let open: [UInt32] = [0x3C, 0x3F, 0x78, 0x6D, 0x6C]
        guard matches(open) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <?xml")
        }
        consume(open.count)
        // A space is required after `xml` (otherwise it is not a declaration).
        guard let c = peek(), c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D else {
            if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "space required after <?xml")
        }
        skipWhitespace()
        // State: 0=before version, 1=after version, 2=after encoding, 3=after standalone
        var state = 0
        var sawVersion = false
        var first = true
        var version = ""
        var standalone: String? = nil
        while true {
            if matches([0x3F, 0x3E]) {
                consume(2)
                break
            }
            if !first {
                guard let ws = peek(), ws == 0x20 || ws == 0x09 || ws == 0x0A || ws == 0x0D else {
                    if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "space required between pseudo-attributes")
                }
                skipWhitespace()
                if matches([0x3F, 0x3E]) {
                    consume(2)
                    break
                }
            }
            first = false
            // Read the pseudo-attribute name.
            var name = ""
            while let c = peek() {
                if c == 0x3D || c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x3F { break }
                name.unicodeScalars.append(xmlScalar(c))
                advance()
            }
            // Expect `=` (whitespace may surround it).
            skipWhitespace()
            guard let eq = peek(), eq == 0x3D else {
                if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "expected = in XML declaration")
            }
            advance()
            // Read the quoted value.
            skipWhitespace()
            guard let q = peek(), q == 0x22 || q == 0x27 else {
                if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "quote required in XML declaration")
            }
            let quote = q
            advance()
            var value = ""
            while let c = peek() {
                if c == quote { break }
                value.unicodeScalars.append(xmlScalar(c))
                advance()
            }
            guard peek() == quote else {
                if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated value in XML declaration")
            }
            advance()
            switch name {
            case "version":
                guard state == 0 else {
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "version must come first in XML declaration")
                }
                guard Self.isVersionNum(value) else {
                    throw XMLParserError(code: .badName, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal version number")
                }
                version = value
                state = 1
                sawVersion = true
            case "encoding":
                // The W3C conformance suite accepts a text declaration
                // without a version (e.g. `<?xml encoding="UTF-8"?>`), so
                // encoding may follow the opening directly (state 0) or a
                // version (state 1).
                guard state == 0 || state == 1 else {
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "encoding must come after version in XML declaration")
                }
                guard Self.isEncodingName(value) else {
                    throw XMLParserError(code: .badName, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal encoding name")
                }
                state = 2
            case "standalone":
                guard allowStandalone else {
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "standalone not permitted in text declaration")
                }
                guard state == 1 || state == 2 else {
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "standalone must come after encoding in XML declaration")
                }
                guard value == "yes" || value == "no" else {
                    throw XMLParserError(code: .badName, line: line, column: column,
                                          byteOffset: byteOffset, message: "standalone must be yes or no")
                }
                standalone = value
                state = 3
            default:
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "illegal pseudo-attribute \(name) in XML declaration")
            }
        }
        // The version is required in an XML declaration. In a text
        // declaration the W3C conformance suite accepts its absence
        // (e.g. `<?xml encoding="UTF-8"?>`), so it is required only when
        // no encoding pseudo-attribute was seen.
        if allowStandalone {
            guard sawVersion else {
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "version required in XML declaration")
            }
        } else if !sawVersion && state != 2 {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "version required in XML declaration")
        }
        return (version, standalone)
    }

    /// A VersionNum: `Major.Minor` where Major is `1` and Minor is a digit.
    private static func isVersionNum(_ s: String) -> Bool {
        let scalars = Array(s.unicodeScalars)
        guard scalars.count >= 3, scalars[0] == "1" else { return false }
        guard scalars[1].value == 0x2E else { return false } // '.'
        for c in scalars[2...] where c.value < 0x30 || c.value > 0x39 { return false }
        return scalars.count > 2
    }

    /// An EncodingName: a Name whose first character is a letter.
    private static func isEncodingName(_ s: String) -> Bool {
        let scalars = Array(s.unicodeScalars)
        guard let first = scalars.first else { return false }
        guard Productions.isNameStartChar(first.value) else { return false }
        for c in scalars where !Productions.isNameChar(c.value) { return false }
        return true
    }

    /// Parse a hex digit. Returns nil if not a hex digit.
    static func hexDigit(_ c: UInt32) -> UInt32? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x41...0x46: return c - 0x41 + 10
        case 0x61...0x66: return c - 0x61 + 10
        default: return nil
        }
    }
}
