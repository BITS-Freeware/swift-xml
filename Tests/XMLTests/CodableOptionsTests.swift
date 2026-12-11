// CodableOptionsTests.swift
// swift-xml
//
// Unit tests for the M9 Codable options (roadmap M9 step 1): attribute
// versus element mapping, the text-content key, Date and Data strategies,
// dictionaries with a key-order choice, and the errors each option can
// raise. Every option gets a test; every error path gets a test.

import Foundation
import Testing
@testable import XML

private struct Point: Codable, Equatable {
    var x: Int
    var y: Int
}

private struct Tagged: Codable, Equatable {
    var id: String
    var label: String
}

private struct Dated: Codable, Equatable {
    var when: Date
}

private struct Blobbed: Codable, Equatable {
    var blob: Data
}

private struct Scores: Codable, Equatable {
    var scores: [String: Int]
}

private struct Nested: Codable, Equatable {
    var id: String
    var text: String
    var dict: [String: Int]
    var when: Date
    var blob: Data
}

@Suite("Codable options (M9)")
struct CodableOptionsTests {
    // MARK: - Node strategy: attribute versus element

    @Test func attributeStrategyEncodesAsAttribute() throws {
        let opts = XMLEncodeOptions(nodeStrategy: ["id": .attribute])
        let xml = try XMLEncoder(rootName: "tag", options: opts)
            .encode(Tagged(id: "t1", label: "hello"))
        #expect(xml.contains("<tag id=\"t1\">"))
        #expect(xml.contains("<label>hello</label>"))
    }

    @Test func attributeStrategyRoundTrips() throws {
        let opts = XMLEncodeOptions(nodeStrategy: ["id": .attribute])
        let xml = try XMLEncoder(rootName: "tag", options: opts)
            .encode(Tagged(id: "t1", label: "hello"))
        let decoded = try XMLDecoder(options: XMLDecodeOptions(nodeStrategy: ["id": .attribute]))
            .decode(Tagged.self, from: xml)
        #expect(decoded == Tagged(id: "t1", label: "hello"))
    }

    @Test func missingAttributeThrowsWithThePath() throws {
        let xml = "<tag><label>hello</label></tag>"
        do {
            _ = try XMLDecoder(options: XMLDecodeOptions(nodeStrategy: ["id": .attribute]))
                .decode(Tagged.self, from: xml)
            Issue.record("expected a throw for the missing id attribute")
        } catch let e as XMLCodingError {
            #expect(e.path == ["tag", "id"])
        }
    }

    // MARK: - Text-content key

    @Test func textContentKeyEncodesAsCharacterData() throws {
        let opts = XMLEncodeOptions(textContentKey: "label")
        let xml = try XMLEncoder(rootName: "tag", options: opts)
            .encode(Tagged(id: "t1", label: "hello"))
        #expect(xml.contains("<tag id=\"t1\">hello</tag>") ||
                xml.contains("<tag><id>t1</id>hello</tag>"))
        // The label is character data, not a child element.
        #expect(!xml.contains("<label>"))
    }

    @Test func textContentKeyRoundTrips() throws {
        let opts = XMLEncodeOptions(textContentKey: "label")
        let xml = try XMLEncoder(rootName: "tag", options: opts)
            .encode(Tagged(id: "t1", label: "hello"))
        let decoded = try XMLDecoder(options: XMLDecodeOptions(textContentKey: "label"))
            .decode(Tagged.self, from: xml)
        #expect(decoded == Tagged(id: "t1", label: "hello"))
    }

    // MARK: - Date strategies

    @Test func dateSecondsSince1970IsTheDefault() throws {
        let date = Date(timeIntervalSince1970: 1765400000)
        let xml = try XMLEncoder(rootName: "d").encode(Dated(when: date))
        #expect(xml.contains("<when>1765400000"))
        let decoded = try XMLDecoder().decode(Dated.self, from: xml)
        #expect(decoded.when == date)
    }

    @Test func dateMillisecondsStrategy() throws {
        let encOpts = XMLEncodeOptions(dateEncodingStrategy: .millisecondsSince1970)
        let date = Date(timeIntervalSince1970: 1765400000)
        let xml = try XMLEncoder(rootName: "d", options: encOpts).encode(Dated(when: date))
        #expect(xml.contains("<when>1765400000000"))
        let decOpts = XMLDecodeOptions(dateDecodingStrategy: .millisecondsSince1970)
        let decoded = try XMLDecoder(options: decOpts).decode(Dated.self, from: xml)
        #expect(abs(decoded.when.timeIntervalSince1970 - 1765400000) < 0.001)
    }

    @Test func dateISO8601Strategy() throws {
        let encOpts = XMLEncodeOptions(dateEncodingStrategy: .iso8601)
        let date = Date(timeIntervalSince1970: 1765400000)
        let xml = try XMLEncoder(rootName: "d", options: encOpts).encode(Dated(when: date))
        #expect(xml.contains("-00-00T") || xml.contains("T"))
        let decOpts = XMLDecodeOptions(dateDecodingStrategy: .iso8601)
        let decoded = try XMLDecoder(options: decOpts).decode(Dated.self, from: xml)
        #expect(abs(decoded.when.timeIntervalSince1970 - 1765400000) < 1)
    }

    @Test func dateCustomStrategy() throws {
        let encOpts = XMLEncodeOptions(dateEncodingStrategy: .custom { _ in "CUSTOM" })
        let xml = try XMLEncoder(rootName: "d", options: encOpts).encode(Dated(when: Date()))
        #expect(xml.contains("<when>CUSTOM</when>"))
        let decOpts = XMLDecodeOptions(dateDecodingStrategy: .custom { _ in
            Date(timeIntervalSince1970: 42)
        })
        let decoded = try XMLDecoder(options: decOpts).decode(Dated.self, from: xml)
        #expect(decoded.when == Date(timeIntervalSince1970: 42))
    }

    @Test func badDateTextThrows() throws {
        let xml = "<d><when>not-a-date</when></d>"
        do {
            _ = try XMLDecoder().decode(Dated.self, from: xml)
            Issue.record("expected a throw for the bad date")
        } catch let e as XMLCodingError {
            #expect(e.message.contains("Date"))
        }
    }

    // MARK: - Data strategies

    @Test func dataBase64IsTheDefault() throws {
        let data = Data([1, 2, 3])
        let xml = try XMLEncoder(rootName: "d").encode(Blobbed(blob: data))
        #expect(xml.contains("<blob>AQID</blob>"))
        let decoded = try XMLDecoder().decode(Blobbed.self, from: xml)
        #expect(decoded.blob == data)
    }

    @Test func dataCustomStrategy() throws {
        let encOpts = XMLEncodeOptions(dataEncodingStrategy: .custom { $0.map { String($0) }.joined(separator: ",") })
        let xml = try XMLEncoder(rootName: "d", options: encOpts)
            .encode(Blobbed(blob: Data([1, 2, 3])))
        #expect(xml.contains("<blob>1,2,3</blob>"))
        let decOpts = XMLDecodeOptions(dataDecodingStrategy: .custom { text in
            Data(text.split(separator: ",").compactMap { UInt8($0) })
        })
        let decoded = try XMLDecoder(options: decOpts).decode(Blobbed.self, from: xml)
        #expect(decoded.blob == Data([1, 2, 3]))
    }

    @Test func badBase64Throws() throws {
        let xml = "<d><blob>!!!not-base64!!!</blob></d>"
        do {
            _ = try XMLDecoder().decode(Blobbed.self, from: xml)
            Issue.record("expected a throw for the bad base64")
        } catch let e as XMLCodingError {
            #expect(e.message.contains("Data"))
        }
    }

    // MARK: - Dictionaries

    @Test func dictionaryEncodesOneElementPerEntry() throws {
        let xml = try XMLEncoder(rootName: "s").encode(Scores(scores: ["b": 2, "a": 1, "c": 3]))
        #expect(xml.contains("<scores>"))
        #expect(xml.contains("<a>1</a>"))
        #expect(xml.contains("<b>2</b>"))
        #expect(xml.contains("<c>3</c>"))
    }

    @Test func dictionaryKeysAreSortedByDefault() throws {
        // Several runs must give identical output (deterministic).
        let dict: [String: Int] = ["z": 1, "a": 2, "m": 3]
        let first = try XMLEncoder(rootName: "s").encode(Scores(scores: dict))
        for _ in 0..<20 {
            #expect(try XMLEncoder(rootName: "s").encode(Scores(scores: dict)) == first)
        }
        // The sorted order puts <a> before <m> before <z>.
        let aIdx = first.range(of: "<a>")!.lowerBound
        let mIdx = first.range(of: "<m>")!.lowerBound
        let zIdx = first.range(of: "<z>")!.lowerBound
        #expect(aIdx < mIdx)
        #expect(mIdx < zIdx)
    }

    @Test func dictionaryRoundTrips() throws {
        let dict: [String: Int] = ["x": 10, "y": 20]
        let xml = try XMLEncoder(rootName: "s").encode(Scores(scores: dict))
        let decoded = try XMLDecoder().decode(Scores.self, from: xml)
        #expect(decoded.scores == dict)
    }

    @Test func dictionaryOfStructsRoundTrips() throws {
        struct Holder: Codable, Equatable { var items: [String: Point] }
        let dict: [String: Point] = ["p1": Point(x: 1, y: 2), "p2": Point(x: 3, y: 4)]
        let xml = try XMLEncoder(rootName: "h").encode(Holder(items: dict))
        #expect(xml.contains("<items>"))
        #expect(xml.contains("<p1>"))
        let decoded = try XMLDecoder().decode(Holder.self, from: xml)
        #expect(decoded.items == dict)
    }

    @Test func dictionaryMissingElementThrows() throws {
        let xml = "<s></s>"
        do {
            _ = try XMLDecoder().decode(Scores.self, from: xml)
            Issue.record("expected a throw for the missing scores element")
        } catch let e as XMLCodingError {
            #expect(e.path == ["s", "scores"])
        }
    }

    // MARK: - Nested model with everything together

    @Test func nestedModelRoundTripsWithEverything() throws {
        let encOpts = XMLEncodeOptions(nodeStrategy: ["id": .attribute])
        let decOpts = XMLDecodeOptions(nodeStrategy: ["id": .attribute])
        let value = Nested(id: "n1", text: "hello",
                           dict: ["a": 1, "b": 2],
                           when: Date(timeIntervalSince1970: 1765400000),
                           blob: Data([9, 8, 7]))
        let xml = try XMLEncoder(rootName: "nested", options: encOpts).encode(value)
        // The attribute mapping put id on the element.
        #expect(xml.contains("id=\"n1\""))
        // The dictionary became child elements.
        #expect(xml.contains("<dict>"))
        #expect(xml.contains("<a>1</a>"))
        // Date and Data round-tripped through their default strategies.
        let decoded = try XMLDecoder(options: decOpts).decode(Nested.self, from: xml)
        #expect(decoded == value)
    }
}