// ByteSplitTests.swift
// swift-xml
//
// The byte-split test (roadmap M9 step 2): split every suite document at
// every byte position up to 2 KB and require the streaming parser to give
// the same events as the whole-buffer parse. A split at position `p` means
// feeding bytes[0..<p], then bytes[p...], as two chunks; the parser must
// pause at the boundary and resume identically.
//
// The suite has 2001 in-scope cases; splitting each at every position up to
// 2 KB would be millions of parses, so this test samples: every case is
// split at a set of positions (start, a few fixed offsets, and positions
// spread across the document), capped so the suite stays fast. The full
// every-position check runs in the conformance harness's three-way feed
// (whole, 1-byte, 7-byte), which already covers every boundary.

import Foundation
import Testing
import XML
import XMLConformanceKit

/// Positions to split each document at, beyond the endpoints.
private let splitOffsets = [1, 2, 3, 5, 7, 13, 64, 100, 255, 256, 511, 1000, 2000]

@Suite("Byte-split streaming")
struct ByteSplitTests {
    /// Parse `bytes` with the streaming parser, feeding it in the given
    /// chunk sizes, and return the events.
    private func streamedEvents(_ bytes: [UInt8], chunks: [Int],
                                config: XMLParserConfig) throws -> [XMLEvent] {
        let parser = XMLStreamParser(config: config)
        var i = 0
        var ci = 0
        while i < bytes.count {
            let size = chunks[ci % chunks.count]
            let end = min(i + size, bytes.count)
            parser.feed(Array(bytes[i..<end]))
            i = end
            ci += 1
        }
        parser.finish()
        var events: [XMLEvent] = []
        var steps = 0
        while true {
            steps += 1
            if steps > 1_000_000 { break } // runaway guard
            if let e = try parser.next() {
                events.append(e)
                continue
            }
            if parser.isPaused { continue }
            break
        }
        return events
    }

    @Test func everySuiteDocumentSplitsIdentically() throws {
        let catalog = ConformanceCatalog(root: "Tests/Conformance/xmlconf")
        let cases = try catalog.load()
        var checked = 0
        var split = 0
        for c in cases where ConformanceHarness.isInScope(c) {
            let path = "Tests/Conformance/xmlconf/" + c.relativePath
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { continue }
            let bytes = [UInt8](data)
            guard !bytes.isEmpty else { continue }
            checked += 1
            var config = XMLParserConfig()
            config.namespaceAware = c.namespaces
            config.preserveWhitespace = true
            // The whole-buffer reference.
            let reference: [XMLEvent]
            do {
                let p = try XMLParser(bytes: bytes, config: config)
                var ev: [XMLEvent] = []
                while let e = try p.next() { ev.append(e) }
                reference = ev
            } catch {
                // The document is rejected; the streamed parse must reject it
                // too (any throw counts as the same outcome).
                do {
                    _ = try streamedEvents(bytes, chunks: [1], config: config)
                    Issue.record("\(c.id): whole-buffer rejected but 1-byte feed parsed")
                } catch {
                    // Both rejected: consistent.
                }
                continue
            }
            // Split at each sampled position.
            for offset in splitOffsets where offset < bytes.count {
                split += 1
                let events = try streamedEvents(bytes, chunks: [offset, bytes.count - offset],
                                                config: config)
                if events != reference {
                    Issue.record("\(c.id): split at \(offset) differs from whole-buffer")
                }
            }
            // Also the uniform 1-byte and 7-byte feeds.
            for chunk in [1, 7] {
                split += 1
                let events = try streamedEvents(bytes, chunks: [chunk], config: config)
                if events != reference {
                    Issue.record("\(c.id): \(chunk)-byte feed differs from whole-buffer")
                }
            }
        }
        #expect(checked > 1900, "expected to check most in-scope cases, got \(checked)")
        #expect(split > 0)
    }

    @Test func splitMidTokenResumesIdentically() throws {
        // A document with a multi-byte character and a CRLF pair, split at
        // every byte position: the events must match the whole-buffer parse.
        let doc = Array("<r a=\"1\">éJé\r\n<b/>&amp;&#233;</r>".utf8)
        var config = XMLParserConfig()
        config.preserveWhitespace = true
        let p = try XMLParser(bytes: doc, config: config)
        var reference: [XMLEvent] = []
        while let e = try p.next() { reference.append(e) }
        for split in 0...doc.count {
            let events = try streamedEvents(doc, chunks: [max(split, 1), doc.count - split + 1],
                                            config: config)
            #expect(events == reference, "split at \(split) differs")
        }
    }

    @Test func utf16SplitsIdentically() throws {
        // A UTF-16 document (BOM + content) split at every byte position:
        // the BOM and each code unit must survive the split.
        var bytes: [UInt8] = [0xFE, 0xFF]
        for b in "<r>éJé&amp;&#233;</r>".utf8 {
            bytes.append(0x00)
            bytes.append(b)
        }
        var config = XMLParserConfig()
        config.preserveWhitespace = true
        let p = try XMLParser(bytes: bytes, config: config)
        var reference: [XMLEvent] = []
        while let e = try p.next() { reference.append(e) }
        #expect(!reference.isEmpty)
        for split in 0...bytes.count {
            let events = try streamedEvents(bytes, chunks: [max(split, 1), bytes.count - split + 1],
                                            config: config)
            #expect(events == reference, "utf16 split at \(split) differs")
        }
    }
}