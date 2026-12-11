// CodableTests.swift
// swift-xml
//
// Unit tests for the Codable bridge (roadmap M6): structs, optionals,
// arrays, nested models, and the errors carrying the element path.

import Foundation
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

private enum Color: String, Codable, Equatable { case red, green, blue }

private struct Palette: Codable, Equatable {
    var primary: Color
    var count: UInt8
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

    @Test func roundTripsARawRepresentableEnum() throws {
        let p = Palette(primary: .green, count: 7)
        let xml = try XMLEncoder(rootName: "palette").encode(p)
        #expect(xml.contains("<primary>green</primary>"))
        #expect(xml.contains("<count>7</count>"))
        let decoded = try XMLDecoder().decode(Palette.self, from: xml)
        #expect(decoded == p)
    }

    @Test func roundTripsDates() throws {
        struct D: Codable, Equatable { var when: Date }
        let date = Date(timeIntervalSince1970: 1765400000)
        let xml = try XMLEncoder(rootName: "d").encode(D(when: date))
        let decoded = try XMLDecoder().decode(D.self, from: xml)
        #expect(decoded.when == date)
    }

    @Test func roundTripsData() throws {
        struct D: Codable, Equatable { var blob: Data }
        let data = Data([1, 2, 3])
        let xml = try XMLEncoder(rootName: "d").encode(D(blob: data))
        let decoded = try XMLDecoder().decode(D.self, from: xml)
        #expect(decoded.blob == data)
    }

    @Test func unknownEnumCaseThrows() throws {
        let xml = "<palette><primary>purple</primary><count>7</count></palette>"
        do {
            _ = try XMLDecoder().decode(Palette.self, from: xml)
            Issue.record("expected a throw for the unknown color")
        } catch is XMLCodingError, is DecodingError {
            // Expected: either our coding error or a DecodingError from
            // the synthesized RawRepresentable init.
        }
    }
}