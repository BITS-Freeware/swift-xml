// ElementDecl.swift
// swift-xml
//
// One `<!ELEMENT ...>` parser for both subsets ([45]-[51]), used by the
// unified DTD reader (roadmap M3 step 2, decision 0012). The input is at
// `<!ELEMENT`. The internal subset enforces the content-model checks of
// the grammar; the external subset accepts the same productions with the
// parameter-entity splices the productions allow.

import Foundation

extension DTDReader {

    mutating func parseElementDecl() throws {
        input.consume(9) // `<!ELEMENT`
        input.skipWhitespace()
        // [30] decldecl allows `%name;` where a Name is expected: in the
        // external subset the element name may be a parameter entity
        // reference; in the internal subset it is not-wf (readDeclName
        // enforces the WFC).
        let name = try readDeclName()
        // Space is required between element name and content model (3.2),
        // in the internal subset; the external subset reaches the content
        // spec through parameter entities, which push their own text.
        if isInternal {
            guard let c = input.peek(), c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D else {
                throw err(.unexpectedConstruct, "space required before content model")
            }
        }
        input.skipWhitespace()
        // A parameter entity reference may stand for the whole content
        // spec; splice it into the token stream and continue.
        if input.peek() == 0x25 { // '%'
            try splicePE()
            input.skipWhitespace()
        }
        var model = ""
        if input.peek() == 0x28 { // '('
            model = try readContentModel()
            if isInternal {
                let trimmed = model.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
                guard trimmed.count > 2 else {
                    throw err(.unexpectedConstruct, "empty content model")
                }
                guard let first = trimmed.first, first != "*" && first != "+" && first != "?" else {
                    throw err(.unexpectedConstruct, "content model must not start with operator")
                }
                if let reject = ContentModelValidator.validate(trimmed) {
                    throw err(.unexpectedConstruct, reject)
                }
            }
        } else {
            // EMPTY or ANY (or text pushed by a parameter entity).
            while let c = input.peek() {
                if c == 0x3E { break } // '>'
                model.unicodeScalars.append(xmlScalar(c))
                input.advance()
            }
            model = model.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n"))
            if isInternal {
                guard model == "EMPTY" || model == "ANY" else {
                    throw err(.unexpectedConstruct, "invalid content model")
                }
            }
        }
        // A parameter entity reference may also follow the content spec, or
        // appear inside it when the spec spans several references.
        while true {
            input.skipWhitespace()
            guard input.peek() == 0x25 else { break } // '%'
            try splicePE()
        }
        // Production [46] `contentSpec S? '>'`: whitespace may precede '>'.
        input.skipWhitespace()
        guard input.peek() == 0x3E else { // '>'
            throw err(.unexpectedConstruct, "expected > in ELEMENT declaration")
        }
        input.advance()
        dtd.elements[name] = ElementDecl(name: name, contentModel: model)
    }

    /// Read a parenthesized content model, handling nesting and operators.
    /// A parameter entity reference inside the model is spliced into the
    /// token stream (e.g. `%choice1;%choice2;` together form one group).
    mutating func readContentModel() throws -> String {
        var model = ""
        var depth = 0
        while let c = input.peek() {
            if c == 0x25 { // '%'
                try splicePE()
                continue
            }
            // A CRLF pair is consumed as one unit, exactly as the scanner's
            // advancePast does: the model stores the `\r` and the `\n` is
            // skipped, so a model read across line endings matches what the
            // frozen parsers store and validate.
            if c == 0x0D && input.peekAt(1) == 0x0A {
                model.unicodeScalars.append(xmlScalar(c))
                input.advance()
                input.advance()
                continue
            }
            if c == 0x28 { // '('
                depth += 1
            } else if c == 0x29 { // ')'
                depth -= 1
                if depth == 0 {
                    model.unicodeScalars.append(xmlScalar(0x29)) // ')'
                    input.advance()
                    // An optional operator must immediately follow ')' with
                    // no whitespace ([46]).
                    if let op = input.peek(), op == 0x2A || op == 0x2B || op == 0x3F {
                        model.unicodeScalars.append(xmlScalar(op))
                        input.advance()
                    } else if isInternal {
                        let beforeWS = input.topIndex
                        input.skipWhitespace()
                        if input.topIndex != beforeWS,
                           let op = input.peek(), op == 0x2A || op == 0x2B || op == 0x3F {
                            throw err(.unexpectedConstruct, "whitespace before content-model operator")
                        }
                    }
                    break
                }
            } else if c == 0x3E && depth == 0 { // '>'
                throw err(.unexpectedConstruct, "unterminated content model")
            } else if isInternal && (c == 0x2A || c == 0x2B || c == 0x3F) {
                // Operator must immediately follow the atom/group.
                if let last = model.last, last == "*" || last == "+" || last == "?" {
                    throw err(.unexpectedConstruct, "operator after operator")
                }
                if let last = model.last, last == " " || last == "\t" || last == "\n" || last == "\r" {
                    throw err(.unexpectedConstruct, "whitespace before content-model operator")
                }
            }
            model.unicodeScalars.append(xmlScalar(c))
            input.advance()
        }
        return model
    }
}