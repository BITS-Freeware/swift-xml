// AttlistDecl.swift
// swift-xml
//
// One `<!ATTLIST ...>` parser for both subsets ([52]-[60]), used by the
// unified DTD reader (roadmap M3 step 2, decision 0012). The input is at
// `<!ATTLIST`. A parameter entity reference may stand for the element
// name, for a whole attribute-declaration fragment, or for a default
// value.

import Foundation

extension DTDReader {

    mutating func parseAttlistDecl() throws {
        input.consume(9) // `<!ATTLIST`
        if isInternal {
            // [53] `ATTLIST S Name`: whitespace is required after ATTLIST
            // (ibm52n02). In the external subset a `%` may follow the
            // keyword directly (valid-not-sa-020), so the check is skipped
            // there, but the whitespace itself is still skipped.
            let beforeAttlist = input.topIndex
            input.skipWhitespace()
            if input.topIndex == beforeAttlist {
                throw err(.unexpectedConstruct, "whitespace required after ATTLIST")
            }
        } else {
            input.skipWhitespace()
        }
        if input.peek() == 0x25 { // '%'
            try splicePE()
            input.skipWhitespace()
        }
        let elementName = try readDeclName()
        input.skipWhitespace()
        var attrs: [AttributeDecl] = []
        while true {
            input.skipWhitespace()
            guard let c = input.peek() else {
                throw err(.unexpectedEOF, "unterminated ATTLIST declaration")
            }
            if c == 0x3E { // '>'
                input.advance()
                break
            }
            // A parameter entity reference may stand for a whole
            // attribute-declaration fragment.
            if c == 0x25 { // '%'
                try splicePE()
                continue
            }
            let attrName = try readDeclName()
            if isInternal {
                let beforeName = input.topIndex
                input.skipWhitespace()
                if input.topIndex == beforeName && input.peek() != 0x3E { // '>'
                    throw err(.unexpectedConstruct, "whitespace required between attribute name and type")
                }
            } else {
                input.skipWhitespace()
            }
            let type = try readAttType()
            if isInternal {
                let validTypes: Set<String> = ["CDATA", "ID", "IDREF", "IDREFS", "ENTITY", "ENTITIES", "NMTOKEN", "NMTOKENS", "NOTATION"]
                if !type.hasPrefix("(") && !type.hasPrefix("NOTATION") && !validTypes.contains(type) {
                    throw err(.unexpectedConstruct, "invalid attribute type " + type)
                }
            }
            let before = input.topIndex
            input.skipWhitespace()
            let hadSpace = input.topIndex > before
            let after = input.peek()
            if isInternal, !hadSpace && after != 0x3E { // '>'
                throw err(.unexpectedConstruct, "space required between attribute type and default value")
            }
            // Default value: #IMPLIED, #REQUIRED, #FIXED "value", or "value".
            var defaultKind = ""
            var defaultValue: String? = nil
            if input.peek() == 0x23 { // '#'
                (defaultKind, defaultValue) = try readKeywordDefault()
            } else if let q = input.peek(), q == 0x22 || q == 0x27 { // '"' or '\''
                defaultValue = try readQuotedString()
                defaultKind = "default"
            } else if isInternal && input.peek() == 0x3E { // '>' — no default
                // [60] the default is required (o-p53fail4).
                throw err(.unexpectedConstruct, "attribute default value is required")
            } else if isInternal {
                throw err(.unexpectedConstruct, "attribute default value must be quoted")
            } else if input.peek() == 0x25 { // '%' — PE reference as default
                try splicePE()
                input.skipWhitespace()
                if let q = input.peek(), q == 0x22 || q == 0x27 {
                    defaultValue = try readQuotedString()
                    defaultKind = "default"
                } else if input.peek() == 0x23 { // '#'
                    (defaultKind, defaultValue) = try readKeywordDefault()
                }
            }
            if let dv = defaultValue {
                try validateAttributeDefaultEntities(dv)
                // A default value is scanned as attribute-value text
                // (§3.3.3, [11]): its character references are resolved to
                // their characters before the value is stored, so canonical
                // output carries the resolved text (ibm32v03).
                let resolved = try DTDValueText.expandCharRefs(dv)
                attrs.append(AttributeDecl(elementName: elementName, attrName: attrName,
                                           type: type, defaultValue: resolved, defaultKind: defaultKind))
                continue
            }
            attrs.append(AttributeDecl(elementName: elementName, attrName: attrName,
                                       type: type, defaultValue: defaultValue, defaultKind: defaultKind))
        }
        // A second ATTLIST for the same element merges into the first: the
        // attributes it does not redeclare keep their declarations, and one
        // it redeclares does NOT replace the earlier declaration — the first
        // declaration is binding (valid-sa-045).
        var existing = dtd.attributes[elementName] ?? []
        for attr in attrs {
            if existing.contains(where: { $0.attrName == attr.attrName }) {
                continue // first declaration is binding
            }
            existing.append(attr)
        }
        dtd.attributes[elementName] = existing
    }

    /// Read a `#`-keyword default (`#REQUIRED`, `#IMPLIED`, or
    /// `#FIXED "value"`). [60]: SGML's #CURRENT and #CONREF are not allowed.
    mutating func readKeywordDefault() throws -> (kind: String, value: String?) {
        input.advance() // consume '#'
        var kind = ""
        while let k = input.peek() {
            if k == 0x20 || k == 0x09 || k == 0x0A || k == 0x0D || k == 0x3E { break }
            kind.unicodeScalars.append(xmlScalar(k))
            input.advance()
        }
        input.skipWhitespace()
        guard kind == "REQUIRED" || kind == "IMPLIED" || kind == "FIXED" else {
            throw err(.unexpectedConstruct, "invalid attribute default keyword #\(kind)")
        }
        var value: String? = nil
        if kind == "FIXED" {
            value = try readQuotedString()
        }
        return (kind, value)
    }

    /// Entity Declared WFC (§4.1): a general entity reference in an
    /// attribute default must be declared in or before this ATTLIST.
    /// Numeric character references and the five predefined entities are
    /// always allowed.
    func validateAttributeDefaultEntities(_ value: String) throws {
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

    /// Read an attribute type ([56] attspec): `NOTATION (list)`, `(list)`,
    /// or a single Name.
    mutating func readAttType() throws -> String {
        if input.matches([0x4E, 0x4F, 0x54, 0x41, 0x54, 0x49, 0x4F, 0x4E]) { // NOTATION
            var type = "NOTATION"
            input.consume(8)
            if isInternal {
                let beforeNotation = input.topIndex
                input.skipWhitespace()
                if input.topIndex == beforeNotation {
                    throw err(.unexpectedConstruct, "whitespace required after NOTATION in attribute type")
                }
            }
            input.skipWhitespace()
            type.append(" ")
            type.append(try readAttList())
            return type
        }
        if input.peek() == 0x28 { // '('
            return try readAttList()
        }
        return try readName()
    }

    /// Read an enumerated attribute-type list `(name | name | ...)`.
    /// List items are Nmtokens [13], not Names: they may start with a
    /// digit, '.', '_', or ':' (e.g. `(1|2)`).
    mutating func readAttList() throws -> String {
        guard input.peek() == 0x28 else {
            throw err(.unexpectedConstruct, "expected ( in attribute type list")
        }
        input.advance()
        var names: [String] = []
        while true {
            input.skipWhitespace()
            let c = input.peek()
            if c == 0x29 { // ')'
                input.advance()
                break
            }
            guard let c, c != 0x7C else { // '|'
                throw err(.unexpectedConstruct, "invalid attribute type list")
            }
            let name = try readNmtoken()
            names.append(name)
            input.skipWhitespace()
            if input.peek() == 0x7C { // '|'
                input.advance()
            }
        }
        guard !names.isEmpty else {
            throw err(.unexpectedConstruct, "empty attribute type list")
        }
        return "(" + names.joined(separator: "|") + ")"
    }
}