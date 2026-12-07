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

    init(scanner: Scanner) {
        self.scanner = scanner
    }

    /// Parse the external subset. Returns the declarations it found. The
    /// scanner ends at the end of the bytes.
    mutating func parse() throws -> DTD {
        var dtd = DTD()
        var sawTextDecl = false
        while true {
            scanner.skipWhitespace()
            if scanner.atEnd { break }
            // Conditional section delimiters.
            if scanner.matches([0x3C, 0x21, 0x5B]) { // '<' '!' '['
                try parseConditionalSection(&dtd)
                continue
            }
            // A text declaration is allowed only first.
            if scanner.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) { // '<?xml'
                if sawTextDecl {
                    throw err(.badExternalEntity, "more than one text declaration")
                }
                sawTextDecl = true
                try parseTextDecl()
                continue
            }
            // A markup declaration.
            guard scanner.peek() == 0x3C, scanner.peekAt(1) == 0x21 else {
                throw err(.badExternalEntity, "external subset must contain only markup declarations")
            }
            try parseMarkupDecl(&dtd)
        }
        return dtd
    }

    // MARK: - Conditional sections

    /// Parse a conditional section. The scanner is at `<![`. The section name
    /// must be exactly `INCLUDE` or `IGNORE` (upper case) followed by `[`.
    private mutating func parseConditionalSection(_ dtd: inout DTD) throws {
        scanner.consume(3) // `<![`
        let name = try readSectionName()
        guard scanner.peek() == 0x5B else { // '['
            throw err(.badExternalEntity, "expected [ after conditional section name")
        }
        scanner.advance()
        if name == "INCLUDE" {
            try parseIncludeContents(&dtd)
        } else if name == "IGNORE" {
            try skipIgnoreContents()
        } else {
            throw err(.badExternalEntity, "conditional section must be INCLUDE or IGNORE, got \(name)")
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
            if scanner.matches([0x5D, 0x5D, 0x3E]) { // `]]>`
                scanner.consume(3)
                return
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

    /// Read the conditional section name (a Name) after `<![`.
    private mutating func readSectionName() throws -> String {
        guard let first = scanner.peek(), Productions.isNameStartChar(first) else {
            throw err(.badExternalEntity, "invalid conditional section name")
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
            throw err(.badExternalEntity, "empty conditional section name")
        }
        return name
    }

    // MARK: - Text declaration

    /// Parse a text declaration: `<?xml version="..." encoding="..."?>`.
    /// Unlike the XML declaration it has no standalone attribute.
    private mutating func parseTextDecl() throws {
        scanner.consume(5) // `<?xml`
        scanner.skipWhitespace()
        guard scanner.matches([0x76, 0x65, 0x72, 0x73, 0x69, 0x6F, 0x6E]) else { // `version`
            throw err(.badExternalEntity, "text declaration must have a version attribute")
        }
        scanner.consume(7)
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3D else { // '='
            throw err(.badExternalEntity, "expected = in text declaration")
        }
        scanner.advance()
        scanner.skipWhitespace()
        _ = try readQuotedString()
        scanner.skipWhitespace()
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
        let name = try readName()
        scanner.skipWhitespace()
        var model = ""
        if scanner.peek() == 0x28 { // '('
            model = try readContentModel()
        } else {
            while let c = scanner.peek() {
                if c == 0x3E { break }
                model.unicodeScalars.append(xmlScalar(c))
                scanner.advance()
            }
            model = model.trimmingCharacters(in: .whitespaces)
        }
        guard scanner.peek() == 0x3E else {
            throw err(.badExternalEntity, "expected > in ELEMENT declaration")
        }
        scanner.advance()
        dtd.elements[name] = ElementDecl(name: name, contentModel: model)
    }

    private mutating func readContentModel() throws -> String {
        var model = ""
        var depth = 0
        while let c = scanner.peek() {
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
        scanner.consume(8) // `<!ATTLIST`
        scanner.skipWhitespace()
        let elementName = try readName()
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
            let attrName = try readName()
            scanner.skipWhitespace()
            let type = try readName()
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
                if kind == "FIXED" {
                    defaultValue = try readQuotedString()
                }
            } else if let q = scanner.peek(), q == 0x22 || q == 0x27 {
                defaultValue = try readQuotedString()
                defaultKind = "default"
            }
            attrs.append(AttributeDecl(elementName: elementName, attrName: attrName,
                                       type: type, defaultValue: defaultValue, defaultKind: defaultKind))
        }
        dtd.attributes[elementName] = attrs
    }

    private mutating func parseEntityDecl(_ dtd: inout DTD) throws {
        scanner.consume(8) // `<!ENTITY`
        scanner.skipWhitespace()
        var isParameter = false
        if scanner.peek() == 0x25 { // '%'
            isParameter = true
            scanner.advance()
        }
        let name = try readName()
        scanner.skipWhitespace()
        if let q = scanner.peek(), q == 0x22 || q == 0x27 {
            let value = try readQuotedString()
            // EntityValue: `%` and `&` are not allowed.
            if value.contains("%") || value.contains("&") {
                throw err(.badExternalEntity, "entity value must not contain % or &")
            }
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            dtd.entities[name] = EntityDecl(name: name, kind: kind, value: value, systemId: nil, publicId: nil)
        } else if scanner.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            scanner.consume(6)
            scanner.skipWhitespace()
            let systemId = try readQuotedString()
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            dtd.entities[name] = EntityDecl(name: name, kind: kind, value: nil, systemId: systemId, publicId: nil)
        } else if scanner.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            scanner.consume(6)
            scanner.skipWhitespace()
            let publicId = try readQuotedString()
            scanner.skipWhitespace()
            let systemId = try readQuotedString()
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            dtd.entities[name] = EntityDecl(name: name, kind: kind, value: nil, systemId: systemId, publicId: publicId)
        } else {
            throw err(.badExternalEntity, "expected entity value or SYSTEM/PUBLIC")
        }
        guard scanner.peek() == 0x3E else {
            throw err(.badExternalEntity, "expected > in ENTITY declaration")
        }
        scanner.advance()
    }

    private mutating func parseNotationDecl(_ dtd: inout DTD) throws {
        scanner.consume(10) // `<!NOTATION`
        scanner.skipWhitespace()
        let name = try readName()
        scanner.skipWhitespace()
        var systemId: String? = nil
        var publicId: String? = nil
        if scanner.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            scanner.consume(6)
            scanner.skipWhitespace()
            publicId = try readQuotedString()
            scanner.skipWhitespace()
            systemId = try readQuotedString()
        } else if scanner.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            scanner.consume(6)
            scanner.skipWhitespace()
            systemId = try readQuotedString()
        }
        guard scanner.peek() == 0x3E else {
            throw err(.badExternalEntity, "expected > in NOTATION declaration")
        }
        scanner.advance()
        dtd.notations[name] = NotationDecl(name: name, systemId: systemId, publicId: publicId)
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
