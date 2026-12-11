// XMLParser.swift
// swift-xml
//
// The pull parser. It decodes the input, then produces a sequence of
// XMLEvent values on demand. It enforces the well-formedness constraints
// that do not require a DTD.

import Foundation

/// Configuration limits for the parser. Defaults are safe: they make
/// pathological documents (e.g. "billion laughs") fail fast.
public struct XMLParserConfig {
    /// Maximum element nesting depth.
    public var maxNestingDepth: Int
    /// Maximum number of attributes on a single element.
    public var maxAttributes: Int
    /// Maximum length of a single name (element or attribute).
    public var maxNameLength: Int
    /// Maximum total size of the decoded document, in scalars.
    public var maxDocumentSize: Int
    /// Maximum number of entity expansions (billion-laughs defence). Each
    /// time a general parsed entity is spliced into the content, the counter
    /// increments; exceeding the limit throws. Default 1_000_000.
    public var maxEntityExpansions: Int
    /// Whether namespace processing applies. When `false`, names are plain
    /// Names (colons are legal NameChars) and no namespace well-formedness
    /// rules are enforced. Default `true`.
    public var namespaceAware: Bool
    /// An opt-in resolver for external entities and external DTD subsets.
    /// When `nil` (the default) external entities are never fetched and a
    /// DOCTYPE with an external subset is rejected. Supply one to enable.
    public var externalEntityResolver: (any ExternalEntityResolver)?
    /// Whether inter-element whitespace in the body is preserved as text
    /// events instead of being skipped. Canonical XML output needs it (ignorable
    /// white space is significant), so the conformance harness sets this for
    /// canonical comparisons. Default `false`.
    public var preserveWhitespace: Bool
    public init(
        maxNestingDepth: Int = 1000,
        maxAttributes: Int = 1000,
        maxNameLength: Int = 256,
        maxDocumentSize: Int = 100_000_000,
        maxEntityExpansions: Int = 1_000_000,
        namespaceAware: Bool = true,
        externalEntityResolver: (any ExternalEntityResolver)? = nil,
        preserveWhitespace: Bool = false
    ) {
        self.maxNestingDepth = maxNestingDepth
        self.maxAttributes = maxAttributes
        self.maxNameLength = maxNameLength
        self.maxDocumentSize = maxDocumentSize
        self.maxEntityExpansions = maxEntityExpansions
        self.namespaceAware = namespaceAware
        self.externalEntityResolver = externalEntityResolver
        self.preserveWhitespace = preserveWhitespace
    }
}

/// The pull parser. Create one per document and call `next()` until it
/// returns `nil`.
public final class XMLParser {
    var scanner: Scanner
    let config: XMLParserConfig
    var elementStack: [String] = []
    var nsStack: [[String: String]] = []
    var pending: [XMLEvent] = []
    var phase: Phase = .prolog
    var started = false
    private var trailingChecked = false
    var dtd: DTD?
    /// The DTD's notation declarations and root element name, for the
    /// canonical writer's second-form output (sun/cxml.html: a DOCTYPE
    /// listing every declared notation). `nil` until the DOCTYPE is parsed.
    public var dtdNotations: [String: NotationDecl] = [:]
    public var dtdRootName: String?
    /// Internal-subset processing instructions, in source order, for the
    /// canonical writer's second form (ibm28v02).
    public var dtdPrologPIs: [(target: String, text: String)] = []
    /// The version declared by the document's XML declaration, or `"1.0"` if
    /// no XML declaration is present (the default). Used to validate that an
    /// external entity's text declaration declares the same version.
    var docVersion = "1.0"
    /// The `standalone` pseudo-attribute from the XML declaration, or `nil` if
    /// absent. When `"yes"`, the document must be self-contained: no entity
    /// declared in the external subset may be referenced (No External Entity
    /// References WFC, §3.1).
    var standalone: String?
    /// Names of general entities declared in the external subset. A document
    /// with `standalone="yes"` must not reference any of these.
    var externalEntityNames: Set<String> = []
    /// Saved input contexts for spliced external general entities. When an
    /// external parsed entity is referenced in content, its content is parsed
    /// in place; the current scanner is pushed here and restored when the
    /// entity's content is exhausted.
    var entityStack: [(name: String, scanner: Scanner)] = []
    /// The element-stack depth at which each entity frame was entered. Per
    /// §4.4.2, every element that starts inside a parsed entity must end
    /// inside it: when an entity's content is exhausted, the element stack
    /// must be back to the depth it was at when the entity was entered.
    var entityElementDepths: [Int] = []
    /// Count of entity expansions performed so far (billion-laughs defence).
    var entityExpansionCount = 0
    /// Set when the input ran out mid-parse and more data is needed (the
    /// streaming parser; the whole-buffer parser never sets it). `next()`
    /// returns `nil` while paused, and `isPaused` reports it.
    private var paused = false

    /// Set by a token reader that ran out of input mid-token while the source
    /// could still deliver more (a streaming pause, roadmap M9 step 2). The
    /// reader unwinds by throwing `XMLParserNeedInput`; `next()` catches it,
    /// restores the scanner to the token's start, and returns `nil` so the
    /// caller feeds more and calls `next()` again.
    private var needInput = false
    /// The parser state saved at the start of the token being read, so a
    /// mid-token pause can rewind to it. `nil` when no token is being read.
    private var tokenSave: TokenSave?

    /// The parser state at the start of a token, for a mid-token rewind.
    private struct TokenSave {
        let pos: Scanner.Position
        let elementStackCount: Int
        let nsStackCount: Int
        let pendingCount: Int
        let phase: Phase
    }

    /// Save the parser state at the start of a token.
    private func saveTokenState() {
        tokenSave = TokenSave(pos: scanner.positionRecord,
                              elementStackCount: elementStack.count,
                              nsStackCount: nsStack.count,
                              pendingCount: pending.count, phase: phase)
    }

    /// Rewind the parser to the state saved at the start of the current token.
    private func rewindToTokenStart() {
        guard let save = tokenSave else { return }
        scanner.restore(save.pos)
        if elementStack.count > save.elementStackCount {
            elementStack.removeLast(elementStack.count - save.elementStackCount)
        }
        if nsStack.count > save.nsStackCount {
            nsStack.removeLast(nsStack.count - save.nsStackCount)
        }
        if pending.count > save.pendingCount {
            pending.removeSubrange(save.pendingCount..<pending.count)
        }
        phase = save.phase
        tokenSave = nil
    }

    /// The two reserved namespace URIs from Namespaces in XML 1.0.
    static let xmlNamespaceURI = "http://www.w3.org/XML/1998/namespace"
    static let xmlnsNamespaceURI = "http://www.w3.org/2000/xmlns/"

    enum Phase {
        case prolog
        case body
        case done
    }

    /// Create a parser over raw document bytes.
    public init(bytes: [UInt8], config: XMLParserConfig = XMLParserConfig()) throws {
        let encoding = try Encoding.detectValidated(from: bytes)
        let doc = try encoding.decode(bytes)
        if doc.scalars.count > config.maxDocumentSize {
            throw XMLParserError(code: .limitExceeded, line: 1, column: 1,
                                  byteOffset: 0, message: "document exceeds maxDocumentSize")
        }
        self.scanner = Scanner(doc)
        self.config = config
    }

    /// Create a parser over a byte source (the streaming path, roadmap M9
    /// step 2). The scanner reads through the source's window, refilling on
    /// demand, so memory follows the input consumed, not the document size.
    public init(source: any ByteSource, config: XMLParserConfig = XMLParserConfig()) {
        let window = InputWindow(source: source, encoding: nil, maxSize: config.maxDocumentSize)
        self.scanner = Scanner(window: window, encoding: .utf8)
        self.config = config
    }

    /// Return the next event, or `nil` when the document is complete.
    ///
    /// A streaming parser (`XMLStreamParser`) also returns `nil` while it is
    /// paused waiting for more input; `isPaused` distinguishes that from the
    /// end of the document. The whole-buffer parser never pauses.
    public func next() throws -> XMLEvent? {
        // Each call starts unpaused; a pause is set only by this call.
        paused = false
        // A deferred refill error (a bad encoding or a size limit hit while
        // the scanner was peeking) surfaces here, before any buffered event.
        try scanner.checkRefillError()
        if !pending.isEmpty { return pending.removeFirst() }
        if phase == .done {
            if !trailingChecked {
                trailingChecked = true
                do {
                    try skipTrailing()
                } catch let e as XMLParserNeedInput {
                    // The trailing content spans the buffered end: rewind the
                    // trailing check so it re-runs after more input arrives.
                    trailingChecked = false
                    paused = true
                    return nil
                }
                // skipTrailing may have queued trailing PIs; return them
                // before reporting the end of the document.
                if !pending.isEmpty { return pending.removeFirst() }
            }
            return nil
        }
        if !started {
            started = true
            try skipXMLDeclIfPresent()
        }
        // Read one event. A token reader that runs out of input mid-token
        // (a streaming pause) throws XMLParserNeedInput; rewind to the token's
        // start and return nil so the caller feeds more and calls next() again
        // (roadmap M9 step 2).
        saveTokenState()
        do {
            switch phase {
            case .prolog: return try nextInProlog()
            case .body: return try nextInBody()
            case .done: return nil
            }
        } catch let e as XMLParserNeedInput {
            rewindToTokenStart()
            paused = true
            return nil
        }
    }

    /// Whether the parser is paused waiting for more input. Only a streaming
    /// parser (`XMLStreamParser`) ever pauses; the whole-buffer parser always
    /// reports `false`.
    public var isPaused: Bool { paused }

    /// The scalar window's buffered size, for the benchmark's memory report.
    public var debugBufferedScalars: Int { scanner.window.debugBufferedScalars }
    public var debugWindowCapacity: Int { scanner.window.debugCapacity }

    /// Whether the parser has reached the end of the document (its phase is
    /// `done`). A streaming parser is finished when the input is exhausted and
    /// the parser has consumed everything, which is exactly when the phase is
    /// `done`.
    var isDone: Bool { phase == .done }

    /// Whether the parser has queued events that have not been returned yet
    /// (a self-closing root queues its `elementEnd`; the trailing check can
    /// queue trailing PIs). The parser is only finished when the phase is
    /// `done` and no events are queued.
    var hasPendingEvents: Bool { !pending.isEmpty }

    /// Push (callback) API: feed every event to `handler` until the
    /// document is complete. Throws on the first error.
    public func parse(_ handler: (XMLEvent) throws -> Void) throws {
        while let event = try next() {
            try handler(event)
        }
    }

    /// Parse the whole document and return the sequence of events.
    public func events() throws -> [XMLEvent] {
        var out: [XMLEvent] = []
        while let event = try next() {
            out.append(event)
        }
        return out
    }

}