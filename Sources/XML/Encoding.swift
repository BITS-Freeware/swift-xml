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

}
