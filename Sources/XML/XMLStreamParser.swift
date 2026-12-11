// XMLStreamParser.swift
// swift-xml
//
// The incremental (streaming) parser (roadmap M9 step 2). The parser reads
// bytes in chunks through a `ByteSource`, so memory follows the input the
// parser has consumed, not the document size: the scalar window compacts the
// consumed prefix as the parser advances.
//
// `feed(_:)` delivers a chunk of bytes; `finish()` marks the input done. The
// pull API (`next()`) returns events until the document is complete, and
// returns `nil` while it is paused waiting for more input — `isPaused` tells
// the two apart. A pause happens whenever the window runs dry, which is
// always at a token boundary: the scanner refills greedily within the
// buffered input, so a token is never split across a pause.
//
// The push API (`parse(_:)`) drives `next()` until the document is complete,
// pausing and resuming as input arrives; it returns when the document ends or
// the input runs out mid-parse (check `isFinished` after it returns).

import Foundation

/// An incremental XML parser fed in chunks.
///
/// ```swift
/// let parser = XMLStreamParser()
/// parser.feed(chunk1)
/// parser.feed(chunk2)
/// parser.finish()
/// while let event = try parser.next() {
///     // ... handle each event ...
/// }
/// ```
public final class XMLStreamParser {
    private let parser: XMLParser
    private let source: ChunkQueueSource
    private let config: XMLParserConfig

    /// Create a streaming parser with the given configuration.
    public init(config: XMLParserConfig = XMLParserConfig()) {
        self.config = config
        self.source = ChunkQueueSource()
        self.parser = XMLParser(source: source, config: config)
    }

    /// Deliver a chunk of bytes to the parser. Chunks may split a token, a
    /// character reference, or a multi-byte character at any byte; the parser
    /// buffers what it cannot decode yet and resumes when the rest arrives.
    public func feed(_ bytes: [UInt8]) {
        source.feed(bytes)
    }

    /// Deliver a chunk of text (encoded as UTF-8) to the parser.
    public func feed(_ text: String) {
        source.feed(Array(text.utf8))
    }

    /// Mark the input complete. After this, `next()` reports the end of the
    /// document (or a well-formedness error) once the buffered input is
    /// consumed; it never pauses again.
    public func finish() {
        source.finish()
    }

    /// Return the next event, or `nil` when the document is complete or the
    /// parser is paused waiting for more input. Check `isPaused` to tell the
    /// two apart.
    public func next() throws -> XMLEvent? {
        try parser.next()
    }

    /// Whether the parser is paused waiting for more input (feed more and
    /// call `next()` again).
    public var isPaused: Bool { parser.isPaused }

    /// Whether the input is complete and the parser has consumed everything
    /// (the document ended, or an error was thrown). The parser is finished
    /// when it has reached the end of the document (its phase is `done`) and
    /// has no queued events left to return: a fed document still has buffered
    /// events to drain, and a self-closing root queues its `elementEnd`.
    public var isFinished: Bool {
        parser.isDone && !parser.hasPendingEvents
    }

    /// The DTD's notation declarations, for the canonical writer's second
    /// form. Empty until the DOCTYPE is parsed.
    public var dtdNotations: [String: NotationDecl] { parser.dtdNotations }
    /// The DTD's root element name, for the canonical writer's second form.
    public var dtdRootName: String? { parser.dtdRootName }
    /// The DTD's internal-subset processing instructions, in source order.
    public var dtdPrologPIs: [(target: String, text: String)] { parser.dtdPrologPIs }

    /// Push (callback) API: drive the parser until the document is complete.
    /// Returns when the document ends or the input runs out mid-parse; check
    /// `isFinished` after it returns. Throws on the first error.
    public func parse(_ handler: (XMLEvent) throws -> Void) throws {
        while let event = try next() {
            try handler(event)
        }
    }
}