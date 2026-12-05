// swift-xml: the character productions of XML 1.0 (Fifth Edition).
//
// These are pure functions over a single Unicode scalar value (a `UInt32`
// code point). They implement the productions exactly as the specification
// defines them:
//
//   Char          ::=  #x9 | #xA | #xD | [#x20-#xD7FF]
//                     | [#xE000-#xFFFD] | [#x10000-#x10FFFF]
//   NameStartChar ::=  ":" | [A-Z] | "_" | [a-z]
//                     | [#xC0-#xD6] | [#xD8-#xF6] | [#xF8-#x2FF]
//                     | [#x370-#x37D] | [#x37F-#x1FFF]
//                     | [#x200C-#x200D] | [#x2070-#x218F]
//                     | [#x2C00-#x2FEF] | [#x3001-#xD7FF]
//                     | [#xF900-#xFDFF] | [#x10000-#xEFFFF]
//   NameChar       ::=  NameStartChar | "-" | "." | [0-9] | #xB7
//                     | [#x0300-#x036F] | [#x203F-#x2040]
//   Name           ::=  NameStartChar (NameChar)*

/// The character productions of XML 1.0.
public enum Productions {
    /// `Char` — the set of characters that may appear in a document.
    ///
    /// Excludes the non-characters `#xFFFE` and `#xFFFF` and the unassigned
    /// `#x0`–`#x8` (except tab, LF and CR).
    public static func isChar(_ c: UInt32) -> Bool {
        switch c {
        case 0x9, 0xA, 0xD:
            return true
        case 0x20...0xD7FF:
            return true
        case 0xE000...0xFFFD:
            return true
        case 0x10000...0x10FFFF:
            return true
        default:
            return false
        }
    }

    /// `NameStartChar` — the first character of a `Name`.
    public static func isNameStartChar(_ c: UInt32) -> Bool {
        switch c {
        case 0x3A: // ':'
            return true
        case 0x41...0x5A: // A-Z
            return true
        case 0x5F: // _
            return true
        case 0x61...0x7A: // a-z
            return true
        case 0xC0...0xD6:
            return true
        case 0xD8...0xF6:
            return true
        case 0xF8...0x2FF:
            return true
        case 0x370...0x37D:
            return true
        case 0x37F...0x1FFF:
            return true
        case 0x200C...0x200D:
            return true
        case 0x2070...0x218F:
            return true
        case 0x2C00...0x2FEF:
            return true
        case 0x3001...0xD7FF:
            return true
        case 0xF900...0xFDCF:
            return true
        case 0xFDF0...0xFFFD:
            return true
        case 0x10000...0xEFFFF:
            return true
        default:
            return false
        }
    }

    /// `NameChar` — the characters that may follow the first character of a
    /// `Name`.
    public static func isNameChar(_ c: UInt32) -> Bool {
        if isNameStartChar(c) { return true }
        switch c {
        case 0x2D: // -
            return true
        case 0x2E: // .
            return true
        case 0x30...0x39: // 0-9
            return true
        case 0xB7:
            return true
        case 0x0300...0x036F:
            return true
        case 0x203F...0x2040:
            return true
        default:
            return false
        }
    }

    /// `Name` — `NameStartChar (NameChar)*`.
    public static func isName(_ s: String) -> Bool {
        var it = s.unicodeScalars.makeIterator()
        guard let first = it.next() else { return false }
        guard isNameStartChar(first.value) else { return false }
        while let c = it.next() {
            if !isNameChar(c.value) { return false }
        }
        return true
    }
}
