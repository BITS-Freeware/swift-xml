// CanonicalWriter.swift
// swift-xml
//
// Canonical XML serialization (James Clark's first canonical form, per
// Tests/Conformance/xmlconf/xmltest/canonxml.html). Every well-formed XML
// document has a unique structurally equivalent canonical form; two
// structurally equivalent documents have byte-for-byte identical canonical
// output.
//
// Rules (from the grammar):
//   - Elements: `<Name Atts>content</Name>`. An element with no content is
//     `<Name></Name>` (never self-closing).
//   - Attributes: sorted lexicographically by name (Unicode bit order), each
//     rendered `Name="value"` with the value escaped.
//   - Text and attribute values escape `&`, `<`, `>` as `&amp;`, `&lt;`,
//     `&gt;`; `"` as `&quot;` only inside attribute values. Tab, LF and CR
//     are escaped as `&#9;`, `&#10;`, `&#13;`.
//   - CDATA sections are merged into text and escaped like text.
//   - Comments and PIs are preserved verbatim (their content is not escaped).
//   - The document is encoded in UTF-8 (the caller encodes the String).
//   - Ignorable white space is significant: it is treated as data. The parser
//     must therefore be run with whitespace preserved for canonical output.

/// Serializes an event stream to canonical XML.
public struct CanonicalWriter {
    /// Whether to escape `"` as `&quot;` (true for attribute values).
    private let escapeQuotes: Bool

    private init(escapeQuotes: Bool) {
        self.escapeQuotes = escapeQuotes
    }

    /// Serialize a sequence of events to canonical XML.
    ///
    /// The stream must begin with `documentStart` (or the first element) and
    /// may include `doctypeStart`/`doctypeEnd`, comments, PIs and text. The
    /// DOCTYPE and the XML declaration are not part of canonical output and
    /// are skipped.
    public static func serialize(_ events: [XMLEvent]) -> String {
        serialize(events, notations: [:], rootName: nil)
    }

    /// Serialize a sequence of events to the suite's second canonical form
    /// (sun/cxml.html): when the DTD declares notations, a DOCTYPE listing
    /// them comes first — `<!DOCTYPE name [` then one declaration per
    /// notation in lexicographic order (`<!NOTATION Name SYSTEM 'id'>` or
    /// `<!NOTATION Name PUBLIC 'pubid' 'sysid'>`, literals single-quoted),
    /// then `]>` and a newline, then the first-form body. A DTD with no
    /// notations gets no DOCTYPE (ibm32v03).
    public static func serialize(_ events: [XMLEvent],
                                 notations: [String: NotationDecl],
                                 rootName: String?,
                                 prologPIs: [(target: String, text: String)] = []) -> String {
        var out = ""
        // Internal-subset PIs come first (ibm28v02: `<?sound ...?>` sits
        // inside the internal subset and is emitted before the DOCTYPE).
        for pi in prologPIs {
            out += "<?" + pi.target + " " + pi.text + "?>"
        }
        if !notations.isEmpty, let rootName {
            out += "<!DOCTYPE " + rootName + " [\n"
            for name in notations.keys.sorted() {
                guard let d = notations[name] else { continue }
                out += "<!NOTATION " + name
                if let pub = d.publicId, let sys = d.systemId {
                    out += " PUBLIC '" + normalizePubid(pub) + "' '" + sys + "'"
                } else if let pub = d.publicId {
                    out += " PUBLIC '" + normalizePubid(pub) + "'"
                } else if let sys = d.systemId {
                    out += " SYSTEM '" + sys + "'"
                }
                out += ">\n"
            }
            out += "]>\n"
        }
        out += serializeBody(events)
        return out
    }

    /// Normalize a public identifier for output (§4.2.2): each run of
    /// whitespace becomes a single space, and leading/trailing whitespace
    /// is stripped. A public ID spanning source lines collapses to one line
    /// (notation01).
    static func normalizePubid(_ raw: String) -> String {
        var out = ""
        var inSpace = false
        for scalar in raw.unicodeScalars {
            if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" {
                inSpace = true
                continue
            }
            if inSpace, !out.isEmpty { out.append(" ") }
            inSpace = false
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    /// The first-form body: the document element and its PIs, with
    /// comments and the DOCTYPE dropped.
    static func serializeBody(_ events: [XMLEvent]) -> String {
        var out = ""
        for event in events {
            switch event {
            case .documentStart, .documentEnd, .doctypeStart, .doctypeEnd:
                continue
            case .comment:
                // Comments are not part of the canonical grammar
                // (CanonXML ::= Pi* element Pi*): they are dropped.
                continue
            case .elementStart(let name, let attributes):
                out += startTag(name: name, attributes: attributes)
            case .elementStartResolved(let name, _, _, let attributes):
                // Canonical output uses the name as written.
                out += startTag(name: name, attributes: attributes)
            case .elementEnd(let name):
                out += "</" + name + ">"
            case .text(let text):
                out += escape(text, inAttribute: false)
            case .cdata(let content):
                // CDATA contents are text; escape them like text.
                out += escape(content, inAttribute: false)
            case .processingInstruction(let target, let text):
                // PIs are kept, including those before the document element
                // and after the root (CanonXML ::= Pi* element Pi*). The
                // space between target and data is always present, even when
                // the data is empty (`<?MyInstruct ?>`, ibm16v01).
                out += "<?" + target + " " + text + "?>"
            case .entityRef, .charRef:
                // A character reference is resolved to its scalar and escaped
                // like text (tab, LF and CR become &#9;, &#10;, &#13;).
                if case .charRef(let v) = event, let scalar = Unicode.Scalar(v) {
                    out += escape(String(Character(scalar)), inAttribute: false)
                }
                continue
            }
        }
        return out
    }

    /// Render a start tag.
    private static func startTag(name: String, attributes: [XMLAttribute]) -> String {
        var out = "<" + name
        // Attributes are in lexicographical order (Unicode bit order).
        for attr in attributes.sorted(by: { $0.name < $1.name }) {
            out += " " + attr.name + "=\"" + escape(attr.value, inAttribute: true) + "\""
        }
        out += ">"
        return out
    }

    /// Escape a string for use as text or an attribute value.
    static func escape(_ s: String, inAttribute: Bool) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\t": out += "&#9;"
            case "\n": out += "&#10;"
            case "\r": out += "&#13;"
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}