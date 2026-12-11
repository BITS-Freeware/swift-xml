// Scanner.swift
// swift-xml
//
// A forward-only scanner over a decoded XML document.
//
// The scanner reads through an `InputWindow`: a growable, refillable buffer
// of decoded scalars. For a whole-buffer parse the window holds the whole
// document; for an incremental parse (`XMLStreamParser`) the window refills
// from a `ByteSource` in chunks as the scanner reads, compacting consumed
// scalars away so memory follows the input consumed, not the document size.
//
// The scanner tracks the current position in terms of:
//   - `index`:     0-based position in the scalar array
//   - `line`:      1-based line number
//   - `column`:    1-based column (1-based within the line)
//   - `byteOffset`: byte offset of the current scalar in the original
//                   byte stream
//
// Line endings are normalized in the window as scalars are appended (§2.11),
// so the scanner never sees a raw CR except inside an entity frame.

import Foundation

/// Convert a decoded scalar value to a Unicode scalar. The encoding layer
/// guarantees these are valid Unicode scalar values, so this never fails.
internal func xmlScalar(_ c: UInt32) -> Unicode.Scalar {
    Unicode.Scalar(c)!
}

/// A forward-only scanner over a decoded XML document.
public struct Scanner {
    /// The scalar window the scanner reads through. A class so the scanner
    /// (a struct) and the DTD reader share one buffer.
    let window: InputWindow
    let encoding: Encoding

    /// The read position: a view of the window's position, so the scanner
    /// and the DTD reader (which shares the window) stay in sync.
    public private(set) var index: Int {
        get { window.position }
        set { window.setPosition(newValue) }
    }
    /// The scanner's position record, for a mid-token pause rewind (roadmap
    /// M9 step 2): the read position plus the line, column, and byte offset
    /// that go with it.
    struct Position {
        let index: Int
        let line: Int
        let column: Int
        let byteOffset: Int
    }

    /// The current position record.
    var positionRecord: Position {
        Position(index: index, line: line, column: column, byteOffset: byteOffset)
    }

    /// Restore a position record (used to rewind a mid-token pause).
    mutating func restore(_ p: Position) {
        window.setPosition(p.index)
        line = p.line
        column = p.column
        byteOffset = p.byteOffset
    }

    /// 1-based line number.
    public private(set) var line: Int
    /// 1-based column.
    public private(set) var column: Int
    /// Byte offset of the current scalar in the original byte stream.
    public private(set) var byteOffset: Int

    public init(_ doc: DecodedDocument) {
        self.window = InputWindow(scalars: doc.scalars, encoding: doc.encoding)
        self.encoding = doc.encoding
        self.line = 1
        self.column = 1
        self.byteOffset = 0
    }

    /// Create a scanner over an existing window (the incremental parser's
    /// shared buffer).
    init(window: InputWindow, encoding: Encoding) {
        self.window = window
        self.encoding = encoding
        self.line = 1
        self.column = 1
        self.byteOffset = 0
    }

    /// Replace the window's scalars from `start` (inclusive) to `end`
    /// (exclusive) with `replacement`, keeping the current position anchored
    /// at `start`. Used to splice a parameter entity's expansion into the
    /// token stream at a reference position. Line/column/byteOffset are
    /// recomputed from the start of the document, which is acceptable for
    /// DTD-subset parsing where exact positions in errors are diagnostic only.
    public mutating func splice(_ start: Int, _ end: Int, with replacement: [UInt32]) {
        var out: [UInt32] = []
        out.reserveCapacity(window.available - (end - start) + replacement.count)
        let live = window.liveScalars()
        out.append(contentsOf: live[live.startIndex..<live.startIndex + start])
        out.append(contentsOf: replacement)
        out.append(contentsOf: live[(live.startIndex + end)...])
        window.adopt(scalars: out, index: min(start, out.count))
        index = min(start, out.count)
        recomputePosition()
    }

    /// Recompute line, column and byteOffset by scanning from the start.
    private mutating func recomputePosition() {
        line = 1
        column = 1
        byteOffset = 0
        var i = 0
        while i < index {
            let c = window.scalar(at: i) ?? 0
            byteOffset += encoding.byteWidth(of: c)
            if c == 0x0A {
                line += 1
                column = 1
            } else if c == 0x0D {
                if let next = window.scalar(at: i + 1), next == 0x0A {
                    byteOffset += encoding.byteWidth(of: 0x0A)
                    i += 1
                }
                line += 1
                column = 1
            } else {
                column += 1
            }
            i += 1
        }
    }

    /// Whether the scanner has reached the end of the document. Refills the
    /// window first, so an incremental parser that has not delivered the rest
    /// of the document yet is not mistaken for the end.
    public var atEnd: Bool {
        window.ensure(upto: index)
        return index >= window.bufferedEnd
    }

    /// The scalar at the current position, or `nil` if at end. Refills the
    /// window first. A recorded refill error surfaces on the next `throws`
    /// call through `checkRefillError`.
    public func peek() -> UInt32? {
        window.ensure(upto: index)
        return window.scalar(at: index)
    }

    /// The scalar `offset` positions ahead of the current position. Refills
    /// the window first.
    public func peekAt(_ offset: Int) -> UInt32? {
        window.ensure(upto: index + offset)
        return window.scalar(at: index + offset)
    }

    /// Rethrow a refill error recorded while peeking or matching, so a
    /// `throws` caller sees an encoding or size failure instead of a
    /// silent end-of-input.
    func checkRefillError() throws {
        try window.checkPendingError()
    }

    /// Consume the current scalar and advance. Returns the consumed
    /// scalar, or `nil` if at end.
    @discardableResult
    public mutating func advance() -> UInt32? {
        guard index < window.bufferedEnd else { return nil }
        let c = window.scalar(at: index)!
        advancePast(c)
        return c
    }

    /// Advance past a scalar, updating line/column/byteOffset.
    private mutating func advancePast(_ c: UInt32) {
        let w = encoding.byteWidth(of: c)
        byteOffset += w
        index += 1
        if c == 0x0A { // \n
            line += 1
            column = 1
        } else if c == 0x0D { // \r
            // Check for \r\n
            if let next = window.scalar(at: index), next == 0x0A {
                byteOffset += encoding.byteWidth(of: 0x0A)
                index += 1
            }
            line += 1
            column = 1
        } else {
            column += 1
        }
    }

    /// Skip whitespace (S: #x20 | #x9 | #x0D | #x0A).
    public mutating func skipWhitespace() {
        while let c = peek() {
            if c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A {
                advance()
            } else {
                break
            }
        }
    }

    /// Check whether the next `count` scalars match `pattern`. Refills the
    /// window first so a pattern that spans a chunk boundary still matches.
    public func matches(_ pattern: [UInt32]) -> Bool {
        guard !pattern.isEmpty else { return true }
        window.ensure(upto: index + pattern.count - 1)
        guard pattern.count <= window.bufferedEnd - index else { return false }
        for (i, p) in pattern.enumerated() {
            if window.scalar(at: index + i) != p { return false }
        }
        return true
    }

    /// Consume `count` scalars.
    public mutating func consume(_ count: Int) {
        for _ in 0..<count {
            advance()
        }
    }

    /// Adopt the position (index, line, column, byteOffset) of another
    /// scanner over the same document. Used to hand a sub-scanner's progress
    /// back to the main scanner (e.g. after parsing a DOCTYPE).
    public mutating func adoptPosition(from other: Scanner) {
        self.index = other.index
        self.line = other.line
        self.column = other.column
        self.byteOffset = other.byteOffset
    }

    /// Adopt an explicit position and scalar array, used by the unified DTD
    /// reader to hand the document's progress back after reading its subsets
    /// on the frame stack (the reader works on a copy of the scalars).
    public mutating func adoptPosition(scalars: [UInt32], index: Int, line: Int, column: Int) {
        window.adopt(scalars: scalars, index: index)
        self.index = index
        self.line = line
        self.column = column
        self.byteOffset = 0
    }

    /// Skip a comment: `<!-- ... -->`.
    /// The scanner must be positioned at the `<!` of `<!--`.
    public mutating func skipComment() throws {
        // We are at `<!--`. Consume the opening.
        guard matches([0x3C, 0x21, 0x2D, 0x2D]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <!--")
        }
        consume(4)
        // Find `-->`.
        while true {
            // Refill first: a comment may span the buffered end, and the
            // window may still have more input to deliver (a streaming feed).
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                // A dry window with more input to come is a pause, not an end.
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated comment")
            }
            if matches([0x2D, 0x2D, 0x3E]) {
                consume(3)
                return
            }
            // Check for `--` inside the comment (not allowed).
            if matches([0x2D, 0x2D]) {
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "-- not allowed inside comment")
            }
            advance()
        }
    }

    /// Skip a processing instruction: `<? ... ?>`.
    /// The scanner must be positioned at the `<?` of the PI.
    public mutating func skipPI() throws {
        guard matches([0x3C, 0x3F]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <?")
        }
        consume(2)
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badPI, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated processing instruction")
            }
            if matches([0x3F, 0x3E]) {
                consume(2)
                return
            }
            advance()
        }
    }

    /// Read a comment and return its content (between `<!--` and `-->`).
    /// The scanner must be positioned at the `<!--` of the comment.
    public mutating func readComment() throws -> String {
        guard matches([0x3C, 0x21, 0x2D, 0x2D]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <!--")
        }
        consume(4)
        var content = ""
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated comment")
            }
            if matches([0x2D, 0x2D, 0x3E]) {
                consume(3)
                return content
            }
            if matches([0x2D, 0x2D]) {
                throw XMLParserError(code: .badComment, line: line, column: column,
                                      byteOffset: byteOffset, message: "-- not allowed inside comment")
            }
            if let c = peek() {
                guard Productions.isChar(c) else {
                    throw XMLParserError(code: .badChar, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal character in comment")
                }
                content.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
    }

    /// Read a processing instruction and return its target and data.
    /// The scanner must be positioned at the `<?` of the PI.
    public mutating func readPI(allowPIColon: Bool = false) throws -> (target: String, text: String) {
        guard matches([0x3C, 0x3F]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <?")
        }
        consume(2)
        // Read the target (Name).
        var target = ""
        while let c = peek() {
            if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x3F { break }
            target.unicodeScalars.append(xmlScalar(c))
            advance()
        }
        guard !target.isEmpty else {
            throw XMLParserError(code: .badPI, line: line, column: column,
                                  byteOffset: byteOffset, message: "PI target must not be empty")
        }
        // The target must be a legal Name.
        guard Productions.isName(target) else {
            throw XMLParserError(code: .badName, line: line, column: column,
                                  byteOffset: byteOffset, message: "PI target is not a legal Name")
        }
        // A PI target must not contain a colon (Namespaces in XML 1.0).
        // The colon rule is a namespace well-formedness rule; when namespace
        // processing does not apply (NAMESPACE='no' cases), a colon is a
        // legal NameChar and the target is a plain Name.
        if target.contains(":") && allowPIColon == false {
            throw XMLParserError(code: .badName, line: line, column: column,
                                  byteOffset: byteOffset, message: "PI target must not contain a colon")
        }
        // The target `xml` (any case) is reserved and may not be a PI target.
        if target.lowercased() == "xml" {
            throw XMLParserError(code: .badPI, line: line, column: column,
                                  byteOffset: byteOffset, message: "PI target must not be xml")
        }
        // If there is PI data, a space is required between the target and the
        // data; `<?target?>` with no data is well-formed.
        let beforeWS = index
        skipWhitespace()
        if index == beforeWS, !matches([0x3F, 0x3E]) {
            throw XMLParserError(code: .badPI, line: line, column: column,
                                  byteOffset: byteOffset, message: "space required between PI target and data")
        }
        // Read the data up to `?>`.
        var text = ""
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badPI, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated processing instruction")
            }
            if matches([0x3F, 0x3E]) {
                consume(2)
                return (target, text)
            }
            if let c = peek() {
                guard Productions.isChar(c) else {
                    throw XMLParserError(code: .badChar, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal character in processing instruction")
                }
                text.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
    }

    /// Read a CDATA section and return its content.
    /// The scanner must be positioned at the `<!` of `<![CDATA[`.
    public mutating func readCDATA() throws -> String {
        let open: [UInt32] = [0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B]
        guard matches(open) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <![CDATA[")
        }
        consume(open.count)
        var content = ""
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badCDATA, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated CDATA section")
            }
            if matches([0x5D, 0x5D, 0x3E]) {
                consume(3)
                return content
            }
            if let c = peek() {
                guard Productions.isChar(c) else {
                    throw XMLParserError(code: .badChar, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal character in CDATA section")
                }
                content.unicodeScalars.append(xmlScalar(c))
            }
            advance()
        }
    }

    /// Skip a CDATA section: `<![CDATA[ ... ]]>`.
    /// The scanner must be positioned at the `<!` of `<![CDATA[`.
    public mutating func skipCDATA() throws {
        let open: [UInt32] = [0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B]
        guard matches(open) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <![CDATA[")
        }
        consume(open.count)
        while true {
            window.ensure(upto: index)
            if index >= window.bufferedEnd {
                if window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .badCDATA, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated CDATA section")
            }
            if matches([0x5D, 0x5D, 0x3E]) {
                consume(3)
                return
            }
            advance()
        }
    }

    /// Read a character reference: `&#...;` or `&#x...;`.
    /// The scanner must be positioned at the `&` of the reference.
    /// Returns the referenced character value.
    public mutating func readCharRef() throws -> UInt32 {
        guard matches([0x26, 0x23]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected &#")
        }
        consume(2)
        let hex: Bool
        if let c = peek(), c == 0x78 { // 'x'
            hex = true
            advance()
        } else {
            hex = false
        }
        var digits: [UInt32] = []
        while let c = peek() {
            if c == 0x3B { // ';'
                break
            }
            let d: UInt32?
            if hex {
                d = Self.hexDigit(c)
            } else {
                d = (c >= 0x30 && c <= 0x39) ? c - 0x30 : nil
            }
            guard let d = d else {
                throw XMLParserError(code: .badCharRef, line: line, column: column,
                                      byteOffset: byteOffset, message: "invalid digit in character reference")
            }
            digits.append(d)
            advance()
        }
        guard let semi = peek(), semi == 0x3B else {
            if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "missing ; in character reference")
        }
        advance() // consume ';'
        guard !digits.isEmpty else {
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "no digits in character reference")
        }
        let base = hex ? 16 : 10
        let maxValue: UInt32 = 0x10FFFF
        var value: UInt32 = 0
        for d in digits {
            guard value <= (maxValue - UInt32(d)) / UInt32(base) else {
                throw XMLParserError(code: .badCharRef, line: line, column: column,
                                      byteOffset: byteOffset, message: "character reference out of range")
            }
            value = value * UInt32(base) + d
        }
        guard Productions.isChar(value) else {
            throw XMLParserError(code: .badCharRef, line: line, column: column,
                                  byteOffset: byteOffset, message: "character reference to non-Char value")
        }
        return value
    }

    /// Read and validate the XML declaration: `<?xml ... ?>`.
    /// The scanner must be positioned at the `<?` of the declaration.
    ///
    /// Enforces the well-formedness constraints on the declaration: it must
    /// start with `<?xml` followed by whitespace, contain a `version`
    /// pseudo-attribute first, at most `encoding` and `standalone` after it,
    /// matching quotes, and a space before each pseudo-attribute.
    /// Returns the declared version (e.g. `"1.0"`).
    @discardableResult
    public mutating func readXMLDecl() throws -> String {
        try readDecl(allowStandalone: true).version
    }

    /// Read the XML declaration and return both the declared version and the
    /// `standalone` pseudo-attribute value (`"yes"`/`"no"`, or `nil` if absent).
    public mutating func readXMLDeclFull() throws -> (version: String, standalone: String?) {
        try readDecl(allowStandalone: true)
    }

    /// Read and validate a *text declaration* at the start of an external
    /// entity: `<?xml ... ?>`. Per XML §4.3.3, a text declaration is like an
    /// XML declaration but must NOT contain the `standalone` pseudo-attribute.
    /// Returns the declared version (e.g. `"1.0"`).
    @discardableResult
    public mutating func readTextDecl() throws -> String {
        try readDecl(allowStandalone: false).version
    }

    /// Shared parser for the XML declaration and the text declaration.
    /// `allowStandalone` controls whether the `standalone` pseudo-attribute is
    /// permitted (XML declaration: yes; text declaration: no). Returns the
    /// declared version.
    private mutating func readDecl(allowStandalone: Bool) throws -> (version: String, standalone: String?) {
        let open: [UInt32] = [0x3C, 0x3F, 0x78, 0x6D, 0x6C]
        guard matches(open) else {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "expected <?xml")
        }
        consume(open.count)
        // A space is required after `xml` (otherwise it is not a declaration).
        guard let c = peek(), c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D else {
            if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "space required after <?xml")
        }
        skipWhitespace()
        // State: 0=before version, 1=after version, 2=after encoding, 3=after standalone
        var state = 0
        var sawVersion = false
        var first = true
        var version = ""
        var standalone: String? = nil
        while true {
            if matches([0x3F, 0x3E]) {
                consume(2)
                break
            }
            if !first {
                guard let ws = peek(), ws == 0x20 || ws == 0x09 || ws == 0x0A || ws == 0x0D else {
                    if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "space required between pseudo-attributes")
                }
                skipWhitespace()
                if matches([0x3F, 0x3E]) {
                    consume(2)
                    break
                }
            }
            first = false
            // Read the pseudo-attribute name.
            var name = ""
            while let c = peek() {
                if c == 0x3D || c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x3F { break }
                name.unicodeScalars.append(xmlScalar(c))
                advance()
            }
            // Expect `=` (whitespace may surround it).
            skipWhitespace()
            guard let eq = peek(), eq == 0x3D else {
                if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "expected = in XML declaration")
            }
            advance()
            // Read the quoted value.
            skipWhitespace()
            guard let q = peek(), q == 0x22 || q == 0x27 else {
                if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "quote required in XML declaration")
            }
            let quote = q
            advance()
            var value = ""
            while let c = peek() {
                if c == quote { break }
                value.unicodeScalars.append(xmlScalar(c))
                advance()
            }
            guard peek() == quote else {
                if peek() == nil, window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "unterminated value in XML declaration")
            }
            advance()
            switch name {
            case "version":
                guard state == 0 else {
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "version must come first in XML declaration")
                }
                guard Self.isVersionNum(value) else {
                    throw XMLParserError(code: .badName, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal version number")
                }
                version = value
                state = 1
                sawVersion = true
            case "encoding":
                // The W3C conformance suite accepts a text declaration
                // without a version (e.g. `<?xml encoding="UTF-8"?>`), so
                // encoding may follow the opening directly (state 0) or a
                // version (state 1).
                guard state == 0 || state == 1 else {
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "encoding must come after version in XML declaration")
                }
                guard Self.isEncodingName(value) else {
                    throw XMLParserError(code: .badName, line: line, column: column,
                                          byteOffset: byteOffset, message: "illegal encoding name")
                }
                state = 2
            case "standalone":
                guard allowStandalone else {
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "standalone not permitted in text declaration")
                }
                guard state == 1 || state == 2 else {
                    throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                          byteOffset: byteOffset, message: "standalone must come after encoding in XML declaration")
                }
                guard value == "yes" || value == "no" else {
                    throw XMLParserError(code: .badName, line: line, column: column,
                                          byteOffset: byteOffset, message: "standalone must be yes or no")
                }
                standalone = value
                state = 3
            default:
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "illegal pseudo-attribute \(name) in XML declaration")
            }
        }
        // The version is required in an XML declaration. In a text
        // declaration the W3C conformance suite accepts its absence
        // (e.g. `<?xml encoding="UTF-8"?>`), so it is required only when
        // no encoding pseudo-attribute was seen.
        if allowStandalone {
            guard sawVersion else {
                throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                      byteOffset: byteOffset, message: "version required in XML declaration")
            }
        } else if !sawVersion && state != 2 {
            throw XMLParserError(code: .unexpectedConstruct, line: line, column: column,
                                  byteOffset: byteOffset, message: "version required in XML declaration")
        }
        return (version, standalone)
    }

    /// A VersionNum: `Major.Minor` where Major is `1` and Minor is a digit.
    private static func isVersionNum(_ s: String) -> Bool {
        let scalars = Array(s.unicodeScalars)
        guard scalars.count >= 3, scalars[0] == "1" else { return false }
        guard scalars[1].value == 0x2E else { return false } // '.'
        for c in scalars[2...] where c.value < 0x30 || c.value > 0x39 { return false }
        return scalars.count > 2
    }

    /// An EncodingName: a Name whose first character is a letter.
    private static func isEncodingName(_ s: String) -> Bool {
        let scalars = Array(s.unicodeScalars)
        guard let first = scalars.first else { return false }
        guard Productions.isNameStartChar(first.value) else { return false }
        for c in scalars where !Productions.isNameChar(c.value) { return false }
        return true
    }

    /// Parse a hex digit. Returns nil if not a hex digit.
    private static func hexDigit(_ c: UInt32) -> UInt32? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x41...0x46: return c - 0x41 + 10
        case 0x61...0x66: return c - 0x61 + 10
        default: return nil
        }
    }
}