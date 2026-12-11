// ScannerTests.swift
// Unit tests for the forward-only scanner.

import Testing
@testable import XML

/// Build a scanner from a UTF-8 string.
private func scan(_ s: String) -> Scanner {
    let bytes = Array(s.utf8)
    let doc = try! Encoding.utf8.decode(bytes)
    return Scanner(doc)
}

@Suite("Scanner position tracking")
struct ScannerPositionTests {
    @Test func initialPosition() {
        var s = scan("abc")
        #expect(s.index == 0)
        #expect(s.line == 1)
        #expect(s.column == 1)
        #expect(s.byteOffset == 0)
        #expect(!s.atEnd)
    }

    @Test func advanceTracksPosition() {
        var s = scan("abc")
        #expect(s.advance() == 0x61)
        #expect(s.index == 1)
        #expect(s.column == 2)
        #expect(s.byteOffset == 1)
        #expect(s.advance() == 0x62)
        #expect(s.column == 3)
        #expect(s.byteOffset == 2)
    }

    @Test func newlineAdvancesLine() {
        var s = scan("a\nb")
        s.advance() // 'a'
        #expect(s.line == 1)
        s.advance() // '\n'
        #expect(s.line == 2)
        #expect(s.column == 1)
        s.advance() // 'b'
        #expect(s.line == 2)
        #expect(s.column == 2)
    }

    @Test func crlfAdvancesLineOnce() {
        // decode() normalizes line endings (§2.11): the CRLF pair is one
        // LF scalar, so the scanner sees 'a', '\n', 'b'.
        var s = scan("a\r\nb")
        s.advance() // 'a'
        s.advance() // the normalized LF
        #expect(s.line == 2)
        #expect(s.column == 1)
        #expect(s.byteOffset == 2) // 'a' (1) + '\n' (1)
        s.advance() // 'b'
        #expect(s.byteOffset == 3)
    }

    @Test func loneCRAdvancesLine() {
        var s = scan("a\rb")
        s.advance() // 'a'
        s.advance() // '\r'
        #expect(s.line == 2)
        #expect(s.column == 1)
        #expect(s.byteOffset == 2)
    }

    @Test func multiByteUTF8ByteOffset() {
        // é = 0xC3 0xA9 (2 bytes)
        var s = scan("aéb")
        s.advance() // 'a' (1 byte)
        #expect(s.byteOffset == 1)
        s.advance() // 'é' (2 bytes)
        #expect(s.byteOffset == 3)
        s.advance() // 'b' (1 byte)
        #expect(s.byteOffset == 4)
    }

    @Test func atEnd() {
        var s = scan("a")
        s.advance()
        #expect(s.atEnd)
        #expect(s.peek() == nil)
    }
}

@Suite("Scanner whitespace")
struct ScannerWhitespaceTests {
    @Test func skipWhitespace() {
        var s = scan("   \t\n  abc")
        s.skipWhitespace()
        #expect(s.peek() == 0x61) // 'a'
    }

    @Test func skipWhitespaceAtEnd() {
        var s = scan("   ")
        s.skipWhitespace()
        #expect(s.atEnd)
    }
}

@Suite("Scanner comment")
struct ScannerCommentTests {
    @Test func skipSimpleComment() throws {
        var s = scan("<!-- hello -->rest")
        try s.skipComment()
        #expect(s.peek() == 0x72) // 'r'
    }

    @Test func skipEmptyComment() throws {
        var s = scan("<!---->rest")
        try s.skipComment()
        #expect(s.peek() == 0x72)
    }

    @Test func skipCommentWithNewlines() throws {
        var s = scan("<!-- line1\nline2 -->rest")
        try s.skipComment()
        #expect(s.peek() == 0x72)
    }

    @Test func unterminatedCommentThrows() {
        var s = scan("<!-- hello")
        #expect(throws: XMLParserError.self) {
            try s.skipComment()
        }
    }

    @Test func doubleHyphenInCommentThrows() {
        var s = scan("<!-- a--b -->")
        #expect(throws: XMLParserError.self) {
            try s.skipComment()
        }
    }
}

@Suite("Scanner processing instruction")
struct ScannerPITests {
    @Test func skipSimplePI() throws {
        var s = scan("<?target data?>rest")
        try s.skipPI()
        #expect(s.peek() == 0x72)
    }

    @Test func skipEmptyPI() throws {
        var s = scan("<?target?>rest")
        try s.skipPI()
        #expect(s.peek() == 0x72)
    }

    @Test func unterminatedPIThrows() {
        var s = scan("<?target data")
        #expect(throws: XMLParserError.self) {
            try s.skipPI()
        }
    }
}

@Suite("Scanner CDATA")
struct ScannerCDATATests {
    @Test func skipSimpleCDATA() throws {
        var s = scan("<![CDATA[hello]]>rest")
        try s.skipCDATA()
        #expect(s.peek() == 0x72)
    }

    @Test func skipEmptyCDATA() throws {
        var s = scan("<![CDATA[]]>rest")
        try s.skipCDATA()
        #expect(s.peek() == 0x72)
    }

    @Test func cdataWithBracketsInside() throws {
        var s = scan("<![CDATA[a]b]c]]>rest")
        try s.skipCDATA()
        #expect(s.peek() == 0x72)
    }

    @Test func unterminatedCDATAThrows() {
        var s = scan("<![CDATA[hello")
        #expect(throws: XMLParserError.self) {
            try s.skipCDATA()
        }
    }
}

@Suite("Scanner character references")
struct ScannerCharRefTests {
    @Test func decimalCharRef() throws {
        var s = scan("&#65;rest")
        let c = try s.readCharRef()
        #expect(c == 0x41) // 'A'
        #expect(s.peek() == 0x72)
    }

    @Test func hexCharRef() throws {
        var s = scan("&#x41;rest")
        let c = try s.readCharRef()
        #expect(c == 0x41)
    }

    @Test func hexCharRefLowercaseX() throws {
        var s = scan("&#x41;rest")
        let c = try s.readCharRef()
        #expect(c == 0x41)
    }

    @Test func multiDigitCharRef() throws {
        var s = scan("&#8364;rest") // €
        let c = try s.readCharRef()
        #expect(c == 0x20AC)
    }

    @Test func missingSemicolonThrows() {
        var s = scan("&#65 rest")
        #expect(throws: XMLParserError.self) {
            try s.readCharRef()
        }
    }

    @Test func noDigitsThrows() {
        var s = scan("&#;rest")
        #expect(throws: XMLParserError.self) {
            try s.readCharRef()
        }
    }

    @Test func nonCharValueThrows() {
        var s = scan("&#0;rest")
        #expect(throws: XMLParserError.self) {
            try s.readCharRef()
        }
    }

    @Test func surrogateValueThrows() {
        var s = scan("&#55296;rest") // U+D800
        #expect(throws: XMLParserError.self) {
            try s.readCharRef()
        }
    }
}

@Suite("Scanner XML declaration")
struct ScannerXMLDeclTests {
    @Test func readXMLDecl() throws {
        var s = scan("<?xml version=\"1.0\"?>rest")
        try s.readXMLDecl()
        #expect(s.peek() == 0x72)
    }

    @Test func readXMLDeclWithEncoding() throws {
        var s = scan("<?xml version=\"1.0\" encoding=\"UTF-8\"?>rest")
        try s.readXMLDecl()
        #expect(s.peek() == 0x72)
    }

    @Test func unterminatedXMLDeclThrows() {
        var s = scan("<?xml version=\"1.0\"")
        #expect(throws: XMLParserError.self) {
            try s.readXMLDecl()
        }
    }

    @Test func missingVersionThrows() {
        var s = scan("<?xml?>")
        #expect(throws: XMLParserError.self) {
            try s.readXMLDecl()
        }
    }

    @Test func badVersionThrows() {
        var s = scan("<?xml version=\"2.0\"?>")
        #expect(throws: XMLParserError.self) {
            try s.readXMLDecl()
        }
    }

    @Test func encodingBeforeVersionThrows() {
        var s = scan("<?xml encoding=\"UTF-8\" version=\"1.0\"?>")
        #expect(throws: XMLParserError.self) {
            try s.readXMLDecl()
        }
    }

    @Test func unknownPseudoAttrThrows() {
        var s = scan("<?xml version=\"1.0\" foo=\"bar\"?>")
        #expect(throws: XMLParserError.self) {
            try s.readXMLDecl()
        }
    }

    @Test func badStandaloneThrows() {
        var s = scan("<?xml version=\"1.0\" standalone=\"maybe\"?>")
        #expect(throws: XMLParserError.self) {
            try s.readXMLDecl()
        }
    }

    @Test func noSpaceBetweenPseudoAttrsThrows() {
        var s = scan("<?xml version=\"1.0\"encoding=\"UTF-8\"?>")
        #expect(throws: XMLParserError.self) {
            try s.readXMLDecl()
        }
    }
}

@Suite("Scanner matches")
struct ScannerMatchesTests {
    @Test func matchesAtStart() {
        let s = scan("abc")
        #expect(s.matches([0x61, 0x62]))
    }

    @Test func matchesFailsOnMismatch() {
        let s = scan("abc")
        #expect(!s.matches([0x61, 0x63]))
    }

    @Test func matchesTooLong() {
        let s = scan("ab")
        #expect(!s.matches([0x61, 0x62, 0x63]))
    }
}
