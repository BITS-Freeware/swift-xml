// swift-xml: error type for the parser.
//
// Every error carries the line, column and byte offset where it was detected,
// plus a stable `code` for programmatic handling.

/// A well-formedness or validity error produced by the parser.
///
/// `line` and `column` are 1-based and refer to the position in the original
/// document (before any line-end normalization of text content). `byteOffset`
/// is the 0-based offset, in the original byte stream, of the first byte of
/// the offending construct.
public struct XMLParserError: Error, Equatable {
    /// A stable identifier for the kind of error.
    public enum Code: Equatable, Sendable {
        /// The document does not begin with a well-formed XML declaration or
        /// the declaration is malformed.
        case badXMLDeclaration
        /// The encoding declaration names an unsupported encoding.
        case unsupportedEncoding
        /// A byte sequence is not valid in the declared encoding.
        case badEncoding
        /// A character is not a legal `Char`.
        case badChar
        /// A name is not a legal `Name`.
        case badName
        /// A name does not start with a legal `NameStartChar`.
        case badNameStart
        /// A comment is malformed (e.g. contains `--` or does not end).
        case badComment
        /// A processing instruction is malformed or does not end.
        case badPI
        /// A CDATA section does not end.
        case badCDATA
        /// A character reference is malformed or out of range.
        case badCharRef
        /// The document ends unexpectedly.
        case unexpectedEOF
        /// A nesting limit was exceeded.
        case limitExceeded
        /// A construct was found where it is not allowed.
        case unexpectedConstruct
        /// An external entity or DTD subset is malformed.
        case badExternalEntity
    }

    public let code: Code
    public let line: Int
    public let column: Int
    public let byteOffset: Int
    public let message: String

    public init(code: Code, line: Int, column: Int, byteOffset: Int, message: String) {
        self.code = code
        self.line = line
        self.column = column
        self.byteOffset = byteOffset
        self.message = message
    }
}

/// An internal signal: a token reader ran out of input mid-token while the
/// byte source could still deliver more (a streaming pause, roadmap M9 step
/// 2). The parser catches it, rewinds to the token's start, and returns `nil`
/// from `next()` so the caller feeds more and calls `next()` again. It never
/// escapes to the caller as a parse error.
struct XMLParserNeedInput: Error {}

extension XMLParserError: CustomStringConvertible {
    public var description: String {
        "line \(line), column \(column), byte \(byteOffset): \(message)"
    }
}
