// EncodingDetection.swift
// swift-xml
//
// Encoding detection and the declaration scan, split out of
// Encoding.swift (roadmap M9 step 5): the byte-order mark, the
// encoding declaration, and the helpers they use.

import Foundation

extension Encoding {
    // MARK: - Detection helpers

    static func bomEncoding(_ bytes: [UInt8]) -> Encoding? {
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
    static func encodingDeclarationName(_ bytes: [UInt8]) -> String? {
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
    static func encodingDeclarationNameIsComplete(_ bytes: [UInt8]) -> Bool {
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
    static func declaredEncodingName(from bytes: [UInt8], using encoding: Encoding) -> String? {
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
    static func declaredEncodingNameIsComplete(from bytes: [UInt8], using encoding: Encoding) -> Bool {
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

    static func isScalarWhitespace(_ c: UInt32) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D
    }

    static func indexOfScalars(_ haystack: [UInt32], _ needle: [UInt32]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let last = haystack.count - needle.count
        for i in 0...last {
            if Array(haystack[i..<(i + needle.count)]) == needle { return i }
        }
        return nil
    }

    static func isASCIIWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
    }

    /// Find the first occurrence of `needle` in `haystack`.
    static func indexOf(_ haystack: [UInt8], _ needle: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let last = haystack.count - needle.count
        for i in 0...last {
            if Array(haystack[i..<(i + needle.count)]) == needle { return i }
        }
        return nil
    }

    static func encoding(named name: String) -> Encoding? {
        let n = name.uppercased()
        switch n {
        case "UTF-8", "UTF8": return .utf8
        case "UTF-16", "UTF16": return .utf16
        case "ISO-8859-1", "ISO88591", "LATIN1", "LATIN-1": return .iso88591
        case "US-ASCII", "ASCII": return .usAscii
        default: return nil
        }
    }
}
