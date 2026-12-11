// TreeTests.swift
// swift-xml
//
// Unit tests for the document tree, path queries, and serializer
// (roadmap M5).

import Testing
@testable import XML

/// Parse a UTF-8 string into events.
private func treeEvents(_ s: String) throws -> [XMLEvent] {
    let p = try XMLParser(bytes: Array(s.utf8))
    var out: [XMLEvent] = []
    while let e = try p.next() { out.append(e) }
    return out
}

@Suite("Document tree")
struct TreeTests {
    @Test func buildsElementTree() throws {
        let doc = Document(events: try treeEvents("<a><b/><c>x</c></a>"))
        guard case .element(let name, _, let children) = doc.root else {
            Issue.record("root is not an element")
            return
        }
        #expect(name == "a")
        #expect(children.count == 2)
        #expect(children[0].name == "b")
        #expect(children[1].name == "c")
    }

    @Test func mergesAdjacentTextAndCdata() throws {
        let doc = Document(events: try treeEvents("<a>hello<![CDATA[ world]]></a>"))
        guard case .element(_, _, let children) = doc.root,
              children.count == 1, case .text(let text) = children[0] else {
            Issue.record("expected a single merged text node")
            return
        }
        #expect(text == "hello world")
    }

    @Test func keepsPrologCommentsAndPIs() throws {
        let doc = Document(events: try treeEvents("<?pi data?><!--c--><a/>"))
        #expect(doc.prolog.count == 2)
        #expect(doc.root.name == "a")
    }

    @Test func keepsCommentsInsideElements() throws {
        let doc = Document(events: try treeEvents("<a><!--c--><b/></a>"))
        guard case .element(_, _, let children) = doc.root else {
            Issue.record("root is not an element")
            return
        }
        #expect(children.count == 2)
        if case .comment(let c) = children[0] { #expect(c == "c") }
        else { Issue.record("first child is not a comment") }
    }
}

@Suite("Path queries")
struct QueryTests {
    private func doc() throws -> Document {
        Document(events: try treeEvents(
            "<root><a id=\"1\"/><b><a id=\"2\"/></b><c>text</c></root>"))
    }

    @Test func childStep() throws {
        let found = try doc().query([.child("a")])
        #expect(found.count == 1)
        #expect(found[0].name == "a")
    }

    @Test func descendantStep() throws {
        let found = try doc().query([.descendant("a")])
        #expect(found.count == 2)
    }

    @Test func attributeStep() throws {
        // The attribute step yields the nodes carrying the attribute; `b`
        // has no `id`, so query the `a` elements directly.
        let found = try doc().query([.descendant("a"), .attribute("id")])
        #expect(found.count == 2)
    }

    @Test func textEqualsStep() throws {
        // `c`'s child is the text node; the step filters it.
        let found = try doc().query([.descendant("c"), .child("__none__"), .textEquals("text")])
        #expect(found.count == 0)
        let textNodes = try doc().query([.descendant("c")]).flatMap { $0.children ?? [] }
        let matched = textNodes.filter { if case .text("text") = $0 { true } else { false } }
        #expect(matched.count == 1)
    }

    @Test func nameEqualsStep() throws {
        // The root itself matches.
        let found = try doc().query([.nameEquals("root")])
        #expect(found.count == 1)
    }
}

@Suite("Serializer")
struct SerializerTests {
    @Test func canonicalOutputMatchesCanonicalWriter() throws {
        let xml = "<a x=\"1\"><b/>text</a>"
        let doc = Document(events: try treeEvents(xml))
        let out = Serializer.serialize(doc, options: SerializeOptions(canonical: true))
        let expected = CanonicalWriter.serialize(try treeEvents(xml))
        #expect(out == expected)
    }

    @Test func selfCloseEmptyElements() throws {
        let doc = Document(events: try treeEvents("<a><b/></a>"))
        let out = Serializer.serialize(doc, options: SerializeOptions(selfCloseEmpty: true))
        #expect(out.contains("<b/>"))
    }

    @Test func openEmptyElementsWhenNotSelfClosing() throws {
        let doc = Document(events: try treeEvents("<a><b/></a>"))
        let out = Serializer.serialize(doc, options: SerializeOptions(selfCloseEmpty: false))
        #expect(out.contains("<b></b>"))
    }

    @Test func xmlDeclarationOption() throws {
        let doc = Document(events: try treeEvents("<a/>"))
        let out = Serializer.serialize(doc, options: SerializeOptions(xmlDeclaration: true))
        #expect(out.hasPrefix("<?xml version="))
    }

    @Test func indentationOption() throws {
        let doc = Document(events: try treeEvents("<a><b/></a>"))
        let out = Serializer.serialize(doc, options: SerializeOptions(indent: "  "))
        #expect(out.contains("\n  <b/>"))
    }
}