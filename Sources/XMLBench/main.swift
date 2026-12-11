// XMLBench
// swift-xml
//
// The M7/M9 benchmark: parse a generated 50 MB document with the pull API,
// the push API, the chunked stream API, and the tree, recording times and
// memory. Run with `swift run -c release XMLBench`.
//
// Each mode runs in a FRESH child process, so its memory measurement is not
// polluted by the modes before it (a process's resident set never shrinks, and
// a high-water-mark peak would otherwise accumulate across modes). The parent
// generates the 50 MB document once to a temporary file, then spawns one child
// per mode; each child reads the file through the chunked source
// (FileByteSource, 64 KiB chunks), so the pull, push, and stream modes' memory
// follows the input consumed, not the document size. The tree mode retains
// every event, so it grows with the document. A scaling check parses 4x the
// input and reports whether it took less than 8x the time.
//
// Each child prints one line:
//
//   <mode>: <bytes> bytes, <events> events, <ms> ms, live RSS <n> MiB
//   (+<n> above baseline), peak RSS <n> MiB (+<n> above baseline)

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
/// macOS and Linux). `ru_maxrss` is the process's high-water mark and never
/// decreases.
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

/// Current resident set size in bytes. Unlike the peak, this falls when the
/// parser releases its buffers, so it measures the live footprint of a mode.
func currentRSS() -> Int {
    #if os(Linux)
    // Linux: /proc/self/statm's second field is resident pages.
    if let statm = try? String(contentsOfFile: "/proc/self/statm"),
       let residentPages = statm.split(separator: " ").dropFirst().first,
       let pages = Int(residentPages) {
        return pages * 4096
    }
    return peakRSS()
    #else
    var info = task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<task_basic_info>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_BASIC_INFO), $0, &count)
        }
    }
    if kr == KERN_SUCCESS {
        return Int(info.resident_size)
    }
    return peakRSS()
    #endif
}

let mb = 1_048_576.0

/// Run one mode in this process and print its measurement. `path` is the
/// document to parse; `mode` selects the API.
func runMode(_ mode: String, path: String, bytes: Int) {
    // The benchmark parses documents up to 4x 50 MB; raise the size limit so
    // the limit is not what is being measured.
    let config = XMLParserConfig(maxDocumentSize: 400 * 1_000_000)
    // Warm the allocator and measure the baseline.
    _ = try! XMLParser(bytes: Array("<a/>".utf8)).events()
    let peakBaseline = peakRSS()
    let currentBaseline = currentRSS()

    var events = 0
    let start = Date()
    do {
        switch mode {
        case "pull":
            let source = FileByteSource(path: path)
            let parser = XMLParser(source: source, config: config)
            while let _ = try parser.next() { events += 1 }
        case "push":
            let source = FileByteSource(path: path)
            let parser = XMLParser(source: source, config: config)
            try parser.parse { _ in events += 1 }
        case "stream":
            // Feed the file through FileByteSource (which maps it when the
            // platform supports it, avoiding per-chunk readData allocations)
            // so the stream mode measures the same input path as pull/push.
            let stream = XMLStreamParser(config: config)
            var source = FileByteSource(path: path)
            while true {
                let chunk = try source.nextChunk()
                if chunk.isEmpty { break }
                stream.feed(chunk)
            }
            stream.finish()
            while !stream.isFinished {
                if let _ = try stream.next() { events += 1; continue }
                if stream.isPaused { continue }
                break
            }
        case "tree":
            let source = FileByteSource(path: path)
            let parser = XMLParser(source: source, config: config)
            var collected: [XMLEvent] = []
            while let e = try parser.next() { collected.append(e) }
            let document = Document(events: collected)
            _ = document.root.children?.count ?? 0
            events = 0
        default:
            FileHandle.standardError.write(Data("unknown mode \(mode)\n".utf8))
            exit(2)
        }
    } catch {
        FileHandle.standardError.write(Data("\(mode) parse failed: \(error)\n".utf8))
        exit(1)
    }
    let ms = Date().timeIntervalSince(start) * 1000
    let current = currentRSS()
    let peak = peakRSS()
    print(String(format: "%@: %d bytes, %d events, %.0f ms, live RSS %.0f MiB (+%.0f above baseline), peak RSS %.0f MiB (+%.0f above baseline)",
                 mode, bytes, events, ms,
                 Double(current) / mb, Double(current - currentBaseline) / mb,
                 Double(peak) / mb, Double(peak - peakBaseline) / mb))
}

/// Spawn one child process per mode so each mode's memory is measured in a
/// fresh process. Returns the child's exit status, OR-ed across modes.
func runChildMode(_ mode: String, docPath: String, bytes: Int) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = ["--mode", mode, "--doc", docPath, "--bytes", String(bytes)]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        FileHandle.standardError.write(Data("could not run \(mode): \(error)\n".utf8))
        return 1
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if let out = String(data: data, encoding: .utf8) {
        FileHandle.standardOutput.write(Data(out.utf8))
    }
    return process.terminationStatus
}

let args = Array(CommandLine.arguments.dropFirst())

// Child mode: run one mode and exit.
if let i = args.firstIndex(of: "--mode"), i + 1 < args.count {
    let mode = args[i + 1]
    var docPath = ""
    var bytes = 0
    if let j = args.firstIndex(of: "--doc"), j + 1 < args.count { docPath = args[j + 1] }
    if let j = args.firstIndex(of: "--bytes"), j + 1 < args.count { bytes = Int(args[j + 1]) ?? 0 }
    runMode(mode, path: docPath, bytes: bytes)
    exit(0)
}

// Parent: generate the document, then run each mode in a fresh child.
let targetBytes = 50 * 1_000_000
let doc = generateDocument(targetBytes: targetBytes)
let bytes = doc.count
let tmpPath = FileManager.default.temporaryDirectory
    .appendingPathComponent("swift-xml-bench.xml").path
try! doc.write(to: URL(fileURLWithPath: tmpPath))

var status: Int32 = 0
for mode in ["pull", "push", "stream", "tree"] {
    status |= runChildMode(mode, docPath: tmpPath, bytes: bytes)
}

// Scaling check: parse 4x the input in a fresh child and compare its time to
// the 1x pull time, each measured in its own process.
let scaleBytes = 4 * targetBytes
let scaleDoc = generateDocument(targetBytes: scaleBytes)
let scalePath = FileManager.default.temporaryDirectory
    .appendingPathComponent("swift-xml-bench-4x.xml").path
try! scaleDoc.write(to: URL(fileURLWithPath: scalePath))

/// Run a mode in a child and pull its millisecond time out of the output line.
func runModeTimed(_ mode: String, path: String, bytes: Int) -> Double {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = ["--mode", mode, "--doc", path, "--bytes", String(bytes)]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try? process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let line = String(data: data, encoding: .utf8) ?? ""
    if let msRange = line.range(of: #", ([0-9]+) ms"#, options: .regularExpression) {
        let digits = line[msRange].dropFirst(2).dropLast(3)
        return Double(digits) ?? 0
    }
    return 0
}
let oneX = runModeTimed("pull", path: tmpPath, bytes: bytes)
let fourX = runModeTimed("pull", path: scalePath, bytes: scaleBytes)
let ratio = oneX > 0 ? fourX / oneX : 0
print(String(format: "scale: %d bytes vs %d bytes: %.0f ms vs %.0f ms (%.1fx; under 8x: %@)",
             scaleBytes, targetBytes, fourX, oneX, ratio, ratio < 8 ? "yes" : "NO"))

// Clean up the temporary files.
try? FileManager.default.removeItem(atPath: tmpPath)
try? FileManager.default.removeItem(atPath: scalePath)
exit(status)