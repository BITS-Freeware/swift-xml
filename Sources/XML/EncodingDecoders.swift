// EncodingDecoders.swift
// swift-xml
//
// The UTF-8, UTF-16, ISO-8859-1, and US-ASCII decoders, split out of
// Encoding.swift (roadmap M9 step 5).

import Foundation

extension Encoding {
    // MARK: - Decoders

    static func utf8ByteWidth(_ c: UInt32) -> Int {
        switch c {
        case 0...0x7F: return 1
        case 0x80...0x7FF: return 2
        case 0x800...0xFFFF: return 3
        default: return 4
        }
    }

    func decodeUTF8(_ bytes: [UInt8]) throws -> [UInt32] {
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
    func decodeUTF8Prefix(_ bytes: [UInt8]) throws -> (scalars: [UInt32], consumed: Int) {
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

    func decodeUTF16(_ bytes: [UInt8]) throws -> [UInt32] {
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
    func decodeUTF16Prefix(_ bytes: [UInt8], utf16Endian: inout Bool?) throws -> (scalars: [UInt32], consumed: Int) {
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

    func decodeISO88591(_ bytes: [UInt8]) -> [UInt32] {
        // Every byte maps to the same code point.
        var scalars: [UInt32] = []
        scalars.reserveCapacity(bytes.count)
        for b in bytes {
            scalars.append(UInt32(b))
        }
        return scalars
    }

    func decodeUSASCII(_ bytes: [UInt8]) throws -> [UInt32] {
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
