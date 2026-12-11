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
    private var scanner: Scanner
    private let config: XMLParserConfig
    private var elementStack: [String] = []
    private var nsStack: [[String: String]] = []
    private var pending: [XMLEvent] = []
    private var phase: Phase = .prolog
    private var started = false
    private var trailingChecked = false
    private var dtd: DTD?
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
    private var docVersion = "1.0"
    /// The `standalone` pseudo-attribute from the XML declaration, or `nil` if
    /// absent. When `"yes"`, the document must be self-contained: no entity
    /// declared in the external subset may be referenced (No External Entity
    /// References WFC, §3.1).
    private var standalone: String?
    /// Names of general entities declared in the external subset. A document
    /// with `standalone="yes"` must not reference any of these.
    private var externalEntityNames: Set<String> = []
    /// Saved input contexts for spliced external general entities. When an
    /// external parsed entity is referenced in content, its content is parsed
    /// in place; the current scanner is pushed here and restored when the
    /// entity's content is exhausted.
    private var entityStack: [(name: String, scanner: Scanner)] = []
    /// The element-stack depth at which each entity frame was entered. Per
    /// §4.4.2, every element that starts inside a parsed entity must end
    /// inside it: when an entity's content is exhausted, the element stack
    /// must be back to the depth it was at when the entity was entered.
    private var entityElementDepths: [Int] = []
    /// Count of entity expansions performed so far (billion-laughs defence).
    private var entityExpansionCount = 0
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
    private static let xmlNamespaceURI = "http://www.w3.org/XML/1998/namespace"
    private static let xmlnsNamespaceURI = "http://www.w3.org/2000/xmlns/"

    private enum Phase {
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

    // MARK: - Prolog

    private func skipXMLDeclIfPresent() throws {
        // The XML declaration, if present, must start at byte 0 and its target
        // must be exactly `xml` followed by whitespace. A PI such as
        // `<?xml-stylesheet ...?>` has a non-whitespace char after `xml` and is
        // not a declaration.
        if scanner.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) {
            let after = scanner.peekAt(5)
            if after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D {
                let decl = try scanner.readXMLDeclFull()
                docVersion = decl.version
                standalone = decl.standalone
            }
        }
    }

    private func nextInProlog() throws -> XMLEvent? {
        var sawDoctype = false
        while true {
            scanner.skipWhitespace()
            if scanner.atEnd {
                // A deferred refill error (a bad encoding, a size limit) is
                // the real cause of the end of input, not a missing root.
                try scanner.checkRefillError()
                // A dry window with more input to come is a pause, not an end.
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "no root element")
            }
            if scanner.peek() == 0x3C, scanner.peekAt(1) == 0x21 {
                if scanner.matches([0x3C, 0x21, 0x44, 0x4F, 0x43, 0x54, 0x59, 0x50, 0x45]) {
                    // DOCTYPE: parse the declaration and its internal subset.
                    // It emits no event; loop to the next prolog construct.
                    if sawDoctype {
                        throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                              byteOffset: scanner.byteOffset, message: "more than one DOCTYPE")
                    }
                    sawDoctype = true
                    // Unified DTD reader (decision 0012): one reader for the
                    // internal and external subset. The bottom frame reads the
                    // document's own text through the scanner's window, so the
                    // reader never copies the document (roadmap M9 step 2).
                    var reader = DTDReader(input: DTDInput(window: scanner.window,
                                                           encoding: scanner.encoding,
                                                           baseURL: config.externalEntityResolver?.baseURL),
                                           resolver: config.externalEntityResolver,
                                           namespaceAware: config.namespaceAware,
                                           isInternal: true,
                                           docVersion: docVersion)
                    try reader.parseDoctype()
                    if let ref = reader.externalSubset {
                        try parseExternalSubsetUnified(into: &reader, ref: ref)
                    }
                    try reader.validateSubsetDTD()
                    dtd = reader.dtd
                    dtdNotations = reader.dtd.notations
                    dtdRootName = reader.dtd.rootName
                    dtdPrologPIs = reader.dtd.prologPIs
                    // The DTD reader and the scanner share the window, so the
                    // scanner's position is already past the DOCTYPE; no
                    // position hand-off is needed.
                    continue
                }
                if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) {
                    return try readComment()
                }
            }
            if scanner.peek() == 0x3C, scanner.peekAt(1) == 0x3F {
                // A `<?xml ...?>` that is not at byte 0 is not a declaration; the
                // target `xml` is reserved and such a PI is not well-formed.
                if scanner.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) {
                    let after = scanner.peekAt(5)
                    if after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D || after == 0x3F {
                        throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                              byteOffset: scanner.byteOffset, message: "XML declaration not at start of document")
                    }
                }
                return try readPI()
            }
            // The root element start tag.
            let tag = try readStartTag()
            let ns = try checkNamespacesAndPushScope(name: tag.name, attributes: tag.attributes)
            if tag.selfClosing {
                phase = .done
                popNamespaceScope()
                pending.append(.elementEnd(name: tag.name))
            } else {
                phase = .body
                elementStack.append(tag.name)
            }
            return makeElementStart(tag: tag, ns: ns)
        }
    }

    // MARK: - External subset (unified reader)

    /// Fetch the DOCTYPE's external subset through the resolver and read it
    /// with the unified reader, merging its declarations into the DTD (the
    /// external rules apply: PEs anywhere, comments, PIs, conditional
    /// sections).
    private func parseExternalSubsetUnified(into reader: inout DTDReader,
                                            ref: ExternalSubsetRef) throws {
        guard let resolver = config.externalEntityResolver else {
            throw XMLParserError(code: .badExternalEntity, line: scanner.line,
                                  column: scanner.column, byteOffset: scanner.byteOffset,
                                  message: "external subset requires an externalEntityResolver")
        }
        let bytes: [UInt8]
        do {
            bytes = try resolver.resolve(systemId: ref.systemId, publicId: ref.publicId)
        } catch {
            throw XMLParserError(code: .badExternalEntity, line: scanner.line,
                                  column: scanner.column, byteOffset: scanner.byteOffset,
                                  message: "could not resolve external subset: \(error)")
        }
        let encoding = try Encoding.detectValidated(from: bytes)
        let doc = try encoding.decode(bytes)
        var sub = DTDReader(input: DTDInput(scalars: doc.scalars, encoding: encoding),
                            resolver: resolver, namespaceAware: config.namespaceAware,
                            isInternal: false, docVersion: docVersion)
        sub.dtd = reader.dtd
        try sub.readExternalSubsetBody(firstConstruct: true)
        // Record the general entities declared in the external subset: those
        // present after the merge but absent from the internal subset. A
        // standalone="yes" document must not reference any of these.
        let internalNames = Set(reader.dtd.entities.keys)
        externalEntityNames = Set(sub.dtd.entities.keys).subtracting(internalNames)
        reader.dtd = sub.dtd
    }

    /// Hand the unified reader's document position back to the main scanner.
    private func adoptUnifiedPosition(_ bottom: (scalars: [UInt32], index: Int, line: Int, column: Int)) {
        scanner.adoptPosition(scalars: bottom.scalars, index: bottom.index,
                              line: bottom.line, column: bottom.column)
    }

    // MARK: - Body

    private func nextInBody() throws -> XMLEvent {
        while true {
            // Canonical XML treats ignorable white space as significant. When
            // whitespace preservation is on, a run of inter-element whitespace
            // is emitted as a text event instead of being skipped.
            if config.preserveWhitespace, isWhitespace(scanner.peek()) {
                return try readWhitespaceRun()
            }
            scanner.skipWhitespace()
            if scanner.atEnd {
                // The current (possibly entity) input is exhausted. Resume the
                // outer context if there is one; otherwise the document ended
                // in the body, which is a well-formedness error.
                if !entityStack.isEmpty {
                    // Per §4.4.2, every element that started inside the
                    // entity must have ended inside it: the element stack must
                    // be back to the depth recorded when the entity was entered.
                    let enteredDepth = entityElementDepths.removeLast()
                    if elementStack.count != enteredDepth {
                        throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                              byteOffset: scanner.byteOffset,
                                              message: "entity content does not nest: element left open inside entity")
                    }
                    scanner = entityStack.removeLast().scanner
                    continue
                }
                // A deferred refill error is the real cause of the end of
                // input, not a truncated document.
                try scanner.checkRefillError()
                // A dry window with more input to come is a pause, not an end.
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unexpected end of document")
            }
            let c = scanner.peek()!
            switch c {
            case 0x3C: // '<'
                if scanner.peekAt(1) == 0x2F { // '</'
                    return try readEndTag()
                }
                if scanner.peekAt(1) == 0x21 {
                    if scanner.matches([0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B]) {
                        return try readCDATA()
                    }
                    if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) {
                        return try readComment()
                    }
                    // A '<!' that is neither a complete CDATA nor comment open:
                    // if the buffered bytes are still a PREFIX of one of those
                    // opens (the open spans the buffered end) and the source
                    // could deliver more, pause instead of guessing an element
                    // start tag (roadmap M9 step 2). A complete non-match
                    // (e.g. '<!ELEMENT' in the body) falls through to
                    // readStartTag, which rejects it.
                    if isOpenPrefix([0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B])
                        || isOpenPrefix([0x3C, 0x21, 0x2D, 0x2D]) {
                        if scanner.window.mayHaveMore { throw XMLParserNeedInput() }
                    }
                }
                if scanner.peekAt(1) == 0x3F { // '<?'
                    return try readPI()
                }
                // Element start tag.
                let tag = try readStartTag()
                let ns = try checkNamespacesAndPushScope(name: tag.name, attributes: tag.attributes)
                if tag.selfClosing {
                    popNamespaceScope()
                    pending.append(.elementEnd(name: tag.name))
                } else {
                    if elementStack.count >= config.maxNestingDepth {
                        throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                              byteOffset: scanner.byteOffset, message: "nesting depth exceeded")
                    }
                    elementStack.append(tag.name)
                }
                return makeElementStart(tag: tag, ns: ns)
            case 0x26: // '&'
                return try readEntityOrCharRef()
            default:
                return try readText()
            }
        }
    }

    // MARK: - Tags

    /// Whether the scalars buffered from the current position are a proper
    /// prefix of `pattern` — the construct's open spans the buffered end, so
    /// more input could still complete it. Returns false when the buffered
    /// bytes already diverge from the pattern (a complete non-match) or when
    /// the whole pattern is buffered.
    private func isOpenPrefix(_ pattern: [UInt32]) -> Bool {
        guard !scanner.window.incomplete else { return false }
        for (k, p) in pattern.enumerated() {
            guard let c = scanner.peekAt(k) else {
                // The buffer ends before the pattern: a prefix so far.
                return true
            }
            if c != p {
                // The bytes diverge: not a prefix of this pattern.
                return false
            }
        }
        // The whole pattern is buffered and matched elsewhere; not a prefix.
        return false
    }

    private func readStartTag() throws -> (name: String, attributes: [XMLAttribute], selfClosing: Bool) {
        guard scanner.peek() == 0x3C else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected <")
        }
        scanner.advance() // consume '<'
        let name = try readName()
        var attrs: [XMLAttribute] = []
        var seen: Set<String> = []
        var selfClosing = false
        while true {
            scanner.skipWhitespace()
            guard let c = scanner.peek() else {
                // A dry window with more input to come is a pause, not an end.
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unterminated start tag")
            }
            if c == 0x3E { // '>'
                scanner.advance()
                break
            }
            if c == 0x2F { // '/'
                scanner.advance()
                guard scanner.peek() == 0x3E else {
                    if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset, message: "expected > after / in start tag")
                }
                scanner.advance()
                selfClosing = true
                break
            }
            // Attribute.
            let attrName = try readName()
            if seen.contains(attrName) {
                throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "duplicate attribute \(attrName)")
            }
            seen.insert(attrName)
            if attrs.count >= config.maxAttributes {
                throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "too many attributes")
            }
            scanner.skipWhitespace()
            guard scanner.peek() == 0x3D else { // '='
                if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "expected = in attribute")
            }
            scanner.advance()
            scanner.skipWhitespace()
            let value = try readAttributeValue()
            // Erratum E57: the xml:space attribute value must be "preserve"
            // or "default"; any other value is an error.
            if attrName == "xml:space", value != "preserve", value != "default" {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "xml:space value must be preserve or default")
            }
            // Attribute-value normalization (§3.3.3): for an attribute whose
            // declared type is not CDATA, runs of whitespace collapse to one
            // space and leading/trailing whitespace is removed.
            let declaredType = dtd?.attributes[name]?.first(where: { $0.attrName == attrName })?.type
            let normalized: String
            if let t = declaredType, t != "CDATA" {
                normalized = normalizeAttributeValue(value)
            } else {
                normalized = value
            }
            attrs.append(XMLAttribute(name: attrName, value: normalized))
            // Whitespace is required between attributes (S+ in the Att spec).
            // The next token must be whitespace, `>` or `/`; a name-start char
            // directly after an attribute value is not well-formed.
            if let n = scanner.peek(), Productions.isNameStartChar(n) {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "whitespace required between attributes")
            }
        }
        // Default attribute values (§3.2.2): a declared attribute the
        // element does not specify takes its DTD default. A #FIXED value
        // that a specified attribute contradicts is a validity error, not a
        // well-formedness one, so the specified value is kept in the event
        // stream (the suite's canonical OUTPUT does the same, ibm41i02).
        // A default value is normalized like a specified one (§3.3.3): for
        // a non-CDATA type, whitespace runs collapse and the ends are
        // stripped (valid-sa-096).
        if let decls = dtd?.attributes[name] {
            func normalizedDefault(_ decl: AttributeDecl) -> String {
                guard let dv = decl.defaultValue else { return "" }
                return decl.type != "CDATA" ? normalizeAttributeValue(dv) : dv
            }
            for decl in decls where !attrs.contains(where: { $0.name == decl.attrName }) {
                if decl.defaultValue != nil {
                    attrs.append(XMLAttribute(name: decl.attrName, value: normalizedDefault(decl)))
                }
            }
        }
        return (name, attrs, selfClosing)
    }

    private func readEndTag() throws -> XMLEvent {
        scanner.advance() // '<'
        scanner.advance() // '/'
        let name = try readName()
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else {
            if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected > in end tag")
        }
        scanner.advance()
        guard let top = elementStack.last, top == name else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "mismatched end tag \(name)")
        }
        // Per §4.4.2, inside a parsed entity an end tag may only close an
        // element that was opened inside the entity: the element stack must
        // not drop below the depth recorded when the entity was entered.
        if let enteredDepth = entityElementDepths.last, elementStack.count <= enteredDepth {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "end tag closes an element opened outside the entity")
        }
        elementStack.removeLast()
        popNamespaceScope()
        if elementStack.isEmpty {
            phase = .done
        }
        return .elementEnd(name: name)
    }

    /// After the root end tag only whitespace, comments and PIs may remain.
    /// Trailing PIs are emitted as events (the suite's canonical form keeps
    /// them: `CanonXML ::= Pi* element Pi*`, ibm27v02); comments are dropped
    /// by the canonical writer and are not emitted here.
    private func skipTrailing() throws {
        while true {
            scanner.skipWhitespace()
            if scanner.atEnd {
                // A dry window with more input to come is a pause, not the
                // end of the trailing content (roadmap M9 step 2).
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                return
            }
            if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) {
                try scanner.skipComment()
                continue
            }
            if scanner.peek() == 0x3C, scanner.peekAt(1) == 0x3F {
                // Validate the PI (rejects the reserved target `xml`, which
                // would otherwise be a misplaced XML declaration), then emit
                // it.
                let (target, text) = try scanner.readPI()
                pending.append(.processingInstruction(target: target, text: text))
                continue
            }
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "content after root element")
        }
    }

    // MARK: - Names

    private func readName() throws -> String {
        guard let first = scanner.peek(), Productions.isNameStartChar(first) else {
            // A dry window with more input to come is a pause, not a bad name.
            if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .badNameStart, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "invalid name start character")
        }
        var name = ""
        while let c = scanner.peek() {
            if name.isEmpty {
                if !Productions.isNameStartChar(c) { break }
            } else {
                if !Productions.isNameChar(c) { break }
            }
            name.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
            if name.count > config.maxNameLength {
                throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "name too long")
            }
        }
        guard !name.isEmpty else {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "empty name")
        }
        return name
    }

    // MARK: - Attribute values

    /// Normalize an attribute value for a non-CDATA declared type (§3.3.3):
    /// replace each run of whitespace with a single space and strip leading
    /// and trailing whitespace.
    private func normalizeAttributeValue(_ value: String) -> String {
        var out = ""
        var inSpace = false
        for scalar in value.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" {
                inSpace = true
                continue
            }
            if inSpace, !out.isEmpty { out.append(" ") }
            inSpace = false
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    private func readAttributeValue() throws -> String {
        guard let quote = scanner.peek(), quote == 0x22 || quote == 0x27 else { // '"' or '\''
            if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected quoted attribute value")
        }
        scanner.advance() // consume opening quote
        var value = ""
        while true {
            guard let c = scanner.peek() else {
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unterminated attribute value")
            }
            if c == quote {
                scanner.advance()
                break
            }
            if c == 0x3C { // '<'
                throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "< not allowed in attribute value")
            }
            if c == 0x26 { // '&'
                let resolved = try readEntityOrCharRefValue(inAttribute: true)
                for v in resolved { value.unicodeScalars.append(xmlScalar(v)) }
                continue
            }
            // Line-end normalization.
            if c == 0x0D {
                scanner.advance()
                if scanner.peek() == 0x0A { scanner.advance() }
                value.append(" ")
                continue
            }
            if c == 0x0A {
                scanner.advance()
                value.append(" ")
                continue
            }
            // Char production: attribute values must contain only legal XML
            // characters.
            guard Productions.isChar(c) else {
                throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "illegal character in attribute value")
            }
            // Attribute-value normalization (§3.3.3): a literal tab in an
            // attribute value becomes a space before the value is stored,
            // whatever the declared type (valid-sa-104).
            if c == 0x09 {
                value.append(" ")
                scanner.advance()
                continue
            }
            value.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return value
    }

    // MARK: - Text

    private func readText() throws -> XMLEvent {
        var text = ""
        while true {
            // Text runs to the end of the buffered input: a dry window ends
            // the run, and the next `next()` call continues it (text is not a
            // token, so a pause must not split it into two events).
            scanner.window.ensure(upto: scanner.index)
            guard let c = scanner.peek() else {
                // A dry window with more input to come is a pause: the text
                // run continues after more input arrives, and the rewind to
                // the run's start makes the re-read exact (text is never
                // split into two events).
                if scanner.window.incomplete { throw XMLParserNeedInput() }
                break
            }
            if c == 0x3C { break } // '<'
            if c == 0x26 { break } // '&' — handled as its own event
            // Char production: every character in text must be a legal XML
            // character (rejects C0 controls, DEL, FFFE/FFFF, ...).
            guard Productions.isChar(c) else {
                throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "illegal character in text")
            }
            // A literal ']]>' sequence is not well-formed in text.
            if c == 0x5D && scanner.peekAt(1) == 0x5D && scanner.peekAt(2) == 0x3E { // ']]>'
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "literal ']]>' not allowed in text")
            }
            // Line-end normalization (§2.11): a CRLF pair and a lone CR each
            // become a single LF in the text content. Inside an entity frame
            // the text is replacement text, not source: a CR there came from
            // a character reference in the DTD value and is preserved
            // (valid-sa-068).
            if c == 0x0D, entityStack.isEmpty {
                scanner.advance()
                if scanner.peek() == 0x0A { scanner.advance() }
                text.unicodeScalars.append(xmlScalar(0x0A))
                continue
            }
            text.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        guard !text.isEmpty else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "empty text")
        }
        return .text(text)
    }

    /// Whether `c` is XML whitespace (space, tab, CR, LF).
    private func isWhitespace(_ c: UInt32?) -> Bool {
        guard let c else { return false }
        return c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A
    }

    /// Read a run of inter-element whitespace and emit it as a single text
    /// event (canonical XML: ignorable white space is significant).
    private func readWhitespaceRun() throws -> XMLEvent {
        var text = ""
        while let c = scanner.peek(), isWhitespace(c) {
            // Line-end normalization (§2.11): a CRLF pair and a lone CR each
            // become a single LF. Inside an entity frame the text is
            // replacement text; a CR there is preserved (valid-sa-068).
            if c == 0x0D, entityStack.isEmpty {
                scanner.advance()
                if scanner.peek() == 0x0A { scanner.advance() }
                text.unicodeScalars.append(xmlScalar(0x0A))
                continue
            }
            text.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return .text(text)
    }

    // MARK: - CDATA

    private func readCDATA() throws -> XMLEvent {
        let content = try scanner.readCDATA()
        return .cdata(content)
    }

    private func readComment() throws -> XMLEvent {
        let content = try scanner.readComment()
        return .comment(content)
    }

    private func readPI() throws -> XMLEvent {
        // The PI-target colon rule is a namespace well-formedness rule; it
        // applies only when namespace processing does (NAMESPACE='yes').
        let (target, text) = try scanner.readPI(allowPIColon: !config.namespaceAware)
        return .processingInstruction(target: target, text: text)
    }

    // MARK: - Entities and character references

    /// Resolve a named entity to its replacement text. Predefined entities
    /// and internal general entities declared in the DTD resolve; anything
    /// else (undefined, or an external entity we do not fetch) is an error.
    private func resolveNamedEntity(_ name: String) throws -> String {
        switch name {
        case "lt": return "<"
        case "gt": return ">"
        case "amp": return "&"
        case "apos": return "'"
        case "quot": return "\""
        default:
            // No External Entity References WFC (§3.1): a standalone="yes"
            // document must not reference an entity declared in the external
            // subset.
            if standalone == "yes", externalEntityNames.contains(name) {
                throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "standalone document references external entity " + name)
            }
            guard let decl = dtd?.entities[name],
                  case .general = decl.kind,
                  let value = decl.value else {
                // WFC: Parsed Entity — a reference to an unparsed entity
                // (declared with NDATA) is not well-formed (ibm68n08,
                // not-wf-sa-083).
                if let decl = dtd?.entities[name], decl.isUnparsed {
                    throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "reference to unparsed entity " + name)
                }
                // Per the XML errata (E13), when the DTD contains a parameter
                // entity reference, an undeclared general entity reference is
                // a validity error rather than a well-formedness error, so a
                // non-validating parser must accept it.
                if dtd?.hasParameterEntityReference == true {
                    return ""
                }
                throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "undefined entity \(name)")
            }
            return value
        }
    }

    /// Read an entity or character reference in a text or attribute context.
    /// Returns the resolved characters. Predefined entities and character
    /// references are resolved; any other entity reference is an error
    /// (undefined without a DTD). When `inAttribute` is set, WFC: No < in
    /// Attribute Values applies to the resolved text of an entity reference
    /// (a character reference such as `&lt;` is exempt — the WFC is about the
    /// entity's replacement text, not a reference in the source).
    private func readEntityOrCharRefValue(inAttribute: Bool = false) throws -> [UInt32] {
        guard scanner.peek() == 0x26 else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected &")
        }
        if scanner.matches([0x26, 0x23]) { // '&#'
            let v = try scanner.readCharRef()
            return [v]
        }
        // Named entity reference.
        scanner.advance() // consume '&'
        var name = ""
        while let c = scanner.peek() {
            if c == 0x3B { break } // ';'
            name.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        guard scanner.peek() == 0x3B else {
            if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "missing ; in entity reference")
        }
        scanner.advance() // consume ';'
        // The five predefined entities are character references in disguise;
        // their resolved text is exempt from WFC: No < in Attribute Values
        // (valid-sa-040 uses `&lt;` directly). Only a DTD-declared entity's
        // replacement text is checked.
        let isPredefined = ["lt", "gt", "amp", "apos", "quot"].contains(name)
        var value = try resolveNamedEntity(name)
        if inAttribute, !isPredefined {
            // WFC: No < in Attribute Values. A '<' that arrives through a
            // DTD-declared entity's replacement text is not well-formed.
            if value.contains("<") {
                throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "< not allowed in attribute value")
            }
            // A bare '&' in a DTD-declared entity's replacement text is not
            // well-formed in an attribute value (not-wf-sa-115): the source
            // '&' was part of a reference, but the resolved text is not.
            // A '&' that begins a nested entity reference (e.g. `&number;`)
            // is expanded recursively and is not a bare ampersand.
            var k = value.startIndex
            while k < value.endIndex {
                guard value[k] == "&" else { k = value.index(after: k); continue }
                var m = value.index(after: k)
                // A numeric character reference: &#...; or &#x...;
                if m < value.endIndex, value[m] == "#" {
                    m = value.index(after: m)
                    if m < value.endIndex, value[m] == "x" || value[m] == "X" { m = value.index(after: m) }
                    while m < value.endIndex, value[m].isNumber || "abcdefABCDEF".contains(value[m]) { m = value.index(after: m) }
                } else {
                    // A named entity reference: Name ';'
                    while m < value.endIndex, !value[m].isWhitespace && value[m] != ";" { m = value.index(after: m) }
                }
                if m < value.endIndex, value[m] == ";" {
                    // A nested reference: expand it recursively and continue.
                    var ref = ""
                    var r = value.index(after: k)
                    while r < m { ref.unicodeScalars.append(value[r].unicodeScalars.first!); r = value.index(after: r) }
                    let nested = try resolveNamedEntity(ref)
                    // The nested value is spliced in; check it too.
                    if nested.contains("<") || nested.contains("&") {
                        throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                              byteOffset: scanner.byteOffset,
                                              message: "illegal character in attribute value from nested entity")
                    }
                    value.replaceSubrange(k...m, with: nested)
                    k = value.startIndex
                    continue
                }
                // A bare '&' (not part of a reference).
                throw XMLParserError(code: .badChar, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "bare & not allowed in attribute value")
            }
        }
        // An entity reference inside an attribute value is normalized like
        // the value itself (§3.3.3): a line ending or tab in the replacement
        // text becomes a single space (valid-sa-108).
        var normalized = ""
        for scalar in value.unicodeScalars {
            if scalar == "\r" || scalar == "\n" || scalar == "\t" {
                normalized.append(" ")
            } else {
                normalized.unicodeScalars.append(scalar)
            }
        }
        return normalized.unicodeScalars.map { $0.value }
    }

    /// Read an entity or character reference as a standalone event.
    private func readEntityOrCharRef() throws -> XMLEvent {
        if scanner.matches([0x26, 0x23]) {
            let v = try scanner.readCharRef()
            return .charRef(v)
        }
        scanner.advance()
        var name = ""
        while let c = scanner.peek() {
            if c == 0x3B { break }
            name.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        guard scanner.peek() == 0x3B else {
            if scanner.peek() == nil, scanner.window.incomplete { throw XMLParserNeedInput() }
            throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "missing ; in entity reference")
        }
        scanner.advance()
        // No External Entity References WFC (§3.1): a standalone="yes"
        // document must not reference an entity declared in the external
        // subset. This check happens before the entity is resolved or
        // spliced, for both internal and external entities.
        if standalone == "yes", externalEntityNames.contains(name) {
            throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "standalone document references external entity " + name)
        }
        // A general parsed entity's content (which may itself contain markup)
        // is parsed in place. Splice it in — for both external entities
        // (fetched through the resolver) and internal entities (whose value
        // is the replacement text).
        if let decl = dtd?.entities[name], case .general = decl.kind {
            // WFC: Parsed Entity — a reference to an unparsed entity (NDATA)
            // is not well-formed (ibm68n08, not-wf-sa-083).
            if decl.isUnparsed {
                throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "reference to unparsed entity " + name)
            }
            if decl.value == nil, decl.systemId != nil {
                return try spliceExternalEntity(named: name)
            }
            if let value = decl.value {
                return try spliceInternalEntity(named: name, value: value)
            }
        }
        return .text(try resolveNamedEntity(name))
    }

    /// Splice an internal general entity's replacement text into the parse at
    /// the current position. The text is parsed as markup in place (an
    /// internal general entity is a parsed entity). The current scanner is
    /// saved on `entityStack` and restored by `nextInBody()` once the
    /// entity's content is exhausted.
    private func spliceInternalEntity(named name: String, value: String) throws -> XMLEvent {
        // No Recursion WFC: a general parsed entity must not be recursively
        // referenced.
        if entityStack.contains(where: { $0.name == name }) {
            throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "recursive reference to entity \(name)")
        }
        // Billion-laughs defence: cap the total number of entity expansions.
        entityExpansionCount += 1
        if entityExpansionCount > config.maxEntityExpansions {
            throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "entity expansion limit exceeded")
        }
        // The replacement text is scanned as a document of its own. Its
        // line endings are NOT normalized here: a CR in the value came from
        // a character reference or a literal in the DTD and is text data
        // (§2.11 normalizes the source document's line endings at decode
        // time, not the entity's replacement text — valid-sa-068).
        let scalars = value.unicodeScalars.map { UInt32($0.value) }
        entityStack.append((name: name, scanner: scanner))
        entityElementDepths.append(elementStack.count)
        scanner = Scanner(DecodedDocument(scalars: scalars, encoding: scanner.encoding))
        // Parse the first token of the entity content in place.
        return try nextInBody()
    }

    /// Splice an external general entity's content into the parse at the
    /// current position. The entity is fetched through the configured
    /// resolver, decoded (honoring a BOM and an optional text declaration,
    /// per XML §4.3.3), and parsed as markup. The current scanner is saved on
    /// `entityStack` and restored by `nextInBody()` once the entity's content
    /// is exhausted.
    private func spliceExternalEntity(named name: String) throws -> XMLEvent {
        guard let decl = dtd?.entities[name], let systemId = decl.systemId else {
            throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "external entity \(name) has no system id")
        }
        guard let resolver = config.externalEntityResolver else {
            throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "no external entity resolver configured for \(name)")
        }
        // No Recursion WFC: a general parsed entity must not be recursively
        // referenced. `name` is already active if any enclosing frame on
        // `entityStack` is expanding it.
        if entityStack.contains(where: { $0.name == name }) {
            throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "recursive reference to entity \(name)")
        }
        // Billion-laughs defence: an external parsed entity is an expansion
        // like any other and counts against the same cap.
        entityExpansionCount += 1
        if entityExpansionCount > config.maxEntityExpansions {
            throw XMLParserError(code: .limitExceeded, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "entity expansion limit exceeded")
        }
        let bytes = try resolver.resolve(systemId: systemId, publicId: decl.publicId)
        entityStack.append((name: name, scanner: scanner))
        entityElementDepths.append(elementStack.count)
        scanner = try scannerForExternalEntity(bytes: bytes)
        // Parse the first token of the entity content in place.
        return try nextInBody()
    }

    /// Decode an external entity's raw bytes into a scanner positioned at the
    /// start of its content. A BOM (if any) fixes the encoding; an optional
    /// text declaration at the start is consumed and validated (no `standalone`,
    /// and its version must match the document's). Per XML §4.3.3.
    private func scannerForExternalEntity(bytes: [UInt8]) throws -> Scanner {
        let encoding = try Encoding.detectValidated(from: bytes)
        let doc = try encoding.decode(bytes)
        var sc = Scanner(doc)
        // Consume an optional text declaration (`<?xml ... ?>`) at the start.
        if sc.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) {
            let after = sc.peekAt(5)
            if after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D {
                let version = try sc.readTextDecl()
                // Version Match: when the text declaration carries a version
                // it must equal the document's version. A text declaration
                // without a version (accepted by the W3C conformance suite)
                // has nothing to match.
                if !version.isEmpty && version != docVersion {
                    throw XMLParserError(code: .badExternalEntity, line: sc.line, column: sc.column,
                                          byteOffset: sc.byteOffset,
                                          message: "text declaration version \(version) does not match document version \(docVersion)")
                }
            }
        }
        return sc
    }

    // MARK: - Namespace well-formedness

    /// A QName is `Prefix? ':' LocalPart` or `LocalPart`; each part is an
    /// NCName (a Name with no colon). `readName` already validated the whole
    /// string as a Name, so this only checks the colon structure and that the
    /// local part starts with a NameStartChar.
    private func validateQName(_ name: String, what: String) throws {
        let colonCount = name.filter { $0 == ":" }.count
        if colonCount == 0 { return } // plain LocalPart, already a valid Name
        if colonCount > 1 {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "\(what) is not a valid QName (multiple colons)")
        }
        guard let colonIdx = name.firstIndex(of: ":") else { return }
        let prefix = String(name[name.startIndex..<colonIdx])
        let local = String(name[name.index(after: colonIdx)...])
        if prefix.isEmpty {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "\(what) is not a valid QName (empty prefix)")
        }
        if local.isEmpty {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "\(what) is not a valid QName (empty local part)")
        }
        if !Productions.isNameStartChar(local.unicodeScalars.first!.value) {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "\(what) is not a valid QName (local part must start with a name-start char)")
        }
    }

    /// The prefix of a (possibly unprefixed) name, or nil if unprefixed.
    private func prefixOf(_ name: String) -> String? {
        guard let i = name.firstIndex(of: ":") else { return nil }
        return String(name[name.startIndex..<i])
    }

    /// The local part of a (possibly prefixed) name.
    private func localPartOf(_ name: String) -> String {
        guard let i = name.firstIndex(of: ":") else { return name }
        return String(name[name.index(after: i)...])
    }

    /// Check the namespace well-formedness constraints for a start tag and
    /// push the element's namespace scope. The scope is the parent scope plus
    /// the `xmlns` / `xmlns:prefix` attributes on this element.
    @discardableResult
    private func checkNamespacesAndPushScope(name: String, attributes: [XMLAttribute]) throws -> (namespaceURI: String?, localName: String?) {
        // When namespace processing does not apply (the catalog's
        // NAMESPACE='no' cases), names are plain Names — already validated as
        // Names by the scanner — and no namespace well-formedness rules are
        // enforced. Push an empty scope to keep nsStack in sync with the
        // element stack, then return.
        guard config.namespaceAware else {
            nsStack.append([:])
            return (nil, nil)
        }

        // 1. Validate the element name as a QName.
        try validateQName(name, what: "element name")

        // 2. Build the new scope from the parent scope plus this element's
        //    namespace declarations, enforcing the well-formedness rules.
        var newScope = nsStack.last ?? [:]
        var declared: Set<String> = []
        for attr in attributes {
            let an = attr.name
            if an == "xmlns" {
                // Default namespace declaration.
                if declared.contains("__default__") {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "duplicate default namespace declaration")
                }
                declared.insert("__default__")
                if attr.value == Self.xmlNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xml namespace URI may not be bound to the default namespace")
                }
                if attr.value == Self.xmlnsNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xmlns namespace URI may not be bound to the default namespace")
                }
                newScope[""] = attr.value
            } else if an.hasPrefix("xmlns:") {
                let prefix = String(an.dropFirst(6))
                // The prefix part of an xmlns: attribute must be a valid NCName.
                if prefix.isEmpty {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "xmlns: attribute has an empty prefix")
                }
                // The `xml` prefix may only be declared with its correct
                // reserved URI; any other URI is not well-formed (029).
                if prefix == "xml" && attr.value != Self.xmlNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xml prefix may only be bound to its reserved namespace URI")
                }
                if prefix == "xmlns" {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xmlns prefix is reserved and may not be declared")
                }
                if declared.contains(prefix) {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "duplicate namespace declaration for prefix \(prefix)")
                }
                declared.insert(prefix)
                if attr.value.isEmpty {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "empty namespace URI is not well-formed in XML 1.0")
                }
                // The reserved xml namespace URI may only be bound to the
                // `xml` prefix, never to another prefix (030).
                if prefix != "xml" && attr.value == Self.xmlNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xml namespace URI may only be bound to the xml prefix")
                }
                if attr.value == Self.xmlnsNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xmlns namespace URI may not be bound to a prefix")
                }
                newScope[prefix] = attr.value
            }
        }

        // 3. Check that the element's prefix (if any) is bound. The element's
        //    own declarations are in scope for the element, so look up in the
        //    new scope (which includes them). The `xml` and `xmlns` prefixes
        //    are always bound (implicit), so they are always considered bound.
        var elementNS = ""
        if let p = prefixOf(name) {
            // NE13c: an element must not have the prefix `xmlns`.
            if p == "xmlns" {
                throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "element must not have the xmlns prefix")
            }
            if p == "xml" {
                elementNS = Self.xmlNamespaceURI
            } else {
                guard let u = newScope[p] else {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "unbound element prefix \(p)")
                }
                elementNS = u
            }
        } else if let d = newScope[""] {
            // Unprefixed element: takes the default namespace in scope.
            elementNS = d
        }

        // 4. Check that each attribute's prefix (if any) is bound, and that
        //    no two attributes share an expanded name. Per Namespaces in XML
        //    1.0, an *unprefixed* attribute is in no namespace (the empty
        //    namespace) even when a default namespace is in scope — only a
        //    prefixed attribute takes its namespace from a prefix binding.
        //    This is what separates rmt-ns10-036 (two prefixed attributes
        //    with the same expanded name, not-wf) from rmt-ns10-039/040
        //    (a prefixed and an unprefixed attribute, different expanded
        //    names, well-formed).
        var seenExpanded: Set<String> = []
        for attr in attributes {
            let an = attr.name
            if an == "xmlns" || an.hasPrefix("xmlns:") { continue }
            try validateQName(an, what: "attribute name")
            let local = localPartOf(an)
            var nsURI: String
            if let p = prefixOf(an) {
                // The `xml` and `xmlns` prefixes are always bound.
                if p == "xml" {
                    nsURI = Self.xmlNamespaceURI
                } else if p == "xmlns" {
                    nsURI = Self.xmlnsNamespaceURI
                } else if let u = newScope[p] {
                    nsURI = u
                } else {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "unbound attribute prefix \(p)")
                }
            } else {
                // Unprefixed attribute: always in no namespace.
                nsURI = ""
            }
            let expanded = nsURI + "\u{0}" + local
            if seenExpanded.contains(expanded) {
                throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "duplicate attribute \(an) by expanded name")
            }
            seenExpanded.insert(expanded)
        }

        // 5. Push the new scope.
        nsStack.append(newScope)
        return (elementNS, localPartOf(name))
    }

    /// Pop the namespace scope after an element end tag.
    private func popNamespaceScope() {
        if !nsStack.isEmpty { nsStack.removeLast() }
    }

    /// Build the element-start event. When namespace processing applies, the
    /// element's resolved namespace URI and local name are attached and each
    /// attribute's namespace is resolved from its prefix and the in-scope
    /// declarations; otherwise the plain `elementStart` is emitted.
    private func makeElementStart(tag: (name: String, attributes: [XMLAttribute], selfClosing: Bool),
                                  ns: (namespaceURI: String?, localName: String?)) -> XMLEvent {
        // Emit the resolved event only when namespace processing applies and
        // the element actually carries namespace information (a prefix or a
        // default namespace in scope). A plain unprefixed element with no
        // namespace declarations keeps the simple `elementStart`, so the
        // common case is unchanged.
        // The element carries namespace information when its own name has a
        // prefix, a default namespace is in scope, or any (non-declaration)
        // attribute has a prefix.
        let hasPrefixedAttr = tag.attributes.contains {
            $0.name != "xmlns" && !$0.name.hasPrefix("xmlns:") && prefixOf($0.name) != nil
        }
        guard config.namespaceAware, let nsURI = ns.namespaceURI, let local = ns.localName,
              !nsURI.isEmpty || prefixOf(tag.name) != nil || hasPrefixedAttr else {
            return .elementStart(name: tag.name, attributes: tag.attributes)
        }
        // Resolve each attribute's namespace from the scope in effect for
        // this element (nsStack.last is the scope pushed for it).
        let scope = nsStack.last ?? [:]
        var resolved: [XMLAttribute] = []
        for attr in tag.attributes {
            if attr.name == "xmlns" || attr.name.hasPrefix("xmlns:") {
                // Namespace declarations carry no resolved namespace here.
                resolved.append(XMLAttribute(name: attr.name, value: attr.value,
                                             namespaceURI: nil, localName: nil))
                continue
            }
            let aNS: String
            if let p = prefixOf(attr.name) {
                if p == "xml" {
                    aNS = Self.xmlNamespaceURI
                } else if p == "xmlns" {
                    aNS = Self.xmlnsNamespaceURI
                } else {
                    aNS = scope[p] ?? ""
                }
            } else {
                // Unprefixed attribute: in no namespace.
                aNS = ""
            }
            resolved.append(XMLAttribute(name: attr.name, value: attr.value,
                                         namespaceURI: aNS, localName: localPartOf(attr.name)))
        }
        return .elementStartResolved(name: tag.name, namespaceURI: nsURI, localName: local,
                                     attributes: resolved)
    }
}
