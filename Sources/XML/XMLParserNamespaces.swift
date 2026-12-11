// XMLParserNamespaces.swift
// swift-xml
//
// The namespace well-formedness checks and the element-start event
// construction, split out of XMLParser.swift (roadmap M9 step 5).
// These are the Namespaces-in-XML-1.0 constraints: QName structure,
// the reserved xml/xmlns prefixes and URIs, unbound prefixes, and
// duplicate declarations and expanded-name collisions.

import Foundation

extension XMLParser {
    // MARK: - Namespace well-formedness

    /// A QName is `Prefix? ':' LocalPart` or `LocalPart`; each part is an
    /// NCName (a Name with no colon). `readName` already validated the whole
    /// string as a Name, so this only checks the colon structure and that the
    /// local part starts with a NameStartChar.
    func validateQName(_ name: String, what: String) throws {
        let colonCount = name.filter { $0 == ":" }.count
        if colonCount == 0 { return } // plain LocalPart, already a valid Name
        if colonCount > 1 {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "\(what) is not a valid QName (multiple colons)")
        }
        guard let colonIdx = name.firstIndex(of: ":") else { return }
        let prefix = String(name[name.startIndex..<colonIdx])
        let local = String(name[name.index(after: colonIdx)...])
        if prefix.isEmpty {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "\(what) is not a valid QName (empty prefix)")
        }
        if local.isEmpty {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "\(what) is not a valid QName (empty local part)")
        }
        if !Productions.isNameStartChar(local.unicodeScalars.first!.value) {
            throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                  byteOffset: scanner.byteOffset,
                                  message: "\(what) is not a valid QName (local part must start with a name-start char)")
        }
    }

    /// The prefix of a (possibly unprefixed) name, or nil if unprefixed.
    func prefixOf(_ name: String) -> String? {
        guard let i = name.firstIndex(of: ":") else { return nil }
        return String(name[name.startIndex..<i])
    }

    /// The local part of a (possibly prefixed) name.
    func localPartOf(_ name: String) -> String {
        guard let i = name.firstIndex(of: ":") else { return name }
        return String(name[name.index(after: i)...])
    }

    /// Check the namespace well-formedness constraints for a start tag and
    /// push the element's namespace scope. The scope is the parent scope plus
    /// the `xmlns` / `xmlns:prefix` attributes on this element.
    @discardableResult
    func checkNamespacesAndPushScope(name: String, attributes: [XMLAttribute]) throws -> (namespaceURI: String?, localName: String?) {
        // When namespace processing does not apply (the catalog's
        // NAMESPACE='no' cases), names are plain Names — already validated as
        // Names by the scanner — and no namespace well-formedness rules are
        // enforced. Push an empty scope to keep nsStack in sync with the
        // element stack, then return.
        guard config.namespaceAware else {
            nsStack.append([:])
            return (nil, nil)
        }

        // 1. Validate the element name as a QName.
        try validateQName(name, what: "element name")

        // 2. Build the new scope from the parent scope plus this element's
        //    namespace declarations, enforcing the well-formedness rules.
        var newScope = nsStack.last ?? [:]
        var declared: Set<String> = []
        for attr in attributes {
            let an = attr.name
            if an == "xmlns" {
                // Default namespace declaration.
                if declared.contains("__default__") {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "duplicate default namespace declaration")
                }
                declared.insert("__default__")
                if attr.value == Self.xmlNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xml namespace URI may not be bound to the default namespace")
                }
                if attr.value == Self.xmlnsNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xmlns namespace URI may not be bound to the default namespace")
                }
                newScope[""] = attr.value
            } else if an.hasPrefix("xmlns:") {
                let prefix = String(an.dropFirst(6))
                // The prefix part of an xmlns: attribute must be a valid NCName.
                if prefix.isEmpty {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "xmlns: attribute has an empty prefix")
                }
                // The `xml` prefix may only be declared with its correct
                // reserved URI; any other URI is not well-formed (029).
                if prefix == "xml" && attr.value != Self.xmlNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xml prefix may only be bound to its reserved namespace URI")
                }
                if prefix == "xmlns" {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xmlns prefix is reserved and may not be declared")
                }
                if declared.contains(prefix) {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "duplicate namespace declaration for prefix \(prefix)")
                }
                declared.insert(prefix)
                if attr.value.isEmpty {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "empty namespace URI is not well-formed in XML 1.0")
                }
                // The reserved xml namespace URI may only be bound to the
                // `xml` prefix, never to another prefix (030).
                if prefix != "xml" && attr.value == Self.xmlNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xml namespace URI may only be bound to the xml prefix")
                }
                if attr.value == Self.xmlnsNamespaceURI {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "the xmlns namespace URI may not be bound to a prefix")
                }
                newScope[prefix] = attr.value
            }
        }

        // 3. Check that the element's prefix (if any) is bound. The element's
        //    own declarations are in scope for the element, so look up in the
        //    new scope (which includes them). The `xml` and `xmlns` prefixes
        //    are always bound (implicit), so they are always considered bound.
        var elementNS = ""
        if let p = prefixOf(name) {
            // NE13c: an element must not have the prefix `xmlns`.
            if p == "xmlns" {
                throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "element must not have the xmlns prefix")
            }
            if p == "xml" {
                elementNS = Self.xmlNamespaceURI
            } else {
                guard let u = newScope[p] else {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "unbound element prefix \(p)")
                }
                elementNS = u
            }
        } else if let d = newScope[""] {
            // Unprefixed element: takes the default namespace in scope.
            elementNS = d
        }

        // 4. Check that each attribute's prefix (if any) is bound, and that
        //    no two attributes share an expanded name. Per Namespaces in XML
        //    1.0, an *unprefixed* attribute is in no namespace (the empty
        //    namespace) even when a default namespace is in scope — only a
        //    prefixed attribute takes its namespace from a prefix binding.
        //    This is what separates rmt-ns10-036 (two prefixed attributes
        //    with the same expanded name, not-wf) from rmt-ns10-039/040
        //    (a prefixed and an unprefixed attribute, different expanded
        //    names, well-formed).
        var seenExpanded: Set<String> = []
        for attr in attributes {
            let an = attr.name
            if an == "xmlns" || an.hasPrefix("xmlns:") { continue }
            try validateQName(an, what: "attribute name")
            let local = localPartOf(an)
            var nsURI: String
            if let p = prefixOf(an) {
                // The `xml` and `xmlns` prefixes are always bound.
                if p == "xml" {
                    nsURI = Self.xmlNamespaceURI
                } else if p == "xmlns" {
                    nsURI = Self.xmlnsNamespaceURI
                } else if let u = newScope[p] {
                    nsURI = u
                } else {
                    throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                          byteOffset: scanner.byteOffset,
                                          message: "unbound attribute prefix \(p)")
                }
            } else {
                // Unprefixed attribute: always in no namespace.
                nsURI = ""
            }
            let expanded = nsURI + "\u{0}" + local
            if seenExpanded.contains(expanded) {
                throw XMLParserError(code: .badName, line: scanner.line, column: scanner.column,
                                      byteOffset: scanner.byteOffset,
                                      message: "duplicate attribute \(an) by expanded name")
            }
            seenExpanded.insert(expanded)
        }

        // 5. Push the new scope.
        nsStack.append(newScope)
        return (elementNS, localPartOf(name))
    }

    /// Pop the namespace scope after an element end tag.
    func popNamespaceScope() {
        if !nsStack.isEmpty { nsStack.removeLast() }
    }

    /// Build the element-start event. When namespace processing applies, the
    /// element's resolved namespace URI and local name are attached and each
    /// attribute's namespace is resolved from its prefix and the in-scope
    /// declarations; otherwise the plain `elementStart` is emitted.
    func makeElementStart(tag: (name: String, attributes: [XMLAttribute], selfClosing: Bool),
                                  ns: (namespaceURI: String?, localName: String?)) -> XMLEvent {
        // Emit the resolved event only when namespace processing applies and
        // the element actually carries namespace information (a prefix or a
        // default namespace in scope). A plain unprefixed element with no
        // namespace declarations keeps the simple `elementStart`, so the
        // common case is unchanged.
        // The element carries namespace information when its own name has a
        // prefix, a default namespace is in scope, or any (non-declaration)
        // attribute has a prefix.
        let hasPrefixedAttr = tag.attributes.contains {
            $0.name != "xmlns" && !$0.name.hasPrefix("xmlns:") && prefixOf($0.name) != nil
        }
        guard config.namespaceAware, let nsURI = ns.namespaceURI, let local = ns.localName,
              !nsURI.isEmpty || prefixOf(tag.name) != nil || hasPrefixedAttr else {
            return .elementStart(name: tag.name, attributes: tag.attributes)
        }
        // Resolve each attribute's namespace from the scope in effect for
        // this element (nsStack.last is the scope pushed for it).
        let scope = nsStack.last ?? [:]
        var resolved: [XMLAttribute] = []
        for attr in tag.attributes {
            if attr.name == "xmlns" || attr.name.hasPrefix("xmlns:") {
                // Namespace declarations carry no resolved namespace here.
                resolved.append(XMLAttribute(name: attr.name, value: attr.value,
                                             namespaceURI: nil, localName: nil))
                continue
            }
            let aNS: String
            if let p = prefixOf(attr.name) {
                if p == "xml" {
                    aNS = Self.xmlNamespaceURI
                } else if p == "xmlns" {
                    aNS = Self.xmlnsNamespaceURI
                } else {
                    aNS = scope[p] ?? ""
                }
            } else {
                // Unprefixed attribute: in no namespace.
                aNS = ""
            }
            resolved.append(XMLAttribute(name: attr.name, value: attr.value,
                                         namespaceURI: aNS, localName: localPartOf(attr.name)))
        }
        return .elementStartResolved(name: tag.name, namespaceURI: nsURI, localName: local,
                                     attributes: resolved)
    }
}
