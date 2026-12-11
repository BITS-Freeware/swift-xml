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

}