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

import Foundation

/// One frame of the DTD input stack: a decoded text with a read position.
struct DTDFrame {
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
}

/// A stack of inputs for the unified DTD reader. The live frame is the top
/// frame; exhausted frames are pruned lazily, so reading resumes in the
/// parent text exactly where the reference stood.
struct DTDInput {
    private(set) var frames: [DTDFrame]
    /// The encoding of the outermost text (diagnostics only).
    let encoding: Encoding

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
    }

    /// Drop exhausted transparent frames above the bottom. The bottom frame
    /// is never pruned: its end is the end of the subset. Opaque frames are
    /// popped by `popOpaque`, called by the subset loops.
    private mutating func prune() {
        while frames.count > 1, let f = frames.last,
              f.index >= f.scalars.count, f.transparent {
            let parentIndex = f.parentIndex
            frames.removeLast()
            if frames[frames.count - 1].index < parentIndex {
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
              f.index >= f.scalars.count, !f.transparent {
            let parentIndex = f.parentIndex
            frames.removeLast()
            if frames[frames.count - 1].index < parentIndex {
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
        return f.index >= f.scalars.count
    }

    var line: Int { frames.last?.line ?? 1 }
    var column: Int { frames.last?.column ?? 1 }
    /// The index within the live frame (the anchor for splicing).
    var topIndex: Int { frames.last?.index ?? 0 }
    /// The number of open frames; the guard against runaway PE nesting.
    mutating func liveDepth() -> Int {
        prune()
        return frames.count
    }

    mutating func peek() -> UInt32? {
        guard let f = liveTop() else { return nil }
        return f.index < f.scalars.count ? f.scalars[f.index] : nil
    }

    mutating func peekAt(_ offset: Int) -> UInt32? {
        guard let f = liveTop(), f.index + offset < f.scalars.count else { return nil }
        return f.scalars[f.index + offset]
    }

    @discardableResult
    mutating func advance() -> UInt32? {
        prune()
        guard var f = frames.last, f.index < f.scalars.count else { return nil }
        let c = f.scalars[f.index]
        f.index += 1
        if c == 0x0A {
            f.line += 1
            f.column = 1
        } else {
            f.column += 1
        }
        frames[frames.count - 1] = f
        return c
    }

    mutating func consume(_ count: Int) {
        for _ in 0..<count { _ = advance() }
    }

    mutating func matches(_ pattern: [UInt32]) -> Bool {
        guard let f = liveTop(), f.index + pattern.count <= f.scalars.count else { return false }
        for (k, p) in pattern.enumerated() where f.scalars[f.index + k] != p { return false }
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
        let resume = frames.last?.index ?? 0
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
            if f.index < f.scalars.count { return false }
            let parent = frames[frames.count - 2]
            frames.removeLast()
            // Resume the parent after the reference that pushed the frame.
            if frames[frames.count - 1].index < f.parentIndex {
                frames[frames.count - 1].index = f.parentIndex
            }
        }
        return true
    }

    /// The bottom frame's scalars and position, to hand the document's
    /// progress back to the main scanner after the subsets are read (the
    /// reader works on a copy of the scalars).
    var bottom: (scalars: [UInt32], index: Int, line: Int, column: Int) {
        let f = frames[0]
        return (f.scalars, f.index, f.line, f.column)
    }

    /// Run a Scanner-based reader (comment, PI) over the rest of the live
    /// frame and write the consumed length back into the frame. The Scanner
    /// sees only the frame's text, so its line/column are diagnostic only.
    mutating func withFrameScanner<T>(_ body: (inout Scanner) throws -> T) throws -> T {
        prune()
        guard let li = frames.indices.last else {
            throw XMLParserError(code: .unexpectedEOF, line: 1, column: 1, byteOffset: 0,
                                  message: "no DTD input frame")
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