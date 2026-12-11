// DTDReader.swift
// swift-xml
//
// The unified DTD reader (roadmap M3 step 2, decision 0012): one reader
// serves the internal subset, the external subset, and every external
// parameter entity, with the declaration parsers in ElementDecl.swift,
// AttlistDecl.swift, EntityDecl.swift, and NotationDecl.swift.
//
// The reader is the only DTD path (decision 0012): it replaced the frozen
// DTDParser.swift and ExternalSubset.swift, which are deleted.

import Foundation

/// Reads a DOCTYPE and its subsets with one set of declaration parsers.
struct DTDReader {
    var input: DTDInput
    var dtd = DTD()
    /// The external subset identifier, if the DOCTYPE has one.
    var externalSubset: ExternalSubsetRef?
    let resolver: (any ExternalEntityResolver)?
    let namespaceAware: Bool
    /// True while reading the internal subset (or an internal-subset-declared
    /// PE): the §2.8 PEs-in-Internal-Subset rules and the internal
    /// declaration parser's stricter checks apply.
    var isInternal: Bool
    /// The document version, for external entity text declarations.
    var docVersion: String

    init(input: DTDInput, resolver: (any ExternalEntityResolver)?,
         namespaceAware: Bool, isInternal: Bool, docVersion: String = "1.0") {
        self.input = input
        self.resolver = resolver
        self.namespaceAware = namespaceAware
        self.isInternal = isInternal
        self.docVersion = docVersion
    }

    /// The error for the current position.
    func err(_ code: XMLParserError.Code, _ message: String) -> XMLParserError {
        XMLParserError(code: code, line: input.line, column: input.column,
                       byteOffset: 0, message: message)
    }

    // MARK: - Helpers shared by every declaration parser

    mutating func readName() throws -> String {
        guard let first = input.peek(), Productions.isNameStartChar(first) else {
            throw err(.badNameStart, "invalid name in DTD")
        }
        var name = ""
        while let c = input.peek() {
            if name.isEmpty {
                if !Productions.isNameStartChar(c) { break }
            } else {
                if !Productions.isNameChar(c) { break }
            }
            name.unicodeScalars.append(xmlScalar(c))
            input.advance()
        }
        guard !name.isEmpty else {
            throw err(.badName, "empty name in DTD")
        }
        return name
    }

    /// Read an Nmtoken [13] `Nmtoken ::= NameChar+` (enumerated-type lists).
    mutating func readNmtoken() throws -> String {
        guard let first = input.peek(), Productions.isNameChar(first) else {
            throw err(.badNameStart, "invalid nmtoken in DTD")
        }
        var token = ""
        while let c = input.peek(), Productions.isNameChar(c) {
            token.unicodeScalars.append(xmlScalar(c))
            input.advance()
        }
        return token
    }

    mutating func readQuotedString() throws -> String {
        guard let quote = input.peek(), quote == 0x22 || quote == 0x27 else {
            throw err(.unexpectedConstruct, "expected quoted string in DTD")
        }
        input.advance()
        var value = ""
        while true {
            guard let c = input.peek() else {
                throw err(.unexpectedEOF, "unterminated quoted string in DTD")
            }
            if c == quote {
                input.advance()
                break
            }
            if isInternal, !Productions.isChar(c) {
                throw err(.unexpectedConstruct, "invalid character in quoted string")
            }
            value.unicodeScalars.append(xmlScalar(c))
            input.advance()
        }
        return value
    }

    /// WFC: Public ID cannot contain `[`, and every character must be a
    /// PubidChar [12].
    func checkPublicId(_ raw: String) throws {
        if raw.contains("[") {
            throw err(.badExternalEntity, "public identifier must not contain [")
        }
        for s in raw.unicodeScalars where !Productions.isPubidChar(s.value) {
            throw err(.badExternalEntity, "invalid character in public identifier")
        }
    }

    /// Read the SYSTEM ID that follows a PUBLIC ID (required, with
    /// whitespace between).
    mutating func readSystemAfterPublic(publicId raw: String) throws -> (String, String) {
        try checkPublicId(raw)
        let before = input.topIndex
        input.skipWhitespace()
        if input.topIndex == before {
            throw err(.unexpectedConstruct, "whitespace required between public and system IDs")
        }
        let systemId = try readQuotedString()
        if systemId.contains("#") {
            throw err(.unexpectedConstruct, "system literal must not contain a URI fragment")
        }
        return (raw, systemId)
    }

    /// Read a PUBLIC ID followed by an *optional* SYSTEM ID, as in a
    /// NOTATION declaration ([85]).
    mutating func readNotationPublicSystemPair(publicId raw: String) throws -> (String, String?) {
        try checkPublicId(raw)
        input.skipWhitespace()
        var systemId: String? = nil
        if let c = input.peek(), c == 0x22 || c == 0x27 {
            systemId = try readQuotedString()
        }
        return (raw, systemId)
    }

    // MARK: - Parameter entity references

    /// Read a `%name;` reference at the input and return the declaration's
    /// name (the expansion must be a single valid Name). Nested references
    /// are resolved so name fragments concatenate (`do` + `c` -> `doc`).
    mutating func readDeclName() throws -> String {
        if input.peek() == 0x25 { // '%'
            // WFC: PEs in Internal Subset: a PE may not appear inside an
            // internal-subset declaration.
            if isInternal {
                throw err(.unexpectedConstruct,
                          "parameter entity reference not allowed inside an internal-subset declaration")
            }
            return try expandPEName()
        }
        return try readName()
    }

    /// Read a `%name;` reference and return its text as a Name, resolving
    /// nested references against the DTD being built.
    mutating func expandPEName() throws -> String {
        input.advance() // consume '%'
        let peName = try readName()
        guard input.peek() == 0x3B else { // ';'
            throw err(.unexpectedConstruct, "expected ; after parameter entity reference")
        }
        input.advance()
        guard let decl = dtd.entities[peName], decl.kind == .parameter,
              let value = decl.value, !value.isEmpty else {
            throw err(.unexpectedConstruct, "undefined parameter entity " + peName)
        }
        var expanded = try resolveNestedPEs(value)
        expanded = expanded.trimmingCharacters(in: .whitespaces)
        guard !expanded.isEmpty, Productions.isName(expanded) else {
            throw err(.unexpectedConstruct, "parameter entity expansion is not a name")
        }
        return expanded
    }

    /// Resolve every `%name;` reference inside a value string against the
    /// DTD being built. Used for name fragments; bounded against cycles.
    mutating func resolveNestedPEs(_ value: String) throws -> String {
        var expanded = value
        var guardCount = 0
        while expanded.contains("%"), guardCount < 100 {
            guardCount += 1
            var result = ""
            var i = expanded.startIndex
            var replaced = false
            while i < expanded.endIndex {
                if expanded[i] == "%" {
                    var j = expanded.index(after: i)
                    while j < expanded.endIndex, expanded[j] != ";" { j = expanded.index(after: j) }
                    if j < expanded.endIndex {
                        let refName = String(expanded[expanded.index(after: i)..<j])
                        if let refDecl = dtd.entities[refName], refDecl.kind == .parameter,
                           let refValue = refDecl.value, !refValue.isEmpty {
                            result += refValue
                            i = expanded.index(after: j)
                            replaced = true
                            continue
                        }
                    }
                }
                result.append(expanded[i])
                i = expanded.index(after: i)
            }
            expanded = result
            if !replaced { break }
        }
        return expanded
    }

    /// Splice a parameter entity reference into the live token stream where
    /// a declaration fragment may appear (after a declaration keyword,
    /// between attribute declarations, inside a content model, as an
    /// attribute default). The expansion is pushed as a new frame with a
    /// separating trailing space, so the grammar re-reads it in place.
    mutating func splicePE() throws {
        // WFC: PEs in Internal Subset (§2.8): in the internal subset a
        // parameter entity reference may appear only between declarations,
        // never inside one. A '%' at a declaration position is therefore
        // not well-formed there (not-wf-sa-161, ibm29n03, ibm28an01).
        if isInternal {
            throw err(.unexpectedConstruct,
                      "parameter entity reference not allowed inside an internal-subset declaration")
        }
        input.advance() // consume '%'
        let peName = try readName()
        guard input.peek() == 0x3B else { // ';'
            throw err(.unexpectedConstruct, "expected ; after parameter entity reference")
        }
        input.advance()
        guard let decl = dtd.entities[peName], decl.kind == .parameter else {
            throw err(.unexpectedConstruct, "undefined parameter entity " + peName)
        }
        if let systemId = decl.systemId {
            // In a declaration position the PE stands for declaration text
            // (an AttValue, a name fragment, a content-model fragment): its
            // fetched text is pushed as a frame and the calling declaration
            // parser reads it in place. The frame pops when exhausted and
            // the parent text resumes after the reference.
            guard let resolver else {
                throw err(.badExternalEntity, "external parameter entity " + peName + " requires an externalEntityResolver")
            }
            let bytes = try resolver.resolve(systemId: systemId, publicId: decl.publicId,
                                             baseURL: decl.baseURL ?? input.currentBaseURL)
            let encoding = try Encoding.detectValidated(from: bytes)
            let doc = try encoding.decode(bytes)
            // The entity's own base is the directory of its system ID: a
            // relative system ID declared inside it resolves against that
            // (the E18 erratum).
            input.push(String(doc.scalars.compactMap { Unicode.Scalar($0) }.map { Character($0) }),
                       leading: false, trailing: true,
                       baseURL: Self.directory(ofSystemId: systemId, base: decl.baseURL ?? input.currentBaseURL))
            return
        }
        guard let value = decl.value else {
            throw err(.unexpectedConstruct, "undefined parameter entity " + peName)
        }
        // An internal PE inherits the base of the entity whose text declared
        // it, so a relative system ID inside it resolves against that base.
        input.push(value, leading: false, trailing: true,
                   baseURL: input.currentBaseURL)
    }

    /// The directory part of a system ID, resolved against the base URI of
    /// the entity that declared the reference. The result is the base URI
    /// for relative IDs declared inside the fetched entity (the E18
    /// erratum). An absolute systemId is used as-is; a relative one is
    /// joined to the base.
    static func directory(ofSystemId systemId: String, base: String?) -> String {
        let combined: String
        if systemId.hasPrefix("/"), base == nil {
            combined = systemId
        } else if let base {
            combined = base + systemId
        } else {
            combined = systemId
        }
        if let idx = combined.lastIndex(of: "/") {
            return String(combined[combined.startIndex...idx])
        }
        return ""
    }

    /// Handle a `%name;` reference between declarations: push the PE's text
    /// as a new frame and parse it as subset content (recursive: the pushed
    /// text is read by the same subset loop, and the frame pops when it is
    /// exhausted). External PEs are fetched through the resolver and read
    /// with the external rules, including their text declaration.
    mutating func expandPEBetweenDecls() throws {
        guard input.liveDepth() < 100 else {
            throw err(.badExternalEntity, "parameter entity expansion too deep")
        }
        input.advance() // consume '%'
        let peName = try readName()
        guard input.peek() == 0x3B else { // ';'
            throw err(.unexpectedConstruct, "expected ; after parameter entity reference")
        }
        input.advance()
        guard let decl = dtd.entities[peName], decl.kind == .parameter else {
            throw err(.unexpectedConstruct, "undefined parameter entity " + peName)
        }
        if let systemId = decl.systemId {
            guard let resolver else {
                throw err(.badExternalEntity, "external parameter entity " + peName + " requires an externalEntityResolver")
            }
            let bytes = try resolver.resolve(systemId: systemId, publicId: decl.publicId,
                                             baseURL: decl.baseURL ?? input.currentBaseURL)
            let encoding = try Encoding.detectValidated(from: bytes)
            let doc = try encoding.decode(bytes)
            // An external PE may begin with a text declaration (§4.3.3), but
            // it must be the very first construct: no whitespace may precede
            // it. If the entity starts with whitespace followed by `<?xml`,
            // the text declaration is not first and the entity is not
            // well-formed (ibm79n02).
            // The text declaration is the first construct only when it
            // starts at byte 0: whitespace before `<?xml` means the
            // declaration is not first and the entity is not well-formed
            // (ibm79n02). A `<?xml` at byte 0 is the declaration itself and
            // is accepted (valid-not-sa-012).
            func isXMLDecl(at i: Int) -> Bool {
                doc.scalars.count >= i + 5
                    && doc.scalars[i] == 0x3C && doc.scalars[i+1] == 0x3F
                    && doc.scalars[i+2] == 0x78 && doc.scalars[i+3] == 0x6D
                    && doc.scalars[i+4] == 0x6C
            }
            if !isXMLDecl(at: 0) {
                // Not a text declaration at byte 0. Whitespace followed by
                // `<?xml` is the not-wf case.
                var start = 0
                while start < doc.scalars.count,
                      doc.scalars[start] == 0x20 || doc.scalars[start] == 0x09
                      || doc.scalars[start] == 0x0A || doc.scalars[start] == 0x0D {
                    start += 1
                }
                if start > 0, isXMLDecl(at: start) {
                    throw err(.badExternalEntity,
                              "text declaration must be the first construct in an external entity")
                }
            }
            let text = String(doc.scalars.compactMap { Unicode.Scalar($0) }.map { Character($0) })
            input.push(text, leading: false, trailing: true,
                       baseURL: Self.directory(ofSystemId: systemId, base: decl.baseURL ?? input.currentBaseURL))
            // The sub-reader reads the pushed frame and stops when the frame
            // is exhausted (depth back to the parent), so the parent text
            // resumes after the reference.
            var sub = DTDReader(input: input, resolver: resolver,
                                namespaceAware: namespaceAware, isInternal: false,
                                docVersion: docVersion)
            sub.dtd = dtd
            try sub.readExternalSubsetBody(firstConstruct: true, stopDepth: input.liveDepth() - 1)
            dtd = sub.dtd
            input = sub.input
            return
        }
        guard let value = decl.value else {
            throw err(.unexpectedConstruct, "undefined parameter entity " + peName)
        }
        // Character references in the PE value are expanded when the PE is
        // referenced (§4.5.1), before the text is parsed as markup. The
        // pushed frame is read as subset content and stops when exhausted,
        // so the parent text resumes after the reference.
        let expandedValue = try DTDValueText.expandCharRefs(value)
        // A PE between declarations stands for whole markup declarations:
        // push its text as an OPAQUE frame and return, so the caller's
        // subset loop reads the pushed frame as subset content. A
        // declaration being read when the reference appears must not read
        // past the frame boundary into the parent text (WFC: PE Between
        // Declarations), so the frame does not fall through when exhausted;
        // the subset loop pops it explicitly.
        input.push(expandedValue, leading: false, trailing: true, transparent: false,
                   baseURL: input.currentBaseURL)
    }

    // MARK: - Post-subset validation

    /// Validate the DTD after the subsets are read (the checks the frozen
    /// parsers run in `validateInternalSubset`): circular general entity
    /// references and attribute defaults that reference unknown entities.
    mutating func validateSubsetDTD() throws {
        var state: [String: Int] = [:]
        func dfs(_ name: String) throws {
            if state[name] == 1 { return }
            if state[name] == 0 {
                throw err(.unexpectedConstruct, "circular entity reference \(name)")
            }
            state[name] = 0
            guard let decl = dtd.entities[name], decl.kind == .general,
                  let value = decl.value else {
                state[name] = 1
                return
            }
            var i = value.startIndex
            while i < value.endIndex {
                if value[i] == "<" && value[i...].hasPrefix("<![CDATA[") {
                    if let end = value.range(of: "]]>", range: i..<value.endIndex) {
                        i = end.upperBound
                    } else {
                        i = value.endIndex
                    }
                    continue
                }
                if value[i] == "&" {
                    var j = value.index(after: i)
                    guard j < value.endIndex else { i = j; continue }
                    if value[j] == "#" {
                        while j < value.endIndex && value[j] != ";" { j = value.index(after: j) }
                        if j < value.endIndex { j = value.index(after: j) }
                    } else {
                        var ref = ""
                        while j < value.endIndex && value[j] != ";" {
                            ref.unicodeScalars.append(value[j].unicodeScalars.first!)
                            j = value.index(after: j)
                        }
                        if j < value.endIndex { j = value.index(after: j) }
                        if ref == "lt" || ref == "gt" || ref == "amp" || ref == "apos" || ref == "quot" {
                            // predefined
                        } else if let refDecl = dtd.entities[ref], refDecl.kind == .general {
                            // Erratum E55: a reference to an unparsed entity
                            // (NDATA) in an entity value is an error.
                            if refDecl.isUnparsed {
                                throw err(.unexpectedConstruct, "reference to unparsed entity \(ref) in entity value")
                            }
                            try dfs(ref)
                        } else if dtd.entities[ref] != nil {
                            // a parameter entity reference in the value: its
                            // text was resolved at declaration time
                        } else {
                            throw err(.unexpectedConstruct, "undefined entity \(ref)")
                        }
                    }
                    i = j
                } else {
                    i = value.index(after: i)
                }
            }
            state[name] = 1
        }
        for name in Array(dtd.entities.keys) {
            if dtd.entities[name]?.kind == .general {
                try dfs(name)
            }
        }
        for (_, attrs) in dtd.attributes {
            for attr in attrs {
                guard let v = attr.defaultValue else { continue }
                try checkAttributeDefault(v)
            }
        }
    }

    /// The frozen `expandAttributeDefault`: a DTD attribute default may hold
    /// numeric character references, the five predefined entities, and
    /// references to declared internal general entities; anything else is
    /// not well-formed.
    func checkAttributeDefault(_ value: String) throws {
        var i = value.startIndex
        while i < value.endIndex {
            if value[i] != "&" { i = value.index(after: i); continue }
            var j = value.index(after: i)
            var ref = ""
            if j < value.endIndex && value[j] == "#" {
                while j < value.endIndex && value[j] != ";" { j = value.index(after: j) }
                if j >= value.endIndex {
                    throw err(.unexpectedConstruct, "unterminated character reference in attribute default")
                }
                i = value.index(after: j)
                continue
            }
            while j < value.endIndex && value[j] != ";" {
                ref.append(String(value[j]))
                j = value.index(after: j)
            }
            if j >= value.endIndex {
                throw err(.unexpectedConstruct, "unterminated entity reference in attribute default")
            }
            j = value.index(after: j)
            if ref == "lt" || ref == "gt" || ref == "amp" || ref == "apos" || ref == "quot" {
                i = j
                continue
            }
            guard let decl = dtd.entities[ref], decl.kind == .general else {
                throw err(.unexpectedConstruct,
                          "attribute default value references unknown general entity \(ref)")
            }
            i = j
        }
    }

    // MARK: - Entity value text expansion

    /// Expand numeric character references (`&#NN;`, `&#xNN;`) in a string.
    /// Named entity references and PE references are left as-is. A
    /// reference to a non-Char value is rejected.
    enum DTDValueText {
        static func expandCharRefs(_ value: String) throws -> String {
            var result = ""
            var i = value.startIndex
            while i < value.endIndex {
                guard value[i] == "&" else {
                    result.append(value[i])
                    i = value.index(after: i)
                    continue
                }
                var j = value.index(after: i)
                guard j < value.endIndex, value[j] == "#" else {
                    result.append(value[i])
                    i = value.index(after: i)
                    continue
                }
                j = value.index(after: j)
                var hex = false
                if j < value.endIndex, value[j] == "x" || value[j] == "X" {
                    hex = true
                    j = value.index(after: j)
                }
                let digitStart = j
                while j < value.endIndex, value[j].isNumber || (hex && "abcdefABCDEF".contains(value[j])) {
                    j = value.index(after: j)
                }
                guard j < value.endIndex, value[j] == ";", j > digitStart else {
                    result.append(value[i])
                    i = value.index(after: i)
                    continue
                }
                let digits = String(value[digitStart..<j])
                guard let scalarValue = UInt32(digits, radix: hex ? 16 : 10),
                      let scalar = Unicode.Scalar(scalarValue),
                      Productions.isChar(scalarValue) else {
                    throw XMLParserError(code: .badCharRef, line: 1, column: 1, byteOffset: 0,
                                          message: "invalid character reference in entity value")
                }
                result.unicodeScalars.append(scalar)
                i = value.index(after: j)
            }
            return result
        }
    }
}