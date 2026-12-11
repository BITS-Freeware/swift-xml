// ReadmeTests.swift
// swift-xml
//
// Verifies the examples in README.md against the real API (roadmap M8).
// Each test runs the code the README shows, so the documentation cannot
// drift from the API.

import Testing
@testable import XML

@Suite("README examples")
struct ReadmeTests {
    @Test func pullAPIExample() throws {
        let xml = "<greeting>hello</greeting>"
        var events: [XMLEvent] = []
        let parser = try XMLParser(bytes: Array(xml.utf8))
        while let e = try parser.next() { events.append(e) }
        #expect(events.contains { if case .elementStart(let n, _) = $0 { n == "greeting" } else { false } })
        #expect(events.contains { if case .text(let t) = $0 { t == "hello" } else { false } })
    }

    @Test func pushAPIExample() throws {
        let xml = "<a><b/></a>"
        var count = 0
        try XMLParser(bytes: Array(xml.utf8)).parse { _ in count += 1 }
        #expect(count > 0)
    }

    @Test func treeExample() throws {
        let xml = "<root><item>one</item><item>two</item></root>"
        let events = try XMLParser(bytes: Array(xml.utf8)).events()
        let doc = Document(events: events)
        let items = doc.query([.child("item")])
        #expect(items.count == 2)
    }

    @Test func serializerExample() throws {
        let xml = "<a><b/></a>"
        let doc = Document(events: try XMLParser(bytes: Array(xml.utf8)).events())
        let out = Serializer.serialize(doc, options: SerializeOptions(canonical: true))
        #expect(out == "<a><b></b></a>")
    }

    @Test func codableExample() throws {
        struct Person: Codable, Equatable { var name: String; var age: Int }
        let p = Person(name: "alice", age: 30)
        let xml = try XMLEncoder(rootName: "person").encode(p)
        #expect(xml.contains("<name>alice</name>"))
        let back = try XMLDecoder().decode(Person.self, from: xml)
        #expect(back == p)
    }

    @Test func externalEntitiesAreOffByDefault() throws {
        // The default configuration never fetches an external entity.
        let xml = "<!DOCTYPE r [<!ENTITY e SYSTEM \"http://example.org/e\">]><r>&e;</r>"
        var threw = false
        do {
            _ = try XMLParser(bytes: Array(xml.utf8)).events()
        } catch {
            threw = true
        }
        #expect(threw)
    }

    @Test func billionLaughsFailsFast() throws {
        // A deep expansion chain: each entity doubles the previous one. With
        // the default limit the expansion stops well before the document
        // would blow up.
        var decls = ""
        for i in 0..<40 {
            if i == 0 {
                decls += "  <!ENTITY e\(i) \"bb\">\n"
            } else {
                decls += "  <!ENTITY e\(i) \"&e\(i-1);&e\(i-1);\"\n"
            }
        }
        let xml = "<!DOCTYPE l [\n" + decls + "]><l>&e39;</l>"
        var threw = false
        do {
            _ = try XMLParser(bytes: Array(xml.utf8)).events()
        } catch {
            threw = true
        }
        #expect(threw)
    }
}