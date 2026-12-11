// XMLParserEntities.swift
// swift-xml
//
// Entity and character-reference resolution, split out of
// XMLParser.swift (roadmap M9 step 5): named-entity resolution, the
// attribute-value and content reference readers, and the splicing of
// internal and external general entities into the token stream.

import Foundation

extension XMLParser {
    // MARK: - Entities and character references

    /// Resolve a named entity to its replacement text. Predefined entities
    /// and internal general entities declared in the DTD resolve; anything
    /// else (undefined, or an external entity we do not fetch) is an error.
    func resolveNamedEntity(_ name: String) throws -> String {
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
    func readEntityOrCharRefValue(inAttribute: Bool = false) throws -> [UInt32] {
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
    func readEntityOrCharRef() throws -> XMLEvent {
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
    func spliceInternalEntity(named name: String, value: String) throws -> XMLEvent {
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
    func spliceExternalEntity(named name: String) throws -> XMLEvent {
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
    func scannerForExternalEntity(bytes: [UInt8]) throws -> Scanner {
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
}
