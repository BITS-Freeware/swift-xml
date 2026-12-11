// A minimal, dependency-free XML reader used to load the vendored conformance
// catalog (Tests/Conformance/xmlconf). It is NOT the library's public parser —
// that is built up milestone by milestone. This reader handles the subset of
// XML the catalog uses: elements, attributes, comments, processing
// instructions, declarations (DOCTYPE/ENTITY), and text. It does not resolve
// external entities (the catalog loader does that itself) and does not
// validate well-formedness beyond what is needed to read the catalog.

import Foundation
import XML

/// A single XML node, as read by `MiniXML`.
public struct MiniNode {
    /// The element name, or `nil` for a text node.
    public let name: String?
    /// Attribute name/value pairs, in document order.
    public let attributes: [(String, String)]
    /// Child nodes (elements and text).
    public let children: [MiniNode]
    /// The text content of a text node; `nil` for element nodes.
    public let textValue: String?

    public var isText: Bool { name == nil }

    /// The value of the attribute with `name`, if present.
    public func attr(_ name: String) -> String? {
        for (k, v) in attributes where k == name { return v }
        return nil
    }

    /// Direct child elements whose name equals `name`.
    public func children(named name: String) -> [MiniNode] {
        children.filter { $0.name == name }
    }

    /// The first direct child element named `name`, if any.
    public func child(named name: String) -> MiniNode? {
        children.first { $0.name == name }
    }

    /// The trimmed text content of this node (concatenating descendant text).
    public var text: String {
        var out = ""
        for c in children {
            if let t = c.textValue { out += t } else { out += c.text }
        }
        return out
    }
}

/// A tiny pull-style XML reader for the conformance catalog.
public struct MiniXML {
    private let bytes: [UInt8]
    private var pos = 0

    /// Parse `text` into a single root node. Throws on malformed input.
    public static func parse(_ text: String) throws -> MiniNode {
        var reader = MiniXML(bytes: Array(text.utf8))
        reader.skipProlog()
        guard let root = try reader.parseElement() else {
            throw MiniXMLError.noRootElement
        }
        return root
    }

    /// Parse `text` into all top-level elements. Some catalog profile files
    /// (e.g. the Sun tests) are a flat sequence of `TEST` elements with no
    /// single wrapping root; this returns each of them.
    public static func parseAll(_ text: String) throws -> [MiniNode] {
        var reader = MiniXML(bytes: Array(text.utf8))
        reader.skipProlog()
        var out: [MiniNode] = []
        while !reader.isEOF() {
            reader.skipWS()
            guard let b = reader.peek() else { break }
            if b == 0x3C {
                if reader.starts(with: "<!--") { reader.skipComment(); continue }
                if reader.starts(with: "<?") { reader.skipPI(); continue }
                if reader.starts(with: "<!") { reader.skipDecl(); continue }
                if reader.starts(with: "</") { break } // stray close tag
                if let el = try reader.parseElement() { out.append(el) }
            } else {
                break // text before the first element; stop
            }
        }
        return out
    }

    public init(bytes: [UInt8]) { self.bytes = bytes }

    public enum MiniXMLError: Error, Equatable {
        case noRootElement
        case unexpectedEOF
        case badName
    }

    // MARK: - Low-level scanning

    private func isEOF() -> Bool { pos >= bytes.count }

    private func peek() -> UInt8? { isEOF() ? nil : bytes[pos] }

    /// Skip whitespace.
    private mutating func skipWS() {
        while let b = peek(), b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { pos += 1 }
    }

    /// Skip a `<!-- ... -->` comment.
    private mutating func skipComment() {
        pos += 4
        while !isEOF() {
            if bytes[pos] == 0x2D, pos + 2 < bytes.count, bytes[pos + 1] == 0x2D, bytes[pos + 2] == 0x3E {
                pos += 3
                return
            }
            pos += 1
        }
    }

    /// Skip a `<? ... ?>` processing instruction.
    private mutating func skipPI() {
        pos += 2
        while !isEOF() {
            if bytes[pos] == 0x3F, pos + 1 < bytes.count, bytes[pos + 1] == 0x3E {
                pos += 2
                return
            }
            pos += 1
        }
    }

    /// Skip a `<! ... >` declaration (DOCTYPE, ENTITY, etc.).
    private mutating func skipDecl() {
        pos += 2
        var depth = 1
        while !isEOF() && depth > 0 {
            let b = bytes[pos]
            if b == 0x3C { depth += 1 }
            else if b == 0x3E { depth -= 1 }
            pos += 1
        }
    }

    /// Skip anything before the root element: BOM, XML declaration, comments,
    /// PIs, and the DOCTYPE declaration (including its internal subset).
    private mutating func skipProlog() {
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { pos = 3 }
        while !isEOF() {
            skipWS()
            guard let b = peek() else { return }
            if b != 0x3C { return }
            if starts(with: "<!--") { skipComment(); continue }
            if starts(with: "<?") { skipPI(); continue }
            if starts(with: "<!") { skipDecl(); continue }
            return // '<' that is an element start
        }
    }

    private func starts(with s: String) -> Bool {
        let sb = Array(s.utf8)
        guard pos + sb.count <= bytes.count else { return false }
        for i in 0..<sb.count where bytes[pos + i] != sb[i] { return false }
        return true
    }

    // MARK: - Element parsing

    /// Parse an element starting at `<`. Returns `nil` at EOF.
    private mutating func parseElement() throws -> MiniNode? {
        skipWS()
        guard let b = peek(), b == 0x3C else { return nil }
        pos += 1
        let name = try parseName()
        var attrs: [(String, String)] = []
        var selfClosing = false
        while true {
            skipWS()
            guard let c = peek() else { throw MiniXMLError.unexpectedEOF }
            if c == 0x2F {
                pos += 1
                selfClosing = true
                break
            }
            if c == 0x3E {
                pos += 1
                break
            }
            let an = try parseName()
            skipWS()
            guard let eq = peek(), eq == 0x3D else { throw MiniXMLError.badName }
            pos += 1
            skipWS()
            let av = try parseAttrValue()
            attrs.append((an, av))
        }
        if selfClosing { return MiniNode(name: name, attributes: attrs, children: [], textValue: nil) }
        var children: [MiniNode] = []
        while true {
            if isEOF() { throw MiniXMLError.unexpectedEOF }
            if starts(with: "<!--") { skipComment(); continue }
            if starts(with: "<?") { skipPI(); continue }
            if starts(with: "<!") { skipDecl(); continue }
            if starts(with: "</") {
                pos += 2
                _ = try parseName()
                skipWS()
                guard let c = peek(), c == 0x3E else { throw MiniXMLError.unexpectedEOF }
                pos += 1
                break
            }
            if starts(with: "<") {
                if let child = try parseElement() { children.append(child) }
                continue
            }
            let text = readText()
            if !text.isEmpty {
                children.append(MiniNode(name: nil, attributes: [], children: [], textValue: text))
            }
        }
        return MiniNode(name: name, attributes: attrs, children: children, textValue: nil)
    }

    private mutating func parseName() throws -> String {
        var s = ""
        while let b = peek(), isNameChar(b) {
            s.unicodeScalars.append(UnicodeScalar(b))
            pos += 1
        }
        if s.isEmpty { throw MiniXMLError.badName }
        return s
    }

    private func isNameChar(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39)
            || b == 0x2D || b == 0x5F || b == 0x3A || b == 0x2E
    }

    private mutating func parseAttrValue() throws -> String {
        guard let q = peek() else { throw MiniXMLError.unexpectedEOF }
        let quote = q
        pos += 1
        var s = ""
        while let b = peek() {
            if b == quote { pos += 1; break }
            s.unicodeScalars.append(UnicodeScalar(b))
            pos += 1
        }
        return s
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    private mutating func readText() -> String {
        var s = ""
        while let b = peek(), b != 0x3C {
            s.unicodeScalars.append(UnicodeScalar(b))
            pos += 1
        }
        return s
    }
}
