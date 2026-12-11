// CodableTests.swift
// swift-xml
//
// Unit tests for the Codable bridge (roadmap M6): structs, optionals,
// arrays, nested models, and the errors carrying the element path.

import Testing
@testable import XML

private struct Person: Codable, Equatable {
    var name: String
    var age: Int
    var email: String?
}

private struct Team: Codable, Equatable {
    var lead: Person
    var members: [Person]
}

private struct Numbers: Codable, Equatable {
    var value: Int
    var ratio: Double
    var flag: Bool
    var label: String
}

@Suite("XMLEncoder / XMLDecoder")
struct CodableTests {
    @Test func encodesAndDecodesAStruct() throws {
        let p = Person(name: "alice", age: 30, email: "alice@example.com")
        let xml = try XMLEncoder(rootName: "person").encode(p)
        #expect(xml.contains("<person>"))
        #expect(xml.contains("<name>alice</name>"))
        #expect(xml.contains("<age>30</age>"))
        let decoded = try XMLDecoder().decode(Person.self, from: xml)
        #expect(decoded == p)
    }

    @Test func omitsNilOptionalsWhenEncoding() throws {
        let p = Person(name: "bob", age: 25, email: nil)
        let xml = try XMLEncoder(rootName: "person").encode(p)
        #expect(!xml.contains("email"))
        let decoded = try XMLDecoder().decode(Person.self, from: xml)
        #expect(decoded.email == nil)
    }

    @Test func decodesPresentOptional() throws {
        let p = Person(name: "bob", age: 25, email: "bob@example.com")
        let xml = try XMLEncoder(rootName: "person").encode(p)
        let decoded = try XMLDecoder().decode(Person.self, from: xml)
        #expect(decoded.email == "bob@example.com")
    }

    @Test func encodesAndDecodesAnArray() throws {
        let team = Team(lead: Person(name: "alice", age: 30, email: nil),
                        members: [Person(name: "bob", age: 25, email: nil),
                                  Person(name: "carol", age: 35, email: nil)])
        let xml = try XMLEncoder(rootName: "team").encode(team)
        #expect(xml.contains("<item>"))
        let decoded = try XMLDecoder().decode(Team.self, from: xml)
        #expect(decoded == team)
    }

    @Test func decodesScalarTypes() throws {
        let n = Numbers(value: 42, ratio: 1.5, flag: true, label: "x")
        let xml = try XMLEncoder(rootName: "n").encode(n)
        let decoded = try XMLDecoder().decode(Numbers.self, from: xml)
        #expect(decoded == n)
    }

    @Test func roundTripsANestedModel() throws {
        // Two levels of nesting with an array inside.
        let team = Team(lead: Person(name: "alice", age: 30, email: "alice@example.com"),
                        members: [Person(name: "bob", age: 25, email: "bob@example.com")])
        let xml = try XMLEncoder(rootName: "team").encode(team)
        let decoded = try XMLDecoder().decode(Team.self, from: xml)
        #expect(decoded == team)
    }

    @Test func missingElementThrowsWithThePath() throws {
        let xml = "<person><name>alice</name></person>"
        do {
            _ = try XMLDecoder().decode(Person.self, from: xml)
            Issue.record("expected a throw for the missing <age> element")
        } catch let e as XMLCodingError {
            #expect(e.path == ["person", "age"])
        }
    }

    @Test func wrongScalarTypeThrows() throws {
        let xml = "<n><value>not-a-number</value><ratio>1.5</ratio><flag>true</flag><label>x</label></n>"
        do {
            _ = try XMLDecoder().decode(Numbers.self, from: xml)
            Issue.record("expected a throw for the bad Int")
        } catch let e as XMLCodingError {
            #expect(e.message.contains("Int"))
        }
    }

    @Test func documentWithoutRootThrows() throws {
        do {
            _ = try XMLDecoder().decode(Person.self, from: "")
            Issue.record("expected a throw for an empty document")
        } catch let e as XMLCodingError {
            #expect(e.message.contains("no root element"))
        }
    }

    @Test func errorDescriptionCarriesThePath() throws {
        let e = XMLCodingError(path: ["a", "b"], message: "bad")
        #expect(e.description == "XMLCodingError at <a/b>: bad")
    }
}