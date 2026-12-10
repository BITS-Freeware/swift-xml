// ExternalSubset.swift
// swift-xml
//
// Parses an external DTD subset (the bytes served for a DOCTYPE's SYSTEM or
// PUBLIC identifier) and enforces the well-formedness constraints that apply
// to it:
//   - the external subset is a sequence of markup declarations (no doctypedecl,
//     no text, no comments outside conditional sections);
//   - a text declaration may appear only as the first construct and must be a
//     TextDecl (no standalone attribute);
//   - conditional sections: `<![INCLUDE[` / `<![IGNORE[` (upper case only),
//     terminated by `]]>`; delimiters must balance;
//   - parameter entities: `%name;` references and `<!ENTITY % name ...>`
//     declarations; only whitespace, comments and parameter-entity references
//     may appear between declarations;
//   - EntityValue: `%` and `&` are not allowed inside quoted entity values;
//   - a DOCTYPE must not begin an external entity.
//
// The parser is non-validating: content models are kept but not validated.

import Foundation

/// Parses an external DTD subset. The scanner must be positioned at the
/// start of the external subset's bytes.
struct ExternalSubsetParser {
    var scanner: Scanner
    /// The internal-subset DTD this subset is being merged into; the sub-parser
    /// reads parameter entities from it (`%e` style references defined in the
    /// internal subset), so it must be seeded with internal declarations.
    var initialDTD: DTD
    /// The resolver used to fetch parameter entities declared with a SYSTEM
    /// or PUBLIC identifier (external parameter entities). When nil, such
    /// references are rejected.
    var resolver: (any ExternalEntityResolver)?
    /// Whether namespace processing applies. When true, entity and notation
    /// names must not contain a colon (NE08).
    var namespaceAware: Bool = true

    init(scanner: Scanner, initialDTD: DTD, resolver: (any ExternalEntityResolver)? = nil) {
        self.scanner = scanner
        self.initialDTD = initialDTD
        self.resolver = resolver
    }

    /// Parse the external subset. Returns the declarations it found. The
    /// scanner ends at the end of the bytes.
    mutating func parse() throws -> DTD {
        var dtd = initialDTD
        var sawTextDecl = false
        var sawContent = false
        while true {
            scanner.skipWhitespace()
            if scanner.atEnd { break }
            // Conditional section delimiters.
            if scanner.matches([0x3C, 0x21, 0x5B]) { // '<' '!' '['
                sawContent = true
                try parseConditionalSection(&dtd)
                continue
            }
            // A parameter-entity reference anywhere a markup declaration can
            // appear: expand and re-parse its expansion inline.
            if scanner.peek() == 0x25 { // '%'
                sawContent = true
                try expandParameterEntityInline(&dtd, depth: 0)
                continue
            }
            // A text declaration is allowed only first.
            if scanner.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) { // '<?xml'
                if sawTextDecl {
                    throw err(.badExternalEntity, "more than one text declaration")
                }
                if sawContent {
                    throw err(.badExternalEntity, "text declaration must be the first construct in an external subset")
                }
                sawTextDecl = true
                try parseTextDecl()
                continue
            }
            // A comment or PI is allowed anywhere a markup declaration can go
            // ([29] markupdecl includes Comment and PI; [31] extSubsetDecl).
            if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) { // comment
                sawContent = true
                try scanner.skipComment()
                continue
            }
            if scanner.matches([0x3C, 0x3F]) { // PI (not the text declaration)
                sawContent = true
                _ = try scanner.readPI()
                continue
            }
            // A markup declaration.
            guard scanner.peek() == 0x3C, scanner.peekAt(1) == 0x21 else {
                throw err(.badExternalEntity, "external subset must contain only markup declarations")
            }
            sawContent = true
            try parseMarkupDecl(&dtd)
        }
        return dtd
    }

    // MARK: - Conditional sections

    /// Parse a conditional section. The scanner is at `<![`. The section name
    /// must be exactly `INCLUDE` or `IGNORE` (upper case) followed by `[`.
    private mutating func parseConditionalSection(_ dtd: inout DTD) throws {
        scanner.consume(3) // `<![`
        let name = try readSectionName(&dtd)
        // The '[' may have come from a PE expansion (readSectionName returns
        // it appended to the name); in that case the scanner is not positioned
        // at it and must not be expected to be.
        if !name.hasSuffix("[") {
            scanner.skipWhitespace()
            guard scanner.peek() == 0x5B else { // '['
                throw err(.badExternalEntity, "expected [ after conditional section name")
            }
            scanner.advance()
        }
        let keyword = name.hasSuffix("[") ? String(name.dropLast()) : name
        if keyword == "INCLUDE" {
            try parseIncludeContents(&dtd)
        } else if keyword == "IGNORE" {
            try skipIgnoreContents()
        } else {
            throw err(.badExternalEntity, "conditional section must be INCLUDE or IGNORE, got \(keyword)")
        }
    }

    /// Parse the contents of an INCLUDE section as markup declarations until
    /// the terminating `]]>`.
    private mutating func parseIncludeContents(_ dtd: inout DTD) throws {
        while true {
            scanner.skipWhitespace()
            if scanner.atEnd {
                throw err(.badExternalEntity, "unterminated INCLUDE section")
            }
            if scanner.matches([0x3C, 0x21, 0x5B]) {
                try parseConditionalSection(&dtd)
                continue
            }
            if scanner.peek() == 0x25 { // '%'
                try expandParameterEntityInline(&dtd, depth: 0)
                continue
            }
            if scanner.matches([0x5D, 0x5D, 0x3E]) { // `]]>`
                scanner.consume(3)
                return
            }
            // A comment or PI is allowed inside an INCLUDE section too.
            if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) { // comment
                try scanner.skipComment()
                continue
            }
            if scanner.matches([0x3C, 0x3F]) { // PI
                _ = try scanner.readPI()
                continue
            }
            guard scanner.peek() == 0x3C, scanner.peekAt(1) == 0x21 else {
                throw err(.badExternalEntity, "INCLUDE section must contain only markup declarations")
            }
            try parseMarkupDecl(&dtd)
        }
    }

    /// Skip the contents of an IGNORE section until the terminating `]]>`,
    /// tracking nested `<![` sub-section delimiters. Per the spec, in an
    /// IGNORE section the sub-section delimiters `<![` and `]]>` must be
    /// balanced (no section keyword is required inside), and the section
    /// ends when the balance returns to zero. An unbalanced section is
    /// unterminated and not well-formed.
    private mutating func skipIgnoreContents() throws {
        // The outer `<![` was already consumed by parseConditionalSection,
        // so the IGNORE section starts with depth=1: the inner content's
        // `<![` and `]]>` must balance against that single outer `<![`.
        var depth = 1
        while true {
            if scanner.atEnd {
                throw err(.badExternalEntity, "unterminated IGNORE section")
            }
            if scanner.matches([0x3C, 0x21, 0x5B]) { // `<![`
                depth += 1
                scanner.consume(3)
                continue
            }
            if scanner.matches([0x5D, 0x5D, 0x3E]) { // `]]>`
                scanner.consume(3)
                depth -= 1
                if depth == 0 { return }
                continue
            }
            scanner.advance()
        }
    }

    /// Read the conditional section name after `<![`. The name may be a
    /// parameter-entity reference; it is expanded using the parameter
    /// entities from the internal subset (the `initialDTD`), and the result
    /// must be the keyword `INCLUDE` or `IGNORE`. A non-keyword result makes
    /// the document not well-formed.
    private mutating func readSectionName(_ dtd: inout DTD) throws -> String {
        var name = ""
        var bracketInExpansion = false
        while true {
            scanner.skipWhitespace()
            guard let c = scanner.peek() else {
                throw err(.badExternalEntity, "invalid conditional section name")
            }
            if c == 0x5B { break } // '[' ends the name
            if c == 0x25 { // '%' parameter-entity reference
                let expanded = try expandSectionNamePE(&dtd, depth: 0)
                // The expansion may contain the '[' bracket (e.g. a PE
                // whose value is "INCLUDE["); the bracket ends the name.
                if let bracket = expanded.firstIndex(of: "[") {
                    name.append(contentsOf: expanded[expanded.startIndex..<bracket])
                    bracketInExpansion = true
                    break
                }
                name.append(contentsOf: expanded)
                continue
            }
            if name.isEmpty {
                if !Productions.isNameStartChar(c) { break }
            } else {
                if !Productions.isNameChar(c) { break }
            }
            name.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        guard !name.isEmpty else {
            throw err(.badExternalEntity, "empty conditional section name")
        }
        // If the '[' came from the PE expansion rather than the source, the
        // scanner is not positioned at it; the caller must not expect one.
        if bracketInExpansion {
            return name + "["
        }
        return name
    }

    /// Expand a parameter-entity reference in the conditional section name,
    /// using the internal subset's PE values (`initialDTD`). The scanner sits
    /// at the '%'.
    private mutating func expandSectionNamePE(_ dtd: inout DTD, depth: Int) throws -> String {
        guard depth < 100 else {
            throw err(.badExternalEntity, "parameter entity expansion too deep")
        }
        scanner.advance() // consume '%'
        let peName = try readName()
        guard scanner.peek() == 0x3B else { // ';'
            throw err(.badExternalEntity, "expected ; after parameter entity reference")
        }
        scanner.advance()
        // The section name is expanded with the internal subset's PE values
        // (cond01/cond02 vs valid-not-sa-014/015/016) or, failing that, with
        // the external subset's own declarations (invalid-not-sa-022).
        let decl = initialDTD.entities[peName] ?? dtd.entities[peName]
        guard let decl, decl.kind == .parameter, let value = decl.value else {
            throw err(.badExternalEntity, "undefined parameter entity " + peName)
        }
        return try expandSectionNameValue(value, depth: depth + 1)
    }

    /// Expand parameter-entity references inside a section-name value, using
    /// the internal subset's PE values.
    private func expandSectionNameValue(_ value: String, depth: Int) throws -> String {
        guard depth < 100 else {
            throw err(.badExternalEntity, "parameter entity expansion too deep")
        }
        var result = ""
        var i = value.startIndex
        while i < value.endIndex {
            let c = value[i]
            if c == "%" {
                var j = value.index(after: i)
                var refName = ""
                while j < value.endIndex && value[j] != ";" {
                    refName.append(value[j])
                    j = value.index(after: j)
                }
                guard j < value.endIndex, value[j] == ";" else {
                    throw err(.badExternalEntity, "unterminated parameter entity reference in section name")
                }
                guard let decl = initialDTD.entities[refName], decl.kind == .parameter, let sub = decl.value else {
                    throw err(.badExternalEntity, "undefined parameter entity " + refName)
                }
                result.append(try expandSectionNameValue(sub, depth: depth + 1))
                i = value.index(after: j)
            } else {
                result.append(c)
                i = value.index(after: i)
            }
        }
        return result
    }

    // MARK: - Text declaration

    /// Parse a text declaration: `<?xml version="..." encoding="..."?>`.
    /// Unlike the XML declaration it has no standalone attribute.
    private mutating func parseTextDecl() throws {
        scanner.consume(5) // `<?xml`
        scanner.skipWhitespace()
        // The text declaration in an external subset may omit the version
        // attribute; only the encoding attribute (if present) and any
        // remaining tokens are then optional.
        if scanner.matches([0x76, 0x65, 0x72, 0x73, 0x69, 0x6F, 0x6E]) { // `version`
            scanner.consume(7)
            scanner.skipWhitespace()
            guard scanner.peek() == 0x3D else { // '='
                throw err(.badExternalEntity, "expected = in text declaration")
            }
            scanner.advance()
            scanner.skipWhitespace()
            _ = try readQuotedString()
            scanner.skipWhitespace()
        }
        // Optional encoding attribute.
        if scanner.matches([0x65, 0x6E, 0x63, 0x6F, 0x64, 0x69, 0x6E, 0x67]) { // `encoding`
            scanner.consume(8)
            scanner.skipWhitespace()
            guard scanner.peek() == 0x3D else {
                throw err(.badExternalEntity, "expected = in text declaration encoding")
            }
            scanner.advance()
            scanner.skipWhitespace()
            _ = try readQuotedString()
            scanner.skipWhitespace()
        }
        // Reject anything other than ?> that remains.
        if scanner.peek() != 0x3F { // '?'
            throw err(.badExternalEntity, "unexpected attribute in text declaration")
        }
        // No standalone attribute is allowed in a text declaration.
        if scanner.matches([0x73, 0x74, 0x61, 0x6E, 0x64, 0x61, 0x6C, 0x6F, 0x6E, 0x65]) { // `standalone`
            throw err(.badExternalEntity, "text declaration must not have a standalone attribute")
        }
        guard scanner.peek() == 0x3F, scanner.peekAt(1) == 0x3E else { // `?>`
            throw err(.badExternalEntity, "expected ?> to close text declaration")
        }
        scanner.consume(2)
    }

    // MARK: - Markup declarations

    /// Parse one markup declaration (ELEMENT, ATTLIST, ENTITY, NOTATION).
    /// The scanner is at `<!`.
    private mutating func parseMarkupDecl(_ dtd: inout DTD) throws {
        if scanner.matches([0x3C, 0x21, 0x44, 0x4F, 0x43, 0x54, 0x59, 0x50, 0x45]) { // DOCTYPE
            throw err(.badExternalEntity, "DOCTYPE must not begin an external entity")
        }
        if scanner.matches([0x3C, 0x21, 0x45, 0x4C, 0x45, 0x4D, 0x45, 0x4E, 0x54]) { // ELEMENT
            try parseElementDecl(&dtd)
        } else if scanner.matches([0x3C, 0x21, 0x41, 0x54, 0x54, 0x4C, 0x49, 0x53, 0x54]) { // ATTLIST
            try parseAttlistDecl(&dtd)
        } else if scanner.matches([0x3C, 0x21, 0x45, 0x4E, 0x54, 0x49, 0x54, 0x59]) { // ENTITY
            try parseEntityDecl(&dtd)
        } else if scanner.matches([0x3C, 0x21, 0x4E, 0x4F, 0x54, 0x41, 0x54, 0x49, 0x4F, 0x4E]) { // NOTATION
            try parseNotationDecl(&dtd)
        } else {
            throw err(.badExternalEntity, "unknown markup declaration in external subset")
        }
    }

    private mutating func parseElementDecl(_ dtd: inout DTD) throws {
        scanner.consume(9) // `<!ELEMENT`
        scanner.skipWhitespace()
        let name = try readDeclName(dtd: dtd)
        scanner.skipWhitespace()
        // A parameter entity reference may stand for the whole content
        // spec (e.g. `%e;` expanding to `(#PCDATA)>`). Splice it into the
        // token stream and continue.
        if scanner.peek() == 0x25 { // '%'
            try splicePEReferenceIntoStream(&dtd)
            scanner.skipWhitespace()
        }
        var model = ""
        if scanner.peek() == 0x28 { // '('
            model = try readContentModel(&dtd)
        } else {
            while let c = scanner.peek() {
                if c == 0x3E { break }
                model.unicodeScalars.append(xmlScalar(c))
                scanner.advance()
            }
            model = model.trimmingCharacters(in: .whitespaces)
        }
        // A parameter entity reference may also follow the content spec
        // (e.g. `%e;` expanding to `>`), or appear inside it when the spec
        // spans several references. Splice each reference and continue.
        while true {
            scanner.skipWhitespace()
            guard scanner.peek() == 0x25 else { break } // '%'
            try splicePEReferenceIntoStream(&dtd)
        }
        // Production [46] `contentSpec S? '>'`: whitespace may precede '>'.
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else {
            throw err(.badExternalEntity, "expected > in ELEMENT declaration")
        }
        scanner.advance()
        dtd.elements[name] = ElementDecl(name: name, contentModel: model)
    }

    private mutating func readContentModel(_ dtd: inout DTD) throws -> String {
        var model = ""
        var depth = 0
        while let c = scanner.peek() {
            // A parameter entity reference inside the content model is
            // spliced into the token stream (e.g. `%choice1;%choice2;`
            // where the references together form one group).
            if c == 0x25 { // '%'
                try splicePEReferenceIntoStream(&dtd)
                continue
            }
            if c == 0x28 { // '('
                depth += 1
            } else if c == 0x29 { // ')'
                depth -= 1
                if depth == 0 {
                    scanner.advance()
                    if let op = scanner.peek(), op == 0x2A || op == 0x2B || op == 0x3F {
                        model.unicodeScalars.append(xmlScalar(op))
                        scanner.advance()
                    }
                    break
                }
            }
            model.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return model
    }

    private mutating func parseAttlistDecl(_ dtd: inout DTD) throws {
        scanner.consume(9) // `<!ATTLIST`
        scanner.skipWhitespace()
        // The element name may be a parameter entity reference (possibly
        // nested: `%e3;` -> `%e1;%e2;` -> `doc`). readDeclName expands it.
        let elementName = try readDeclName(dtd: dtd)
        scanner.skipWhitespace()
        var attrs: [AttributeDecl] = []
        while true {
            scanner.skipWhitespace()
            guard let c = scanner.peek() else {
                throw err(.badExternalEntity, "unterminated ATTLIST declaration")
            }
            if c == 0x3E {
                scanner.advance()
                break
            }
            // A parameter entity reference may stand for a whole attribute
            // declaration fragment (e.g. `%e;` expanding to `a1 CDATA "v1"`).
            // Splice the expansion into the token stream and continue.
            if c == 0x25 { // '%'
                try splicePEReferenceIntoStream(&dtd)
                continue
            }
            let attrName = try readDeclName(dtd: dtd)
            scanner.skipWhitespace()
            let type = try readAttType()
            scanner.skipWhitespace()
            var defaultKind = ""
            var defaultValue: String? = nil
            if scanner.peek() == 0x23 { // '#'
                scanner.advance()
                var kind = ""
                while let k = scanner.peek() {
                    if k == 0x20 || k == 0x09 || k == 0x0A || k == 0x0D || k == 0x3E { break }
                    kind.unicodeScalars.append(xmlScalar(k))
                    scanner.advance()
                }
                defaultKind = kind
                scanner.skipWhitespace()
                // [60] DefaultDecl ::= '#REQUIRED' | '#IMPLIED' | ((#FIXED S?
                // AttValue) | AttValue). SGML's #CURRENT and #CONREF are not
                // allowed (attlist08/attlist09).
                guard kind == "REQUIRED" || kind == "IMPLIED" || kind == "FIXED" else {
                    throw err(.badExternalEntity, "invalid attribute default keyword #\(kind)")
                }
                if kind == "FIXED" {
                    defaultValue = try readQuotedString()
                }
            } else if let q = scanner.peek(), q == 0x22 || q == 0x27 {
                defaultValue = try readQuotedString()
                defaultKind = "default"
            } else if scanner.peek() == 0x25 { // '%' — PE reference as default
                // Splice the PE's expansion into the token stream, then read
                // the default value from the spliced position. The expansion
                // is the default value itself (a quoted string or a keyword).
                try splicePEReferenceIntoStream(&dtd)
                scanner.skipWhitespace()
                if let q = scanner.peek(), q == 0x22 || q == 0x27 {
                    defaultValue = try readQuotedString()
                    defaultKind = "default"
                } else if scanner.peek() == 0x23 { // '#'
                    scanner.advance()
                    var kind = ""
                    while let k = scanner.peek() {
                        if k == 0x20 || k == 0x09 || k == 0x0A || k == 0x0D || k == 0x3E { break }
                        kind.unicodeScalars.append(xmlScalar(k))
                        scanner.advance()
                    }
                    defaultKind = kind
                    scanner.skipWhitespace()
                    if kind == "FIXED" {
                        defaultValue = try readQuotedString()
                    }
                }
            }
            if let dv = defaultValue {
                try validateAttributeDefaultEntities(dv, dtd: dtd)
            }
            attrs.append(AttributeDecl(elementName: elementName, attrName: attrName,
                                       type: type, defaultValue: defaultValue, defaultKind: defaultKind))
        }
        dtd.attributes[elementName] = attrs
    }

    /// Entity Declared WFC (§4.1): a general entity reference in an attribute
    /// default value must be declared in or before the point where the
    /// attribute is declared. Numeric character references and the five
    /// predefined entities are always allowed. Parameter entities are expanded
    /// by the parser before the default is read, so only general entity
    /// references appear here.
    private func validateAttributeDefaultEntities(_ value: String, dtd: DTD) throws {
        var i = value.startIndex
        while i < value.endIndex {
            if value[i] != "&" { i = value.index(after: i); continue }
            var j = value.index(after: i)
            var ref = ""
            if j < value.endIndex && value[j] == "#" {
                // Numeric character reference: allow (syntax checked elsewhere).
                while j < value.endIndex && value[j] != ";" { j = value.index(after: j) }
                if j >= value.endIndex {
                    throw err(.badExternalEntity, "unterminated character reference in attribute default")
                }
                i = value.index(after: j)
                continue
            }
            while j < value.endIndex && value[j] != ";" {
                ref.append(String(value[j]))
                j = value.index(after: j)
            }
            if j >= value.endIndex {
                throw err(.badExternalEntity, "unterminated entity reference in attribute default")
            }
            if ref == "lt" || ref == "gt" || ref == "amp" || ref == "apos" || ref == "quot" {
                i = value.index(after: j)
                continue
            }
            guard let decl = dtd.entities[ref], decl.kind == .general, decl.value != nil else {
                throw err(.badExternalEntity,
                          "attribute default references entity '\(ref)' that is not declared before this ATTLIST")
            }
            i = value.index(after: j)
        }
    }

    private mutating func parseEntityDecl(_ dtd: inout DTD) throws {
        scanner.consume(8) // `<!ENTITY`
        scanner.skipWhitespace()
        var isParameter = false
        if scanner.peek() == 0x25 { // '%'
            isParameter = true
            scanner.advance()
            scanner.skipWhitespace()
        }
        let name = try readName()
        // NE08: an entity name must not contain a colon when namespace
        // processing applies.
        if namespaceAware, name.contains(":") {
            throw err(.badExternalEntity, "colon not allowed in entity name")
        }
        scanner.skipWhitespace()
        var isExternal = false
        if let q = scanner.peek(), q == 0x22 || q == 0x27 {
            let value = try readQuotedString()
            // EntityValue [10] `::= '%'? ...`: a `%` is allowed only when it
            // begins a PEReference (`%name;`); a bare `%` is not well-formed.
            // '&' is allowed only as an entity reference; bare '&' is not.
            var i = value.startIndex
            while i < value.endIndex {
                if value[i] == "%" {
                    var j = value.index(after: i)
                    while j < value.endIndex, !value[j].isWhitespace && value[j] != ";" { j = value.index(after: j) }
                    if j >= value.endIndex || value[j] != ";" {
                        throw err(.badExternalEntity, "bare '%' in entity value")
                    }
                    i = value.index(after: j)
                } else if value[i] == "&" {
                    let rest = value[value.index(after: i)...]
                    if rest.hasPrefix("#") {
                        var j = value.index(after: i)
                        j = value.index(after: j) // skip '#'
                        if rest.hasPrefix("#x") { j = value.index(after: j) }
                        while j < value.endIndex && (value[j].isNumber || "abcdefABCDEF".contains(value[j])) { j = value.index(after: j) }
                        if j >= value.endIndex || value[j] != ";" {
                            throw err(.badExternalEntity, "bare '&' in entity value")
                        }
                        i = value.index(after: j)
                    } else {
                        var j = value.index(after: i)
                        while j < value.endIndex, !value[j].isWhitespace && value[j] != ";" { j = value.index(after: j) }
                        if j >= value.endIndex || value[j] != ";" {
                            throw err(.badExternalEntity, "bare '&' in entity value")
                        }
                        i = value.index(after: j)
                    }
                } else { i = value.index(after: i) }
            }
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            // The first declaration of an entity is binding; a redeclaration
            // of the same kind is ignored (valid-sa-086). Parameter and
            // general entities live in different namespaces (valid-sa-085).
            if let existing = dtd.entities[name], existing.matchesKind(kind) {
                // redeclaration of the same kind: ignored
            } else {
                dtd.entities[name] = EntityDecl(name: name, kind: kind, value: value, systemId: nil, publicId: nil)
            }
        } else if scanner.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            scanner.consume(6)
            scanner.skipWhitespace()
            let systemId = try readQuotedString()
            // [11] a URI fragment ('#') is not allowed in a system literal.
            if systemId.contains("#") {
                throw err(.badExternalEntity, "system literal must not contain a URI fragment")
            }
            isExternal = true
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            if let existing = dtd.entities[name], existing.matchesKind(kind) {
                // redeclaration of the same kind: ignored
            } else {
                dtd.entities[name] = EntityDecl(name: name, kind: kind, value: nil, systemId: systemId, publicId: nil)
            }
        } else if scanner.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            scanner.consume(6)
            scanner.skipWhitespace()
            let publicId = try readQuotedString()
            scanner.skipWhitespace()
            let systemId = try readQuotedString()
            // [11] a URI fragment ('#') is not allowed in a system literal.
            if systemId.contains("#") {
                throw err(.badExternalEntity, "system literal must not contain a URI fragment")
            }
            isExternal = true
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            if let existing = dtd.entities[name], existing.matchesKind(kind) {
                // redeclaration of the same kind: ignored
            } else {
                dtd.entities[name] = EntityDecl(name: name, kind: kind, value: nil, systemId: systemId, publicId: publicId)
            }
        } else {
            throw err(.badExternalEntity, "expected entity value or SYSTEM/PUBLIC")
        }
        // Optional `NDATA notation` clause (unparsed external entities).
        // NDataDecl is only valid after an external entity (SYSTEM or PUBLIC);
        // a replacement-text entity must not have one.
        if isExternal {
            scanner.skipWhitespace()
            if scanner.matches([0x4E, 0x44, 0x41, 0x54, 0x41]) { // NDATA
                scanner.consume(5)
                scanner.skipWhitespace()
                _ = try readName() // notation name
                scanner.skipWhitespace()
            }
        }
        // Production [70] `... S? '>'`: whitespace may precede '>'.
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else {
            throw err(.badExternalEntity, "expected > in ENTITY declaration")
        }
        scanner.advance()
    }

    private mutating func parseNotationDecl(_ dtd: inout DTD) throws {
        scanner.consume(10) // `<!NOTATION`
        scanner.skipWhitespace()
        let name = try readName()
        // NE08: a notation name must not contain a colon when namespace
        // processing applies.
        if namespaceAware, name.contains(":") {
            throw err(.badExternalEntity, "colon not allowed in notation name")
        }
        scanner.skipWhitespace()
        var systemId: String? = nil
        var publicId: String? = nil
        if scanner.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            scanner.consume(6)
            // Production [85] `PublicID ::= 'PUBLIC' S PubidLiteral ...`:
            // whitespace is required between the keyword and the literal.
            let beforePublic = scanner.index
            scanner.skipWhitespace()
            if scanner.index == beforePublic {
                throw err(.badExternalEntity, "whitespace required after PUBLIC in NOTATION declaration")
            }
            publicId = try readQuotedString()
            // Production [85]: the SYSTEM ID after a PUBLIC ID in a NOTATION
            // declaration is optional.
            scanner.skipWhitespace()
            if let c = scanner.peek(), c == 0x22 || c == 0x27 { // a quoted string follows
                systemId = try readQuotedString()
            }
        } else if scanner.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            scanner.consume(6)
            scanner.skipWhitespace()
            systemId = try readQuotedString()
            // [11] a URI fragment ('#') is not allowed in a system literal.
            if systemId?.contains("#") == true {
                throw err(.badExternalEntity, "system literal must not contain a URI fragment")
            }
        }
        // Production [83] `... S? '>'`: whitespace may precede '>'.
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else {
            throw err(.badExternalEntity, "expected > in NOTATION declaration")
        }
        scanner.advance()
        dtd.notations[name] = NotationDecl(name: name, systemId: systemId, publicId: publicId)
    }

    // MARK: - Parameter-entity expansion

    /// Expand a top-level parameter-entity reference (scanner sits at '%')
    /// and re-parse its expansion as external-subset content.
    private mutating func expandParameterEntityInline(_ dtd: inout DTD, depth: Int) throws {
        guard depth < 100 else {
            throw err(.badExternalEntity, "parameter entity expansion too deep")
        }
        let peNameStart = scanner.index
        scanner.advance() // consume '%'
        let peName = try readName()
        guard scanner.peek() == 0x3B else { // ';'
            throw err(.badExternalEntity, "expected ; after parameter entity reference")
        }
        scanner.advance()
        guard let decl = dtd.entities[peName], decl.kind == .parameter else {
            throw err(.badExternalEntity, "undefined parameter entity " + peName)
        }
        // An external parameter entity (SYSTEM or PUBLIC): fetch its content
        // through the resolver and parse it as markup declarations.
        if let systemId = decl.systemId {
            guard let resolver else {
                throw err(.badExternalEntity, "external parameter entity " + peName + " requires an externalEntityResolver")
            }
            let bytes = try resolver.resolve(systemId: systemId, publicId: decl.publicId)
            let encoding = try Encoding.detectValidated(from: bytes)
            let doc = try encoding.decode(bytes)
            let saved = scanner
            scanner = Scanner(doc)
            while !scanner.atEnd {
                scanner.skipWhitespace()
                if scanner.atEnd { break }
                if scanner.matches([0x3C, 0x21, 0x5B]) { // '<!['
                    try parseConditionalSection(&dtd)
                    continue
                }
                if scanner.peek() == 0x25 { // '%' nested parameter entity
                    try expandParameterEntityInline(&dtd, depth: depth + 1)
                    continue
                }
                if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) { // comment
                    try scanner.skipComment()
                    continue
                }
                if scanner.matches([0x3C, 0x3F]) { // PI
                    _ = try scanner.readPI()
                    continue
                }
                guard scanner.peek() == 0x3C, scanner.peekAt(1) == 0x21 else {
                    throw err(.badExternalEntity, "parameter entity expansion must contain only markup declarations")
                }
                try parseMarkupDecl(&dtd)
            }
            scanner = saved
            return
        }
        guard let value = decl.value else {
            throw err(.badExternalEntity, "undefined parameter entity " + peName)
        }
        let saved = scanner
        let scalars = value.unicodeScalars.map { UInt32($0.value) }
        scanner = Scanner(DecodedDocument(scalars: scalars, encoding: saved.encoding))
        while !scanner.atEnd {
            scanner.skipWhitespace()
            if scanner.atEnd { break }
            if scanner.matches([0x3C, 0x21, 0x5B]) { // '<!['
                try parseConditionalSection(&dtd)
                continue
            }
            if scanner.peek() == 0x25 { // '%' nested parameter entity
                try expandParameterEntityInline(&dtd, depth: depth + 1)
                continue
            }
            if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) { // comment
                try scanner.skipComment()
                continue
            }
            if scanner.matches([0x3C, 0x3F]) { // PI
                _ = try scanner.readPI()
                continue
            }
            guard scanner.peek() == 0x3C, scanner.peekAt(1) == 0x21 else {
                throw err(.badExternalEntity, "parameter entity expansion must contain only markup declarations")
            }
            try parseMarkupDecl(&dtd)
        }
        _ = peNameStart
        scanner = saved
    }

    // MARK: - Helpers

    private mutating func readName() throws -> String {
        guard let first = scanner.peek(), Productions.isNameStartChar(first) else {
            throw err(.badExternalEntity, "invalid name in external subset")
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
        }
        guard !name.isEmpty else {
            throw err(.badExternalEntity, "empty name in external subset")
        }
        return name
    }

    /// Splice a parameter entity reference at the current position into the
    /// token stream: the `%name;` text is replaced by the PE's expansion, and
    /// the scanner continues parsing from the start of the expansion. Used
    /// where a PE may stand for a whole declaration fragment (attribute
    /// declaration lists, default values).
    private mutating func splicePEReferenceIntoStream(_ dtd: inout DTD) throws {
        let start = scanner.index
        scanner.advance() // consume '%'
        let peName = try readName()
        guard scanner.peek() == 0x3B else { // ';'
            throw err(.badExternalEntity, "expected ; after parameter entity reference")
        }
        scanner.advance()
        let end = scanner.index
        guard let decl = dtd.entities[peName], decl.kind == .parameter else {
            throw err(.badExternalEntity, "undefined parameter entity " + peName)
        }
        // An external parameter entity: fetch its content through the
        // resolver and splice the fetched text into the token stream.
        let text: String
        if let systemId = decl.systemId {
            guard let resolver else {
                throw err(.badExternalEntity, "external parameter entity " + peName + " requires an externalEntityResolver")
            }
            let bytes = try resolver.resolve(systemId: systemId, publicId: decl.publicId)
            let encoding = try Encoding.detectValidated(from: bytes)
            let doc = try encoding.decode(bytes)
            text = String(doc.scalars.compactMap { Unicode.Scalar($0) }.map { Character($0) })
        } else if let value = decl.value {
            text = value
        } else {
            throw err(.badExternalEntity, "undefined parameter entity " + peName)
        }
        // Append a space so the expansion is separated from the token that
        // follows it (e.g. `<!ATTLIST%e;a1` must not become `<!ATTLISTdoca1`).
        var replacement = text.unicodeScalars.map { UInt32($0.value) }
        replacement.append(0x20) // ' '
        scanner.splice(start, end, with: replacement)
    }

    /// Read a name at a declaration position, expanding a leading parameter
    /// entity reference ([30] `decldecl` allows `%name;` where a Name is
    /// expected: element type, attribute name, entity name). The expansion
    /// must be a single valid Name.
    private mutating func readDeclName(dtd: DTD) throws -> String {
        if scanner.peek() == 0x25 { // '%'
            return try expandPEName(dtd: dtd)
        }
        return try readName()
    }

    /// Expand a parameter entity reference and return its text as a name.
    /// The PE must be a declared parameter entity with an internal value.
    /// Nested references (`%e3;` -> `%e1;%e2;`) are expanded recursively so
    /// name fragments concatenate (`do` + `c` -> `doc`, valid-not-sa-023).
    private mutating func expandPEName(dtd: DTD) throws -> String {
        let refStart = scanner.index
        scanner.advance() // consume '%'
        let peName = try readName()
        guard scanner.peek() == 0x3B else { // ';'
            throw err(.badExternalEntity, "expected ; after parameter entity reference")
        }
        scanner.advance()
        let refEnd = scanner.index
        guard let decl = dtd.entities[peName], decl.kind == .parameter,
              let value = decl.value, !value.isEmpty else {
            throw err(.badExternalEntity, "undefined parameter entity " + peName)
        }
        // Resolve nested references first so the spliced text contains no
        // '%' (`%e3;` -> `%e1;%e2;` -> `doc`).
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
        // Splice the raw expansion into the token stream (with a separating
        // space) and let the regular declaration grammar re-read it: this
        // handles both a bare Name (`%e3;` -> `doc`) and a fragment that
        // continues into attributes (`%e;` -> `doc a1 CDATA`).
        let replacement = expanded.unicodeScalars.map { UInt32($0.value) } + [0x20]
        scanner.splice(refStart, refEnd, with: replacement)
        scanner.skipWhitespace()
        return try readName()
    }

    /// Read an attribute type ([56] attspec): either `NOTATION (list)`,
    /// `(list)`, or a single Name (CDATA, ID, IDREF, ENTITY, NMTOKEN,
    /// NMTOKENS, IDREFS, ENTITIES, NOTATION). Returns the type text.
    private mutating func readAttType() throws -> String {
        // NOTATION (list)
        if scanner.matches([0x4E, 0x4F, 0x54, 0x41, 0x54, 0x49, 0x4F, 0x4E]) { // NOTATION
            var type = "NOTATION"
            scanner.consume(8)
            scanner.skipWhitespace()
            type.append(" ")
            type.append(try readAttList())
            return type
        }
        // (list)
        if scanner.peek() == 0x28 { // '('
            return try readAttList()
        }
        // A single Name.
        return try readName()
    }

    /// Read an enumerated attribute-type list `(name | name | ...)`. The
    /// scanner is at the '('. Returns the text including the parentheses.
    private mutating func readAttList() throws -> String {
        guard scanner.peek() == 0x28 else {
            throw err(.badExternalEntity, "expected ( in attribute type list")
        }
        var list = "("
        scanner.advance()
        var depth = 1
        while let c = scanner.peek() {
            if c == 0x28 { depth += 1 }
            else if c == 0x29 {
                depth -= 1
                if depth == 0 {
                    list.unicodeScalars.append(xmlScalar(c))
                    scanner.advance()
                    break
                }
            }
            list.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        guard depth == 0 else {
            throw err(.badExternalEntity, "unterminated attribute type list")
        }
        return list
    }

    private mutating func readQuotedString() throws -> String {
        guard let quote = scanner.peek(), quote == 0x22 || quote == 0x27 else {
            throw err(.badExternalEntity, "expected quoted string in external subset")
        }
        scanner.advance()
        var value = ""
        while true {
            guard let c = scanner.peek() else {
                throw err(.badExternalEntity, "unterminated quoted string in external subset")
            }
            if c == quote {
                scanner.advance()
                break
            }
            value.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return value
    }

    private func err(_ code: XMLParserError.Code, _ message: String) -> XMLParserError {
        XMLParserError(code: code, line: scanner.line, column: scanner.column,
                       byteOffset: scanner.byteOffset, message: message)
    }
}
