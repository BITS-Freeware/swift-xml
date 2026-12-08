// ContentModelValidator.swift
// swift-xml
//
// Validates a parenthesized content model against XML 1.0 section 3.2.
// Returns nil when valid, otherwise a short rejection tag.

import Foundation

enum ContentModelValidator {
    enum Kind { case open, close, comma, pipe, star, plus, question, pdata, name }
    private struct Token { let kind: Kind }

    private struct Parsed {
        let error: String?
        let hasPCDATA: Bool
        let hasOther: Bool
        let outerOp: Kind?
        let firstAtom: Kind?
        let allPipeConnector: Bool
        let nestedPCDATA: Bool
    }

    static func validate(_ model: String) -> String? {
        guard let t = tokenize(model) else { return "invalid content model" }
        var pos = 0
        let p = parseGroup(t, pos: &pos, depth: 0)
        if let err = p.error { return err }
        if p.nestedPCDATA { return "#PCDATA cannot be nested in a group" }
        var outerOp = p.outerOp
        if pos < t.count && (t[pos].kind == .star || t[pos].kind == .plus || t[pos].kind == .question) {
            outerOp = t[pos].kind
            pos += 1
        }
        if p.hasPCDATA && !p.hasOther {
            // Only #PCDATA: must be exactly (#PCDATA) or (#PCDATA)*.
            if outerOp != nil && outerOp != .star {
                return "mixed content must be defined as zero or more"
            }
            if pos != t.count { return "unexpected trailing tokens" }
            return nil
        }
        if p.hasPCDATA && p.hasOther {
            // Mixed content: #PCDATA must come first, all connectors '|', outer op '*'.
            if p.firstAtom != .pdata { return "first atom must be #PCDATA" }
            if !p.allPipeConnector { return "mixed connectors are used" }
            if outerOp != nil && outerOp != .star {
                return "mixed content must be defined as zero or more"
            }
            if pos != t.count { return "unexpected trailing tokens" }
            return nil
        }
        // Standard (non-mixed) content model.
        if !p.allPipeConnector { return "mixed connectors are used" }
        return nil
    }

    // MARK: - Tokenization

    private static func tokenize(_ model: String) -> [Token]? {
        let s = Array(model)
        let n = s.count
        var i = 0
        var toks: [Token] = []
        while i < n {
            let c = s[i]
            if c == " " || c == "\t" || c == "\r" || c == "\n" { i += 1; continue }
            switch c {
            case "(": toks.append(Token(kind: .open)); i += 1; continue
            case ")": toks.append(Token(kind: .close)); i += 1; continue
            case ",": toks.append(Token(kind: .comma)); i += 1; continue
            case "|": toks.append(Token(kind: .pipe)); i += 1; continue
            case "*": toks.append(Token(kind: .star)); i += 1; continue
            case "+": toks.append(Token(kind: .plus)); i += 1; continue
            case "?": toks.append(Token(kind: .question)); i += 1; continue
            case "#":
                guard i + 7 <= n, String(s[i..<(i + 7)]) == "#PCDATA" else { return nil }
                toks.append(Token(kind: .pdata)); i += 7; continue
            default:
                var name = ""
                while i < n {
                    let d = s[i]
                    if d == " " || d == "\t" || d == "\r" || d == "\n"
                        || d == "(" || d == ")" || d == "," || d == "|" || d == "*"
                        || d == "+" || d == "?" || d == "#" { break }
                    name.append(d); i += 1
                }
                if name.isEmpty { return nil }
                if !isName(name) { return nil }
                toks.append(Token(kind: .name))
            }
        }
        return toks
    }

    // MARK: - Parsing

    private static func parseGroup(_ toks: [Token], pos: inout Int, depth: Int) -> Parsed {
        guard pos < toks.count, toks[pos].kind == .open else {
            return Parsed(error: "content model must start with '('", hasPCDATA: false, hasOther: false,
                          outerOp: nil, firstAtom: nil, allPipeConnector: true, nestedPCDATA: false)
        }
        pos += 1
        var hasPCDATA = false
        var hasOther = false
        var firstConnector: Kind? = nil
        var commaSeen = false
        var pipeSeen = false
        var expectAtom = true
        var outerOp: Kind? = nil
        var firstAtom: Kind? = nil
        var nestedPCDATA = false
        while pos < toks.count {
            let t = toks[pos].kind
            switch t {
            case .close:
                if expectAtom {
                    return Parsed(error: "dangling connector or empty content model", hasPCDATA: hasPCDATA, hasOther: hasOther,
                                  outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA)
                }
                pos += 1
                return Parsed(error: nil, hasPCDATA: hasPCDATA, hasOther: hasOther,
                              outerOp: outerOp, firstAtom: firstAtom, allPipeConnector: commaSeen && pipeSeen ? false : true,
                              nestedPCDATA: nestedPCDATA)
            case .comma, .pipe:
                if expectAtom {
                    return Parsed(error: "operator after operator", hasPCDATA: hasPCDATA, hasOther: hasOther,
                                  outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA)
                }
                if let f = firstConnector, f != t {
                    return Parsed(error: "mixed connectors are used", hasPCDATA: hasPCDATA, hasOther: hasOther,
                                  outerOp: nil, firstAtom: firstAtom, allPipeConnector: false, nestedPCDATA: nestedPCDATA)
                }
                firstConnector = t
                if t == .comma { commaSeen = true } else { pipeSeen = true }
                pos += 1
                expectAtom = true
            case .open:
                if !expectAtom {
                    return Parsed(error: "expected connector or ')'", hasPCDATA: hasPCDATA, hasOther: hasOther,
                                  outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA)
                }
                let p = parseGroup(toks, pos: &pos, depth: depth + 1)
                if let err = p.error { return Parsed(error: err, hasPCDATA: hasPCDATA, hasOther: hasOther, outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA) }
                if p.nestedPCDATA || p.hasPCDATA { nestedPCDATA = true }
                if p.hasPCDATA { return Parsed(error: "#PCDATA cannot be nested in a group", hasPCDATA: hasPCDATA, hasOther: hasOther, outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA) }
                hasOther = true
                if firstAtom == nil { firstAtom = .open }
                expectAtom = false
            case .pdata:
                if !expectAtom {
                    return Parsed(error: "expected connector or ')'", hasPCDATA: hasPCDATA, hasOther: hasOther,
                                  outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA)
                }
                hasPCDATA = true
                if firstAtom == nil { firstAtom = .pdata }
                pos += 1
                expectAtom = false
            case .name:
                if !expectAtom {
                    return Parsed(error: "expected connector or ')'", hasPCDATA: hasPCDATA, hasOther: hasOther,
                                  outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA)
                }
                hasOther = true
                if firstAtom == nil { firstAtom = .name }
                pos += 1
                expectAtom = false
            case .star, .plus, .question:
                if expectAtom {
                    return Parsed(error: "operator after operator", hasPCDATA: hasPCDATA, hasOther: hasOther,
                                  outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA)
                }
                outerOp = t
                pos += 1
                expectAtom = false
            }
        }
        return Parsed(error: "unterminated content model", hasPCDATA: hasPCDATA, hasOther: hasOther,
                      outerOp: nil, firstAtom: firstAtom, allPipeConnector: true, nestedPCDATA: nestedPCDATA)
    }

    // MARK: - Name validation

    private static func isName(_ name: String) -> Bool {
        guard let first = name.first else { return false }
        if !isNameStart(first) { return false }
        return name.dropFirst().allSatisfy { isNameChar($0) }
    }

    private static func isNameStart(_ c: Character) -> Bool {
        switch c {
        case "A"..."Z", "a"..."z", "_", ":": return true
        default:
            return c.unicodeScalars.first.map { $0.value >= 0xC0 } ?? false
        }
    }

    private static func isNameChar(_ c: Character) -> Bool {
        if isNameStart(c) { return true }
        switch c {
        case "0"..."9", "-", ".": return true
        default:
            return c.unicodeScalars.first.map { $0.value >= 0xC0 } ?? false
        }
    }
}
