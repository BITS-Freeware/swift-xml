// swift-xml: encoding detection and decoding.
//
// The encoding is detected from the byte-order mark and the `encoding`
// declaration in the XML declaration, then the byte stream is decoded into an
// array of Unicode scalar values. Line endings are normalized to `\n` during
// decoding. The byte width of each scalar is recomputed from the encoding and
// the scalar value so the scanner can track the original byte offset.

import Foundation

/// The encodings the parser supports.
public enum Encoding: Equatable, Sendable {
    case utf8
    case utf16
    case iso88591
    case usAscii

    /// A human-readable name for the encoding.
    public var name: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf16: return "UTF-16"
        case .iso88591: return "ISO-8859-1"
        case .usAscii: return "US-ASCII"
        }
    }
}

/// A decoded document: the scalar values and the detected encoding.
public struct DecodedDocument {
    /// The Unicode scalar values of the document, with line endings
    /// normalized to `\n`.
    public let scalars: [UInt32]
    /// The encoding the document was decoded with.
    public let encoding: Encoding
}

extension Encoding {
    /// Detect the encoding from the raw bytes.
    ///
    /// The byte-order mark is checked first. If there is no BOM, the `encoding`
    /// declaration in the XML declaration (which is ASCII) is read from the
    /// first bytes. If neither is present, UTF-8 is assumed.
    public static func detect(from bytes: [UInt8]) -> Encoding {
        if let bom = bomEncoding(bytes) { return bom }
        if let name = encodingDeclarationName(bytes) {
            return encoding(named: name) ?? .utf8
        }
        return .utf8
    }

    /// Whether the raw bytes carry a complete XML declaration's encoding
    /// name, or the declaration is not present at all. A detection prefix
    /// that ends inside the declaration's `encoding="..."` value cannot tell
    /// yet whether the document declares an encoding: the incremental input
    /// layer (roadmap M9 step 2) collects more bytes before running detection
    /// so a BOM-versus-declaration mismatch is not missed. Returns `true`
    /// when there is no `encoding` declaration to read (no declaration, or a
    /// declaration without one), and `false` when the prefix ends mid-way
    /// through an `encoding` value.
    public static func encodingDeclarationComplete(_ bytes: [UInt8]) -> Bool {
        // Find the declaration's encoding value the same way detection does,
        // but report whether the quoted (or unquoted) value is complete.
        let bom = bomEncoding(bytes)
        if let bom {
            return declaredEncodingNameIsComplete(from: bytes, using: bom)
        }
        return encodingDeclarationNameIsComplete(bytes)
    }

    /// Detect the encoding from the raw bytes and validate it against the
    /// XML declaration.
    ///
    /// Unlike `detect(from:)`, this method enforces the well-formedness
    /// constraints on the encoding declaration:
    /// - If a byte-order mark is present and the declaration names a
    ///   different encoding, the document is not well-formed (`.badEncoding`).
    /// - If the declaration names an encoding the parser does not support,
    ///   the document is rejected (`.unsupportedEncoding`).
    ///
    /// - Returns: the encoding to decode the document with.
    /// - Throws: `XMLParserError` with `.badEncoding` or `.unsupportedEncoding`.
    public static func detectValidated(from bytes: [UInt8]) throws -> Encoding {
        let bom = bomEncoding(bytes)
        if let bom {
            // A BOM is present. If there is also a declaration, it must name
            // the same encoding.
            if let declaredName = declaredEncodingName(from: bytes, using: bom) {
                guard let declared = encoding(named: declaredName) else {
                    throw XMLParserError(code: .unsupportedEncoding, line: 1, column: 1,
                                          byteOffset: 0, message: "unsupported encoding '\(declaredName)'")
                }
                guard declared == bom else {
                    throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                          byteOffset: 0, message: "BOM indicates \(bom.name) but declaration says \(declaredName)")
                }
            }
            return bom
        }
        // No BOM.
        if let declaredName = encodingDeclarationName(bytes) {
            guard let declared = encoding(named: declaredName) else {
                throw XMLParserError(code: .unsupportedEncoding, line: 1, column: 1,
                                      byteOffset: 0, message: "unsupported encoding '\(declaredName)'")
            }
            return declared
        }
        return .utf8
    }

    /// Decode the raw bytes into scalar values, normalizing line endings to
    /// `\n`.
    ///
    /// - Returns: the decoded document.
    /// - Throws: `XMLParserError` with `.badEncoding` if a byte sequence is not
    ///   valid in the declared encoding.
    public func decode(_ bytes: [UInt8]) throws -> DecodedDocument {
        let scalars: [UInt32]
        switch self {
        case .utf8:
            scalars = try decodeUTF8(bytes)
        case .utf16:
            scalars = try decodeUTF16(bytes)
        case .iso88591:
            scalars = decodeISO88591(bytes)
        case .usAscii:
            scalars = try decodeUSASCII(bytes)
        }
        return DecodedDocument(scalars: Encoding.normalizeLineEndings(scalars),
                               encoding: self)
    }

    /// Decode the raw bytes into scalar values WITHOUT normalizing line
    /// endings. The incremental input layer (roadmap M9 step 2) uses this and
    /// does its own line-ending normalization across chunk boundaries, so a
    /// CRLF pair split across two chunks normalizes to one LF, not two.
    func decodeRaw(_ bytes: [UInt8]) throws -> [UInt32] {
        switch self {
        case .utf8:
            return try decodeUTF8(bytes)
        case .utf16:
            return try decodeUTF16(bytes)
        case .iso88591:
            return decodeISO88591(bytes)
        case .usAscii:
            return try decodeUSASCII(bytes)
        }
    }

    /// Decode as many whole characters as the bytes allow and report how
    /// many bytes were consumed. An incomplete trailing character sequence
    /// (a chunk boundary split a multi-byte character) is NOT decoded and
    /// NOT counted as consumed: the caller holds those bytes and prepends
    /// them to the next chunk. Line endings are NOT normalized here (the
    /// incremental input layer normalizes across chunk boundaries itself).
    /// `utf16Endian` is the caller's UTF-16 endianness state: nil until the
    /// byte-order mark fixes it, then the order for the rest of the document.
    /// Throws only for a sequence that is invalid even when complete (a bad
    /// lead byte, an invalid code point), never for a truncated tail.
    func decodeRawPrefix(_ bytes: [UInt8], utf16Endian: inout Bool?) throws -> (scalars: [UInt32], consumed: Int) {
        switch self {
        case .utf8:
            return try decodeUTF8Prefix(bytes)
        case .utf16:
            return try decodeUTF16Prefix(bytes, utf16Endian: &utf16Endian)
        case .iso88591:
            // Every byte is one character; nothing is ever truncated.
            return (decodeISO88591(bytes), bytes.count)
        case .usAscii:
            return (try decodeUSASCII(bytes), bytes.count)
        }
    }

    /// The number of bytes one scalar of value `c` occupies in this encoding.
    ///
    /// Used by the scanner to track the original byte offset.
    public func byteWidth(of c: UInt32) -> Int {
        switch self {
        case .utf8:
            return Encoding.utf8ByteWidth(c)
        case .utf16:
            return c <= 0xFFFF ? 2 : 4
        case .iso88591, .usAscii:
            return 1
        }
    }

    // MARK: - Detection helpers

    private static func bomEncoding(_ bytes: [UInt8]) -> Encoding? {
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            return .utf8
        }
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
            return .utf16
        }
        if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            return .utf16
        }
        return nil
    }

    /// Read the `encoding` declaration from the first bytes, treating them as
    /// ASCII (the XML declaration is ASCII). Returns `nil` if there is no XML
    /// declaration or no `encoding` declaration.
    private static func encodingDeclarationName(_ bytes: [UInt8]) -> String? {
        // The XML declaration must start with "<?xml".
        guard bytes.count >= 5 else { return nil }
        let prefix: [UInt8] = [0x3C, 0x3F, 0x78, 0x6D, 0x6C] // "<?xml"
        guard Array(bytes.prefix(5)) == prefix else { return nil }

        // Scan the first bytes for the "encoding" keyword.
        let scan = Array(bytes.prefix(200))
        let keyword: [UInt8] = Array("encoding".utf8)
        guard let kwStart = Encoding.indexOf(scan, keyword) else { return nil }

        // After the keyword: S* Eq S* (NameChar)* Eq, where Eq is '=', '"',
        // or "'".
        var i = kwStart + keyword.count
        // Skip whitespace.
        while i < scan.count, isASCIIWhitespace(scan[i]) { i += 1 }
        guard i < scan.count else { return nil }
        // The next character must be '='.
        let eq = scan[i]
        guard eq == 0x3D /* = */ else {
            return nil
        }
        i += 1
        // Skip whitespace after the '='.
        while i < scan.count, isASCIIWhitespace(scan[i]) { i += 1 }
        guard i < scan.count else { return nil }
        // If the value is quoted, read until the matching quote.
        let quote = scan[i]
        if quote == 0x22 || quote == 0x27 {
            i += 1
            var name = ""
            while i < scan.count, scan[i] != quote {
                name.append(Character(UnicodeScalar(scan[i])))
                i += 1
            }
            return name.isEmpty ? nil : name
        }
        // Unquoted: read until '>', '?', or whitespace.
        var name = ""
        while i < scan.count {
            let b = scan[i]
            if b == 0x3E || b == 0x3F || isASCIIWhitespace(b) { break }
            name.append(Character(UnicodeScalar(b)))
            i += 1
        }
        return name.isEmpty ? nil : name
    }

    /// Whether an ASCII (no-BOM) declaration's `encoding` value is complete
    /// in `bytes`: `true` when there is no declaration, no `encoding`
    /// keyword, or the value's closing delimiter is present; `false` when the
    /// bytes end inside the `encoding` value (a quoted value with no closing
    /// quote, or an unquoted value cut off by the prefix).
    private static func encodingDeclarationNameIsComplete(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 5 else { return true }
        let prefix: [UInt8] = [0x3C, 0x3F, 0x78, 0x6D, 0x6C] // "<?xml"
        guard Array(bytes.prefix(5)) == prefix else { return true }
        let scan = Array(bytes.prefix(200))
        let keyword: [UInt8] = Array("encoding".utf8)
        guard let kwStart = Encoding.indexOf(scan, keyword) else { return true }
        var i = kwStart + keyword.count
        while i < scan.count, isASCIIWhitespace(scan[i]) { i += 1 }
        guard i < scan.count, scan[i] == 0x3D else { return true } // no '=' yet: not an encoding decl
        i += 1
        while i < scan.count, isASCIIWhitespace(scan[i]) { i += 1 }
        guard i < scan.count else { return false } // ended right after '='
        let quote = scan[i]
        if quote == 0x22 || quote == 0x27 {
            i += 1
            while i < scan.count, scan[i] != quote { i += 1 }
            // Complete when the closing quote is present.
            return i < scan.count && scan[i] == quote
        }
        // Unquoted: complete when a delimiter ('>', '?', whitespace) ends it.
        while i < scan.count {
            let b = scan[i]
            if b == 0x3E || b == 0x3F || isASCIIWhitespace(b) { return true }
            i += 1
        }
        return false // ended inside the unquoted value
    }

    /// Read the `encoding` declaration from the first bytes, decoding them
    /// with the given encoding (used when a BOM indicates the encoding, e.g.
    /// UTF-16, so the raw bytes are not ASCII). Returns `nil` if there is no
    /// XML declaration or no `encoding` declaration.
    private static func declaredEncodingName(from bytes: [UInt8], using encoding: Encoding) -> String? {
        let prefix = Array(bytes.prefix(200))
        // Decode as many whole characters as the prefix allows: a detection
        // prefix can end mid-character, and a truncated tail must not stop
        // the scan (the declaration's encoding name is near the start).
        var utf16Endian: Bool?
        let scalars: [UInt32]
        do {
            (scalars, _) = try encoding.decodeRawPrefix(prefix, utf16Endian: &utf16Endian)
        } catch {
            return nil
        }
        // Strip a byte-order mark if present.
        var start = 0
        if let first = scalars.first, first == 0xFEFF { start = 1 }
        guard scalars.count - start >= 5 else { return nil }
        let s = Array(scalars[start...])
        let xmlPrefix: [UInt32] = [0x3C, 0x3F, 0x78, 0x6D, 0x6C] // "<?xml"
        guard Array(s.prefix(5)) == xmlPrefix else { return nil }
        let keyword: [UInt32] = Array("encoding".unicodeScalars).map { $0.value }
        guard let kwStart = indexOfScalars(s, keyword) else { return nil }
        var i = kwStart + keyword.count
        while i < s.count, isScalarWhitespace(s[i]) { i += 1 }
        guard i < s.count, s[i] == 0x3D else { return nil }
        i += 1
        while i < s.count, isScalarWhitespace(s[i]) { i += 1 }
        guard i < s.count else { return nil }
        let quote = s[i]
        if quote == 0x22 || quote == 0x27 {
            i += 1
            var name = ""
            while i < s.count, s[i] != quote {
                name.unicodeScalars.append(UnicodeScalar(s[i])!)
                i += 1
            }
            // A truncated prefix can end inside the quoted value: the
            // closing quote is missing, so the name is not readable yet.
            // Return nil (no declaration found) rather than a partial name.
            guard i < s.count, s[i] == quote else { return nil }
            return name.isEmpty ? nil : name
        }
        var name = ""
        while i < s.count {
            let c = s[i]
            if c == 0x3E || c == 0x3F || isScalarWhitespace(c) { break }
            name.unicodeScalars.append(UnicodeScalar(c)!)
            i += 1
        }
        return name.isEmpty ? nil : name
    }

    /// Whether a BOM-decoded declaration's `encoding` value is complete in
    /// `bytes`: `true` when there is no declaration, no `encoding` keyword,
    /// or the value's closing delimiter is present; `false` when the bytes end
    /// inside the `encoding` value. Used by the incremental input layer to
    /// decide whether it has collected enough bytes to run detection.
    private static func declaredEncodingNameIsComplete(from bytes: [UInt8], using encoding: Encoding) -> Bool {
        let prefix = Array(bytes.prefix(200))
        var utf16Endian: Bool?
        let scalars: [UInt32]
        do {
            (scalars, _) = try encoding.decodeRawPrefix(prefix, utf16Endian: &utf16Endian)
        } catch {
            return true // a decode error is not an incomplete declaration
        }
        var start = 0
        if let first = scalars.first, first == 0xFEFF { start = 1 }
        guard scalars.count - start >= 5 else { return true }
        let s = Array(scalars[start...])
        let xmlPrefix: [UInt32] = [0x3C, 0x3F, 0x78, 0x6D, 0x6C] // "<?xml"
        guard Array(s.prefix(5)) == xmlPrefix else { return true }
        let keyword: [UInt32] = Array("encoding".unicodeScalars).map { $0.value }
        guard let kwStart = indexOfScalars(s, keyword) else { return true }
        var i = kwStart + keyword.count
        while i < s.count, isScalarWhitespace(s[i]) { i += 1 }
        guard i < s.count, s[i] == 0x3D else { return true }
        i += 1
        while i < s.count, isScalarWhitespace(s[i]) { i += 1 }
        guard i < s.count else { return false }
        let quote = s[i]
        if quote == 0x22 || quote == 0x27 {
            i += 1
            while i < s.count, s[i] != quote { i += 1 }
            return i < s.count && s[i] == quote
        }
        while i < s.count {
            let c = s[i]
            if c == 0x3E || c == 0x3F || isScalarWhitespace(c) { return true }
            i += 1
        }
        return false
    }

    private static func isScalarWhitespace(_ c: UInt32) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D
    }

    private static func indexOfScalars(_ haystack: [UInt32], _ needle: [UInt32]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let last = haystack.count - needle.count
        for i in 0...last {
            if Array(haystack[i..<(i + needle.count)]) == needle { return i }
        }
        return nil
    }

    private static func isASCIIWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
    }

    /// Find the first occurrence of `needle` in `haystack`.
    private static func indexOf(_ haystack: [UInt8], _ needle: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let last = haystack.count - needle.count
        for i in 0...last {
            if Array(haystack[i..<(i + needle.count)]) == needle { return i }
        }
        return nil
    }

    private static func encoding(named name: String) -> Encoding? {
        let n = name.uppercased()
        switch n {
        case "UTF-8", "UTF8": return .utf8
        case "UTF-16", "UTF16": return .utf16
        case "ISO-8859-1", "ISO88591", "LATIN1", "LATIN-1": return .iso88591
        case "US-ASCII", "ASCII": return .usAscii
        default: return nil
        }
    }

    // MARK: - Decoders

    private static func utf8ByteWidth(_ c: UInt32) -> Int {
        switch c {
        case 0...0x7F: return 1
        case 0x80...0x7FF: return 2
        case 0x800...0xFFFF: return 3
        default: return 4
        }
    }

    private func decodeUTF8(_ bytes: [UInt8]) throws -> [UInt32] {
        var scalars: [UInt32] = []
        scalars.reserveCapacity(bytes.count)
        var i = 0
        // Strip a UTF-8 byte-order mark if present; it is not part of the
        // document.
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            i = 3
        }
        while i < bytes.count {
            let b0 = bytes[i]
            let width: Int
            var value: UInt32
            switch b0 {
            case 0x00...0x7F:
                width = 1; value = UInt32(b0)
            case 0xC0...0xDF:
                width = 2; value = UInt32(b0 & 0x1F)
            case 0xE0...0xEF:
                width = 3; value = UInt32(b0 & 0x0F)
            case 0xF0...0xF4:
                width = 4; value = UInt32(b0 & 0x07)
            default:
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i, message: "invalid UTF-8 lead byte")
            }
            guard i + width <= bytes.count else {
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i, message: "truncated UTF-8 sequence")
            }
            var ok = true
            for k in 1..<width {
                let cont = bytes[i + k]
                guard (cont & 0xC0) == 0x80 else { ok = false; break }
                value = (value << 6) | UInt32(cont & 0x3F)
            }
            guard ok else {
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i, message: "invalid UTF-8 continuation byte")
            }
            // Reject overlong encodings and surrogates.
            let minVal: UInt32
            switch width {
            case 2: minVal = 0x80
            case 3: minVal = 0x800
            case 4: minVal = 0x10000
            default: minVal = 0
            }
            if value < minVal || (0xD800...0xDFFF).contains(value) {
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i, message: "invalid UTF-8 code point")
            }
            scalars.append(value)
            i += width
        }
        return scalars
    }

    /// Decode as many whole UTF-8 characters as the bytes allow. An
    /// incomplete trailing sequence is not decoded and not counted as
    /// consumed: the caller holds those bytes for the next chunk. A
    /// sequence that is invalid even when complete (bad lead byte, bad
    /// continuation, overlong, surrogate) still throws.
    private func decodeUTF8Prefix(_ bytes: [UInt8]) throws -> (scalars: [UInt32], consumed: Int) {
        var scalars: [UInt32] = []
        scalars.reserveCapacity(bytes.count)
        var i = 0
        // Strip a UTF-8 byte-order mark if present; it is not part of the
        // document. A BOM split across chunks is held as a partial sequence
        // (the 3-byte check below only strips a complete one).
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            i = 3
        }
        while i < bytes.count {
            let b0 = bytes[i]
            let width: Int
            var value: UInt32
            switch b0 {
            case 0x00...0x7F:
                width = 1; value = UInt32(b0)
            case 0xC0...0xDF:
                width = 2; value = UInt32(b0 & 0x1F)
            case 0xE0...0xEF:
                width = 3; value = UInt32(b0 & 0x0F)
            case 0xF0...0xF4:
                width = 4; value = UInt32(b0 & 0x07)
            default:
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i, message: "invalid UTF-8 lead byte")
            }
            guard i + width <= bytes.count else {
                // The sequence is incomplete only because the chunk ended:
                // hold it back instead of throwing.
                return (scalars, i)
            }
            var ok = true
            for k in 1..<width {
                let cont = bytes[i + k]
                guard (cont & 0xC0) == 0x80 else { ok = false; break }
                value = (value << 6) | UInt32(cont & 0x3F)
            }
            guard ok else {
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i, message: "invalid UTF-8 continuation byte")
            }
            // Reject overlong encodings and surrogates.
            let minVal: UInt32
            switch width {
            case 2: minVal = 0x80
            case 3: minVal = 0x800
            case 4: minVal = 0x10000
            default: minVal = 0
            }
            if value < minVal || (0xD800...0xDFFF).contains(value) {
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i, message: "invalid UTF-8 code point")
            }
            scalars.append(value)
            i += width
        }
        return (scalars, i)
    }

    private func decodeUTF16(_ bytes: [UInt8]) throws -> [UInt32] {
        // Determine endianness from the BOM if present; otherwise assume the
        // platform's natural order is not reliable, so require a BOM.
        var bigEndian = false
        var start = 0
        if bytes.count >= 2 {
            if bytes[0] == 0xFE, bytes[1] == 0xFF { bigEndian = true; start = 2 }
            else if bytes[0] == 0xFF, bytes[1] == 0xFE { bigEndian = false; start = 2 }
            else {
                // No BOM: the spec requires one for UTF-16 without an encoding
                // declaration. We cannot reliably decode, so report an error.
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: 0, message: "UTF-16 document without a byte-order mark")
            }
        }
        guard bytes.count - start >= 2, (bytes.count - start) % 2 == 0 else {
            throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                  byteOffset: 0, message: "truncated UTF-16 stream")
        }
        var scalars: [UInt32] = []
        scalars.reserveCapacity((bytes.count - start) / 2)
        var i = start
        while i + 1 < bytes.count {
            let hi = UInt16(bytes[i])
            let lo = UInt16(bytes[i + 1])
            let unit = bigEndian ? (UInt32(hi) << 8) | UInt32(lo)
                                 : (UInt32(lo) << 8) | UInt32(hi)
            i += 2
            if (0xD800...0xDBFF).contains(unit) {
                guard i + 1 < bytes.count else {
                    throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                          byteOffset: i - 2, message: "unpaired high surrogate")
                }
                let hi2 = UInt16(bytes[i])
                let lo2 = UInt16(bytes[i + 1])
                let low = bigEndian ? (UInt32(hi2) << 8) | UInt32(lo2)
                                    : (UInt32(lo2) << 8) | UInt32(hi2)
                guard (0xDC00...0xDFFF).contains(low) else {
                    throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                          byteOffset: i - 2, message: "unpaired high surrogate")
                }
                let cp = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                scalars.append(cp)
                i += 2
                continue
            }
            guard !(0xD800...0xDFFF).contains(unit) else {
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i - 2, message: "lone surrogate in UTF-16 stream")
            }
            scalars.append(unit)
        }
        return scalars
    }

    /// Decode as many whole UTF-16 code units as the bytes allow, holding
    /// back an incomplete trailing unit (a chunk boundary can split a
    /// surrogate pair or a single unit). The byte-order mark is consumed
    /// once, on the first chunk that carries it; the endianness is fixed
    /// from it. A BOM split across two chunks is held as a partial sequence
    /// by the caller (an odd byte count is never decoded).
    private func decodeUTF16Prefix(_ bytes: [UInt8], utf16Endian: inout Bool?) throws -> (scalars: [UInt32], consumed: Int) {
        // The endianness and the start offset come from the BOM, which the
        // caller's held-back partial bytes keep intact across chunks: once
        // the BOM is seen it is stripped and the caller's `utf16Endian`
        // remembers the order for the rest of the document.
        var start = 0
        if utf16Endian == nil {
            guard bytes.count >= 2 else {
                // Not enough for a BOM yet: hold everything back.
                return ([], 0)
            }
            if bytes[0] == 0xFE, bytes[1] == 0xFF {
                utf16Endian = true; start = 2
            } else if bytes[0] == 0xFF, bytes[1] == 0xFE {
                utf16Endian = false; start = 2
            } else {
                // No BOM: the spec requires one for UTF-16 without an
                // encoding declaration.
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: 0, message: "UTF-16 document without a byte-order mark")
            }
        }
        let bigEndian = utf16Endian ?? false
        var scalars: [UInt32] = []
        scalars.reserveCapacity((bytes.count - start) / 2)
        var i = start
        while i + 1 < bytes.count {
            let hi = UInt16(bytes[i])
            let lo = UInt16(bytes[i + 1])
            let unit = bigEndian ? (UInt32(hi) << 8) | UInt32(lo)
                                 : (UInt32(lo) << 8) | UInt32(hi)
            i += 2
            if (0xD800...0xDBFF).contains(unit) {
                guard i + 1 < bytes.count else {
                    // The low half of the pair is in the next chunk: hold
                    // the high half back.
                    return (scalars, i - 2)
                }
                let hi2 = UInt16(bytes[i])
                let lo2 = UInt16(bytes[i + 1])
                let low = bigEndian ? (UInt32(hi2) << 8) | UInt32(lo2)
                                    : (UInt32(lo2) << 8) | UInt32(hi2)
                guard (0xDC00...0xDFFF).contains(low) else {
                    throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                          byteOffset: i - 2, message: "unpaired high surrogate")
                }
                let cp = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                scalars.append(cp)
                i += 2
                continue
            }
            guard !(0xD800...0xDFFF).contains(unit) else {
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i - 2, message: "lone surrogate in UTF-16 stream")
            }
            scalars.append(unit)
        }
        // An odd trailing byte is an incomplete unit: hold it back.
        return (scalars, i)
    }

    private func decodeISO88591(_ bytes: [UInt8]) -> [UInt32] {
        // Every byte maps to the same code point.
        var scalars: [UInt32] = []
        scalars.reserveCapacity(bytes.count)
        for b in bytes {
            scalars.append(UInt32(b))
        }
        return scalars
    }

    private func decodeUSASCII(_ bytes: [UInt8]) throws -> [UInt32] {
        var scalars: [UInt32] = []
        scalars.reserveCapacity(bytes.count)
        for (i, b) in bytes.enumerated() {
            guard b <= 0x7F else {
                throw XMLParserError(code: .badEncoding, line: 1, column: 1,
                                      byteOffset: i, message: "byte not valid US-ASCII")
            }
            scalars.append(UInt32(b))
        }
        return scalars
    }

    /// Normalize line endings to `\n`. A `\r\n` pair and a lone `\r` each
    /// become a single `\n`.
    static func normalizeLineEndings(_ scalars: [UInt32]) -> [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity(scalars.count)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c == 0x0D { // \r
                out.append(0x0A) // \n
                if i + 1 < scalars.count, scalars[i + 1] == 0x0A { i += 1 }
            } else {
                out.append(c)
            }
            i += 1
        }
        return out
    }
}
