// XMLParserNames.swift
// swift-xml
//
// Name reading and attribute-value normalization, split out of
// XMLParser.swift (roadmap M9 step 5).

import Foundation

extension XMLParser {
    // MARK: - Names

    func readName() throws -> String {
        guard let first = scanner.peek(), Productions.isNameStartChar(first) else {
            // A dry window with more input to come is a pause, not a bad name.
            if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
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

    /// Normalize an attribute value for a non-CDATA declared type (§3.3.3):
    /// replace each run of whitespace with a single space and strip leading
    /// and trailing whitespace.
    func normalizeAttributeValue(_ value: String) -> String {
        var out = ""
        var inSpace = false
        for scalar in value.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" {
                inSpace = true
                continue
            }
            if inSpace, !out.isEmpty { out.append(" ") }
            inSpace = false
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    func readAttributeValue() throws -> String {
        guard let quote = scanner.peek(), quote == 0x22 || quote == 0x27 else { // '"' or '\''
            if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected quoted attribute value")
        }
        scanner.advance() // consume opening quote
        var value = ""
        while true {
            guard let c = scanner.peek() else {
                if scanner.window.incomplete { throw XMLParserNeedInput() }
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
                let resolved = try readEntityOrCharRefValue(inAttribute: true)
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
            // Attribute-value normalization (§3.3.3): a literal tab in an
            // attribute value becomes a space before the value is stored,
            // whatever the declared type (valid-sa-104).
            if c == 0x09 {
                value.append(" ")
                scanner.advance()
                continue
            }
            value.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return value
    }
}
