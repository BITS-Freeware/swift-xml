// CodableOptions.swift
// swift-xml
//
// Strategies for the Codable bridge (roadmap M9, step 1): how to map a key
// to an attribute versus a child element, how to encode text content, and
// how to encode and decode Date and Data values.

import Foundation

/// Where a keyed property's value is written.
public enum XMLNodeStrategy: Sendable {
    /// A child element whose name is the key; the value is its text content.
    case element
    /// An attribute whose name is the key; the value is its string form.
    case attribute
}

/// How a `Date` is written.
public enum XMLDateStrategy {
    /// Seconds since 1970 (the default).
    case secondsSince1970
    /// Milliseconds since 1970.
    case millisecondsSince1970
    /// ISO 8601 (with fractional seconds).
    case iso8601
    /// A custom closure that renders the date as a string.
    case custom((Date) -> String)
}

/// How a `Data` value is written.
public enum XMLDataStrategy {
    /// Base64 (the default).
    case base64
    /// A custom closure that renders the data as a string.
    case custom((Data) -> String)
}

/// How to decode a `Date`.
public enum XMLDateDecodingStrategy {
    /// Seconds since 1970 (the default).
    case secondsSince1970
    /// Milliseconds since 1970.
    case millisecondsSince1970
    /// ISO 8601 parsed by `ISO8601DateFormatter` (with and without fractional seconds).
    case iso8601
    /// A custom closure that parses the string.
    case custom((String) -> Date?)
}

/// How to decode a `Data` value.
public enum XMLDataDecodingStrategy {
    /// Base64 (the default).
    case base64
    /// A custom closure that parses the string.
    case custom((String) -> Data?)
}

/// Ordering of dictionary entries in encoded output.
public enum XMLDictionaryKeyOrder {
    /// Sort keys lexicographically (the default; deterministic output).
    case sorted
    /// Preserve the dictionary's iteration order (non-deterministic).
    case insertion
}

/// Options for `XMLEncoder`: per-key node strategy, text-content key, and
/// Date/Data strategies.
public struct XMLEncodeOptions {
    /// Maps a property key to `.attribute` or `.element` (default `.element`).
    public var nodeStrategy: [String: XMLNodeStrategy]
    /// A key whose value becomes the element's text content rather than a
    /// child element.
    public var textContentKey: String?
    /// How `Date` values are written. Default `.secondsSince1970`.
    public var dateEncodingStrategy: XMLDateStrategy
    /// How `Data` values are written. Default `.base64`.
    public var dataEncodingStrategy: XMLDataStrategy
    /// Ordering of dictionary entries. Default `.sorted`.
    public var dictionaryKeyOrder: XMLDictionaryKeyOrder

    public init(nodeStrategy: [String: XMLNodeStrategy] = [:],
                textContentKey: String? = nil,
                dateEncodingStrategy: XMLDateStrategy = .secondsSince1970,
                dataEncodingStrategy: XMLDataStrategy = .base64,
                dictionaryKeyOrder: XMLDictionaryKeyOrder = .sorted) {
        self.nodeStrategy = nodeStrategy
        self.textContentKey = textContentKey
        self.dateEncodingStrategy = dateEncodingStrategy
        self.dataEncodingStrategy = dataEncodingStrategy
        self.dictionaryKeyOrder = dictionaryKeyOrder
    }
}

/// Options for `XMLDecoder`: per-key node strategy, text-content key, and
/// Date/Data strategies.
public struct XMLDecodeOptions {
    /// Maps a property key to `.attribute` or `.element` (default `.element`).
    public var nodeStrategy: [String: XMLNodeStrategy]
    /// A key whose value comes from the element's text content.
    public var textContentKey: String?
    /// How `Date` values are read. Default `.secondsSince1970`.
    public var dateDecodingStrategy: XMLDateDecodingStrategy
    /// How `Data` values are read. Default `.base64`.
    public var dataDecodingStrategy: XMLDataDecodingStrategy

    public init(nodeStrategy: [String: XMLNodeStrategy] = [:],
                textContentKey: String? = nil,
                dateDecodingStrategy: XMLDateDecodingStrategy = .secondsSince1970,
                dataDecodingStrategy: XMLDataDecodingStrategy = .base64) {
        self.nodeStrategy = nodeStrategy
        self.textContentKey = textContentKey
        self.dateDecodingStrategy = dateDecodingStrategy
        self.dataDecodingStrategy = dataDecodingStrategy
    }
}

// MARK: - Date/Data rendering and parsing helpers

/// Render a date to a string using the encoding strategy.
func _encodeDate(_ date: Date, strategy: XMLDateStrategy) -> String {
    switch strategy {
    case .secondsSince1970:
        return String(date.timeIntervalSince1970)
    case .millisecondsSince1970:
        return String(Int64(date.timeIntervalSince1970 * 1000))
    case .iso8601:
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    case .custom(let closure):
        return closure(date)
    }
}

/// Parse a date from a string using the decoding strategy.
func _decodeDate(_ text: String, strategy: XMLDateDecodingStrategy) -> Date? {
    switch strategy {
    case .secondsSince1970:
        return Double(text).map { Date(timeIntervalSince1970: $0) }
    case .millisecondsSince1970:
        return Double(text).flatMap { Date(timeIntervalSince1970: $0 / 1000) }
    case .iso8601:
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: text)
    case .custom(let closure):
        return closure(text)
    }
}

/// Render data to a string using the encoding strategy.
func _encodeData(_ data: Data, strategy: XMLDataStrategy) -> String {
    switch strategy {
    case .base64:
        return data.base64EncodedString()
    case .custom(let closure):
        return closure(data)
    }
}

/// Parse data from a string using the decoding strategy.
func _decodeData(_ text: String, strategy: XMLDataDecodingStrategy) -> Data? {
    switch strategy {
    case .base64:
        return Data(base64Encoded: text)
    case .custom(let closure):
        return closure(text)
    }
}