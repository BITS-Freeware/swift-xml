// DTDParser.swift
// swift-xml
//
// Parses the DOCTYPE declaration and its internal subset, building a DTD
// model that the parser uses to resolve general and parameter entities.
// Content models are kept but not validated (non-validating processor).

import Foundation

/// A general entity declaration.
struct EntityDecl {
    let name: String
    /// The entity kind.
    let kind: Kind
    /// The replacement text (internal entities only).
    let value: String?
    /// The system identifier (external entities only).
    let systemId: String?
    /// The public identifier (external entities only).
    let publicId: String?
    /// True when the entity was declared with an `NDATA` clause (unparsed).
    var isUnparsed: Bool = false

    enum Kind {
        case general
        case parameter
    }

    /// Parameter and general entities live in different namespaces: a
    /// redeclaration only replaces a declaration of the SAME kind
    /// (valid-sa-085: `%e` and `e` are distinct entities).
    func matchesKind(_ other: Kind) -> Bool {
        switch (kind, other) {
        case (.general, .general), (.parameter, .parameter):
            return true
        default:
            return false
        }
    }
}

/// An element declaration (content model kept, not validated).
struct ElementDecl {
    let name: String
    let contentModel: String
}

/// An attribute declaration.
struct AttributeDecl {
    let elementName: String
    let attrName: String
    let type: String
    /// The default value, if any.
    let defaultValue: String?
    /// The default kind: #IMPLIED, #REQUIRED, #FIXED, or a value.
    let defaultKind: String
}

/// A notation declaration.
struct NotationDecl {
    let name: String
    let systemId: String?
    let publicId: String?
}

/// The parsed DTD (internal subset).
struct DTD {
    var entities: [String: EntityDecl] = [:]
    var elements: [String: ElementDecl] = [:]
    var attributes: [String: [AttributeDecl]] = [:]
    var notations: [String: NotationDecl] = [:]

    /// The root element name from the DOCTYPE, if any.
    var rootName: String?

    /// True when the DTD contains a parameter entity reference. Per the
    /// XML errata (E13), an internal PE reference makes an undeclared
    /// general entity reference a validity error rather than a
    /// well-formedness error, so a non-validating parser must accept it.
    var hasParameterEntityReference = false
}

/// The external subset identifier of a DOCTYPE, if it has one.
struct ExternalSubsetRef {
    let systemId: String
    let publicId: String?
}

/// Parses a DOCTYPE declaration and its internal subset.
/// The scanner must be positioned at the `<!` of `<!DOCTYPE`.
struct DTDParser {
    var scanner: Scanner
    let config: XMLParserConfig
    /// The external subset identifier, if the DOCTYPE has one.
    var externalSubset: ExternalSubsetRef?

    init(scanner: Scanner, config: XMLParserConfig) {
        self.scanner = scanner
        self.config = config
    }

    /// Parse the DOCTYPE. Returns the DTD. The scanner is positioned just
    /// after the closing `>` (or `]>`) of the DOCTYPE.
    mutating func parse() throws -> DTD {
        var dtd = DTD()
        // We are at `<!DOCTYPE`. Consume `<!DOCTYPE`.
        guard scanner.matches([0x3C, 0x21, 0x44, 0x4F, 0x43, 0x54, 0x59, 0x50, 0x45]) else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected <!DOCTYPE")
        }
        scanner.consume(9)
        scanner.skipWhitespace()
        // Root element name.
        let rootName = try readName()
        dtd.rootName = rootName
        scanner.skipWhitespace()
        // Optional external subset: SYSTEM or PUBLIC.
        if scanner.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            scanner.consume(6)
            scanner.skipWhitespace()
            let systemId = try readQuotedString()
            // [11] a URI fragment ('#') is not allowed in a system literal.
            if systemId.contains("#") {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "system literal must not contain a URI fragment")
            }
            externalSubset = ExternalSubsetRef(systemId: systemId, publicId: nil)
            scanner.skipWhitespace()
        } else if scanner.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            scanner.consume(6)
            let before = scanner.index
            scanner.skipWhitespace()
            if scanner.index == before {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "whitespace required after PUBLIC")
            }
            let publicId = try readQuotedString()
            let (pub, sys) = try readPublicSystemPair(publicId: publicId)
            externalSubset = ExternalSubsetRef(systemId: sys, publicId: pub)
            scanner.skipWhitespace()
        }
        // Optional internal subset: [ ... ].
        if let c = scanner.peek(), c == 0x5B { // '['
            scanner.advance() // consume '['
            try parseInternalSubset(&dtd)
            guard scanner.peek() == 0x5D else { // ']'
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "expected ] to close internal subset")
            }
            scanner.advance() // consume ']'
        }
        guard scanner.peek() == 0x3E else { // '>'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected > to close DOCTYPE")
        }
        scanner.advance() // consume '>'
        try validateInternalSubset(&dtd)
        return dtd
    }

    private func validateInternalSubset(_ dtd: inout DTD) throws {
        var state: [String: Int] = [:]
        func dfs(_ name: String) throws {
            if state[name] == 1 { return }
            if state[name] == 0 {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "circular entity reference \(name)")
            }
            state[name] = 0
            guard let decl = dtd.entities[name], decl.kind == .general, let value = decl.value else {
                state[name] = 1
                return
            }
            var i = value.startIndex
            while i < value.endIndex {
                if value[i] == "<" && value[i...].hasPrefix("<![CDATA[") {
                    // Skip a CDATA section entirely; contents are literal text.
                    if let end = value.range(of: "]]>", range: i..<value.endIndex) {
                        i = end.upperBound
                    } else {
                        i = value.endIndex
                    }
                    continue
                }
                if value[i] == "&" {
                    var j = value.index(after: i)
                    guard j < value.endIndex else {
                        // A bare '&' at the end of the value.
                        i = j
                        continue
                    }
                    if value[j] == "#" {
                        while j < value.endIndex && value[j] != ";" { j = value.index(after: j) }
                        if j < value.endIndex { j = value.index(after: j) }
                    } else {
                        var ref = ""
                        while j < value.endIndex && value[j] != ";" { ref.unicodeScalars.append(value[j].unicodeScalars.first!); j = value.index(after: j) }
                        if j < value.endIndex { j = value.index(after: j) }
                        if ref == "lt" || ref == "gt" || ref == "amp" || ref == "apos" || ref == "quot" {
                            // predefined
                        } else if let refDecl = dtd.entities[ref], refDecl.kind == .general {
                            // Erratum E55: a reference to an unparsed entity
                            // (NDATA) in an entity value is an error.
                            if refDecl.isUnparsed {
                                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                                      byteOffset: scanner.byteOffset,
                                                      message: "reference to unparsed entity \(ref) in entity value")
                            }
                            try dfs(ref)
                        } else if dtd.entities[ref] != nil {
                            // parameter entity ref in internal entity value: skip
                        } else {
                            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "undefined entity \(ref)")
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
                try expandAttributeDefault(v, dtd: dtd)
            }
        }
    }


    /// Expand a DTD attribute-default value: allow numeric character references,
    /// the five predefined entities, and parameter entity references in the
    /// internal subset. Rejects anything else.
    private func expandAttributeDefault(_ value: String, dtd: DTD) throws {
        var i = value.startIndex
        while i < value.endIndex {
            if value[i] != "&" { i = value.index(after: i); continue }
            var j = value.index(after: i)
            var ref = ""
            if j < value.endIndex && value[j] == "#" {
                // numeric character reference — no validation beyond syntax
                while j < value.endIndex && value[j] != ";" { j = value.index(after: j) }
                if j >= value.endIndex {
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                         byteOffset: scanner.byteOffset, message: "unterminated character reference in attribute default")
                }
                j = value.index(after: j)
                i = j
                continue
            }
            while j < value.endIndex && value[j] != ";" {
                ref.append(String(value[j]))
                j = value.index(after: j)
            }
            if j >= value.endIndex {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                     byteOffset: scanner.byteOffset, message: "unterminated entity reference in attribute default")
            }
            j = value.index(after: j)
            if ref == "lt" || ref == "gt" || ref == "amp" || ref == "apos" || ref == "quot" {
                i = j
                continue
            }
            guard let decl = dtd.entities[ref], decl.kind == .general, let pe = decl.value else {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                     byteOffset: scanner.byteOffset,
                                     message: "attribute default value references unknown general entity \(ref)")
            }
            _ = pe // parameter entity bodies are validated as markup elsewhere
            i = j
        }
    }

    /// Parse the internal subset: a sequence of markup declarations.
    private mutating func parseInternalSubset(_ dtd: inout DTD) throws {
        while true {
            // Skip whitespace and comments.
            scanner.skipWhitespace()
            if scanner.atEnd {
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unterminated internal subset")
            }
            if scanner.matches([0x3C, 0x21, 0x2D, 0x2D]) { // comment
                try scanner.skipComment()
                continue
            }
            if scanner.matches([0x3C, 0x3F]) { // PI is allowed in internal subsets
                _ = try scanner.readPI() // validated, discarded
                continue
            }
            if scanner.peek() == 0x5D { // ']' — end of internal subset
                return
            }
            if scanner.peek() == 0x25 { // '%' parameter-entity reference
                dtd.hasParameterEntityReference = true
                try expandParameterEntityInlineInternal(&dtd, depth: 0)
                continue
            }
            if scanner.matches([0x3C, 0x21, 0x5B]) { // '[' — not allowed in internal subset
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unexpected [ in internal subset")
            }
            guard scanner.peek() == 0x3C, scanner.peekAt(1) == 0x21 else { // '<' '!'
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "expected markup declaration in internal subset")
            }
            // Determine which declaration.
            if scanner.matches([0x3C, 0x21, 0x45, 0x4C, 0x45, 0x4D, 0x45, 0x4E, 0x54]) { // ELEMENT
                try parseElementDecl(&dtd)
            } else if scanner.matches([0x3C, 0x21, 0x41, 0x54, 0x54, 0x4C, 0x49, 0x53, 0x54]) { // ATTLIST
                try parseAttlistDecl(&dtd)
            } else if scanner.matches([0x3C, 0x21, 0x45, 0x4E, 0x54, 0x49, 0x54, 0x59]) { // ENTITY
                try parseEntityDecl(&dtd)
            } else if scanner.matches([0x3C, 0x21, 0x4E, 0x4F, 0x54, 0x41, 0x54, 0x49, 0x4F, 0x4E]) { // NOTATION
                try parseNotationDecl(&dtd)
            } else if scanner.matches([0x3C, 0x21, 0x5B]) { // '['
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unexpected [ in internal subset")
            } else {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unknown markup declaration in internal subset")
            }
        }
    }

    // MARK: - Element declarations

    private mutating func parseElementDecl(_ dtd: inout DTD) throws {
        scanner.consume(9) // `<!ELEMENT`
        scanner.skipWhitespace()
        let name = try readName()
        // Space is required between element name and content model (3.2).
        guard let c = scanner.peek(), c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "space required before content model")
        }
        scanner.skipWhitespace()
        // Content model: EMPTY, ANY, or a parenthesized model.
        var model = ""
        if scanner.peek() == 0x28 { // '('
            model = try readContentModel()
            let trimmed = model.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
            guard trimmed.count > 2 else {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "empty content model")
            }
            guard let first = trimmed.first, first != "*" && first != "+" && first != "?" else {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "content model must not start with operator")
            }
            if let reject = ContentModelValidator.validate(trimmed) {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: reject)
            }
        } else {
            // EMPTY or ANY.
            while let c = scanner.peek() {
                if c == 0x3E { break } // '>'
                model.unicodeScalars.append(xmlScalar(c))
                scanner.advance()
            }
            model = model.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
            guard model == "EMPTY" || model == "ANY" else {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "invalid content model")
            }
        }
        // Production [46] `contentSpec S? '>'`: whitespace may precede '>'.
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else { // '>'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected > in ELEMENT declaration")
        }
        scanner.advance()
        dtd.elements[name] = ElementDecl(name: name, contentModel: model)
    }

    /// Read a parenthesized content model, handling nesting and operators.
    private mutating func readContentModel() throws -> String {
        var model = ""
        var depth = 0
        while let c = scanner.peek() {
            if c == 0x28 { // '('
                depth += 1
            } else if c == 0x29 { // ')'
                depth -= 1
                if depth == 0 {
                    model.unicodeScalars.append(xmlScalar(0x29)) // ')'
                    scanner.advance()
                    // An optional operator must immediately follow ')' with no
                    // whitespace ([46] `children (S? ('*' | '+' | '?'))?`).
                    // Whitespace before a *following* operator is not-wf; but
                    // whitespace before '>' is fine ([46] `contentSpec S? '>'`).
                    if let op = scanner.peek(), op == 0x2A || op == 0x2B || op == 0x3F { // '*', '+', '?'
                        model.unicodeScalars.append(xmlScalar(op))
                        scanner.advance()
                    } else {
                        let beforeWs = scanner.index
                        scanner.skipWhitespace()
                        if scanner.index != beforeWs {
                            if let op = scanner.peek(), op == 0x2A || op == 0x2B || op == 0x3F { // '*', '+', '?'
                                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                                      byteOffset: scanner.byteOffset, message: "whitespace before content-model operator")
                            }
                        }
                    }
                    break
                }
            } else if c == 0x3E && depth == 0 { // '>'
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unterminated content model")
            } else if c == 0x2A || c == 0x2B || c == 0x3F { // '*', '+', '?'
                // Operator must immediately follow the atom/group with no whitespace.
                if let last = model.last, last == "*" || last == "+" || last == "?" {
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset, message: "operator after operator")
                }
                if let last = model.last, last == " " || last == "\t" || last == "\n" || last == "\r" {
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset, message: "whitespace before content-model operator")
                }
            }
            model.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return model
    }

    // MARK: - ATTLIST declarations

    private mutating func parseAttlistDecl(_ dtd: inout DTD) throws {
        scanner.consume(9) // `<!ATTLIST`
        // [53] `ATTLIST S Name`: whitespace is required after ATTLIST
        // (ibm52n02).
        let beforeAttlist = scanner.index
        scanner.skipWhitespace()
        if scanner.index == beforeAttlist {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "whitespace required after ATTLIST")
        }
        // A parameter entity reference may stand for the element name (or a
        // fragment starting with it). Splice it into the token stream first.
        if scanner.peek() == 0x25 { // '%'
            try splicePEReferenceIntoStream(&dtd)
            scanner.skipWhitespace()
        }
        let elementName = try readDeclName(dtd: dtd)
        scanner.skipWhitespace()
        var attrs: [AttributeDecl] = []
        while true {
            scanner.skipWhitespace()
            guard let c = scanner.peek() else {
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unterminated ATTLIST declaration")
            }
            if c == 0x3E { // '>'
                scanner.advance()
                break
            }
            // A parameter entity reference may stand for a whole
            // attribute-declaration fragment. Splice it into the token stream
            // and continue.
            if c == 0x25 { // '%'
                try splicePEReferenceIntoStream(&dtd)
                continue
            }
            let attrName = try readDeclName(dtd: dtd)
            let beforeName = scanner.index
            scanner.skipWhitespace()
            if scanner.index == beforeName && scanner.peek() != 0x3E { // '>'
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "whitespace required between attribute name and type")
            }
            let type = try readAttType()
            let validTypes: Set<String> = ["CDATA", "ID", "IDREF", "IDREFS", "ENTITY", "ENTITIES", "NMTOKEN", "NMTOKENS", "NOTATION"]
            if !type.hasPrefix("(") && !type.hasPrefix("NOTATION") && !validTypes.contains(type) {
                // A single-name type must be one of the predefined types.
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "invalid attribute type " + type)
            }
            let before = scanner.index
            scanner.skipWhitespace()
            let hadSpace = scanner.index > before
            let after = scanner.peek()
            if !hadSpace && after != 0x3E { // '>' — bare type is fine
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "space required between attribute type and default value")
            }
            // Default value: #IMPLIED, #REQUIRED, #FIXED "value", or "value".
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
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "invalid attribute default keyword #\(kind)")
                }
                if kind == "FIXED" {
                    defaultValue = try readQuotedString()
                }
            } else if let q = scanner.peek(), q == 0x22 || q == 0x27 { // '"' or '\''
                defaultValue = try readQuotedString()
                defaultKind = "default"
            } else if scanner.peek() == 0x3E { // '>' — no default
                // [60] the default is required: an ATTLIST attribute must
                // carry a default value (o-p53fail4).
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "attribute default value is required")
            } else {
                // A default value that isn't quoted (e.g. `v1`) is a well-formedness error.
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "attribute default value must be quoted")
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
    /// predefined entities are always allowed.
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
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                         byteOffset: scanner.byteOffset, message: "unterminated character reference in attribute default")
                }
                i = value.index(after: j)
                continue
            }
            while j < value.endIndex && value[j] != ";" {
                ref.append(String(value[j]))
                j = value.index(after: j)
            }
            if j >= value.endIndex {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                     byteOffset: scanner.byteOffset, message: "unterminated entity reference in attribute default")
            }
            if ref == "lt" || ref == "gt" || ref == "amp" || ref == "apos" || ref == "quot" {
                i = value.index(after: j)
                continue
            }
            guard let decl = dtd.entities[ref], decl.kind == .general, decl.value != nil else {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                     byteOffset: scanner.byteOffset,
                                     message: "attribute default references entity '\(ref)' that is not declared before this ATTLIST")
            }
            i = value.index(after: j)
        }
    }

    /// Read an attribute type ([56] attspec): either `NOTATION (list)`,
    /// `(list)`, or a single Name (CDATA, ID, IDREF, ENTITY, NMTOKEN,
    /// NMTOKENS, IDREFS, ENTITIES, NOTATION). Returns the type text.
    private mutating func readAttType() throws -> String {
        if scanner.matches([0x4E, 0x4F, 0x54, 0x41, 0x54, 0x49, 0x4F, 0x4E]) { // NOTATION
            var type = "NOTATION"
            scanner.consume(8)
            let beforeNotation = scanner.index
            scanner.skipWhitespace()
            if scanner.index == beforeNotation {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                     byteOffset: scanner.byteOffset, message: "whitespace required after NOTATION in attribute type")
            }
            type.append(" ")
            type.append(try readAttList())
            return type
        }
        if scanner.peek() == 0x28 { // '('
            return try readAttList()
        }
        return try readName()
    }

    /// Read an enumerated attribute-type list `(name | name | ...)`. The
    /// scanner is at the '('. Validates the structure ([56] attspec): a
    /// non-empty list of Names separated by `|`. Returns the normalized
    /// text including the parentheses.
    private mutating func readAttList() throws -> String {
        guard scanner.peek() == 0x28 else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                 byteOffset: scanner.byteOffset, message: "expected ( in attribute type list")
        }
        scanner.advance()
        var names: [String] = []
        while true {
            scanner.skipWhitespace()
            let c = scanner.peek()
            if c == 0x29 { // ')'
                scanner.advance()
                break
            }
            guard let c, c != 0x7C else { // '|'
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                     byteOffset: scanner.byteOffset, message: "invalid attribute type list")
            }
            // Enumerated-type list items are Nmtoken [13], not Name: they
            // may start with a digit, '.', '_', or ':' (e.g. `(1|2)`).
            let name = try readNmtoken()
            names.append(name)
            scanner.skipWhitespace()
            if scanner.peek() == 0x7C { // '|'
                scanner.advance()
            }
        }
        guard !names.isEmpty else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                 byteOffset: scanner.byteOffset, message: "empty attribute type list")
        }
        return "(" + names.joined(separator: "|") + ")"
    }

    // MARK: - Entity declarations

    private mutating func parseEntityDecl(_ dtd: inout DTD) throws {
        scanner.consume(8) // `<!ENTITY`
        // Parameter entity: %name. Space is required before the '%'.
        // The '%' check runs before skipWhitespace: `<!ENTITY%e` (no space)
        // is not-wf, while `<!ENTITY % e` is a valid parameter entity.
        if scanner.peek() == 0x25 { // '%'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                 byteOffset: scanner.byteOffset,
                                 message: "space required before parameter entity %")
        }
        // [71] `entityDecl ::= '<!ENTITY' S ...`: whitespace is required
        // after `<!ENTITY` (o-p71fail4).
        let beforeEntity = scanner.index
        scanner.skipWhitespace()
        if scanner.index == beforeEntity {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "space required after <!ENTITY")
        }
        scanner.skipWhitespace()
        var isParameter = false
        if scanner.peek() == 0x25 { // '%'
            isParameter = true
            scanner.advance()
            // [72] `S? '%' S Name ...`: whitespace is required after '%'.
            let beforePercent = scanner.index
            scanner.skipWhitespace()
            if scanner.index == beforePercent {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "space required after % in parameter entity")
            }
        }
        let name = try readName()
        // NE08: an entity name must not contain a colon when namespace
        // processing applies (rmt-ns10-043/044).
        if config.namespaceAware, name.contains(":") {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "colon not allowed in entity name")
        }
        let before = scanner.index
        scanner.skipWhitespace()
        if scanner.index == before {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "space required between entity name and value")
        }
        // Value: internal (quoted) or external (SYSTEM/PUBLIC).
        var isExternal = false
        var hasNData = false
        if let q = scanner.peek(), q == 0x22 || q == 0x27 { // '"' or '\''
            let value = try readQuotedString()
            // WFC: PEs in Internal Subset (§2.8): a PEReference may not occur
            // inside an entity declaration in the internal subset. A bare '%'
            // is also not well-formed. Reject '%' unconditionally here.
            if value.contains("%") {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "internal entity value must not contain '%'")
            }
            // '&' is allowed only as an entity reference; bare '&' is not.
            var i = value.startIndex
            while i < value.endIndex {
                if value[i] == "&" {
                    let rest = value[value.index(after: i)...]
                    if rest.hasPrefix("#") {
                        // numeric char ref: digits, optional x, ending ';'
                        var j = value.index(after: i)
                        j = value.index(after: j) // skip '#'
                        if rest.hasPrefix("#x") { j = value.index(after: j) }
                        while j < value.endIndex && (value[j].isNumber || "abcdefABCDEF".contains(value[j])) { j = value.index(after: j) }
                        if j >= value.endIndex || value[j] != ";" { throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "bare '&' in internal entity value") }
                        i = value.index(after: j)
                    } else {
                        // named entity ref: letters/digits/./-/_ then ';'
                        var j = value.index(after: i)
                        while j < value.endIndex, !value[j].isWhitespace && value[j] != ";" { j = value.index(after: j) }
                        if j >= value.endIndex || value[j] != ";" { throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "bare '&' in internal entity value") }
                        i = value.index(after: j)
                    }
                } else { i = value.index(after: i) }
            }
            // Numeric character references in the entity value are expanded
            // at declaration time (§4.5); named entity references and PE
            // references are left for expansion when the entity is referenced.
            let expanded = try expandNumericCharRefs(value)
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            // The first declaration of an entity is binding; a redeclaration
            // is ignored (valid-sa-086). Parameter and general entities live
            // in different namespaces (valid-sa-085).
            if let existing = dtd.entities[name], existing.matchesKind(kind) {
                // redeclaration of the same kind: ignored
            } else {
                dtd.entities[name] = EntityDecl(name: name, kind: kind, value: expanded, systemId: nil, publicId: nil)
            }
        } else if scanner.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            scanner.consume(6)
            // [75] `SYSTEM S Syslit`: whitespace is required after SYSTEM
            // (o-p75fail2).
            let beforeSystem = scanner.index
            scanner.skipWhitespace()
            if scanner.index == beforeSystem {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "space required after SYSTEM in entity declaration")
            }
            let systemId = try readQuotedString()
            // [11] a URI fragment ('#') is not allowed in a system literal.
            if systemId.contains("#") {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "system literal must not contain a URI fragment")
            }
            isExternal = true
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            dtd.entities[name] = EntityDecl(name: name, kind: kind, value: nil, systemId: systemId, publicId: nil)
        } else if scanner.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            scanner.consume(6)
            // [75] `PUBLIC S PubidLiteral`: whitespace is required after
            // PUBLIC (o-p75fail1).
            let beforePublic = scanner.index
            scanner.skipWhitespace()
            if scanner.index == beforePublic {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "space required after PUBLIC in entity declaration")
            }
            let publicId = try readQuotedString()
            let (pub, sys) = try readPublicSystemPair(publicId: publicId)
            isExternal = true
            let kind: EntityDecl.Kind = isParameter ? .parameter : .general
            dtd.entities[name] = EntityDecl(name: name, kind: kind, value: nil, systemId: sys, publicId: pub)
        } else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected entity value or SYSTEM/PUBLIC")
        }
        // Production [70] `... S? '>'`: whitespace may precede '>'.
        // An external entity may carry an optional `NDATA notation` clause
        // ([70] entityDecl: ... | SYSTEM S sysliteral S? NDATA S Name S? '>').
        // NDataDecl is only valid after an external entity (SYSTEM or PUBLIC);
        // a replacement-text entity must not have one.
        if !isParameter && isExternal {
            let beforeNdata = scanner.index
            scanner.skipWhitespace()
            if scanner.matches([0x4E, 0x44, 0x41, 0x54, 0x41]) { // NDATA
                if scanner.index == beforeNdata {
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                         byteOffset: scanner.byteOffset, message: "whitespace required before NDATA")
                }
                scanner.consume(5)
                let afterNdata = scanner.index
                scanner.skipWhitespace()
                if scanner.index == afterNdata {
                    throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                         byteOffset: scanner.byteOffset, message: "whitespace required after NDATA")
                }
                _ = try readName()
                hasNData = true
            }
        }
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else { // '>'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected > in ENTITY declaration")
        }
        scanner.advance()
        // Mark the entity unparsed when an NDATA clause was present.
        if hasNData, var decl = dtd.entities[name] {
            decl.isUnparsed = true
            dtd.entities[name] = decl
        }
    }

    // MARK: - Notation declarations

    private mutating func parseNotationDecl(_ dtd: inout DTD) throws {
        scanner.consume(10) // `<!NOTATION`
        let beforeNotationName = scanner.index
        scanner.skipWhitespace()
        if scanner.index == beforeNotationName && scanner.peek() != 0x3E { // '>'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                 byteOffset: scanner.byteOffset, message: "whitespace required after NOTATION in NOTATION declaration")
        }
        let name = try readName()
        // NE08: a notation name must not contain a colon when namespace
        // processing applies (rmt-ns10-044).
        if config.namespaceAware, name.contains(":") {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "colon not allowed in notation name")
        }
        let beforeNotationId = scanner.index
        scanner.skipWhitespace()
        if scanner.index == beforeNotationId && scanner.peek() != 0x3E { // '>'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                 byteOffset: scanner.byteOffset, message: "whitespace required between notation name and ID")
        }
        var systemId: String? = nil
        var publicId: String? = nil
        var hasId = false
        if scanner.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            scanner.consume(6)
            // Production [85] `PublicID ::= 'PUBLIC' S PubidLiteral ...`:
            // whitespace is required between the keyword and the literal.
            let beforePublic = scanner.index
            scanner.skipWhitespace()
            if scanner.index == beforePublic {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "whitespace required after PUBLIC in NOTATION declaration")
            }
            let raw = try readQuotedString()
            let (pub, sys) = try readNotationPublicSystemPair(publicId: raw)
            publicId = pub
            systemId = sys
            hasId = true
        } else if scanner.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            scanner.consume(6)
            scanner.skipWhitespace()
            systemId = try readQuotedString()
            // [11] SystemLiteral is a URI reference; a URI fragment ('#')
            // is not allowed in a system literal (o-p11pass1, uri01).
            if systemId?.contains("#") == true {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "system literal must not contain a URI fragment")
            }
            hasId = true
        }
        if !hasId {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                 byteOffset: scanner.byteOffset, message: "NOTATION declaration requires SYSTEM or PUBLIC")
        }
        // Production [83] `... S? '>'`: whitespace may precede '>'.
        scanner.skipWhitespace()
        guard scanner.peek() == 0x3E else { // '>'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected > in NOTATION declaration")
        }
        scanner.advance()
        dtd.notations[name] = NotationDecl(name: name, systemId: systemId, publicId: publicId)
    }

    // MARK: - Parameter-entity expansion in the internal subset

    private mutating func expandParameterEntityInlineInternal(_ dtd: inout DTD, depth: Int) throws {
        guard depth < 100 else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "parameter entity expansion too deep")
        }
        scanner.advance() // consume '%'
        let peName = try readName()
        guard scanner.peek() == 0x3B else { // ';'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected ; after parameter entity reference")
        }
        scanner.advance()
        guard let decl = dtd.entities[peName], decl.kind == .parameter else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "undefined parameter entity " + peName)
        }
        // An external parameter entity (SYSTEM or PUBLIC): fetch its content
        // through the resolver and parse it as markup declarations. The
        // content is parsed with the external-subset parser, which allows
        // PEReferences in entity values (the W3C conformance suite treats
        // such declarations inside external PEs as well-formed; the §2.8
        // WFC applies to the internal subset itself, not to fetched PEs).
        if let systemId = decl.systemId {
            guard let resolver = config.externalEntityResolver else {
                throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "external parameter entity " + peName + " requires an externalEntityResolver")
            }
            let bytes = try resolver.resolve(systemId: systemId, publicId: decl.publicId)
            let encoding = try Encoding.detectValidated(from: bytes)
            let doc = try encoding.decode(bytes)
            let saved = scanner
            scanner = Scanner(doc)
            // An external parameter entity may begin with a text declaration
            // (`<?xml ... ?>`), per XML §4.3.3. The text declaration must be
            // the very first construct in the entity: no whitespace may
            // precede it. If the entity starts with whitespace followed by
            // `<?xml`, the text declaration is not first and the entity is
            // not well-formed.
            if scanner.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) { // '<?xml'
                let after = scanner.peekAt(5)
                if after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D {
                    _ = try scanner.readTextDecl()
                }
            } else {
                // Skip whitespace and check whether a text declaration follows.
                let beforeWs = scanner.index
                scanner.skipWhitespace()
                if scanner.index != beforeWs && scanner.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) {
                    let after = scanner.peekAt(5)
                    if after == 0x20 || after == 0x09 || after == 0x0A || after == 0x0D {
                        throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                              byteOffset: scanner.byteOffset,
                                              message: "text declaration must be the first construct in an external entity")
                    }
                }
                scanner = Scanner(doc) // reset to the start
            }
            var subParser = ExternalSubsetParser(scanner: scanner, initialDTD: dtd,
                                                 resolver: resolver)
            subParser.namespaceAware = config.namespaceAware
            let subDTD = try subParser.parse()
            // Merge the external PE's declarations into the DTD being built.
            for (name, entity) in subDTD.entities where dtd.entities[name] == nil {
                dtd.entities[name] = entity
            }
            for (name, element) in subDTD.elements where dtd.elements[name] == nil {
                dtd.elements[name] = element
            }
            for (name, attrs) in subDTD.attributes where dtd.attributes[name] == nil {
                dtd.attributes[name] = attrs
            }
            for (name, notation) in subDTD.notations where dtd.notations[name] == nil {
                dtd.notations[name] = notation
            }
            scanner = saved
            return
        }
        guard let value = decl.value else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "undefined parameter entity " + peName)
        }
        // Character references in the PE value are expanded when the PE is
        // referenced (XML §4.5.1), before the value is parsed as markup
        // declarations.
        let expandedValue = try expandCharRefsInString(value)
        let saved = scanner
        let scalars = expandedValue.unicodeScalars.map { UInt32($0.value) }
        scanner = Scanner(DecodedDocument(scalars: scalars, encoding: saved.encoding))
        while !scanner.atEnd {
            scanner.skipWhitespace()
            if scanner.atEnd { break }
            if scanner.matches([0x3C, 0x21, 0x5B]) { // '<!['
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unexpected [ in internal subset")
            }
            if scanner.peek() == 0x25 { // '%' nested parameter entity
                try expandParameterEntityInlineInternal(&dtd, depth: depth + 1)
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
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "parameter entity expansion must contain only markup declarations")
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
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unknown markup declaration in internal subset")
            }
        }
        scanner = saved
    }

    /// Expand numeric character references (`&#NN;` and `&#xNN;`) in a
    /// string. Named entity references are left as-is (they are resolved
    /// elsewhere). A reference to a non-Char value is rejected.
    private func expandCharRefsInString(_ value: String) throws -> String {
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
                // Not a character reference; leave it as-is.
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
                // Unterminated or empty; leave the '&' as-is.
                result.append(value[i])
                i = value.index(after: i)
                continue
            }
            let digits = String(value[digitStart..<j])
            guard let scalarValue = UInt32(digits, radix: hex ? 16 : 10),
                  let scalar = Unicode.Scalar(scalarValue),
                  Productions.isChar(scalarValue) else {
                throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "invalid character reference in parameter entity value")
            }
            result.unicodeScalars.append(scalar)
            i = value.index(after: j)
        }
        return result
    }

    // MARK: - Helpers

    private mutating func readName() throws -> String {
        guard let first = scanner.peek(), Productions.isNameStartChar(first) else {
            throw XMLParserError(code: .badNameStart, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "invalid name in DTD")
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
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "empty name in DTD")
        }
        return name
    }

    /// Read an Nmtoken [13] `Nmtoken ::= NameChar+`. Used for enumerated-type
    /// list items, which may start with a digit, '.', '_', or ':'.
    private mutating func readNmtoken() throws -> String {
        guard let first = scanner.peek(), Productions.isNameChar(first) else {
            throw XMLParserError(code: .badNameStart, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "invalid nmtoken in DTD")
        }
        var token = ""
        while let c = scanner.peek(), Productions.isNameChar(c) {
            token.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return token
    }

    /// Expand numeric character references (`&#NN;` and `&#xNN;`) in a
    /// string. Named entity references are left as-is (they are resolved
    /// elsewhere). A reference to a non-Char value is rejected.
    private func expandNumericCharRefs(_ value: String) throws -> String {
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
                // Not a character reference; leave it as-is.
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
                // Unterminated or empty; leave the '&' as-is.
                result.append(value[i])
                i = value.index(after: i)
                continue
            }
            let digits = String(value[digitStart..<j])
            guard let scalarValue = UInt32(digits, radix: hex ? 16 : 10),
                  let scalar = Unicode.Scalar(scalarValue),
                  Productions.isChar(scalarValue) else {
                throw XMLParserError(code: .badCharRef, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "invalid character reference in entity value")
            }
            result.unicodeScalars.append(scalar)
            i = value.index(after: j)
        }
        return result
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
    private mutating func expandPEName(dtd: DTD) throws -> String {
        scanner.advance() // consume '%'
        let peName = try readName()
        guard scanner.peek() == 0x3B else { // ';'
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected ; after parameter entity reference")
        }
        scanner.advance()
        guard let decl = dtd.entities[peName], decl.kind == .parameter,
              let value = decl.value, !value.isEmpty else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "undefined parameter entity " + peName)
        }
        // The expansion must be a single valid Name (no whitespace, no markup).
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, Productions.isName(trimmed) else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "parameter entity expansion is not a name")
        }
        return trimmed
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
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected ; after parameter entity reference")
        }
        scanner.advance()
        let end = scanner.index
        guard let decl = dtd.entities[peName], decl.kind == .parameter, let value = decl.value else {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "undefined parameter entity " + peName)
        }
        // Append a space so the expansion is separated from the token that
        // follows it (e.g. `<!ATTLIST%e;a1` must not become `<!ATTLISTdoca1`).
        var replacement = value.unicodeScalars.map { UInt32($0.value) }
        replacement.append(0x20) // ' '
        scanner.splice(start, end, with: replacement)
    }

    private mutating func parsePublicId(_ raw: String) throws -> String {
        // WFC: Public ID cannot contain '['.
        if raw.contains("[") {
            throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "public identifier must not contain [")
        }
        // PubidLiteral [12]: every character must be a PubidChar.
        for s in raw.unicodeScalars {
            if !Productions.isPubidChar(s.value) {
                throw XMLParserError(code: .badExternalEntity, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "invalid character in public identifier")
            }
        }
        return raw
    }

    private mutating func readPublicSystemPair(publicId raw: String) throws -> (String, String) {
        let publicId = try parsePublicId(raw)
        let before = scanner.index
        scanner.skipWhitespace()
        if scanner.index == before {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "whitespace required between public and system IDs")
        }
        let systemId = try readQuotedString()
        // [11] a URI fragment ('#') is not allowed in a system literal.
        if systemId.contains("#") {
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "system literal must not contain a URI fragment")
        }
        return (publicId, systemId)
    }

    /// Reads a PUBLIC ID followed by an *optional* SYSTEM ID, as in a NOTATION
    /// declaration (production [85] `PublicID ::= 'PUBLIC' S PubidLiteral S?
    /// SystemLiteral`). Returns `(publicId, systemId?)`; `systemId` is `nil`
    /// when the declaration ends right after the PUBLIC ID.
    private mutating func readNotationPublicSystemPair(publicId raw: String) throws -> (String, String?) {
        let publicId = try parsePublicId(raw)
        scanner.skipWhitespace()
        var systemId: String? = nil
        if let c = scanner.peek(), c == 0x22 || c == 0x27 { // a quoted string follows
            systemId = try readQuotedString()
        }
        return (publicId, systemId)
    }

    private mutating func readQuotedString() throws -> String {
        guard let quote = scanner.peek(), quote == 0x22 || quote == 0x27 else { // '"' or '\''
            throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset, message: "expected quoted string in DTD")
        }
        scanner.advance()
        var value = ""
        while true {
            guard let c = scanner.peek() else {
                throw XMLParserError(code: .unexpectedEOF, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "unterminated quoted string in DTD")
            }
            if c == quote {
                scanner.advance()
                break
            }
            if !Productions.isChar(c) {
                throw XMLParserError(code: .unexpectedConstruct, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset, message: "invalid character in quoted string")
            }
            value.unicodeScalars.append(xmlScalar(c))
            scanner.advance()
        }
        return value
    }
}
