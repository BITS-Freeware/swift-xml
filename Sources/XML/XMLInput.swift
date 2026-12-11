// XMLInput.swift
// swift-xml
//
// The incremental input layer (roadmap M9 step 2). A byte source feeds the
// parser in chunks; the parser decodes each chunk to scalars and appends them
// to a shared, refillable window (`InputWindow`) that the scanner and the DTD
// reader read through. The window refills on demand and compacts as input is
// consumed, so memory follows the input the parser has consumed, not the
// document size.
//
// The window is the single source of truth for the read position: `position`
// is the absolute index (from the start of the document) of the first
// unconsumed scalar. The scanner's `index` is a view of `position`, so the
// document scanner and the DTD reader (which reads the document's own text
// through the window) stay in sync without any position hand-off.
//
// Line endings are normalized to `\n` as scalars are appended (§2.11), with a
// trailing `\r` held back until the next append resolves it, so a chunk
// boundary can never split a CRLF pair.
//
// A reader that runs past the buffered end while the source is not exhausted
// sets `incomplete`: the parser turns that into a pause (its `next()` returns
// nil and the caller feeds more), never an end-of-document error.

import Foundation

// MARK: - Byte sources

/// A source of document bytes, read in chunks.
///
/// `nextChunk()` returns the next chunk, or an empty array when no data is
/// available right now. `exhausted` says whether the source is done for good:
/// once it is true (and the queue is empty) the parser knows the document has
/// ended. A whole-buffer source is exhausted as soon as its bytes are handed
/// over; `ChunkQueueSource` (the `feed`/`finish` API) is exhausted only after
/// `finish()` and the queue drain.
public protocol ByteSource {
    /// The next chunk of bytes, or an empty array when no data is available
    /// right now.
    mutating func nextChunk() throws -> [UInt8]
    /// Whether the source is exhausted (no more data will ever arrive).
    var exhausted: Bool { get }
}

/// A byte source over an in-memory `[UInt8]`.
public struct ArrayByteSource: ByteSource {
    let bytes: [UInt8]
    var offset = 0
    public init(_ bytes: [UInt8]) { self.bytes = bytes }
    public mutating func nextChunk() throws -> [UInt8] {
        guard offset < bytes.count else { return [] }
        let chunk = Array(bytes[offset...])
        offset = bytes.count
        return chunk
    }
    public var exhausted: Bool { offset >= bytes.count }
}

/// A byte source over a `Data`.
public struct DataByteSource: ByteSource {
    let data: Data
    var offset = 0
    public init(_ data: Data) { self.data = data }
    public mutating func nextChunk() throws -> [UInt8] {
        guard offset < data.count else { return [] }
        let chunk = data.subdata(in: offset..<data.count)
        offset = data.count
        return [UInt8](chunk)
    }
    public var exhausted: Bool { offset >= data.count }
}

/// A byte source that reads a file in 64 KiB chunks.
public struct FileByteSource: ByteSource {
    /// The chunk size: 64 KiB.
    public static let chunkSize = 65_536
    let path: String
    var handle: FileHandle?
    var eof = false

    public init(path: String) { self.path = path }

    public mutating func nextChunk() throws -> [UInt8] {
        if eof { return [] }
        if handle == nil {
            handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        }
        let chunk = handle!.readData(ofLength: Self.chunkSize)
        if chunk.isEmpty {
            eof = true
            return []
        }
        return [UInt8](chunk)
    }
    public var exhausted: Bool { eof }
}

/// A byte source fed by `XMLParser.feed(_:)`: chunks arrive through a queue,
/// and the source is exhausted once `finish()` was called and the queue
/// drained.
final class ChunkQueueSource: ByteSource {
    private var queue: [[UInt8]] = []
    private var finished = false

    func feed(_ bytes: [UInt8]) {
        queue.append(bytes)
    }
    func finish() {
        finished = true
    }

    func nextChunk() throws -> [UInt8] {
        guard !queue.isEmpty else { return [] }
        return queue.removeFirst()
    }
    var exhausted: Bool { finished && queue.isEmpty }
}

/// Boxes a `ByteSource` so its mutating methods can be called through a
/// reference.
final class _SourceBox {
    var source: any ByteSource
    init(_ source: any ByteSource) { self.source = source }
}

// MARK: - The shared, refillable window

/// A window over decoded scalars that refills from a byte source on demand
/// and compacts as input is consumed.
///
/// Positions are absolute: `position` is the index, counted from the start of
/// the document, of the first unconsumed scalar. `base` is the absolute index
/// of `scalars[0]` (it grows as consumed scalars are compacted away), so a
/// scalar at absolute index `a` lives at `scalars[a - base]` while
/// `base <= a < base + count`.
final class InputWindow {
    /// The decoded scalars, from `base` to `base + count`.
    private var scalars: [UInt32] = []
    /// The absolute index of `scalars[0]`.
    private var base = 0
    /// The number of valid scalars in the buffer.
    private var count = 0
    /// The absolute index of the first unconsumed scalar.
    private(set) var position = 0
    /// A held-back `\r` waiting to see whether a `\n` follows.
    private var pendingCR = false
    /// Whether the source is exhausted.
    private(set) var finished = false
    /// The encoding of the document. While detection is pending this is the
    /// provisional `.utf8`; after detection it is the detected encoding.
    var encoding: Encoding { encodingBox ?? .utf8 }
    /// The detected encoding (mutable until detection runs).
    private var encodingBox: Encoding?
    /// The largest total decoded size allowed.
    let maxSize: Int
    /// Total scalars decoded since the beginning (the document size for the
    /// size limit), including the ones already compacted away.
    private(set) var totalDecoded = 0
    /// Whether a read is waiting for input that could still arrive: the
    /// buffer is dry and the source is not exhausted. Computed, never stored,
    /// so it is never stale after a rewind or a feed (roadmap M9 step 2).
    var incomplete: Bool {
        guard let box = sourceBox else { return false }
        return position >= base + count && !box.source.exhausted
    }

    /// Whether the source could still deliver more input at all — even data
    /// the parser has not asked for. A dispatch that cannot tell what construct
    /// follows `<` yet (a CDATA or comment open split across a chunk boundary)
    /// uses this to pause instead of guessing: when the source is exhausted the
    /// construct is genuinely absent, but when it is not, more bytes may name it.
    var mayHaveMore: Bool {
        guard let box = sourceBox else { return false }
        return !box.source.exhausted
    }

    /// The byte source, boxed so its mutating methods can be called, or nil
    /// for a whole-buffer window.
    private var sourceBox: _SourceBox?
    /// Whether encoding detection has not run yet.
    private var detectPending: Bool
    /// Raw bytes held for encoding detection (decoded once enough have
    /// arrived: the declaration is ASCII and the BOM is at the start).
    private var rawPending: [UInt8] = []
    /// Raw bytes of an incomplete trailing character sequence, held across
    /// chunks: a chunk boundary can split a multi-byte UTF-8 or UTF-16
    /// character, and the decoder needs the whole sequence.
    private var rawPartial: [UInt8] = []
    /// The UTF-16 endianness fixed by the byte-order mark, once seen (nil
    /// until the BOM arrives).
    private var utf16Endian: Bool?
    /// A recorded refill error, rethrown by the next `throws` call.
    private var pendingError: XMLParserError?

    /// The raw bytes needed before encoding detection runs (the XML
    /// declaration and the BOM live in the first bytes).
    static let detectionThreshold = 64

    init(source: any ByteSource, encoding: Encoding?, maxSize: Int) {
        self.sourceBox = _SourceBox(source)
        self.maxSize = maxSize
        if let encoding {
            self.encodingBox = encoding
            self.detectPending = false
        } else {
            self.encodingBox = nil
            self.detectPending = true
        }
    }

    /// Create a whole-buffer window over already-decoded scalars.
    init(scalars: [UInt32], encoding: Encoding) {
        self.scalars = scalars
        self.count = scalars.count
        self.base = 0
        self.position = 0
        self.encodingBox = encoding
        self.detectPending = false
        self.finished = true
        self.sourceBox = nil
        self.maxSize = .max
        self.totalDecoded = scalars.count
    }

    /// The number of unconsumed scalars available to read.
    var available: Int { base + count - position }
    /// True when no unconsumed scalars remain.
    var atEnd: Bool { available == 0 }
    /// The absolute index of the first unconsumed scalar (the read position).
    var startIndex: Int { position }

    /// A snapshot of the buffer's size, for the benchmark's memory report.
    var debugBufferedScalars: Int { count }
    var debugCapacity: Int { scalars.capacity }
    /// The absolute index just past the last buffered scalar.
    var bufferedEnd: Int { base + count }

    /// The scalar at absolute index `a`, or nil when it is not buffered.
    func scalar(at a: Int) -> UInt32? {
        guard a >= base, a < base + count else { return nil }
        return scalars[a - base]
    }

    /// Refill until the scalar at absolute index `a` is buffered, the source
    /// is exhausted, or no more data is available right now. Returns true
    /// when the scalar is buffered or the input is genuinely at end. Sets
    /// `incomplete` when more data could still arrive. A failed refill
    /// records the error for the next `throws` call and returns false.
    @discardableResult
    func ensure(upto a: Int) -> Bool {
        guard sourceBox != nil else { return true }
        while a >= base + count {
            // Encoding detection needs enough raw bytes first.
            if detectPending {
                if !collectRawForDetection() {
                    // No data right now: pause unless the source is done.
                    if sourceBox!.source.exhausted {
                        try? runDetection()
                        if detectPending { finished = true }
                        if finished { return a < base + count }
                    }
                    return false
                }
                // Detection has enough raw bytes (or the source is exhausted):
                // run it now, then continue the refill loop.
                do {
                    try runDetection()
                } catch let e as XMLParserError {
                    pendingError = e
                    return false
                } catch {
                    pendingError = XMLParserError(code: .badEncoding, line: 1, column: 1,
                                                   byteOffset: 0, message: "\(error)")
                    return false
                }
                continue
            }
            if finished { return a < base + count }
            guard let box = sourceBox else { return false }
            do {
                if box.source.exhausted {
                    markFinished()
                    return a < base + count
                }
                let chunk = try box.source.nextChunk()
                if chunk.isEmpty {
                    // No data right now (the feed queue is empty).
                    return false
                }
                try appendChunk(chunk)
            } catch let e as XMLParserError {
                pendingError = e
                return false
            } catch {
                pendingError = XMLParserError(code: .badEncoding, line: 1, column: 1,
                                               byteOffset: 0, message: "\(error)")
                return false
            }
        }
        return true
    }

    /// Pull raw chunks into `rawPending` until detection has enough bytes or
    /// the source is exhausted. Returns true when detection can run.
    ///
    /// "Enough" is the detection threshold AND a complete encoding
    /// declaration: a prefix that ends inside the declaration's
    /// `encoding="..."` value cannot tell yet whether the document declares
    /// an encoding, so the layer collects more bytes before running detection
    /// (a BOM-versus-declaration mismatch must not be missed because the
    /// prefix was too short).
    private func collectRawForDetection() -> Bool {
        guard let box = sourceBox else { return true }
        while !box.source.exhausted {
            let enough = rawPending.count >= Self.detectionThreshold
                && Encoding.encodingDeclarationComplete(rawPending)
            if enough { return true }
            do {
                let chunk = try box.source.nextChunk()
                if chunk.isEmpty { break }
                rawPending.append(contentsOf: chunk)
            } catch {
                pendingError = XMLParserError(code: .badEncoding, line: 1, column: 1,
                                               byteOffset: 0, message: "\(error)")
                return false
            }
        }
        return true
    }

    /// Run encoding detection on the accumulated raw bytes and decode them.
    private func runDetection() throws {
        let detected = try Encoding.detectValidated(from: rawPending)
        encodingBox = detected
        detectPending = false
        // Decode with the prefix decoder so a character split at the
        // detection boundary is held back, not rejected as truncated.
        let (scalars, consumed) = try detected.decodeRawPrefix(rawPending, utf16Endian: &utf16Endian)
        rawPartial = Array(rawPending[consumed...])
        let decoded = DecodedDocument(scalars: scalars, encoding: detected)
        rawPending = []
        try appendScalars(decoded.scalars)
    }

    /// Rethrow a recorded refill error, if any.
    func checkPendingError() throws {
        if let e = pendingError {
            pendingError = nil
            throw e
        }
    }

    /// Append a raw chunk: decode WITHOUT line-ending normalization (the
    /// window normalizes across chunk boundaries itself) and append. A
    /// chunk boundary can split a multi-byte character: the incomplete
    /// trailing sequence is held in `rawPartial` and prepended to the next
    /// chunk, so the decoder always sees whole sequences.
    private func appendChunk(_ bytes: [UInt8]) throws {
        let enc = encodingBox ?? encoding
        let input = rawPartial.isEmpty ? bytes : rawPartial + bytes
        rawPartial = []
        // Decode as much as the buffer allows; hold back an incomplete
        // trailing sequence.
        let (scalars, consumed) = try enc.decodeRawPrefix(input, utf16Endian: &utf16Endian)
        if consumed < input.count {
            rawPartial = Array(input[consumed...])
        }
        try appendScalars(scalars)
    }

    /// Append decoded scalars with incremental line-ending normalization.
    /// A held-back `\r` resolves against the next scalar: a following `\n`
    /// completes the CRLF pair (one LF); any other scalar means the CR stood
    /// alone (one LF) and the scalar is appended after it. `markFinished`
    /// resolves a held-back CR as a lone CR.
    private func appendScalars(_ newScalars: [UInt32]) throws {
        totalDecoded += newScalars.count
        if totalDecoded > maxSize {
            throw XMLParserError(code: .limitExceeded, line: 1, column: 1, byteOffset: 0,
                                  message: "document exceeds maxDocumentSize")
        }
        for c in newScalars {
            if pendingCR {
                pendingCR = false
                if c == 0x0A {
                    // The CRLF pair: one LF for the pair.
                    appendScalar(0x0A)
                    continue
                }
                // The CR stood alone: one LF, then the current scalar.
                appendScalar(0x0A)
            }
            if c == 0x0D {
                pendingCR = true
                continue
            }
            appendScalar(c)
        }
    }

    /// Append one scalar to the buffer, compacting the consumed prefix when
    /// it grows large.
    private func appendScalar(_ c: UInt32) {
        // Compact when the consumed prefix is at least half the buffer.
        let consumed = position - base
        if consumed > 0 && consumed * 2 >= count {
            scalars.removeFirst(consumed)
            base = position
            count -= consumed
        }
        scalars.append(c)
        count += 1
    }

    /// Advance the read position by one.
    func consumeOne() {
        position += 1
    }

    /// Set the read position (clamped to the buffered range).
    func setPosition(_ p: Int) {
        position = max(base, min(p, bufferedEnd))
    }

    /// Mark the source exhausted (the parser's `finish()`).
    func markFinished() {
        if pendingCR {
            pendingCR = false
            appendScalar(0x0A)
        }
        finished = true
    }

    /// The live scalars, from the first unconsumed scalar, after a
    /// best-effort refill so a reader sees everything currently available.
    func liveScalars() -> ArraySlice<UInt32> {
        _ = ensure(upto: position)
        // The buffer holds `count` scalars at array indices 0..<count; the
        // first unconsumed one is at array index `position - base`.
        let lo = position - base
        let hi = count
        assert(scalars.count == count, "window invariant: scalars.count=\(scalars.count) count=\(count) base=\(base) position=\(position)")
        assert(hi <= scalars.count, "window invariant: hi=\(hi) > scalars.count=\(scalars.count)")
        guard lo <= hi else { return scalars[0..<0] }
        return scalars[lo..<hi]
    }

    /// Replace the buffer with `newScalars` and set the read position (the
    /// DTD reader hands the document's progress back after a splice).
    func adopt(scalars: [UInt32], index: Int) {
        self.scalars = scalars
        self.base = 0
        self.count = scalars.count
        self.position = min(index, scalars.count)
        self.pendingCR = false
        self.finished = true
        self.sourceBox = nil
    }
}