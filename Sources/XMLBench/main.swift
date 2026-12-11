// XMLBench
// swift-xml
//
// The M7 benchmark: parse a generated 50 MB document with the pull API,
// the push API, and the tree, recording times and peak memory. Run with
// `swift run -c release XMLBench`; prints one line per mode:
//
//   <mode>: <bytes> bytes, <events> events, <ms> ms, <rss> MiB peak RSS
//
// The document is generated in memory (a wide, deep tree with text and
// attributes) so the benchmark is hermetic and reproducible.

import Foundation
import XML

/// Generate a document of roughly `targetBytes` bytes: nested elements
/// with attributes, text, CDATA, and a comment, repeated to fill the size.
func generateDocument(targetBytes: Int) -> [UInt8] {
    // One record: an element with two attributes, text, and a CDATA section.
    // Roughly 150 bytes each; ~340k records for 50 MB.
    let header = "<rec attr1=\"1234567890\" attr2=\"abcdefghij\">"
    let text = "The quick brown fox jumps over the lazy dog. "
    let cdata = "<![CDATA[some <![CDATA[ inner ]]]> data here]"
    var out = Data()
    out.append(contentsOf: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n".utf8)
    out.append(contentsOf: "<doc>\n".utf8)
    var i = 0
    while out.count < targetBytes {
        out.append(contentsOf: header.utf8)
        out.append(contentsOf: text.utf8)
        out.append(contentsOf: cdata.utf8)
        out.append(contentsOf: "</rec>\n".utf8)
        i += 1
    }
    out.append(contentsOf: "</doc>\n".utf8)
    return [UInt8](out)
}

/// Peak resident set size in bytes, via getrusage (POSIX, available on
/// macOS and Linux).
func peakRSS() -> Int {
    var usage = rusage()
    // RUSAGE_SELF is an Int32 on Linux and an enum on Darwin.
    #if os(Linux)
    _ = getrusage(1 /* RUSAGE_SELF */, &usage)
    #else
    _ = getrusage(RUSAGE_SELF, &usage)
    #endif
    #if os(Linux)
    return Int(usage.ru_maxrss) * 1024
    #else
    return Int(usage.ru_maxrss)
    #endif
}

func report(_ mode: String, _ bytes: Int, _ events: Int, _ start: Date, _ rssStart: Int) {
    let ms = Date().timeIntervalSince(start) * 1000
    let rss = peakRSS()
    let mb = Double(rss) / 1_048_576
    let startMB = Double(rssStart) / 1_048_576
    print(String(format: "%@: %d bytes, %d events, %.0f ms, peak RSS %.0f MiB (baseline %.0f MiB)",
                 mode, bytes, events, ms, mb, startMB))
}

let targetBytes = 50 * 1_000_000
let doc = generateDocument(targetBytes: targetBytes)
let bytes = doc.count

// Warm the allocator and measure a baseline RSS.
_ = try! XMLParser(bytes: Array("<a/>".utf8)).events()
let rssBaseline = peakRSS()

// Pull API: iterate events, counting them.
var pullStart = Date()
var pullEvents = 0
do {
    let parser = try XMLParser(bytes: doc)
    while let _ = try parser.next() { pullEvents += 1 }
} catch {
    FileHandle.standardError.write(Data("pull parse failed: \(error)\n".utf8))
    exit(1)
}
report("pull", bytes, pullEvents, pullStart, rssBaseline)

// Push API: feed every event to a handler, counting them.
var pushStart = Date()
var pushEvents = 0
do {
    let parser = try XMLParser(bytes: doc)
    try parser.parse { _ in pushEvents += 1 }
} catch {
    FileHandle.standardError.write(Data("push parse failed: \(error)\n".utf8))
    exit(1)
}
report("push", bytes, pushEvents, pushStart, rssBaseline)

// Tree: build the document tree.
var treeStart = Date()
do {
    let parser = try XMLParser(bytes: doc)
    var events: [XMLEvent] = []
    while let e = try parser.next() { events.append(e) }
    let document = Document(events: events)
    // Touch the tree so it is not optimized away.
    _ = document.root.children?.count ?? 0
} catch {
    FileHandle.standardError.write(Data("tree build failed: \(error)\n".utf8))
    exit(1)
}
report("tree", bytes, 0, treeStart, rssBaseline)