// EncodingTests.swift
// Unit tests for encoding detection and decoding.

import Testing
@testable import XML

@Suite("Encoding detection")
struct EncodingDetectionTests {
    // BOM detection.

    @Test func utf8BOM() throws {
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF, 0x3C, 0x3F]
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .utf8)
    }

    @Test func utf16BEBOM() throws {
        let bytes: [UInt8] = [0xFE, 0xFF, 0x00, 0x3C]
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .utf16)
    }

    @Test func utf16LEBOM() throws {
        let bytes: [UInt8] = [0xFF, 0xFE, 0x3C, 0x00]
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .utf16)
    }

    // Default is UTF-8.

    @Test func defaultIsUTF8() throws {
        let bytes: [UInt8] = [0x3C, 0x78, 0x6D, 0x6C]
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .utf8)
    }

    // Encoding declaration.

    @Test func encodingDeclarationUTF16() throws {
        // <?xml version="1.0" encoding="UTF-16"?>
        let bytes: [UInt8] = Array("<?xml version=\"1.0\" encoding=\"UTF-16\"?>".utf8)
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .utf16)
    }

    @Test func encodingDeclarationISO88591() throws {
        let bytes: [UInt8] = Array("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?>".utf8)
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .iso88591)
    }

    @Test func encodingDeclarationUSASCII() throws {
        let bytes: [UInt8] = Array("<?xml version=\"1.0\" encoding=\"US-ASCII\"?>".utf8)
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .usAscii)
    }

    @Test func encodingDeclarationCaseInsensitive() throws {
        let bytes: [UInt8] = Array("<?xml version=\"1.0\" encoding=\"utf-8\"?>".utf8)
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .utf8)
    }

    @Test func noEncodingDeclarationDefaultsToUTF8() throws {
        let bytes: [UInt8] = Array("<?xml version=\"1.0\"?>".utf8)
        let enc = Encoding.detect(from: bytes)
        #expect(enc == .utf8)
    }
}

@Suite("Encoding detection (validated)")
struct EncodingDetectionValidatedTests {
    @Test func utf8NoDeclaration() throws {
        let bytes: [UInt8] = Array("<?xml version=\"1.0\"?><r/>".utf8)
        #expect(try Encoding.detectValidated(from: bytes) == .utf8)
    }

    @Test func utf8BOMNoDeclaration() throws {
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("<?xml version=\"1.0\"?><r/>".utf8)
        #expect(try Encoding.detectValidated(from: bytes) == .utf8)
    }

    @Test func utf8BOMMatchingDeclaration() throws {
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("<?xml version=\"1.0\" encoding=\"UTF-8\"?><r/>".utf8)
        #expect(try Encoding.detectValidated(from: bytes) == .utf8)
    }

    @Test func utf16BEBOMMatchingDeclaration() throws {
        // BOM + <?xml version="1.0" encoding="UTF-16"?> in UTF-16BE.
        let decl = "<?xml version=\"1.0\" encoding=\"UTF-16\"?>"
        var bytes: [UInt8] = [0xFE, 0xFF]
        for u in decl.utf16 { bytes.append(UInt8(u & 0xFF)); bytes.append(UInt8(u >> 8)) }
        #expect(try Encoding.detectValidated(from: bytes) == .utf16)
    }

    @Test func bomMismatchThrowsBadEncoding() {
        // UTF-8 BOM but declaration says ISO-8859-1.
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><r/>".utf8)
        #expect(throws: XMLParserError.self) {
            try Encoding.detectValidated(from: bytes)
        }
    }

    @Test func unsupportedEncodingThrows() {
        let bytes: [UInt8] = Array("<?xml version=\"1.0\" encoding=\"EBCDIC\"?><r/>".utf8)
        #expect(throws: XMLParserError.self) {
            try Encoding.detectValidated(from: bytes)
        }
    }

    @Test func utf16BOMNoDeclaration() throws {
        // UTF-16BE BOM, no declaration.
        let decl = "<?xml version=\"1.0\"?>"
        var bytes: [UInt8] = [0xFE, 0xFF]
        for u in decl.utf16 { bytes.append(UInt8(u & 0xFF)); bytes.append(UInt8(u >> 8)) }
        #expect(try Encoding.detectValidated(from: bytes) == .utf16)
    }
}

@Suite("UTF-8 decoding")
struct UTF8DecodeTests {
    @Test func asciiDecodes() throws {
        let bytes: [UInt8] = Array("hello".utf8)
        let doc = try Encoding.utf8.decode(bytes)
        #expect(doc.scalars == [0x68, 0x65, 0x6C, 0x6C, 0x6F])
    }

    @Test func twoByteSequence() throws {
        // é = U+00E9 = 0xC3 0xA9
        let bytes: [UInt8] = [0xC3, 0xA9]
        let doc = try Encoding.utf8.decode(bytes)
        #expect(doc.scalars == [0xE9])
    }

    @Test func threeByteSequence() throws {
        // € = U+20AC = 0xE2 0x82 0xAC
        let bytes: [UInt8] = [0xE2, 0x82, 0xAC]
        let doc = try Encoding.utf8.decode(bytes)
        #expect(doc.scalars == [0x20AC])
    }

    @Test func fourByteSequence() throws {
        // 😀 = U+1F600 = 0xF0 0x9F 0x98 0x80
        let bytes: [UInt8] = [0xF0, 0x9F, 0x98, 0x80]
        let doc = try Encoding.utf8.decode(bytes)
        #expect(doc.scalars == [0x1F600])
    }

    @Test func bomIsStripped() throws {
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF, 0x41]
        let doc = try Encoding.utf8.decode(bytes)
        #expect(doc.scalars == [0x41])
    }

    @Test func invalidLeadByteThrows() {
        let bytes: [UInt8] = [0x80]
        #expect(throws: XMLParserError.self) {
            try Encoding.utf8.decode(bytes)
        }
    }

    @Test func truncatedSequenceThrows() {
        let bytes: [UInt8] = [0xC3]
        #expect(throws: XMLParserError.self) {
            try Encoding.utf8.decode(bytes)
        }
    }

    @Test func overlongEncodingThrows() {
        // 0xC0 0x80 is an overlong encoding of NUL.
        let bytes: [UInt8] = [0xC0, 0x80]
        #expect(throws: XMLParserError.self) {
            try Encoding.utf8.decode(bytes)
        }
    }

    @Test func surrogateThrows() {
        // 0xED 0xA0 0x80 encodes U+D800, a surrogate.
        let bytes: [UInt8] = [0xED, 0xA0, 0x80]
        #expect(throws: XMLParserError.self) {
            try Encoding.utf8.decode(bytes)
        }
    }
}

@Suite("UTF-16 decoding")
struct UTF16DecodeTests {
    @Test func bigEndianBOM() throws {
        // BOM FE FF, then U+0041 (A) = 0x00 0x41
        let bytes: [UInt8] = [0xFE, 0xFF, 0x00, 0x41]
        let doc = try Encoding.utf16.decode(bytes)
        #expect(doc.scalars == [0x41])
    }

    @Test func littleEndianBOM() throws {
        // BOM FF FE, then U+0041 (A) = 0x41 0x00
        let bytes: [UInt8] = [0xFF, 0xFE, 0x41, 0x00]
        let doc = try Encoding.utf16.decode(bytes)
        #expect(doc.scalars == [0x41])
    }

    @Test func surrogatePair() throws {
        // U+1F600 = D83D DE00. Big-endian: FE FF D8 3D DE 00
        let bytes: [UInt8] = [0xFE, 0xFF, 0xD8, 0x3D, 0xDE, 0x00]
        let doc = try Encoding.utf16.decode(bytes)
        #expect(doc.scalars == [0x1F600])
    }

    @Test func loneSurrogateThrows() {
        // D800 with no low surrogate.
        let bytes: [UInt8] = [0xFE, 0xFF, 0xD8, 0x00]
        #expect(throws: XMLParserError.self) {
            try Encoding.utf16.decode(bytes)
        }
    }
}

@Suite("ISO-8859-1 and US-ASCII decoding")
struct SingleByteDecodeTests {
    @Test func iso88591Decodes() throws {
        let bytes: [UInt8] = [0x41, 0xE9, 0x20]
        let doc = try Encoding.iso88591.decode(bytes)
        #expect(doc.scalars == [0x41, 0xE9, 0x20])
    }

    @Test func usASCIIRejectsHighByte() {
        let bytes: [UInt8] = [0x41, 0x80]
        #expect(throws: XMLParserError.self) {
            try Encoding.usAscii.decode(bytes)
        }
    }

    @Test func usASCIIDecodes() throws {
        let bytes: [UInt8] = [0x41, 0x42, 0x43]
        let doc = try Encoding.usAscii.decode(bytes)
        #expect(doc.scalars == [0x41, 0x42, 0x43])
    }
}

@Suite("Byte width")
struct ByteWidthTests {
    @Test func utf8Widths() {
        #expect(Encoding.utf8.byteWidth(of: 0x41) == 1)
        #expect(Encoding.utf8.byteWidth(of: 0xE9) == 2)
        #expect(Encoding.utf8.byteWidth(of: 0x20AC) == 3)
        #expect(Encoding.utf8.byteWidth(of: 0x1F600) == 4)
    }

    @Test func utf16Widths() {
        #expect(Encoding.utf16.byteWidth(of: 0x41) == 2)
        #expect(Encoding.utf16.byteWidth(of: 0x1F600) == 4)
    }

    @Test func singleByteWidths() {
        #expect(Encoding.iso88591.byteWidth(of: 0x41) == 1)
        #expect(Encoding.usAscii.byteWidth(of: 0x41) == 1)
    }
}
