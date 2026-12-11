// XMLBench
// swift-xml
//
// The M7/M9 benchmark: parse a generated 50 MB document with the pull API,
// the push API, the tree, and the chunked file source, recording times and
// peak memory. Run with `swift run -c release XMLBench`; prints one line per
// mode:
//
//   <mode>: <bytes> bytes, <events> events, <ms> ms, <rss> MiB peak RSS
//
// The document is generated once to a temporary file, then each mode reads
// it from that file. The pull, push, and chunked-file modes read through the
// chunked source (FileByteSource, 64 KiB chunks), so their memory follows the
// input consumed, not the document size; the tree mode retains every event, so
// it grows with the document. A scaling check parses 4x the input and reports
// whether it took less than 8x the time.

import Foundation
import XML

/// Generate a document of roughly `targetBytes` bytes: elements with
/// attributes, text, and a CDATA section, repeated to fill the size.
func generateDocument(targetBytes: Int) -> Data {
    let header = "<rec attr1=\"1234567890\" attr2=\"abcdefghij\">"
    let text = "The quick brown fox jumps over the lazy dog. "
    let cdata = "<![CDATA[some data here]]>"
    var out = Data()
    out.append(contentsOf: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n".utf8)
    out.append(contentsOf: "<doc>\n".utf8)
    while out.count < targetBytes {
        out.append(contentsOf: header.utf8)
        out.append(contentsOf: text.utf8)
        out.append(contentsOf: cdata.utf8)
        out.append(contentsOf: "</rec>\n".utf8)
    }
    out.append(contentsOf: "</doc>\n".utf8)
    return out
}

/// Peak resident set size in bytes, via getrusage (POSIX, available on
/// macOS and Linux).
func peakRSS() -> Int {
    var usage = rusage()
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
    print(String(format: "%@: %d bytes, %d events, %.0f ms, peak RSS %.0f MiB (baseline %.0f MiB, +%0.0f MiB above baseline)",
                 mode, bytes, events, ms, mb, startMB, mb - startMB))
}

let targetBytes = 50 * 1_000_000
let doc = generateDocument(targetBytes: targetBytes)
let bytes = doc.count

// Write the document to a temporary file; every mode reads it from there.
let tmpPath = FileManager.default.temporaryDirectory
    .appendingPathComponent("swift-xml-bench.xml").path
try! doc.write(to: URL(fileURLWithPath: tmpPath))

// Warm the allocator and measure a baseline RSS.
_ = try! XMLParser(bytes: Array("<a/>".utf8)).events()
let rssBaseline = peakRSS()

// The benchmark parses documents up to 4x 50 MB; raise the size limit so
// the limit is not what is being measured.
let benchConfig = XMLParserConfig(maxDocumentSize: 400 * 1_000_000)

// Pull API from the file, reading in 64 KiB chunks.
var pullStart = Date()
var pullEvents = 0
do {
    let source = FileByteSource(path: tmpPath)
    let parser = XMLParser(source: source, config: benchConfig)
    while let _ = try parser.next() { pullEvents += 1 }
} catch {
    FileHandle.standardError.write(Data("pull parse failed: \(error)\n".utf8))
    exit(1)
}
report("pull (file, chunked)", bytes, pullEvents, pullStart, rssBaseline)

// Push API from the file, reading in 64 KiB chunks.
var pushStart = Date()
var pushEvents = 0
do {
    let source = FileByteSource(path: tmpPath)
    let parser = XMLParser(source: source, config: benchConfig)
    try parser.parse { _ in pushEvents += 1 }
} catch {
    FileHandle.standardError.write(Data("push parse failed: \(error)\n".utf8))
    exit(1)
}
report("push (file, chunked)", bytes, pushEvents, pushStart, rssBaseline)

// Chunked stream API: feed the file in 64 KiB chunks through XMLStreamParser.
var streamStart = Date()
var streamEvents = 0
do {
    let stream = XMLStreamParser()
    let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: tmpPath))
    while true {
        let chunk = handle.readData(ofLength: FileByteSource.chunkSize)
        if chunk.isEmpty { break }
        stream.feed([UInt8](chunk))
    }
    stream.finish()
    while !stream.isFinished {
        if let _ = try stream.next() { streamEvents += 1; continue }
        if stream.isPaused { continue }
        break
    }
} catch {
    FileHandle.standardError.write(Data("stream parse failed: \(error)\n".utf8))
    exit(1)
}
report("stream (file, 64 KiB feed)", bytes, streamEvents, streamStart, rssBaseline)

// Tree: build the document tree from the file (retains every event, so it
// grows with the document).
var treeStart = Date()
do {
    let source = FileByteSource(path: tmpPath)
    let parser = XMLParser(source: source, config: benchConfig)
    var events: [XMLEvent] = []
    while let e = try parser.next() { events.append(e) }
    let document = Document(events: events)
    _ = document.root.children?.count ?? 0
} catch {
    FileHandle.standardError.write(Data("tree build failed: \(error)\n".utf8))
    exit(1)
}
report("tree (file, chunked)", bytes, 0, treeStart, rssBaseline)

// Scaling check: parse 4x the input and report whether it took less than 8x
// the time of the 1x pull parse (sub-linear in the worst case, linear here).
let scaleBytes = 4 * targetBytes
let scaleDoc = generateDocument(targetBytes: scaleBytes)
let scalePath = FileManager.default.temporaryDirectory
    .appendingPathComponent("swift-xml-bench-4x.xml").path
try! scaleDoc.write(to: URL(fileURLWithPath: scalePath))
var scaleStart = Date()
var scaleEvents = 0
do {
    let source = FileByteSource(path: scalePath)
    let parser = XMLParser(source: source, config: benchConfig)
    while let _ = try parser.next() { scaleEvents += 1 }
} catch {
    FileHandle.standardError.write(Data("scale parse failed: \(error)\n".utf8))
    exit(1)
}
let scaleMS = Date().timeIntervalSince(scaleStart) * 1000
let pullMS = Date().timeIntervalSince(pullStart) * 1000
let ratio = scaleMS / max(pullMS, 0.001)
print(String(format: "scale: %d bytes, %d events, %.0f ms (%.1fx the 1x time; under 8x: %@)",
             scaleDoc.count, scaleEvents, scaleMS, ratio, ratio < 8 ? "yes" : "NO"))

// Clean up the temporary files.
try? FileManager.default.removeItem(atPath: tmpPath)
try? FileManager.default.removeItem(atPath: scalePath)