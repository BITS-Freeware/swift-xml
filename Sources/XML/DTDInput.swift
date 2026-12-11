// DTDInput.swift
// swift-xml
//
// The input stack for the unified DTD reader (roadmap M3 step 2, decision
// 0012). One stack of inputs serves both the internal and the external
// subset: a parameter-entity reference pushes its replacement text as a new
// frame, and when the frame is exhausted it is popped and the parent text
// resumes. A reference between declarations pushes the text with one space
// before and after (§4.4.8); a reference inside a declaration pushes it
// with a trailing space only, so the token grammar separates it from what
// follows. References inside an entity value never reach the stack: the
// entity-declaration parser resolves them as a string (§4.5).
//
// The bottom frame is the document's own text. For a whole-buffer parse it
// holds a copy of the scalars; for an incremental parse (`XMLStreamParser`,
// roadmap M9 step 2) it reads through the shared `InputWindow` instead, so
// the reader never copies the document and memory follows the input consumed.
// A pushed frame is always an owned copy of the PE's replacement text.

import Foundation

/// One frame of the DTD input stack: a decoded text with a read position.
///
/// A frame is either *owned* (its own `scalars`, used for pushed PE frames
/// and whole-buffer parses) or *windowed* (it reads through the shared
/// `InputWindow`, used for the document's own text in an incremental parse).
struct DTDFrame {
    /// The frame's scalars. Empty for a windowed frame.
    var scalars: [UInt32]
    var index: Int = 0
    var line: Int = 1
    var column: Int = 1
    /// Where in the parent frame to resume when this frame is exhausted
    /// (the position just after the PE reference that pushed it).
    var parentIndex: Int = 0
    /// A transparent frame (a PE reference inside a declaration, standing
    /// for a token fragment) falls through to the parent text when
    /// exhausted, so the declaration continues seamlessly. An opaque frame
    /// (a PE reference between declarations, standing for whole markup
    /// declarations) does not: a declaration must not read past its frame
    /// boundary into the parent text (WFC: PE Between Declarations). The
    /// subset loop pops opaque frames explicitly.
    var transparent: Bool = true
    /// The base URI of the external entity this frame's text came from, if
    /// any. A relative system ID declared inside this entity resolves
    /// against it (the E18 erratum). `nil` for the document's own frame.
    var baseURL: String? = nil
    /// The shared window this frame reads through, or `nil` for an owned
    /// frame. The window's `position` is this frame's read position.
    var window: InputWindow? = nil

    /// True when this frame reads through the shared window.
    var isWindowed: Bool { window != nil }

    /// The number of scalars in this frame (the owned count, or the window's
    /// buffered end for a windowed frame).
    var scalarCount: Int {
        if let w = window { return w.bufferedEnd }
        return scalars.count
    }

    /// The scalar at this frame's current position, refilling a windowed
    /// frame first. `nil` at the end of the frame's text.
    mutating func peekScalar() -> UInt32? {
        if let w = window {
            _ = w.ensure(upto: w.position)
            return w.scalar(at: w.position)
        }
        return index < scalars.count ? scalars[index] : nil
    }

    /// The scalar `offset` positions ahead of the current position.
    mutating func peekScalarAt(_ offset: Int) -> UInt32? {
        if let w = window {
            _ = w.ensure(upto: w.position + offset)
            return w.scalar(at: w.position + offset)
        }
        let i = index + offset
        return i < scalars.count ? scalars[i] : nil
    }

    /// Consume the current scalar and advance, updating line and column.
    /// Returns the consumed scalar, or `nil` at the end.
    mutating func advanceScalar() -> UInt32? {
        if let w = window {
            _ = w.ensure(upto: w.position)
            guard let c = w.scalar(at: w.position) else { return nil }
            w.consumeOne()
            if c == 0x0A {
                line += 1
                column = 1
            } else {
                column += 1
            }
            return c
        }
        guard index < scalars.count else { return nil }
        let c = scalars[index]
        index += 1
        if c == 0x0A {
            line += 1
            column = 1
        } else {
            column += 1
        }
        return c
    }

    /// The frame's read position within its text: the window's position for a
    /// windowed frame, the owned index otherwise.
    var readPosition: Int {
        window?.position ?? index
    }
}

/// A stack of inputs for the unified DTD reader. The live frame is the top
/// frame; exhausted frames are pruned lazily, so reading resumes in the
/// parent text exactly where the reference stood.
struct DTDInput {
    private(set) var frames: [DTDFrame]
    /// The encoding of the outermost text (diagnostics only).
    let encoding: Encoding
    /// The shared window the bottom frame reads through, or `nil` for a
    /// whole-buffer parse.
    let window: InputWindow?

    /// Create the bottom frame over `scalars`, starting at `startIndex`
    /// with the given position (so a reader handed the main document's
    /// scalars can start mid-document and report positions correctly).
    init(scalars: [UInt32], encoding: Encoding,
         startIndex: Int = 0, startLine: Int = 1, startColumn: Int = 1,
         baseURL: String? = nil) {
        self.frames = [DTDFrame(scalars: scalars, index: startIndex,
                                line: startLine, column: startColumn,
                                baseURL: baseURL)]
        self.encoding = encoding
        self.window = nil
    }

    /// Create the input over a shared window: the bottom frame reads the
    /// document's own text through the window (no copy), starting at the
    /// window's current position.
    init(window: InputWindow, encoding: Encoding, baseURL: String? = nil) {
        self.frames = [DTDFrame(scalars: [], index: 0, line: 1, column: 1,
                                baseURL: baseURL, window: window)]
        self.encoding = encoding
        self.window = window
    }

    /// Drop exhausted transparent frames above the bottom. The bottom frame
    /// is never pruned: its end is the end of the subset. Opaque frames are
    /// popped by `popOpaque`, called by the subset loops.
    private mutating func prune() {
        while frames.count > 1, let f = frames.last,
              f.readPosition >= f.scalarCount, f.transparent {
            let parentIndex = f.parentIndex
            frames.removeLast()
            if !frames[frames.count - 1].isWindowed,
               frames[frames.count - 1].index < parentIndex {
                frames[frames.count - 1].index = parentIndex
            }
        }
    }

    /// Pop exhausted opaque frames (a between-declarations PE expansion that
    /// has been read to its end), resuming the parent after the reference.
    /// Returns true when a frame was popped.
    @discardableResult
    mutating func popOpaque() -> Bool {
        var popped = false
        while frames.count > 1, let f = frames.last,
              f.readPosition >= f.scalarCount, !f.transparent {
            let parentIndex = f.parentIndex
            frames.removeLast()
            if !frames[frames.count - 1].isWindowed,
               frames[frames.count - 1].index < parentIndex {
                frames[frames.count - 1].index = parentIndex
            }
            popped = true
        }
        return popped
    }

    private mutating func liveTop() -> DTDFrame? {
        prune()
        return frames.last
    }

    /// True when the live text is exhausted.
    mutating func isAtEnd() -> Bool {
        prune()
        guard let f = frames.last else { return true }
        return f.readPosition >= f.scalarCount
    }

    var line: Int { frames.last?.line ?? 1 }
    var column: Int { frames.last?.column ?? 1 }
    /// The index within the live frame (the anchor for splicing).
    var topIndex: Int { frames.last?.readPosition ?? 0 }
    /// The number of open frames; the guard against runaway PE nesting.
    mutating func liveDepth() -> Int {
        prune()
        return frames.count
    }

    mutating func peek() -> UInt32? {
        guard var f = liveTop() else { return nil }
        let c = f.peekScalar()
        frames[frames.count - 1] = f
        return c
    }

    mutating func peekAt(_ offset: Int) -> UInt32? {
        guard var f = liveTop() else { return nil }
        let c = f.peekScalarAt(offset)
        frames[frames.count - 1] = f
        return c
    }

    @discardableResult
    mutating func advance() -> UInt32? {
        guard var f = liveTop() else { return nil }
        let c = f.advanceScalar()
        frames[frames.count - 1] = f
        return c
    }

    mutating func consume(_ count: Int) {
        for _ in 0..<count { _ = advance() }
    }

    mutating func matches(_ pattern: [UInt32]) -> Bool {
        guard var f = liveTop() else { return false }
        for (k, p) in pattern.enumerated() {
            guard f.peekScalarAt(k) == p else { return false }
        }
        // A windowed frame's peeks above may have refilled the window; the
        // frame itself is unchanged (the window is a reference), so there is
        // nothing to write back for it. An owned frame is also unchanged.
        return true
    }

    mutating func skipWhitespace() {
        while let c = peek(), c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D {
            _ = advance()
        }
    }

    /// Push replacement text as a new frame. `leading` and `trailing` add
    /// one space on that side (§4.4.8 for references between declarations).
    /// Line endings are normalized to `\n`, exactly as the document scanner
    /// does on decode, so a pushed model or value never carries a raw `\r`
    /// into the grammar.
    mutating func push(_ text: String, leading: Bool = false, trailing: Bool = true,
                       transparent: Bool = true, baseURL: String? = nil) {
        var scalars: [UInt32] = []
        var it = text.unicodeScalars.makeIterator()
        while let c = it.next() {
            if c.value == 0x0D {
                // CRLF -> LF; a lone CR also becomes LF.
                if let next = it.next(), next.value == 0x0A { continue }
                scalars.append(0x0A)
                continue
            }
            scalars.append(c.value)
        }
        if leading { scalars.insert(0x20, at: 0) }
        if trailing { scalars.append(0x20) }
        let resume = frames.last?.readPosition ?? 0
        frames.append(DTDFrame(scalars: scalars, parentIndex: resume,
                               transparent: transparent, baseURL: baseURL))
    }

    /// The base URI of the live frame — the entity whose text is being read.
    /// A relative system ID declared in this text resolves against it.
    var currentBaseURL: String? {
        frames.last?.baseURL
    }

    /// When the top frame is exhausted, drop it and resume the parent at the
    /// frame's recorded position (the text after the reference that pushed
    /// it). Returns true when a frame was dropped.
    @discardableResult
    mutating func popExhausted() -> Bool {
        while frames.count > 1 {
            guard let f = frames.last else { break }
            if f.readPosition < f.scalarCount { return false }
            let parent = frames[frames.count - 2]
            frames.removeLast()
            // Resume the parent after the reference that pushed the frame.
            if !parent.isWindowed, parent.index < f.parentIndex {
                frames[frames.count - 1].index = f.parentIndex
            }
        }
        return true
    }

    /// The bottom frame's scalars and position, to hand the document's
    /// progress back to the main scanner after the subsets are read (the
    /// reader works on a copy of the scalars). For a windowed bottom frame
    /// the scalars are the window's live slice and the position the window's.
    var bottom: (scalars: [UInt32], index: Int, line: Int, column: Int) {
        if let f = frames.first, f.isWindowed, let w = f.window {
            return ([UInt32](w.liveScalars()), w.position, f.line, f.column)
        }
        let f = frames[0]
        return (f.scalars, f.index, f.line, f.column)
    }

    /// Run a Scanner-based reader (comment, PI) over the rest of the live
    /// frame and write the consumed length back into the frame. The Scanner
    /// sees only the frame's text, so its line/column are diagnostic only.
    ///
    /// A windowed bottom frame is read by a Scanner over the window itself:
    /// the Scanner's position is the window's position, it refills the window
    /// as it reads, and the window position advances as it consumes — no
    /// snapshot, so a construct that spans the buffered end is read in full
    /// once the source delivers more.
    mutating func withFrameScanner<T>(_ body: (inout Scanner) throws -> T) throws -> T {
        prune()
        guard let li = frames.indices.last else {
            throw XMLParserError(code: .unexpectedEOF, line: 1, column: 1, byteOffset: 0,
                                  message: "no DTD input frame")
        }
        if frames[li].isWindowed, let w = frames[li].window {
            var sub = Scanner(window: w, encoding: encoding)
            let result = try body(&sub)
            // The sub-scanner moved the window's position as it read; the
            // frame's line/column stay as they were (diagnostic only, as in
            // the owned path).
            return result
        }
        var sub = Scanner(DecodedDocument(scalars: Array(frames[li].scalars[frames[li].index...]),
                                          encoding: encoding))
        let result = try body(&sub)
        frames[li].index += sub.index
        return result
    }

    /// Skip a comment in the live frame.
    mutating func skipCommentInput() throws {
        try withFrameScanner { try $0.skipComment() }
    }

    /// Read a PI in the live frame, discarding it.
    mutating func readPIInput() throws -> (target: String, text: String) {
        try withFrameScanner { try $0.readPI() }
    }
}