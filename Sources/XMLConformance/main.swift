// Conformance runner: loads the vendored W3C XML Conformance Test Suite,
// runs every case against the current parser, prints the pass count per
// category, and exits non-zero if the run is inconsistent with
// `Tests/Conformance/expected-failures.txt`.
//
// Usage: swift run xmlconformance [--root <dir>]
//   --root  the xmlconf directory (default: Tests/Conformance/xmlconf,
//           relative to the current working directory, which is the
//           repository root when run from the package).

import Foundation
import XML

/// Runs the real pull parser over a conformance case: reads the case file,
/// decodes it, and drains the event stream to the end. A document that parses
/// to the end without throwing is `.parsed`; a thrown `XMLParserError` is
/// `.rejected` with its message.
struct RealParser: ConformanceParser {
    func parse(_ c: ConformanceCase, root: String) throws -> ConformanceOutcome {
        let path = root + "/" + c.relativePath
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            return .rejected("could not read case file: \(error)")
        }
        let bytes = [UInt8](data)
        do {
            let parser = try XMLParser(bytes: bytes)
            while try parser.next() != nil {}
            return .parsed
        } catch let e as XMLParserError {
            return .rejected(e.message)
        }
    }
}

var args = Array(CommandLine.arguments.dropFirst())
var root = "Tests/Conformance/xmlconf"
var expectedPath = "Tests/Conformance/expected-failures.txt"
var tsv = false
var cases = false
while let i = args.firstIndex(of: "--root") {
    args.remove(at: i)
    guard i < args.count else {
        FileHandle.standardError.write("error: --root needs a value\n".data(using: .utf8)!)
        exit(2)
    }
    root = args.remove(at: i)
}
while let i = args.firstIndex(of: "--expected") {
    args.remove(at: i)
    guard i < args.count else {
        FileHandle.standardError.write("error: --expected needs a value\n".data(using: .utf8)!)
        exit(2)
    }
    expectedPath = args.remove(at: i)
}
if args.contains("--tsv") {
    args.removeAll { $0 == "--tsv" }
    tsv = true
}
if args.contains("--cases") {
    args.removeAll { $0 == "--cases" }
    cases = true
}
if !args.isEmpty {
    FileHandle.standardError.write("error: unknown argument(s): \(args.joined(separator: " "))\n".data(using: .utf8)!)
    exit(2)
}

let catalog = ConformanceCatalog(root: root)
let expected = try ConformanceHarness.loadExpectedFailures(path: expectedPath)
let harness = ConformanceHarness(catalog: catalog, expectedFailures: expected)

if cases {
    // Dump the catalog: id, type, relativePath, recommendation, description.
    for c in (try! catalog.load()) {
        print("\(c.id)\t\(c.type)\t\(c.relativePath)\t\(c.recommendation)\t\(c.description)")
    }
    exit(0)
}

let results = try harness.run(parser: RealParser())
let counts = ConformanceHarness.counts(results)

if tsv {
    // Machine-readable per-case report: id, type, passed, hasDOCTYPE.
    // hasDOCTYPE is computed from the case file's raw bytes (any encoding),
    // so it is independent of the parser's own DOCTYPE handling.
    let cases = try catalog.load()
    let byID: [String: ConformanceCase] = Dictionary(uniqueKeysWithValues: cases.map { ($0.id, $0) })
    for r in results {
        var hasDTD = "no"
        if let c = byID[r.id], let data = try? Data(contentsOf: URL(fileURLWithPath: root + "/" + c.relativePath)) {
            // ASCII "DOCTYPE" appears as a byte sequence in UTF-8, and with
            // NUL bytes interleaved in UTF-16-LE (low,high) and UTF-16-BE
            // (high,low). Build all three and search the raw bytes.
            let ascii = [UInt8]("DOCTYPE".utf8)
            var le: [UInt8] = [], be: [UInt8] = []
            for b in ascii { le.append(b); le.append(0); be.append(0); be.append(b) }
            func contains(_ seq: [UInt8]) -> Bool {
                guard !seq.isEmpty, data.count >= seq.count else { return false }
                for start in 0...(data.count - seq.count) {
                    var ok = true
                    for k in 0..<seq.count where data[start + k] != seq[k] { ok = false; break }
                    if ok { return true }
                }
                return false
            }
            if contains(ascii) || contains(le) || contains(be) { hasDTD = "yes" }
        }
        let rec = byID[r.id]?.recommendation ?? ""
        print("\(r.id)\t\(r.type)\t\(r.passed ? "pass" : "fail")\t\(hasDTD)\t\(rec)")
    }
    exit(0)
}

print("Conformance suite: \(results.count) cases")
for type in counts.keys.sorted() {
    let (passed, total) = counts[type]!
    print("  \(type): \(passed)/\(total)")
}
let totalPassed = results.filter { $0.passed }.count
print("  total: \(totalPassed)/\(results.count)")

let violations = harness.check(results)
if violations.isEmpty {
    print("OK: consistent with expected-failures.txt (\(expected.count) listed)")
} else {
    print("FAIL: \(violations.count) violation(s):")
    for v in violations.prefix(20) { print("  " + v) }
    if violations.count > 20 { print("  ... and \(violations.count - 20) more") }
    exit(1)
}
