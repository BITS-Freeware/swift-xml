// ProductionsTests.swift
// Unit tests for the XML 1.0 character productions.

import Testing
@testable import XML

@Suite("Char production")
struct CharTests {
    // Char ::= #x9 | #xA | #xD | [#x20-#xD7FF] | [#xE000-#xFFFD] | [#x10000-#x10FFFF]

    @Test func tabIsChar() {
        #expect(Productions.isChar(0x09))
    }

    @Test func newlineIsChar() {
        #expect(Productions.isChar(0x0A))
    }

    @Test func carriageReturnIsChar() {
        #expect(Productions.isChar(0x0D))
    }

    @Test func spaceIsChar() {
        #expect(Productions.isChar(0x20))
    }

    @Test func asciiRangeIsChar() {
        for c in UInt32(0x20)...UInt32(0x7F) {
            #expect(Productions.isChar(c), "0x\(String(c, radix: 16)) should be Char")
        }
    }

    @Test func latin1RangeIsChar() {
        for c in UInt32(0xA0)...UInt32(0xD7FF) {
            #expect(Productions.isChar(c), "0x\(String(c, radix: 16)) should be Char")
        }
    }

    @Test func supplementaryPlaneIsChar() {
        #expect(Productions.isChar(0x10000))
        #expect(Productions.isChar(0x10FFFF))
        #expect(Productions.isChar(0xE000))
        #expect(Productions.isChar(0xFFFD))
    }

    @Test func nullIsNotChar() {
        #expect(!Productions.isChar(0x00))
    }

    @Test func controlCharsAreNotChar() {
        for c: UInt32 in [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
                  0x0B, 0x0C, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x13,
                  0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B,
                  0x1C, 0x1D, 0x1E, 0x1F] {
            #expect(!Productions.isChar(c), "0x\(String(c, radix: 16)) should not be Char")
        }
    }

    @Test func surrogatesAreNotChar() {
        for c in UInt32(0xD800)...UInt32(0xDFFF) {
            #expect(!Productions.isChar(c), "0x\(String(c, radix: 16)) should not be Char")
        }
    }

    @Test func fffeAndffffAreNotChar() {
        #expect(!Productions.isChar(0xFFFE))
        #expect(!Productions.isChar(0xFFFF))
    }

    @Test func beyondMaxIsNotChar() {
        #expect(!Productions.isChar(0x110000))
    }
}

@Suite("NameStartChar production")
struct NameStartCharTests {
    // NameStartChar ::= ":" | [A-Z] | "_" | [a-z] |
    //   [\u00C0-\u00D6] | [\u00D8-\u00F6] | [\u00F8-\u02FF] |
    //   [\u0370-\u037D] | [\u037F-\u1FFF] | [\u200C-\u200D] |
    //   [\u2070-\u218F] | [\u2C00-\u2FEF] | [\u3001-\uD7FF] |
    //   [\uF900-\uFDCF] | [\uFDF0-\uFFFD] |
    //   [\u10000-\uEFFFF]

    @Test func colonIsNameStart() {
        #expect(Productions.isNameStartChar(0x3A)) // :
    }

    @Test func underscoreIsNameStart() {
        #expect(Productions.isNameStartChar(0x5F)) // _
    }

    @Test func uppercaseLettersAreNameStart() {
        for c in UInt32(0x41)...UInt32(0x5A) { // A-Z
            #expect(Productions.isNameStartChar(c))
        }
    }

    @Test func lowercaseLettersAreNameStart() {
        for c in UInt32(0x61)...UInt32(0x7A) { // a-z
            #expect(Productions.isNameStartChar(c))
        }
    }

    @Test func latin1NameStartRanges() {
        for c in UInt32(0xC0)...UInt32(0xD6) { #expect(Productions.isNameStartChar(c)) }
        for c in UInt32(0xD8)...UInt32(0xF6) { #expect(Productions.isNameStartChar(c)) }
        for c in UInt32(0xF8)...UInt32(0x2FF) { #expect(Productions.isNameStartChar(c)) }
    }

    @Test func greekNameStartRanges() {
        for c in UInt32(0x370)...UInt32(0x37D) { #expect(Productions.isNameStartChar(c)) }
        for c in UInt32(0x37F)...UInt32(0x1FFF) { #expect(Productions.isNameStartChar(c)) }
    }

    @Test func zeroWidthJoinersAreNameStart() {
        #expect(Productions.isNameStartChar(0x200C))
        #expect(Productions.isNameStartChar(0x200D))
    }

    @Test func supplementaryNameStart() {
        #expect(Productions.isNameStartChar(0x10000))
        #expect(Productions.isNameStartChar(0xEFFFF))
    }

    @Test func digitsAreNotNameStart() {
        for c in UInt32(0x30)...UInt32(0x39) { // 0-9
            #expect(!Productions.isNameStartChar(c))
        }
    }

    @Test func hyphenIsNotNameStart() {
        #expect(!Productions.isNameStartChar(0x2D)) // -
    }

    @Test func periodIsNotNameStart() {
        #expect(!Productions.isNameStartChar(0x2E)) // .
    }

    @Test func spaceIsNotNameStart() {
        #expect(!Productions.isNameStartChar(0x20))
    }

    @Test func d7IsNotNameStart() {
        #expect(!Productions.isNameStartChar(0xD7)) // × (multiplication sign)
    }

    @Test func f7IsNotNameStart() {
        #expect(!Productions.isNameStartChar(0xF7)) // ÷ (division sign)
    }
}

@Suite("NameChar production")
struct NameCharTests {
    // NameChar ::= NameStartChar | "-" | "." | [0-9] | "\u00B7" |
    //   [\u0300-\u036F] | [\u203F-\u2040]

    @Test func hyphenIsNameChar() {
        #expect(Productions.isNameChar(0x2D))
    }

    @Test func periodIsNameChar() {
        #expect(Productions.isNameChar(0x2E))
    }

    @Test func digitsAreNameChar() {
        for c in UInt32(0x30)...UInt32(0x39) {
            #expect(Productions.isNameChar(c))
        }
    }

    @Test func middleDotIsNameChar() {
        #expect(Productions.isNameChar(0x00B7)) // ·
    }

    @Test func combiningMarksAreNameChar() {
        for c in UInt32(0x0300)...UInt32(0x036F) {
            #expect(Productions.isNameChar(c))
        }
    }

    @Test func zeroWidthSpaceIsNameChar() {
        #expect(Productions.isNameChar(0x203F))
        #expect(Productions.isNameChar(0x2040))
    }

    @Test func nameStartCharsAreNameChars() {
        #expect(Productions.isNameChar(0x41)) // A
        #expect(Productions.isNameChar(0x61)) // a
        #expect(Productions.isNameChar(0x5F)) // _
        #expect(Productions.isNameChar(0x3A)) // :
    }

    @Test func spaceIsNotNameChar() {
        #expect(!Productions.isNameChar(0x20))
    }

    @Test func nullIsNotNameChar() {
        #expect(!Productions.isNameChar(0x00))
    }
}

@Suite("Name production")
struct NameTests {
    // Name ::= NameStartChar (NameChar)*

    @Test func singleNameStartCharIsName() {
        #expect(Productions.isName("a"))
        #expect(Productions.isName("A"))
        #expect(Productions.isName("_"))
        #expect(Productions.isName(":"))
    }

    @Test func multiCharNameIsName() {
        #expect(Productions.isName("abc"))
        #expect(Productions.isName("a-b.c_1"))
        #expect(Productions.isName("xml:ns"))
    }

    @Test func emptyStringIsNotName() {
        #expect(!Productions.isName(""))
    }

    @Test func nameStartingWithDigitIsNotName() {
        #expect(!Productions.isName("1abc"))
    }

    @Test func nameStartingWithHyphenIsNotName() {
        #expect(!Productions.isName("-abc"))
    }

    @Test func nameStartingWithPeriodIsNotName() {
        #expect(!Productions.isName(".abc"))
    }

    @Test func nameWithSpaceIsNotName() {
        #expect(!Productions.isName("a b"))
    }

    @Test func nameWithNullIsNotName() {
        #expect(!Productions.isName("a\u{0}b"))
    }
}
