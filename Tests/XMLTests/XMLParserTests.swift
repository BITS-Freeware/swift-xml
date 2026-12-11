// XMLParserTests.swift
// Unit tests for the pull parser: elements, attributes and well-formedness.

import Testing
@testable import XML
import XMLConformanceKit

/// Parse a UTF-8 string into a parser.
private func parser(_ s: String) throws -> XMLParser {
    try XMLParser(bytes: Array(s.utf8))
}

/// Collect every event from a document.
private func events(_ s: String) throws -> [XMLEvent] {
    let p = try parser(s)
    var out: [XMLEvent] = []
    while let e = try p.next() { out.append(e) }
    return out
}

/// Parse and return the thrown error's code, or nil on success.
private func errorCode(_ s: String) -> XMLParserError.Code? {
    do { _ = try events(s); return nil }
    catch let e as XMLParserError { return e.code }
    catch { return nil }
}

@Suite("XMLParser: elements and attributes")
struct ParserElementTests {
    @Test func simpleElement() throws {
        let ev = try events("<a/>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .elementEnd(name: "a"),
        ])
    }

    @Test func elementWithText() throws {
        let ev = try events("<a>hi</a>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .text("hi"),
            .elementEnd(name: "a"),
        ])
    }

    @Test func attributesArePreservedInOrder() throws {
        let ev = try events("<a x=\"1\" y=\"2\"/>")
        guard case .elementStart(_, let attrs)? = ev.first else {
            Issue.record("expected elementStart first")
            return
        }
        #expect(attrs == [
            XMLAttribute(name: "x", value: "1"),
            XMLAttribute(name: "y", value: "2"),
        ])
    }

    @Test func nestedElements() throws {
        let ev = try events("<a><b>z</b></a>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .elementStart(name: "b", attributes: []),
            .text("z"),
            .elementEnd(name: "b"),
            .elementEnd(name: "a"),
        ])
    }

    @Test func selfClosingChild() throws {
        let ev = try events("<a><b/><c/></a>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .elementStart(name: "b", attributes: []),
            .elementEnd(name: "b"),
            .elementStart(name: "c", attributes: []),
            .elementEnd(name: "c"),
            .elementEnd(name: "a"),
        ])
    }

    @Test func selfClosingRoot() throws {
        let ev = try events("<a/>")
        #expect(ev.count == 2)
        #expect(ev.last == .elementEnd(name: "a"))
    }

    @Test func attributeValueNewlineBecomesSpace() throws {
        let ev = try events("<a x=\"l1\nl2\"/>")
        guard case .elementStart(_, let attrs)? = ev.first else {
            Issue.record("expected elementStart first")
            return
        }
        #expect(attrs[0].value == "l1 l2")
    }

    @Test func textPreservesNewlines() throws {
        let ev = try events("<a>l1\nl2</a>")
        #expect(ev.contains(.text("l1\nl2")))
    }

    @Test func emptyTextIsNotEmitted() throws {
        let ev = try events("<a></a>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .elementEnd(name: "a"),
        ])
    }
}

@Suite("XMLParser: comments and PIs")
struct ParserCommentPItests {
    @Test func commentInProlog() throws {
        let ev = try events("<!-- c --><a/>")
        #expect(ev == [
            .comment(" c "),
            .elementStart(name: "a", attributes: []),
            .elementEnd(name: "a"),
        ])
    }

    @Test func commentInBody() throws {
        let ev = try events("<a><!-- c --></a>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .comment(" c "),
            .elementEnd(name: "a"),
        ])
    }

    @Test func piInProlog() {
        let ev = try! events("<?xml-stylesheet href=\"x\"?><a/>")
        #expect(ev.first == .processingInstruction(target: "xml-stylesheet", text: "href=\"x\""))
    }

    @Test func piInBody() throws {
        let ev = try events("<a><?target data?></a>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .processingInstruction(target: "target", text: "data"),
            .elementEnd(name: "a"),
        ])
    }

    @Test func piTargetWithColonRejectedWhenNamespaceAware() throws {
        // The PI-target colon rule is a namespace well-formedness rule; it
        // applies when namespace processing does (the default).
        #expect(throws: XMLParserError.self) { try events("<?a:b data?><a/>") }
    }

    @Test func piTargetWithColonAllowedWhenNotNamespaceAware() throws {
        // When namespace processing does not apply, a colon is a legal
        // NameChar and the PI target is a plain Name.
        var config = XMLParserConfig()
        config.namespaceAware = false
        let p = try XMLParser(bytes: Array("<?a:b data?><a/>".utf8), config: config)
        var count = 0
        while try p.next() != nil { count += 1 }
        #expect(count == 3) // PI, elementStart, elementEnd
    }

    @Test func questionMarkInTextIsAllowed() throws {
        // A bare '?' in text content is legal; only "<?" starts a PI.
        let ev = try events("<a>why? ok</a>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .text("why? ok"),
            .elementEnd(name: "a"),
        ])
    }

    @Test func cdataInBody() throws {
        let ev = try events("<a><![CDATA[x < y]]></a>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .cdata("x < y"),
            .elementEnd(name: "a"),
        ])
    }

    @Test func commentAfterRootIsAllowed() throws {
        let ev = try events("<a/> <!-- tail -->")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .elementEnd(name: "a"),
        ])
    }
}

@Suite("XMLParser: well-formedness")
struct ParserWellFormednessTests {
    @Test func mismatchedEndTag() {
        #expect(errorCode("<a></b>") == .unexpectedConstruct)
    }

    @Test func missingEndTag() {
        #expect(errorCode("<a>") == .unexpectedEOF)
    }

    @Test func contentAfterRoot() {
        #expect(errorCode("<a/><b/>") == .unexpectedConstruct)
    }

    @Test func textAfterRoot() {
        #expect(errorCode("<a/>x") == .unexpectedConstruct)
    }

    @Test func doctypeIsSupported() {
        #expect(errorCode("<!DOCTYPE a><a/>") == nil)
    }

    @Test func nestingDepthLimit() {
        let deep = "<a>".repeating(2) + "</a>".repeating(2)
        let p = try! XMLParser(bytes: Array(deep.utf8), config: XMLParserConfig(maxNestingDepth: 1))
        _ = try? p.next() // <a>
        #expect((try? p.next()) == nil) // second <a> exceeds depth
    }

    @Test func attributeLimit() {
        let many = (0..<10).map { "a\($0)=\"v\"" }.joined(separator: " ")
        let doc = "<a \(many)/>"
        do {
            let p = try XMLParser(bytes: Array(doc.utf8), config: XMLParserConfig(maxAttributes: 5))
            _ = try p.next()
            Issue.record("expected limitExceeded")
        } catch let e as XMLParserError {
            #expect(e.code == .limitExceeded)
        } catch {
            Issue.record("wrong error type")
        }
    }

    @Test func billionLaughsFailsWithinLimits() {
        // A billion-laughs document must fail within the entity-expansion
        // limit, not hang (M3 "Done when").
        var ents = ""
        for i in 1...10 {
            if i == 1 {
                ents += "<!ENTITY e\(i) \"aaaaaaaaaa\">\n"
            } else {
                var refs = ""
                for _ in 1...10 { refs += "&e\(i-1);" }
                ents += "<!ENTITY e\(i) \"\(refs)\">\n"
            }
        }
        let xml = "<?xml version=\"1.0\"?>\n<!DOCTYPE r [\n\(ents)]>\n<r>&e10;</r>"
        do {
            let p = try XMLParser(bytes: Array(xml.utf8), config: XMLParserConfig(maxEntityExpansions: 1000))
            while try p.next() != nil {}
            Issue.record("expected limitExceeded")
        } catch let e as XMLParserError {
            #expect(e.code == .limitExceeded)
        } catch {
            Issue.record("wrong error type")
        }
    }

    @Test func quadraticBlowUpFailsWithinLimits() {
        // One large entity referenced many times: the replacement text is
        // expanded once per reference, so the total work grows quadratically.
        // The expansion limit must stop it within bounds (M3 step 8).
        let big = String(repeating: "x", count: 1000)
        let xml = "<?xml version=\"1.0\"?>\n<!DOCTYPE r [\n<!ENTITY big \"\(big)\">\n]>\n<r>" +
            String(repeating: "&big;", count: 2000) + "</r>"
        do {
            let p = try XMLParser(bytes: Array(xml.utf8), config: XMLParserConfig(maxEntityExpansions: 500))
            while try p.next() != nil {}
            Issue.record("expected limitExceeded")
        } catch let e as XMLParserError {
            #expect(e.code == .limitExceeded)
        } catch {
            Issue.record("wrong error type")
        }
    }

    @Test func badNameStart() {
        #expect(errorCode("<1a/>") == .badNameStart)
    }

    @Test func duplicateAttribute() {
        #expect(errorCode("<a x=\"1\" x=\"2\"/>") == .badName)
    }

    @Test func emptyDocument() {
        #expect(errorCode("") == .unexpectedEOF)
    }

    @Test func whitespaceOnlyDocument() {
        #expect(errorCode("   ") == .unexpectedEOF)
    }

    @Test func illegalControlCharInText() {
        // U+0008 is not a legal XML character (Char production).
        #expect(errorCode("<a>\u{0008}</a>") == .badChar)
    }

    @Test func formFeedInTextIsIllegal() {
        // U+000C (form feed) is not a legal XML character.
        #expect(errorCode("<a>\u{000C}</a>") == .badChar)
    }

    @Test func ffffInTextIsIllegal() {
        // U+FFFF is a non-character, illegal anywhere.
        #expect(errorCode("<a>\u{FFFF}</a>") == .badChar)
    }

    @Test func illegalControlCharInAttributeValue() {
        #expect(errorCode("<a x=\"\u{0008}\"/>") == .badChar)
    }

    @Test func literalCloseCDATAInText() {
        // A literal ']]>' sequence is not well-formed in text.
        #expect(errorCode("<a>x]]>y</a>") == .unexpectedConstruct)
    }

    @Test func doubleCloseBracketInTextIsFine() {
        // A ']]' that is not followed by '>' is legal in text.
        let ev = try! events("<a>x]]y</a>")
        #expect(ev.contains(.text("x]]y")))
    }

    @Test func illegalControlCharInCDATA() {
        // A NUL byte is not a Char, so it is illegal inside a CDATA section.
        let bytes: [UInt8] = Array("<a><![CDATA[".utf8) + [0x00] + Array("]]></a>".utf8)
        do {
            let p = try XMLParser(bytes: bytes)
            while let _ = try p.next() {}
            #expect(false)
        }
        catch let e as XMLParserError { #expect(e.code == .badChar) }
        catch { #expect(false) }
    }

    @Test func trailingPIAfterRootIsAllowed() throws {
        // A PI after the root element is well-formed and is emitted as an
        // event (the suite's canonical form keeps trailing PIs).
        let ev = try events("<a/> <?pi data?>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .elementEnd(name: "a"),
            .processingInstruction(target: "pi", text: "data"),
        ])
    }

    @Test func trailingXMLDeclAfterRootIsNotWellFormed() {
        // A second XML declaration (target 'xml') after the root is not
        // well-formed.
        #expect(errorCode("<a/> <?xml version=\"1.0\"?>") == .badPI)
    }

    @Test func whitespaceRequiredBetweenAttributes() {
        // The Att production requires S+ between attributes; a name-start
        // char directly after an attribute value is not well-formed.
        #expect(errorCode("<a x=\"1\"y=\"2\"/>") == .unexpectedConstruct)
        #expect(errorCode("<a x=\"1\"y=\"2\">z</a>") == .unexpectedConstruct)
    }

    @Test func whitespaceBetweenAttributesIsFine() throws {
        // Whitespace between attributes is legal.
        let ev = try events("<a x=\"1\" y=\"2\"/>")
        #expect(ev.count == 2)
    }
}

@Suite("XMLParser: XML declaration")
struct ParserXMLDeclTests {
    @Test func declarationIsSkipped() throws {
        let ev = try events("<?xml version=\"1.0\"?><a/>")
        #expect(ev == [
            .elementStart(name: "a", attributes: []),
            .elementEnd(name: "a"),
        ])
    }

    @Test func declarationWithEncoding() throws {
        let ev = try events("<?xml version=\"1.0\" encoding=\"UTF-8\"?><a/>")
        #expect(ev.count == 2)
    }
}

@Suite("XMLParser: namespace resolution")
struct ParserNSResolutionTests {
    // M4: prefixed names and attributes resolve to (namespace URI, local
    // name); an unprefixed name in a default namespace takes that namespace;
    // an unprefixed attribute is always in no namespace.

    /// The first event of `s`, parsed with namespace processing on.
    private func first(_ s: String) throws -> XMLEvent {
        let ev = try events(s)
        guard let first = ev.first else { Issue.record("no events"); throw ConformanceError.badCatalog }
        return first
    }

    @Test func prefixedElementResolvesToNamespaceAndLocalName() throws {
        let ev = try first("<h:table xmlns:h=\"http://www.w3.org/TR/html4/\"></h:table>")
        guard case .elementStartResolved(_, let ns, let local, _) = ev else {
            Issue.record("expected elementStartResolved, got \(ev)")
            return
        }
        #expect(ns == "http://www.w3.org/TR/html4/")
        #expect(local == "table")
    }

    @Test func unprefixedElementTakesDefaultNamespace() throws {
        let ev = try first("<table xmlns=\"http://example.org/ns\"></table>")
        guard case .elementStartResolved(_, let ns, let local, _) = ev else {
            Issue.record("expected elementStartResolved, got \(ev)")
            return
        }
        #expect(ns == "http://example.org/ns")
        #expect(local == "table")
    }

    @Test func plainElementStaysUnresolved() throws {
        // No namespace declarations: the simple elementStart is emitted.
        let ev = try first("<a/>")
        guard case .elementStart(let name, _) = ev else {
            Issue.record("expected elementStart, got \(ev)")
            return
        }
        #expect(name == "a")
    }

    @Test func prefixedAttributeResolvesToNamespaceAndLocalName() throws {
        let ev = try first("<t xmlns:p=\"http://example.org/p\" p:a=\"1\"></t>")
        guard case .elementStartResolved(_, _, _, let attrs) = ev else {
            Issue.record("expected elementStartResolved, got \(ev)")
            return
        }
        guard let a = attrs.first(where: { $0.name == "p:a" }) else {
            Issue.record("no p:a attribute")
            return
        }
        #expect(a.namespaceURI == "http://example.org/p")
        #expect(a.localName == "a")
    }

    @Test func unprefixedAttributeIsInNoNamespace() throws {
        // Even with a default namespace in scope, an unprefixed attribute is
        // in no namespace (Namespaces in XML 1.0).
        let ev = try first("<t xmlns=\"http://example.org/ns\" a=\"1\"></t>")
        guard case .elementStartResolved(_, _, _, let attrs) = ev else {
            Issue.record("expected elementStartResolved, got \(ev)")
            return
        }
        guard let a = attrs.first(where: { $0.name == "a" }) else {
            Issue.record("no a attribute")
            return
        }
        #expect(a.namespaceURI == "")
        #expect(a.localName == "a")
    }

    @Test func xmlPrefixResolvesToReservedNamespace() throws {
        let ev = try first("<t xml:lang=\"en\"></t>")
        guard case .elementStartResolved(_, _, _, let attrs) = ev else {
            Issue.record("expected elementStartResolved, got \(ev)")
            return
        }
        guard let a = attrs.first(where: { $0.name == "xml:lang" }) else {
            Issue.record("no xml:lang attribute")
            return
        }
        #expect(a.namespaceURI == "http://www.w3.org/XML/1998/namespace")
        #expect(a.localName == "lang")
    }
}

@Suite("XMLParser: namespace well-formedness boundary")
struct ParserNS10BoundaryTests {
    // The conformance suite marks these documents `invalid` (well-formed), so
    // a non-validating processor must parse them. These pin the line between
    // namespace *well-formedness* (rejected) and namespace *processing*
    // (parsed) that the suite draws.

    // rmt-ns10-021: empty default namespace URI is legal (unbinding).
    @Test func emptyDefaultNamespaceURIIsWellFormed() throws {
        let ev = try events("<foo xmlns=\"http://example.org/ns\"><foo xmlns=\"\"/></foo>")
        #expect(ev.count == 4)
    }

    // rmt-ns10-028: declaring the xml prefix with its correct reserved URI.
    @Test func xmlPrefixDeclaredWithCorrectURIIsWellFormed() throws {
        let ev = try events("<foo xmlns:xml=\"http://www.w3.org/XML/1998/namespace\"/>")
        #expect(ev.count == 2)
    }

    // rmt-ns10-039: two attributes with the same local name but different
    // prefixes (hence different expanded names) is well-formed.
    @Test func sameLocalNameDifferentPrefixesIsWellFormed() throws {
        let ev = try events(
            "<foo xmlns:a=\"http://example.org/~wilbur\" "
            + "xmlns:b=\"http://example.org/~kipper\" "
            + "xmlns=\"http://example.org/~wilbur\">"
            + "<b:bar a:attr=\"1\" attr=\"2\"/></foo>")
        #expect(ev.count == 4)
    }

    // rmt-ns10-040: same as 039 with the element in the default namespace.
    @Test func sameLocalNameDifferentPrefixesDefaultNSIsWellFormed() throws {
        let ev = try events(
            "<foo xmlns:a=\"http://example.org/~wilbur\" "
            + "xmlns=\"http://example.org/~wilbur\">"
            + "<bar a:attr=\"1\" attr=\"2\"/></foo>")
        #expect(ev.count == 4)
    }

    // rmt-ns10-029: declaring the xml prefix with a non-reserved URI is not
    // well-formed.
    @Test func xmlPrefixDeclaredWithWrongURIIsNotWellFormed() {
        #expect(errorCode("<foo xmlns:xml=\"http://example.org/namespace\"/>") != nil)
    }

    // rmt-ns10-030: binding another prefix to the reserved xml namespace URI
    // is not well-formed.
    @Test func otherPrefixBoundToXMLNamespaceIsNotWellFormed() {
        #expect(errorCode("<foo xmlns:yml=\"http://www.w3.org/XML/1998/namespace\"/>") != nil)
    }

    // rmt-ns10-033: binding another prefix to the reserved xmlns namespace
    // URI is not well-formed.
    @Test func otherPrefixBoundToXMLNSNamespaceIsNotWellFormed() {
        #expect(errorCode("<foo xmlns:ymlns=\"http://www.w3.org/2000/xmlns/\"/>") != nil)
    }

    // rmt-ns10-036: two *prefixed* attributes whose prefixes both bind to the
    // same namespace share an expanded name — not well-formed.
    @Test func twoPrefixedAttributesSameExpandedNameIsNotWellFormed() {
        #expect(errorCode(
            "<foo xmlns:a=\"http://example.org/~wilbur\" "
            + "xmlns:b=\"http://example.org/~wilbur\">"
            + "<bar a:attr=\"1\" b:attr=\"2\"/></foo>") != nil)
    }

    // rmt-ns10-025: an unbound element prefix is not well-formed.
    @Test func unboundElementPrefixIsNotWellFormed() {
        #expect(errorCode("<a:foo/>") != nil)
    }

    // rmt-ns10-026: an unbound attribute prefix is not well-formed.
    @Test func unboundAttributePrefixIsNotWellFormed() {
        #expect(errorCode("<foo a:attr=\"1\"/>") != nil)
    }

    // rmt-ns10-023: 1.1-style prefix unbinding (xmlns:a="") is not
    // well-formed in XML 1.0.
    @Test func onePointOneStyleUnbindingIsNotWellFormed() {
        #expect(errorCode("<a:foo xmlns:a=\"http://example.org/ns\"><a:foo xmlns:a=\"\"/></a:foo>") != nil)
    }
}

private extension String {
    func repeating(_ n: Int) -> String { String(repeating: self, count: n) }
}

@Suite("XMLParser: internal subset")
struct DoctypeInternalSubsetTests {
    @Test func contentModelWhitespaceBeforeOperatorIsRejected() throws {
        let xml = "<!DOCTYPE root [\n<!ELEMENT root ((root) *)>\n]>\n<root/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func contentModelGroupFollowedBySpaceAndCloseParses() throws {
        // [46] `contentSpec S? '>'`: whitespace may precede '>'.
        let xml = "<!DOCTYPE root [\n<!ELEMENT root (b) >\n]>\n<root/>"
        #expect(try events(xml).count == 2)
    }

    @Test func mixedContentWithoutStarIsRejected() throws {
        // WFC [51]: mixed content must be defined as zero or more.
        let xml = "<!DOCTYPE root [\n<!ELEMENT root (#PCDATA|b) >\n]>\n<root/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func mixedContentWithStarParses() throws {
        let xml = "<!DOCTYPE root [\n<!ELEMENT root (#PCDATA|b)* >\n]>\n<root/>"
        #expect(try events(xml).count == 2)
    }

    @Test func doctypeWithElementDeclaration() throws {
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc></doc>\n"
        let ev = try events(xml)
        #expect(ev == [
            .elementStart(name: "doc", attributes: []),
            .elementEnd(name: "doc"),
        ])
    }

    @Test func attlistEnumeratedTypeParses() throws {
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ATTLIST doc a1 (foo|bar) #IMPLIED>\n]>\n<doc a1=\"foo\"/>"
        #expect(try events(xml).count == 2)
    }

    @Test func attlistNotationTypeParses() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION n SYSTEM \"n.sys\">\n<!ELEMENT doc (#PCDATA)>\n<!ATTLIST doc a1 NOTATION (n|m) #IMPLIED>\n]>\n<doc a1=\"n\"/>"
        #expect(try events(xml).count == 2)
    }

    @Test func attlistCommaSeparatedListIsRejected() throws {
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ATTLIST doc a1 (a,b,c) \"a\">\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func attlistEmptyTypeListIsRejected() throws {
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ATTLIST doc a1 () #IMPLIED>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func attlistDefaultReferencingDeclaredGeneralEntityParses() throws {
        // Entity Declared WFC (§4.1): the entity is declared before the
        // ATTLIST that references it in a default value.
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ENTITY ge1 \"abcdef\">\n<!ATTLIST doc a1 CDATA \"&ge1;\">\n]>\n<doc/>"
        #expect(try events(xml).count == 2)
    }

    @Test func attlistDefaultReferencingUndeclaredEntityIsRejected() throws {
        // Entity Declared WFC (§4.1): the entity is not declared before the
        // ATTLIST that references it.
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ATTLIST doc a1 CDATA \"&e;\">\n<!ENTITY e \"v\">\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func attlistMissingSpaceBetweenNameAndTypeIsRejected() throws {
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ATTLIST doc a1(foo|bar) #IMPLIED>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func attlistMissingSpaceAfterNotationIsRejected() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION n SYSTEM \"n.sys\">\n<!ELEMENT doc (#PCDATA)>\n<!ATTLIST doc a1 NOTATION(n) #IMPLIED>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func entityDeclWithNdataParses() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION n SYSTEM \"n.sys\">\n<!ELEMENT doc (#PCDATA)>\n<!ENTITY e SYSTEM \"e.sys\" NDATA n>\n]>\n<doc/>"
        #expect(try events(xml).count == 2)
    }

    @Test func entityDeclMissingSpaceBeforeNdataIsRejected() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION n SYSTEM \"n.sys\">\n<!ELEMENT doc (#PCDATA)>\n<!ENTITY e SYSTEM \"e.sys\"NDATA n>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func entityDeclMissingSpaceAfterNdataIsRejected() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION n SYSTEM \"n.sys\">\n<!ELEMENT doc (#PCDATA)>\n<!ENTITY e SYSTEM \"e.sys\" NDATAN>\n]>\n<doc/>"
        // NDATA glued to the notation name (no space after NDATA) is not-wf.
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func notationDeclRequiresSystemOrPublic() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION n >\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func notationDeclMissingSpaceAfterKeywordIsRejected() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATIONn SYSTEM \"n.sys\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func notationDeclMissingSpaceBetweenNameAndIdIsRejected() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION nSYSTEM \"n.sys\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func notationDeclPublicOnlyParses() throws {
        // Production [85]: a NOTATION declaration's SYSTEM ID is optional,
        // so `<!NOTATION n PUBLIC "whatever">` is well-formed.
        let xml = "<!DOCTYPE doc [\n<!NOTATION n PUBLIC \"whatever\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(try events(xml).count == 2)
    }

    @Test func notationDeclPublicWithSystemParses() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION n PUBLIC \"whatever\" \"n.sys\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(try events(xml).count == 2)
    }

    @Test func notationDeclPublicOnlyInExternalSubsetParses() throws {
        // Same rule applies in an external subset.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        #expect(try eventsWithExternal(xml, dtd: "<!NOTATION n PUBLIC \"whatever\">\n").count == 2)
    }

    @Test func notationDeclPublicWithoutSystemIdParses() throws {
        // Production [85]: the SYSTEM ID after a PUBLIC ID is optional.
        let xml = "<!DOCTYPE doc [\n<!NOTATION n PUBLIC \"-//W3//DTD XML 1.0//EN\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(try events(xml).count == 2)
    }

    @Test func notationDeclPublicMissingSpaceBeforePubidIsRejected() throws {
        // Production [85]: `PublicID ::= 'PUBLIC' S PubidLiteral ...` — the
        // whitespace between PUBLIC and the literal is required.
        let xml = "<!DOCTYPE doc [\n<!NOTATION n PUBLIC\"-//W3//DTD XML 1.0//EN\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func publicIdWithInvalidCharIsRejected() throws {
        // PubidLiteral [12]: every character must be a PubidChar. A literal
        // `<` is not a PubidChar.
        let xml = "<!DOCTYPE doc [\n<!NOTATION n PUBLIC \"<\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func publicIdWithTabIsRejected() throws {
        // Tab is not a PubidChar.
        let xml = "<!DOCTYPE doc [\n<!NOTATION n PUBLIC \"\\t\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func publicIdWithEntityRefIsRejected() throws {
        // An entity reference is not a PubidChar.
        let xml = "<!DOCTYPE doc [\n<!ENTITY e \"x\">\n<!NOTATION n PUBLIC \"&e;\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func internalEntityWithNdataIsRejected() throws {
        // Production [70]: NDataDecl is only valid after an external entity
        // (SYSTEM or PUBLIC), never after a replacement-text entity.
        let xml = "<!DOCTYPE doc [\n<!NOTATION n SYSTEM \"n.sys\">\n<!ENTITY e \"text\" NDATA n>\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func externalEntityWithNdataParses() throws {
        let xml = "<!DOCTYPE doc [\n<!NOTATION n SYSTEM \"n.sys\">\n<!ENTITY e SYSTEM \"e.bin\" NDATA n>\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(try events(xml).count == 2)
    }

    @Test func entityDeclWithSpaceBeforeCloseParses() throws {
        // Production [70] `... S? '>'`: whitespace may precede '>'.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        let dtd = "<!ENTITY % pe \"abc\" >\n<!ELEMENT doc (#PCDATA)>\n"
        #expect(try eventsWithExternal(xml, dtd: dtd).count == 2)
    }

    @Test func peReferenceInInternalEntityValueIsRejected() throws {
        // WFC: PEs in Internal Subset (§2.8): a PEReference may not occur
        // inside an entity declaration in the internal subset.
        let xml = "<!DOCTYPE doc [\n<!ENTITY % e \"\">\n<!ENTITY foo \"%e;\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func peReferenceInInternalParameterEntityValueIsRejected() throws {
        // Same WFC applies to parameter entity declarations in the internal subset.
        let xml = "<!DOCTYPE doc [\n<!ENTITY % e1 \"\">\n<!ENTITY % e2 \"%e1;\">\n<!ELEMENT doc (#PCDATA)>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func peReferenceInExternalEntityValueParses() throws {
        // PEReferences in entity values are allowed in an external subset.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        let dtd = "<!ELEMENT doc (#PCDATA)>\n<!ENTITY % pe \"hello\">\n<!ENTITY ent \"%pe;\">\n"
        #expect(try eventsWithExternal(xml, dtd: dtd).count == 2)
    }

    @Test func externalParameterEntityParses() throws {
        // An external parameter entity (SYSTEM id) is fetched through the
        // resolver and its content parsed as markup declarations.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        let dtd = "<!ELEMENT doc (#PCDATA)>\n<!ENTITY % pe SYSTEM \"pe.ent\">\n%pe;\n"
        var config = XMLParserConfig()
        config.externalEntityResolver = MultiResolver(files: [
            "doc.dtd": Array(dtd.utf8),
            "pe.ent": Array("<!ATTLIST doc a1 CDATA \"v1\">".utf8),
        ])
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        var count = 0
        while try p.next() != nil { count += 1 }
        #expect(count == 2)
    }

    @Test func conditionalSectionNameFromExternalPEParses() throws {
        // A conditional section name may come from a parameter entity
        // declared in the external subset itself; the expansion may include
        // the '[' bracket.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        let dtd = "<!ENTITY % e \"INCLUDE[\">\n<![ %e; <!ATTLIST doc a1 CDATA \"v1\"> ]]>\n"
        var config = XMLParserConfig()
        config.externalEntityResolver = StubResolver(externalDTD: dtd)
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        var count = 0
        while try p.next() != nil { count += 1 }
        #expect(count == 2)
    }

    @Test func peValueCharRefsExpandedOnReference() throws {
        // Numeric character references in a parameter entity's value are
        // expanded when the PE is referenced (XML §4.5.1), before the value
        // is parsed as markup declarations.
        let xml = "<!DOCTYPE doc [\n<!ENTITY % zz '&#60;!ENTITY tricky \"error-prone\" >' >\n%zz;\n]>\n<doc/>"
        #expect(try events(xml).count == 2)
    }

    @Test func undeclaredEntityWithPEInDTDIsAccepted() throws {
        // Per the XML errata (E13), when the DTD contains a parameter entity
        // reference, an undeclared general entity reference is a validity
        // error rather than a well-formedness error, so a non-validating
        // parser must accept it.
        let xml = "<!DOCTYPE doc [\n<!ENTITY % pe \"<!ENTITY ent1 'text'>\">\n%pe;\n<!ELEMENT doc ANY>\n]>\n<doc>&ent2;</doc>"
        #expect(try events(xml).count == 3) // elementStart, text, elementEnd
    }

    @Test func undeclaredEntityWithoutPEInDTDIsRejected() throws {
        // Without a PE reference in the DTD, an undeclared general entity
        // reference is a well-formedness error.
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc ANY>\n]>\n<doc>&ent2;</doc>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func endTagClosingElementOpenedOutsideEntityIsRejected() throws {
        // Per §4.4.2, inside a parsed entity an end tag may only close an
        // element that was opened inside the entity.
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (foo)>\n<!ELEMENT foo (#PCDATA)>\n<!ENTITY e \"</foo><foo>\">\n]>\n<doc><foo>&e;</foo></doc>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func entityContentNestingIsEnforced() throws {
        // Per §4.4.2, every element that starts inside a parsed entity must
        // end inside it.
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (foo)>\n<!ELEMENT foo EMPTY>\n<!ENTITY e \"<foo>\">\n]>\n<doc>&e;</doc>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func entityWithNestedElementParses() throws {
        // An entity whose content nests correctly parses.
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (foo)>\n<!ELEMENT foo (#PCDATA)>\n<!ENTITY e \"<foo>text</foo>\">\n]>\n<doc>&e;</doc>"
        let ev = try events(xml)
        #expect(ev == [
            .elementStart(name: "doc", attributes: []),
            .elementStart(name: "foo", attributes: []),
            .text("text"),
            .elementEnd(name: "foo"),
            .elementEnd(name: "doc"),
        ])
    }

    @Test func entityWithLessThanInAttributeValueIsRejected() throws {
        // WFC: No < in Attribute Values. A DTD-declared entity whose
        // replacement text contains '<' is not well-formed when referenced
        // in an attribute value (ibm-not-wf-P41-ibm41n13).
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc ANY>\n<!ENTITY withlt \"have <lessthan> inside\">\n]>\n<doc a1=\"&withlt;\"/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func predefinedEntityLessThanInAttributeValueIsAllowed() throws {
        // The five predefined entities are character references in disguise;
        // their resolved text is exempt from WFC: No < in Attribute Values
        // (valid-sa-040).
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ATTLIST doc a1 CDATA #IMPLIED>\n]>\n<doc a1=\"&lt;\"/>"
        #expect(try events(xml).count == 2)
    }

    @Test func bareAmpersandInEntityValueInAttributeIsRejected() throws {
        // A bare '&' in a DTD-declared entity's replacement text is not
        // well-formed in an attribute value (not-wf-sa-115).
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc ANY>\n<!ENTITY e \"&#38;\">\n]>\n<doc a=\"&e;\"/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func nestedEntityReferenceInAttributeValueIsExpanded() throws {
        // A '&' that begins a nested entity reference is expanded recursively
        // and is not a bare ampersand (sun not-sa02).
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc ANY>\n<!ENTITY number \"42\">\n<!ENTITY internal \" x&number; \">\n]>\n<doc a=\"&internal;\"/>"
        #expect(try events(xml).count == 2)
    }

    @Test func sgmlAttributeDefaultsAreRejected() throws {
        // [60] DefaultDecl allows only #REQUIRED, #IMPLIED and #FIXED;
        // SGML's #CURRENT and #CONREF are not-wf (attlist08/attlist09).
        let xml8 = "<!DOCTYPE root [\n<!ELEMENT root EMPTY>\n<!ATTLIST root language CDATA #CURRENT>\n]>\n<root/>"
        #expect(throws: XMLParserError.self) { try events(xml8) }
        let xml9 = "<!DOCTYPE root [\n<!ELEMENT root EMPTY>\n<!ATTLIST root language CDATA #CONREF>\n]>\n<root/>"
        #expect(throws: XMLParserError.self) { try events(xml9) }
    }

    @Test func entityDeclRequiresSpaceAfterKeyword() throws {
        // [71]/[72] S is required after `<!ENTITY` and after `%` in a
        // parameter entity (o-p71fail4, o-p72fail2).
        let noSpace = "<!DOCTYPE doc [\n<!ENTITYge \"x\">\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(noSpace) }
        let noSpacePE = "<!DOCTYPE doc [\n<!ENTITY %pe \"x\">\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(noSpacePE) }
    }

    @Test func attlistAttributeDefaultIsRequired() throws {
        // [60] an ATTLIST attribute must carry a default value
        // (o-p53fail4).
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc EMPTY>\n<!ATTLIST doc att CDATA>\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func entityDeclRequiresSpaceAfterSystemOrPublic() throws {
        // [75] S is required after SYSTEM and after PUBLIC (o-p75fail1/2).
        let noSpaceSys = "<!DOCTYPE doc [\n<!ENTITY ent SYSTEM\"nop.ent\">\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(noSpaceSys) }
        let noSpacePub = "<!DOCTYPE doc [\n<!ENTITY ent PUBLIC\"Pubid\" \"nop.ent\">\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(noSpacePub) }
    }

    @Test func referenceToUnparsedEntityInEntityValueIsRejected() throws {
        // Erratum E55: a reference to an unparsed entity (NDATA) in an
        // entity value is an error (rmt-e2e-55).
        let xml = """
        <!DOCTYPE foo [
        <!ELEMENT foo ANY>
        <!ENTITY e "an &unparsed; entity">
        <!NOTATION gif SYSTEM "file:///usr/X11R6/bin/xv">
        <!ENTITY unparsed SYSTEM "xyzzy" NDATA gif>
        ]>
        <foo/>
        """
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func xmlSpaceAttributeMustBePreserveOrDefault() throws {
        // Erratum E57: the xml:space attribute value must be "preserve" or
        // "default"; any other value is an error (rmt-e2e-57).
        let bad = "<foo xml:space=\"discard-all-but-the-first-three-spaces\"/>"
        #expect(throws: XMLParserError.self) { try events(bad) }
        let ok = "<foo xml:space=\"preserve\"/>"
        #expect(try events(ok).count == 2)
        let ok2 = "<foo xml:space=\"default\"/>"
        #expect(try events(ok2).count == 2)
    }

    @Test func systemLiteralMustNotContainURIFragment() throws {
        // [11] a system literal must not contain a URI fragment ('#')
        // (o-p11pass1, uri01).
        let bad = "<!DOCTYPE doc [\n<!ENTITY foo SYSTEM \"foo#bar\">\n]>\n<doc/>"
        #expect(throws: XMLParserError.self) { try events(bad) }
        let ok = "<!DOCTYPE doc [\n<!ENTITY foo SYSTEM \"foo.ent\">\n]>\n<doc/>"
        #expect(try events(ok).count >= 1)
    }

    @Test func colonInEntityOrNotationNameIsRejectedWhenNamespaceAware() throws {
        // NE08: an entity or notation name must not contain a colon when
        // namespace processing applies (rmt-ns10-043/044).
        var config = XMLParserConfig()
        config.namespaceAware = true
        func parseAll(_ xml: String) throws -> Int {
            let p = try XMLParser(bytes: Array(xml.utf8), config: config)
            var count = 0
            while try p.next() != nil { count += 1 }
            return count
        }
        let badEntity = "<!DOCTYPE foo [\n<!ELEMENT foo ANY>\n<!ENTITY a:b \"bogus\">\n]>\n<foo/>"
        #expect(throws: XMLParserError.self) { try parseAll(badEntity) }
        let badNotation = "<!DOCTYPE foo [\n<!ELEMENT foo ANY>\n<!NOTATION a:b SYSTEM \"notation\">\n]>\n<foo/>"
        #expect(throws: XMLParserError.self) { try parseAll(badNotation) }
        // With namespace processing off, a colon is a legal NameChar.
        config.namespaceAware = false
        #expect(try parseAll(badEntity) >= 1)
    }

    @Test func attlistRequiresWhitespaceAfterKeyword() throws {
        // [53] `ATTLIST S Name`: whitespace is required after ATTLIST
        // (ibm52n02).
        let xml = "<!DOCTYPE root [\n<!ELEMENT root (#PCDATA)>\n<!ELEMENT a ANY>\n<!ATTLISTa attr1 ID #REQUIRED >\n]>\n<root>Any content</root>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func elementWithXmlnsPrefixIsRejected() throws {
        // NE13c: an element must not have the prefix `xmlns`
        // (rmt-ns-e1.0-13c).
        var config = XMLParserConfig()
        config.namespaceAware = true
        let xml = "<!DOCTYPE foo [\n<!ELEMENT xmlns:foo EMPTY>\n]>\n<xmlns:foo/>"
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        #expect(throws: XMLParserError.self) {
            while try p.next() != nil {}
        }
    }

    @Test func referenceToUnparsedEntityIsRejected() throws {
        // WFC: Parsed Entity — a reference to an unparsed entity (NDATA) is
        // not well-formed (ibm68n08, not-wf-sa-083).
        let xml = """
        <!DOCTYPE root [
        <!ELEMENT root (#PCDATA)>
        <!ENTITY aaa "aString">
        <!NOTATION JPGformat SYSTEM "JPGFormat">
        <!ENTITY aImage SYSTEM "image.jpg" NDATA JPGformat>
        ]>
        <root>text &aImage;</root>
        """
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func peNameFragmentConcatenation() throws {
        // A parameter entity reference at the ATTLIST element-name position
        // whose value is itself nested references concatenates the fragments
        // (`%e3;` -> `%e1;%e2;` -> `doc`, valid-not-sa-023). The PEs live in
        // an external subset, where %name; is allowed inside PE values.
        let xml = """
        <!DOCTYPE doc SYSTEM "pe-frag.ent">
        <doc a1="x"/>
        """
        var config = XMLParserConfig()
        config.externalEntityResolver = MultiResolver(files: [
            "pe-frag.ent": Array("""
            <!ENTITY % e1 "do">
            <!ENTITY % e2 "c">
            <!ENTITY % e3 "%e1;%e2;">
            <!ATTLIST %e3; a1 CDATA "v1">
            """.utf8),
        ])
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        var ev: [XMLEvent] = []
        while let e = try p.next() { ev.append(e) }
        #expect(ev == [
            .elementStart(name: "doc", attributes: [XMLAttribute(name: "a1", value: "x")]),
            .elementEnd(name: "doc"),
        ])
    }

    @Test func firstEntityDeclarationIsBinding() throws {
        // The first declaration of an entity is binding; a redeclaration of
        // the same kind is ignored (valid-sa-086). The empty entity resolves
        // to no event at all (empty replacement text).
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ENTITY e \"\">\n<!ENTITY e \"<foo>\">\n]>\n<doc>&e;</doc>"
        let ev = try events(xml)
        #expect(ev == [
            .elementStart(name: "doc", attributes: []),
            .elementEnd(name: "doc"),
        ])
    }

    @Test func parameterAndGeneralEntitiesAreDistinct() throws {
        // Parameter and general entities live in different namespaces: a
        // redeclaration only replaces a declaration of the same kind
        // (valid-sa-085). The general entity `e` is declared empty.
        let xml = "<!DOCTYPE doc [\n<!ELEMENT doc (#PCDATA)>\n<!ENTITY % e \"<foo>\">\n<!ENTITY e \"\">\n]>\n<doc>&e;</doc>"
        let ev = try events(xml)
        #expect(ev == [
            .elementStart(name: "doc", attributes: []),
            .elementEnd(name: "doc"),
        ])
    }

    @Test func externalPEEntityValueWithPEReferenceParses() throws {
        // An external parameter entity may declare an entity whose value
        // contains a PEReference (§2.8 applies to the internal subset, not
        // to fetched external PEs).
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc>&e;</doc>"
        let dtd = "<!ELEMENT doc (#PCDATA)>\n<!ENTITY % pe SYSTEM \"pe.ent\">\n%pe;\n"
        var config = XMLParserConfig()
        config.externalEntityResolver = MultiResolver(files: [
            "doc.dtd": Array(dtd.utf8),
            "pe.ent": Array("<!ENTITY % x \"v\">\n<!ENTITY e \"%x;\">\n".utf8),
        ])
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        var count = 0
        while try p.next() != nil { count += 1 }
        #expect(count == 3) // elementStart, text, elementEnd
    }

    @Test func externalPETextDeclAfterWhitespaceIsRejected() throws {
        // A text declaration must be the very first construct in an external
        // entity: whitespace before it is not well-formed.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        let dtd = "<!ENTITY % pe SYSTEM \"pe.ent\">\n%pe;\n"
        var config = XMLParserConfig()
        config.externalEntityResolver = MultiResolver(files: [
            "doc.dtd": Array(dtd.utf8),
            "pe.ent": Array("\n<?xml version=\"1.0\"?>\n".utf8),
        ])
        #expect(throws: XMLParserError.self) {
            let p = try XMLParser(bytes: Array(xml.utf8), config: config)
            while try p.next() != nil {}
        }
    }

    @Test func emptyExternalParameterEntityAsDefaultParses() throws {
        // An empty external parameter entity used as an ATTLIST default
        // value: the splice leaves only the separating space, and the
        // following quoted string is read as the default.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        let dtd = "<!ELEMENT doc EMPTY>\n<!ENTITY % e SYSTEM \"e.ent\">\n<!ATTLIST doc a1 CDATA %e; \"v1\">\n"
        var config = XMLParserConfig()
        config.externalEntityResolver = MultiResolver(files: [
            "doc.dtd": Array(dtd.utf8),
            "e.ent": [],
        ])
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        var count = 0
        while try p.next() != nil { count += 1 }
        #expect(count == 2)
    }

    @Test func textDeclarationWithoutVersionParses() throws {
        // The W3C conformance suite accepts a text declaration without a
        // version (e.g. `<?xml encoding="UTF-8"?>`) in an external entity.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc>&e;</doc>"
        let dtd = "<!ELEMENT doc (#PCDATA)>\n<!ENTITY e SYSTEM \"e.ent\">\n"
        var config = XMLParserConfig()
        config.externalEntityResolver = MultiResolver(files: [
            "doc.dtd": Array(dtd.utf8),
            "e.ent": Array("<?xml encoding=\"UTF-8\"?>content".utf8),
        ])
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        var count = 0
        while try p.next() != nil { count += 1 }
        #expect(count == 3) // elementStart, text, elementEnd
    }

    @Test func xmlDeclarationWithoutVersionIsRejected() throws {
        // The version IS required in the document's XML declaration.
        let xml = "<?xml encoding=\"UTF-8\"?><doc/>"
        #expect(throws: XMLParserError.self) { try events(xml) }
    }

    @Test func peExpansionAtAttributeNamePositionParses() throws {
        // [30] decldecl allows %name; where a Name is expected; the
        // expansion must be a single valid Name.
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        let dtd = "<!ELEMENT doc (#PCDATA)>\n<!ENTITY % an \"a1\">\n<!ATTLIST doc %an; CDATA \"v1\">\n"
        var config = XMLParserConfig()
        config.externalEntityResolver = StubResolver(externalDTD: dtd)
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        var count = 0
        while try p.next() != nil { count += 1 }
        #expect(count == 2)
    }

    @Test func peExpansionAtElementNamePositionParses() throws {
        let xml = "<!DOCTYPE doc SYSTEM \"doc.dtd\">\n<doc/>"
        let dtd = "<!ENTITY % en \"doc\">\n<!ELEMENT %en; (#PCDATA)>\n"
        var config = XMLParserConfig()
        config.externalEntityResolver = StubResolver(externalDTD: dtd)
        let p = try XMLParser(bytes: Array(xml.utf8), config: config)
        var count = 0
        while try p.next() != nil { count += 1 }
        #expect(count == 2)
    }
}

/// A resolver that serves a fixed set of files by system ID.
private struct MultiResolver: ExternalEntityResolver {
    let files: [String: [UInt8]]
    var baseURL: String? { nil }
    func resolve(systemId: String, publicId: String?) throws -> [UInt8] {
        guard let bytes = files[systemId] else { throw ConformanceError.entityFileNotFound(systemId) }
        return bytes
    }
}

/// A resolver that serves a fixed external DTD subset for a given system ID.
private struct StubResolver: ExternalEntityResolver {
    let externalDTD: String
    var baseURL: String? { nil }
    func resolve(systemId: String, publicId: String?) throws -> [UInt8] {
        Array(externalDTD.utf8)
    }
}

/// Parse with an external DTD subset resolver.
private func eventsWithExternal(_ s: String, dtd: String) throws -> [XMLEvent] {
    var config = XMLParserConfig()
    config.externalEntityResolver = StubResolver(externalDTD: dtd)
    let p = try XMLParser(bytes: Array(s.utf8), config: config)
    var out: [XMLEvent] = []
    while let e = try p.next() { out.append(e) }
    return out
}

/// The error code thrown when parsing with an external DTD subset, or nil.
private func errorCodeWithExternal(_ s: String, dtd: String) -> XMLParserError.Code? {
    do { _ = try eventsWithExternal(s, dtd: dtd); return nil }
    catch let e as XMLParserError { return e.code }
    catch { return nil }
}

@Suite("XMLParser: standalone and external entities")
struct StandaloneExternalEntityTests {
    // No External Entity References WFC (§3.1): a standalone="yes" document
    // must not reference an entity declared in the external subset.
    @Test func standaloneYesRejectsExternalEntityReference() {
        let xml = "<?xml version=\"1.0\" standalone=\"yes\"?>\n"
            + "<!DOCTYPE root SYSTEM \"ext.dtd\">\n"
            + "<root>&ext;</root>"
        let dtd = "<!ENTITY ext \"external value\">"
        #expect(errorCodeWithExternal(xml, dtd: dtd) == .badExternalEntity)
    }

    // standalone="no" permits referencing an external-subset entity.
    @Test func standaloneNoAllowsExternalEntityReference() throws {
        let xml = "<?xml version=\"1.0\" standalone=\"no\"?>\n"
            + "<!DOCTYPE root SYSTEM \"ext.dtd\">\n"
            + "<root>&ext;</root>"
        let dtd = "<!ENTITY ext \"external value\">"
        let ev = try eventsWithExternal(xml, dtd: dtd)
        #expect(ev == [
            .elementStart(name: "root", attributes: []),
            .text("external value"),
            .elementEnd(name: "root"),
        ])
    }

    // No standalone attribute: external-subset entities may be referenced.
    @Test func noStandaloneAllowsExternalEntityReference() throws {
        let xml = "<?xml version=\"1.0\"?>\n"
            + "<!DOCTYPE root SYSTEM \"ext.dtd\">\n"
            + "<root>&ext;</root>"
        let dtd = "<!ENTITY ext \"external value\">"
        let ev = try eventsWithExternal(xml, dtd: dtd)
        #expect(ev == [
            .elementStart(name: "root", attributes: []),
            .text("external value"),
            .elementEnd(name: "root"),
        ])
    }

    // An entity declared in the internal subset is not an external entity, so
    // standalone="yes" still permits it.
    @Test func standaloneYesAllowsInternalEntityReference() throws {
        let xml = "<?xml version=\"1.0\" standalone=\"yes\"?>\n"
            + "<!DOCTYPE root SYSTEM \"ext.dtd\" [\n<!ENTITY int \"internal value\">\n]>\n"
            + "<root>&int;</root>"
        let dtd = "<!ENTITY ext \"external value\">"
        let ev = try eventsWithExternal(xml, dtd: dtd)
        #expect(ev == [
            .elementStart(name: "root", attributes: []),
            .text("internal value"),
            .elementEnd(name: "root"),
        ])
    }
}

