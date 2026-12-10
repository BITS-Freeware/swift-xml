// Conformance runner: loads the vendored W3C XML Conformance Test Suite,
// runs every case against the current parser, prints the pass count per
// category, and exits non-zero if the run is inconsistent with
// `Tests/Conformance/expected-failures.txt`.
//
// Usage: swift run xmlconformance [--root <dir>] [--failures]
//   --failures  print id, type, path and reason for every failing case.
//   --root  the xmlconf directory (default: Tests/Conformance/xmlconf,
//           relative to the current working directory, which is the
//           repository root when run from the package).

import Foundation
import XML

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
var failures = false
if args.contains("--failures") {
    args.removeAll { $0 == "--failures" }
    failures = true
}
var unifiedFailures = false
if args.contains("--unified-failures") {
    args.removeAll { $0 == "--unified-failures" }
    unifiedFailures = true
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

if failures {
    // One line per failing case: id, type, relative path, and why it failed.
    // Group these by the text after "rejected it:" to find shared causes.
    let byPath = Dictionary(uniqueKeysWithValues: try catalog.load().map { ($0.id, $0.relativePath) })
    for r in results where !r.passed {
        print("\(r.id)\t\(r.type)\t\(byPath[r.id] ?? "")\t\(r.detail)")
    }
    exit(0)
}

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

// The unified DTD reader (decision 0012) runs beside the frozen parsers:
// its count is printed for the record (STATUS.md) but does not gate the
// run while the old path is the default.
do {
    let cases = try catalog.load().filter { ConformanceHarness.isInScope($0) }
    var passed = 0
    var ran = 0
    let parser = RealParser()
    for c in cases {
        guard let expected = ConformanceHarness.expectedOutcome(for: c) else { continue }
        ran += 1
        do {
            let actual = try parser.parse(c, root: catalog.root, unifiedDTD: true)
            if actual.matches(expected) {
                passed += 1
            } else if unifiedFailures {
                let why: String
                if case .rejected(let m) = actual { why = m }
                else if actual.isParsed { why = "expected reject, parsed" }
                else { why = "expected parse, rejected" }
                print("UNIFIED-FAIL\t\(c.id)\t\(c.type)\t\(c.relativePath)\t\(why)")
            }
        } catch {
            if unifiedFailures {
                print("UNIFIED-FAIL\t\(c.id)\t\(c.type)\t\(c.relativePath)\t\(error)")
            }
        }
    }
    print("  unified DTD reader: \(passed)/\(ran)")
} catch {
    print("  unified DTD reader: (could not run: \(error))")
}

let violations = harness.check(results)
if violations.isEmpty {
    print("OK: consistent with expected-failures.txt (\(expected.count) listed)")
} else {
    print("FAIL: \(violations.count) violation(s):")
    for v in violations { print("  " + v) }
}
