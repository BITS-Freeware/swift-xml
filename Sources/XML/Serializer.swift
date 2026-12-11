// Serializer.swift
// swift-xml
//
// A serializer for the document tree with options for indentation, the XML
// declaration, empty-element style, and canonical XML 1.0 output
// (roadmap M5). Canonical output delegates to `CanonicalWriter`; the other
// options control a pretty, declaration-bearing serialization.

import Foundation

/// Options for the tree serializer.
public struct SerializeOptions {
    /// Whether to emit the XML declaration. Default `false`.
    public var xmlDeclaration: Bool
    /// The indent string, or `nil` for no indentation (compact output).
    /// Default `nil`.
    public var indent: String?
    /// Whether an empty element is `<a/>` (true) or `<a></a>` (false).
    /// Default `true`.
    public var selfCloseEmpty: Bool
    /// Whether to emit canonical XML 1.0 (James Clark's first form) instead
    /// of the option-bearing serialization. Default `false`.
    public var canonical: Bool

    public init(xmlDeclaration: Bool = false,
                indent: String? = nil,
                selfCloseEmpty: Bool = true,
                canonical: Bool = false) {
        self.xmlDeclaration = xmlDeclaration
        self.indent = indent
        self.selfCloseEmpty = selfCloseEmpty
        self.canonical = canonical
    }
}

/// Serializes a document tree to XML.
public struct Serializer {
    /// Serialize a document with the given options.
    public static func serialize(_ document: Document, options: SerializeOptions = SerializeOptions()) -> String {
        if options.canonical {
            // Canonical output: the document element and its PIs, no
            // declaration, no indentation, attributes sorted by name.
            var events: [XMLEvent] = []
            for node in document.prolog {
                events.append(contentsOf: canonicalEvents(for: node))
            }
            events.append(contentsOf: canonicalEvents(for: document.root))
            return CanonicalWriter.serialize(events)
        }
        var out = ""
        if options.xmlDeclaration {
            out += "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        }
        for node in document.prolog {
            out += render(node, depth: 0, options: options)
        }
        out += render(document.root, depth: 0, options: options)
        return out
    }

    /// Convert a tree node to the events `CanonicalWriter` expects.
    private static func canonicalEvents(for node: TreeNode) -> [XMLEvent] {
        switch node {
        case .element(let name, let attributes, let children):
            var events: [XMLEvent] = [.elementStart(name: name, attributes: attributes)]
            for child in children {
                events.append(contentsOf: canonicalEvents(for: child))
            }
            events.append(.elementEnd(name: name))
            return events
        case .text(let text):
            return [.text(text)]
        case .comment(let content):
            return [.comment(content)]
        case .processingInstruction(let target, let text):
            return [.processingInstruction(target: target, text: text)]
        }
    }

    /// Render one node with indentation.
    private static func render(_ node: TreeNode, depth: Int, options: SerializeOptions) -> String {
        let pad = options.indent.map { String(repeating: $0, count: depth) } ?? ""
        let nl = options.indent != nil ? "\n" : ""
        switch node {
        case .element(let name, let attributes, let children):
            var out = pad + "<" + name
            for attr in attributes {
                out += " " + attr.name + "=\"" + escapeAttr(attr.value) + "\""
            }
            if children.isEmpty {
                if options.selfCloseEmpty {
                    return out + "/>" + nl
                }
                return out + "></" + name + ">" + nl
            }
            out += ">" + nl
            for child in children {
                out += render(child, depth: depth + 1, options: options)
            }
            out += pad + "</" + name + ">" + nl
            return out
        case .text(let text):
            return pad + escapeText(text) + nl
        case .comment(let content):
            return pad + "<!--" + content + "-->" + nl
        case .processingInstruction(let target, let text):
            if text.isEmpty {
                return pad + "<?" + target + "?>" + nl
            }
            return pad + "<?" + target + " " + text + "?>" + nl
        }
    }

    /// Escape text content.
    static func escapeText(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /// Escape an attribute value.
    static func escapeAttr(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}