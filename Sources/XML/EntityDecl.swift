// EntityDecl.swift
// swift-xml
//
// One `<!ENTITY ...>` parser for both subsets ([70]-[76], [9], [66]), used
// by the unified DTD reader (roadmap M3 step 2, decision 0012). The input
// is at `<!ENTITY`.
//
// Replacement text is built at declaration time (§4.5): character
// references stay as they are (the content parser expands them when the
// entity is referenced) but parameter entity references are resolved here,
// because a PE declared in a pushed frame may be gone by reference time.
// In the external subset a `%` in the value begins a PEReference; in the
// internal subset (§2.8) a `%` is not allowed at all.

import Foundation

extension DTDReader {

    mutating func parseEntityDecl() throws {
        input.consume(8) // `<!ENTITY`
        if isInternal {
            // The '%' check runs before skipWhitespace: `<!ENTITY%e` (no
            // space) is not-wf, while `<!ENTITY % e` is a valid parameter
            // entity.
            if input.peek() == 0x25 { // '%'
                throw err(.unexpectedConstruct, "space required before parameter entity %")
            }
            // [71] `entityDecl ::= '<!ENTITY' S ...` (o-p71fail4).
            let beforeEntity = input.topIndex
            input.skipWhitespace()
            if input.topIndex == beforeEntity {
                throw err(.unexpectedConstruct, "space required after <!ENTITY")
            }
        }
        input.skipWhitespace()
        var isParameter = false
        if input.peek() == 0x25 { // '%'
            isParameter = true
            input.advance()
            if isInternal {
                // [72] `S? '%' S Name ...` (o-p71fail4).
                let beforePercent = input.topIndex
                input.skipWhitespace()
                if input.topIndex == beforePercent {
                    throw err(.unexpectedConstruct, "space required after % in parameter entity")
                }
            } else {
                input.skipWhitespace()
            }
        }
        let name = try readName()
        // NE08: an entity name must not contain a colon when namespace
        // processing applies.
        if namespaceAware, name.contains(":") {
            throw err(.badName, "colon not allowed in entity name")
        }
        if isInternal {
            let before = input.topIndex
            input.skipWhitespace()
            if input.topIndex == before {
                throw err(.unexpectedConstruct, "space required between entity name and value")
            }
        }
        input.skipWhitespace()
        // Value: internal (quoted) or external (SYSTEM/PUBLIC).
        var isExternal = false
        var hasNData = false
        var externalPublicId: String? = nil
        if let q = input.peek(), q == 0x22 || q == 0x27 { // '"' or '\''
            let value = try readQuotedString()
            try checkEntityValueSyntax(value)
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            // The first declaration of an entity is binding; a redeclaration
            // of the same kind is ignored (valid-sa-086). Parameter and
            // general entities live in different namespaces (valid-sa-085).
            if let existing = dtd.entities[name], existing.matchesKind(kind) {
                // redeclaration of the same kind: ignored
            } else {
                // Replacement text is built at declaration time (§4.5).
                // PE references resolve first; then character references
                // become their characters (so a `&` that arrives through a
                // character reference is text, never the start of a
                // reference); named general references stay as written and
                // are resolved when the entity is referenced, so an entity
                // declared later can still be referenced and CDATA sections
                // in a value stay literal (valid-sa-088, valid-sa-114).
                let peResolved = try resolvePEReferences(value)
                let withCharRefs = try DTDValueText.expandCharRefs(peResolved)
                dtd.entities[name] = EntityDecl(name: name, kind: kind,
                                                value: withCharRefs,
                                                systemId: nil, publicId: nil,
                                                baseURL: input.currentBaseURL)
            }
        } else if input.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            input.consume(6)
            if isInternal {
                // [75] `SYSTEM S Syslit` (o-p75fail2).
                let beforeSystem = input.topIndex
                input.skipWhitespace()
                if input.topIndex == beforeSystem {
                    throw err(.unexpectedConstruct, "space required after SYSTEM in entity declaration")
                }
            }
            input.skipWhitespace()
            let systemId = try readQuotedString()
            if systemId.contains("#") {
                throw err(.unexpectedConstruct, "system literal must not contain a URI fragment")
            }
            isExternal = true
            declareExternal(name: name, isParameter: isParameter,
                            systemId: systemId, publicId: nil)
        } else if input.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            input.consume(6)
            if isInternal {
                // [75] `PUBLIC S PubidLiteral` (o-p75fail1).
                let beforePublic = input.topIndex
                input.skipWhitespace()
                if input.topIndex == beforePublic {
                    throw err(.unexpectedConstruct, "space required after PUBLIC in entity declaration")
                }
            }
            input.skipWhitespace()
            let publicId = try readQuotedString()
            let (pub, sys) = try readSystemAfterPublic(publicId: publicId)
            externalPublicId = pub
            isExternal = true
            declareExternal(name: name, isParameter: isParameter,
                            systemId: sys, publicId: pub)
        } else {
            throw err(.unexpectedConstruct, "expected entity value or SYSTEM/PUBLIC")
        }
        // An external entity may carry an optional `NDATA notation` clause
        // ([70], [73]); a replacement-text entity must not have one. In the
        // internal subset the clause needs whitespace before it; in the
        // external subset a parameter entity reference may supply the space.
        if !isParameter && isExternal {
            let beforeNdata = input.topIndex
            input.skipWhitespace()
            if input.matches([0x4E, 0x44, 0x41, 0x54, 0x41]) { // NDATA
                if isInternal && input.topIndex == beforeNdata {
                    throw err(.unexpectedConstruct, "whitespace required before NDATA")
                }
                input.consume(5)
                let afterNdata = input.topIndex
                input.skipWhitespace()
                if input.topIndex == afterNdata {
                    throw err(.unexpectedConstruct, "whitespace required after NDATA")
                }
                _ = try readName()
                hasNData = true
            }
        }
        // Production [70] `... S? '>'`: whitespace may precede '>'.
        input.skipWhitespace()
        guard input.peek() == 0x3E else { // '>'
            throw err(.unexpectedConstruct, "expected > in ENTITY declaration")
        }
        input.advance()
        if hasNData, var decl = dtd.entities[name] {
            decl.isUnparsed = true
            dtd.entities[name] = decl
        }
    }

    /// Declare an external entity, honouring first-declaration-is-binding.
    mutating func declareExternal(name: String, isParameter: Bool,
                                  systemId: String, publicId: String?) {
        let kind: EntityDecl.Kind = isParameter ? .parameter : .general
        if let existing = dtd.entities[name], existing.matchesKind(kind) {
            return // redeclaration of the same kind: ignored
        }
        dtd.entities[name] = EntityDecl(name: name, kind: kind, value: nil,
                                        systemId: systemId, publicId: publicId,
                                        baseURL: input.currentBaseURL)
    }

    /// Check an entity value's references. In the external subset a `%`
    /// begins a PEReference (`%name;`) and a bare `%` is not well-formed;
    /// '&' must always begin a well-formed reference. In the internal
    /// subset (§2.8) a '%' is not allowed at all.
    func checkEntityValueSyntax(_ value: String) throws {
        var i = value.startIndex
        while i < value.endIndex {
            if value[i] == "%" {
                if isInternal {
                    throw err(.unexpectedConstruct, "internal entity value must not contain '%'")
                }
                var j = value.index(after: i)
                while j < value.endIndex, !value[j].isWhitespace && value[j] != ";" {
                    j = value.index(after: j)
                }
                if j >= value.endIndex || value[j] != ";" {
                    throw err(.badExternalEntity, "bare '%' in entity value")
                }
                i = value.index(after: j)
                continue
            }
            if value[i] == "&" {
                let rest = value[value.index(after: i)...]
                if rest.hasPrefix("#") {
                    var j = value.index(after: i)
                    j = value.index(after: j) // skip '#'
                    let isHex = rest.hasPrefix("#x") || rest.hasPrefix("#X")
                    if isHex { j = value.index(after: j) }
                    // A decimal character reference accepts only digits; a
                    // hex one accepts digits and a-f. Accepting a-f in a
                    // decimal reference is a malformed reference (ibm66n01:
                    // `&#002f;` is decimal but contains 'f').
                    while j < value.endIndex,
                          value[j].isNumber || (isHex && "abcdefABCDEF".contains(value[j])) {
                        j = value.index(after: j)
                    }
                    if j >= value.endIndex || value[j] != ";" {
                        throw err(.badExternalEntity, "bare '&' in entity value")
                    }
                    i = value.index(after: j)
                    continue
                }
                var j = value.index(after: i)
                while j < value.endIndex, !value[j].isWhitespace && value[j] != ";" {
                    j = value.index(after: j)
                }
                if j >= value.endIndex || value[j] != ";" {
                    throw err(.badExternalEntity, "bare '&' in entity value")
                }
                i = value.index(after: j)
                continue
            }
            i = value.index(after: i)
        }
    }

    /// Resolve every `%name;` reference in an entity value (§4.5.1): the
    /// replacement text is built at declaration time, and a PE declared in
    /// a frame that is popped before reference time must already be
    /// expanded. Nested references resolve recursively. A reference to an
    /// external PE fetches the PE's content through the resolver and
    /// includes it as text (its own references are not resolved; the
    /// character references in it are expanded by the caller).
    mutating func resolvePEReferences(_ value: String) throws -> String {
        var result = ""
        var i = value.startIndex
        var guardCount = 0
        while i < value.endIndex {
            guard value[i] == "%" else {
                result.append(value[i])
                i = value.index(after: i)
                continue
            }
            guardCount += 1
            if guardCount > 100 {
                throw err(.badExternalEntity, "parameter entity expansion too deep")
            }
            var j = value.index(after: i)
            while j < value.endIndex, !value[j].isWhitespace && value[j] != ";" {
                j = value.index(after: j)
            }
            guard j < value.endIndex, value[j] == ";" else {
                // Bare '%': syntax-checked elsewhere; leave as-is.
                result.append(value[i])
                i = value.index(after: i)
                continue
            }
            let refName = String(value[value.index(after: i)..<j])
            guard let decl = dtd.entities[refName], decl.kind == .parameter else {
                throw err(.unexpectedConstruct, "undefined parameter entity " + refName)
            }
            if let sub = decl.value {
                result += try resolvePEReferences(sub)
            } else if let systemId = decl.systemId {
                // An external PE inside an entity value: its content is
                // included as text (valid-not-sa-031). The fetched text is
                // already line-end normalized by decode; its character
                // references are expanded by the caller after this pass.
                guard let resolver else {
                    throw err(.badExternalEntity, "external parameter entity " + refName + " requires an externalEntityResolver")
                }
                let bytes = try resolver.resolve(systemId: systemId, publicId: decl.publicId,
                                                 baseURL: decl.baseURL ?? input.currentBaseURL)
                let encoding = try Encoding.detectValidated(from: bytes)
                let doc = try encoding.decode(bytes)
                result += String(doc.scalars.compactMap { Unicode.Scalar($0) }.map { Character($0) })
            } else {
                throw err(.unexpectedConstruct, "undefined parameter entity " + refName)
            }
            i = value.index(after: j)
        }
        return result
    }
}