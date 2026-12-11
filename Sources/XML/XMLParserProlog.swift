// XMLParserProlog.swift
// swift-xml
//
// The document prolog, split out of XMLParser.swift (roadmap M9
// step 5): the XML declaration, the DOCTYPE and its subsets through
// the unified DTD reader, and the root element's start tag.

import Foundation

extension XMLParser {
    // MARK: - Prolog

    func skipXMLDeclIfPresent() throws {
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

    func nextInProlog() throws -> XMLEvent? {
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
    func parseExternalSubsetUnified(into reader: inout DTDReader,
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
    func adoptUnifiedPosition(_ bottom: (scalars: [UInt32], index: Int, line: Int, column: Int)) {
        scanner.adoptPosition(scalars: bottom.scalars, index: bottom.index,
                              line: bottom.line, column: bottom.column)
    }
}
