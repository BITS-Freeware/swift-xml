// NotationDecl.swift
// swift-xml
//
// One `<!NOTATION ...>` parser for both subsets ([82], [83], [11]-[13]),
// used by the unified DTD reader (roadmap M3 step 2, decision 0012). The
// input is at `<!NOTATION`.

import Foundation

extension DTDReader {

    mutating func parseNotationDecl() throws {
        input.consume(10) // `<!NOTATION`
        if isInternal {
            let beforeName = input.topIndex
            input.skipWhitespace()
            if input.topIndex == beforeName && input.peek() != 0x3E { // '>'
                throw err(.unexpectedConstruct, "whitespace required after NOTATION in NOTATION declaration")
            }
        } else {
            input.skipWhitespace()
        }
        let name = try readName()
        // NE08: a notation name must not contain a colon when namespace
        // processing applies (rmt-ns10-044).
        if namespaceAware, name.contains(":") {
            throw err(.badName, "colon not allowed in notation name")
        }
        if isInternal {
            let beforeId = input.topIndex
            input.skipWhitespace()
            if input.topIndex == beforeId && input.peek() != 0x3E { // '>'
                throw err(.unexpectedConstruct, "whitespace required between notation name and ID")
            }
        } else {
            input.skipWhitespace()
        }
        input.skipWhitespace()
        var systemId: String? = nil
        var publicId: String? = nil
        var hasId = false
        if input.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            input.consume(6)
            // Production [85] `PublicID ::= 'PUBLIC' S PubidLiteral ...`:
            // whitespace is required between the keyword and the literal.
            let beforePublic = input.topIndex
            input.skipWhitespace()
            if input.topIndex == beforePublic {
                throw err(.badExternalEntity, "whitespace required after PUBLIC in NOTATION declaration")
            }
            let raw = try readQuotedString()
            let (pub, sys) = try readNotationPublicSystemPair(publicId: raw)
            publicId = pub
            systemId = sys
            hasId = true
        } else if input.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            input.consume(6)
            input.skipWhitespace()
            systemId = try readQuotedString()
            // [11] a URI fragment ('#') is not allowed in a system literal
            // (o-p11pass1, uri01).
            if systemId?.contains("#") == true {
                throw err(.unexpectedConstruct, "system literal must not contain a URI fragment")
            }
            hasId = true
        }
        if !hasId {
            throw err(.unexpectedConstruct, "NOTATION declaration requires SYSTEM or PUBLIC")
        }
        // Production [83] `... S? '>'`: whitespace may precede '>'.
        input.skipWhitespace()
        guard input.peek() == 0x3E else { // '>'
            throw err(.unexpectedConstruct, "expected > in NOTATION declaration")
        }
        input.advance()
        dtd.notations[name] = NotationDecl(name: name, systemId: systemId, publicId: publicId)
    }
}