// DTDSubset.swift
// swift-xml
//
// The loops over the internal subset [28b] and the external subset [31]
// (roadmap M3 step 2, decision 0012): comments, PIs, parameter-entity
// references, and (external only) conditional sections with INCLUDE and
// IGNORE ([61]-[65]). Declaration parsing lives in one file per declaration,
// used by both subsets.

import Foundation

extension DTDReader {

    // MARK: - DOCTYPE (entry point for the internal subset)

    /// Parse `<!DOCTYPE ...>` starting at the `<!`. The input must be
    /// positioned at `<!DOCTYPE`. On return the live frame is positioned
    /// just after the DOCTYPE's closing `>`.
    mutating func parseDoctype() throws {
        guard input.matches([0x3C, 0x21, 0x44, 0x4F, 0x43, 0x54, 0x59, 0x50, 0x45]) else {
            throw err(.unexpectedConstruct, "expected <!DOCTYPE")
        }
        input.consume(9)
        input.skipWhitespace()
        dtd.rootName = try readName()
        input.skipWhitespace()
        // Optional external subset: SYSTEM or PUBLIC.
        if input.matches([0x53, 0x59, 0x53, 0x54, 0x45, 0x4D]) { // SYSTEM
            input.consume(6)
            input.skipWhitespace()
            let systemId = try readQuotedString()
            if systemId.contains("#") {
                throw err(.unexpectedConstruct, "system literal must not contain a URI fragment")
            }
            externalSubset = ExternalSubsetRef(systemId: systemId, publicId: nil)
            input.skipWhitespace()
        } else if input.matches([0x50, 0x55, 0x42, 0x4C, 0x49, 0x43]) { // PUBLIC
            input.consume(6)
            let before = input.topIndex
            input.skipWhitespace()
            if input.topIndex == before {
                throw err(.unexpectedConstruct, "whitespace required after PUBLIC")
            }
            let publicId = try readQuotedString()
            let (pub, sys) = try readSystemAfterPublic(publicId: publicId)
            externalSubset = ExternalSubsetRef(systemId: sys, publicId: pub)
            input.skipWhitespace()
        }
        // Optional internal subset: [ ... ].
        if let c = input.peek(), c == 0x5B { // '['
            input.advance()
            try readInternalSubset()
            guard input.peek() == 0x5D else { // ']'
                throw err(.unexpectedConstruct, "expected ] to close internal subset")
            }
            input.advance()
        }
        guard input.peek() == 0x3E else { // '>'
            throw err(.unexpectedConstruct, "expected > to close DOCTYPE")
        }
        input.advance()
    }

    // MARK: - Internal subset [28b]

    /// The internal-subset loop. A parameter entity reference may appear
    /// only between declarations (§2.8 PEs in Internal Subset): it pushes
    /// its text and the loop continues over the pushed frame, so the pushed
    /// content is itself read with the internal rules.
    mutating func readInternalSubset() throws {
        while true {
            input.skipWhitespace()
            // Pop exhausted opaque frames (a between-declarations PE
            // expansion read to its end). This runs after skipWhitespace so
            // a frame whose last tokens are whitespace is popped too; the
            // parent's own leading whitespace is then skipped by the next
            // iteration.
            if input.popOpaque() { continue }
            if input.isAtEnd() {
                throw err(.unexpectedEOF, "unterminated internal subset")
            }
            if input.matches([0x3C, 0x21, 0x2D, 0x2D]) { // comment
                try input.skipCommentInput()
                continue
            }
            if input.matches([0x3C, 0x3F]) { // PI allowed in internal subsets
                let pi = try input.readPIInput()
                // Internal-subset PIs are kept for the canonical writer's
                // second form (ibm28v02).
                dtd.prologPIs.append(pi)
                continue
            }
            if input.peek() == 0x5D { // ']' — end of internal subset
                return
            }
            if input.peek() == 0x25 { // '%' parameter-entity reference
                dtd.hasParameterEntityReference = true
                try expandPEBetweenDecls()
                continue
            }
            if input.matches([0x3C, 0x21, 0x5B]) { // '<![' — not allowed inside
                throw err(.unexpectedConstruct, "unexpected [ in internal subset")
            }
            guard input.peek() == 0x3C, input.peekAt(1) == 0x21 else {
                throw err(.unexpectedConstruct, "expected markup declaration in internal subset")
            }
            try readMarkupDecl()
        }
    }

    // MARK: - External subset [31] and external PEs

    /// The external-subset loop. Parameter entity references may appear
    /// anywhere a markup declaration can appear, including inside a
    /// declaration (the declaration parsers push them themselves).
    /// `firstConstruct` is true only for the external subset itself, where
    /// a text declaration is allowed as the first construct (§4.3.1).
    mutating func readExternalSubsetBody(firstConstruct: Bool, stopDepth: Int? = nil) throws {
        var sawTextDecl = false
        var sawContent = false
        while true {
            input.skipWhitespace()
            // Pop exhausted opaque frames (a between-declarations PE
            // expansion read to its end). This runs after skipWhitespace so
            // a frame whose last tokens are whitespace is popped too; the
            // parent's own leading whitespace is then skipped by the next
            // iteration.
            if input.popOpaque() { continue }
            // A reader reading one pushed frame (an external PE) stops when
            // that frame is exhausted and the parent text resumes: the
            // parent is the caller's, not this reader's to consume.
            if let stopDepth, input.liveDepth() <= stopDepth { return }
            if input.isAtEnd() {
                // The bottom frame is exhausted: the subset is complete.
                // An exhausted pushed frame falls back to the parent text
                // on the next peek, so the loop only ends here.
                return
            }
            if input.matches([0x3C, 0x21, 0x5B]) { // '<![' conditional section
                sawContent = true
                try parseConditionalSection()
                continue
            }
            if input.peek() == 0x25 { // '%'
                sawContent = true
                try expandPEBetweenDecls()
                continue
            }
            if firstConstruct && !sawContent,
               input.matches([0x3C, 0x3F, 0x78, 0x6D, 0x6C]) { // '<?xml'
                if sawTextDecl {
                    throw err(.badExternalEntity, "more than one text declaration")
                }
                sawTextDecl = true
                try readTextDeclForSubset()
                continue
            }
            if input.matches([0x3C, 0x21, 0x2D, 0x2D]) { // comment
                sawContent = true
                try input.skipCommentInput()
                continue
            }
            if input.matches([0x3C, 0x3F]) { // PI
                sawContent = true
                _ = try input.readPIInput()
                continue
            }
            // The read helpers above prune exhausted frames, so the stop
            // check runs again here: a reader that has fallen back to the
            // parent text is done.
            if let stopDepth, input.liveDepth() <= stopDepth { return }
            guard input.peek() == 0x3C, input.peekAt(1) == 0x21 else {
                throw err(.badExternalEntity, "subset must contain only markup declarations")
            }
            sawContent = true
            try readMarkupDecl()
        }
    }

    /// Parse a text declaration in an external subset or external PE.
    /// Unlike the XML declaration it has no standalone attribute, and the
    /// version attribute is optional.
    mutating func readTextDeclForSubset() throws {
        input.consume(5) // '<?xml'
        input.skipWhitespace()
        if input.matches([0x76, 0x65, 0x72, 0x73, 0x69, 0x6F, 0x6E]) { // 'version'
            input.consume(7)
            input.skipWhitespace()
            guard input.peek() == 0x3D else { // '='
                throw err(.badExternalEntity, "expected = in text declaration")
            }
            input.advance()
            input.skipWhitespace()
            _ = try readQuotedString()
            input.skipWhitespace()
        }
        if input.matches([0x65, 0x6E, 0x63, 0x6F, 0x64, 0x69, 0x6E, 0x67]) { // 'encoding'
            input.consume(8)
            input.skipWhitespace()
            guard input.peek() == 0x3D else { // '='
                throw err(.badExternalEntity, "expected = in text declaration encoding")
            }
            input.advance()
            input.skipWhitespace()
            _ = try readQuotedString()
            input.skipWhitespace()
        }
        if input.matches([0x73, 0x74, 0x61, 0x6E, 0x64, 0x61, 0x6C, 0x6F, 0x6E, 0x65]) { // 'standalone'
            throw err(.badExternalEntity, "text declaration must not have a standalone attribute")
        }
        guard input.peek() == 0x3F, input.peekAt(1) == 0x3E else { // '?>'
            throw err(.badExternalEntity, "expected ?> to close text declaration")
        }
        input.consume(2)
    }

    // MARK: - Markup declarations

    /// Parse one markup declaration; the input is at `<!`.
    mutating func readMarkupDecl() throws {
        if input.matches([0x3C, 0x21, 0x44, 0x4F, 0x43, 0x54, 0x59, 0x50, 0x45]) { // DOCTYPE
            throw err(.badExternalEntity, "DOCTYPE must not begin an external entity")
        }
        if input.matches([0x3C, 0x21, 0x45, 0x4C, 0x45, 0x4D, 0x45, 0x4E, 0x54]) { // ELEMENT
            try parseElementDecl()
        } else if input.matches([0x3C, 0x21, 0x41, 0x54, 0x54, 0x4C, 0x49, 0x53, 0x54]) { // ATTLIST
            try parseAttlistDecl()
        } else if input.matches([0x3C, 0x21, 0x45, 0x4E, 0x54, 0x49, 0x54, 0x59]) { // ENTITY
            try parseEntityDecl()
        } else if input.matches([0x3C, 0x21, 0x4E, 0x4F, 0x54, 0x41, 0x54, 0x49, 0x4F, 0x4E]) { // NOTATION
            try parseNotationDecl()
        } else {
            throw err(.unexpectedConstruct, "unknown markup declaration in subset")
        }
    }

    // MARK: - Conditional sections [61]-[65]

    /// Parse a conditional section. The input is at `<![`. The section name
    /// must be exactly `INCLUDE` or `IGNORE` (upper case) followed by `[`;
    /// the name may come from a parameter entity reference.
    mutating func parseConditionalSection() throws {
        input.consume(3) // '<!['
        let name = try readSectionName()
        var keyword = name
        if !name.hasSuffix("[") {
            input.skipWhitespace()
            guard input.peek() == 0x5B else { // '['
                throw err(.badExternalEntity, "expected [ after conditional section name")
            }
            input.advance()
        } else {
            keyword = String(name.dropLast())
        }
        if keyword == "INCLUDE" {
            try parseIncludeContents()
        } else if keyword == "IGNORE" {
            try skipIgnoreContents()
        } else {
            throw err(.badExternalEntity, "conditional section must be INCLUDE or IGNORE, got " + keyword)
        }
    }

    /// Parse the contents of an INCLUDE section until the terminating `]]>`.
    mutating func parseIncludeContents() throws {
        while true {
            input.skipWhitespace()
            if input.isAtEnd() {
                throw err(.badExternalEntity, "unterminated INCLUDE section")
            }
            if input.matches([0x3C, 0x21, 0x5B]) {
                try parseConditionalSection()
                continue
            }
            if input.peek() == 0x25 { // '%'
                try expandPEBetweenDecls()
                continue
            }
            if input.matches([0x5D, 0x5D, 0x3E]) { // ']]>'
                input.consume(3)
                return
            }
            if input.matches([0x3C, 0x21, 0x2D, 0x2D]) { // comment
                try input.skipCommentInput()
                continue
            }
            if input.matches([0x3C, 0x3F]) { // PI
                _ = try input.readPIInput()
                continue
            }
            guard input.peek() == 0x3C, input.peekAt(1) == 0x21 else {
                throw err(.badExternalEntity, "INCLUDE section must contain only markup declarations")
            }
            try readMarkupDecl()
        }
    }

    /// Skip an IGNORE section until the terminating `]]>`, tracking nested
    /// `<![` sub-section delimiters; the delimiters must balance.
    mutating func skipIgnoreContents() throws {
        var depth = 1
        while true {
            if input.isAtEnd() {
                throw err(.badExternalEntity, "unterminated IGNORE section")
            }
            if input.matches([0x3C, 0x21, 0x5B]) { // '<!['
                depth += 1
                input.consume(3)
                continue
            }
            if input.matches([0x5D, 0x5D, 0x3E]) { // ']]>'
                input.consume(3)
                depth -= 1
                if depth == 0 { return }
                continue
            }
            input.advance()
        }
    }

    /// Read the conditional section name after `<![`; it may be a
    /// parameter entity reference whose expansion contains the `[`.
    mutating func readSectionName() throws -> String {
        var name = ""
        var bracketInExpansion = false
        while true {
            input.skipWhitespace()
            guard let c = input.peek() else {
                throw err(.badExternalEntity, "invalid conditional section name")
            }
            if c == 0x5B { break } // '[' ends the name
            if c == 0x25 { // '%' parameter-entity reference
                let expanded = try expandSectionNamePE()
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
            input.advance()
        }
        guard !name.isEmpty else {
            throw err(.badExternalEntity, "empty conditional section name")
        }
        if bracketInExpansion {
            return name + "["
        }
        return name
    }

    /// Expand a parameter-entity reference in a conditional section name,
    /// using the DTD being built.
    mutating func expandSectionNamePE() throws -> String {
        guard input.liveDepth() < 100 else {
            throw err(.badExternalEntity, "parameter entity expansion too deep")
        }
        input.advance() // consume '%'
        let peName = try readName()
        guard input.peek() == 0x3B else { // ';'
            throw err(.badExternalEntity, "expected ; after parameter entity reference")
        }
        input.advance()
        guard let decl = dtd.entities[peName], decl.kind == .parameter,
              let value = decl.value else {
            throw err(.badExternalEntity, "undefined parameter entity " + peName)
        }
        return value
    }
}