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

struct NoParser: ConformanceParser {
    func parse(_ c: ConformanceCase, root: String) throws -> ConformanceOutcome {
        .notImplemented
    }
}

var args = Array(CommandLine.arguments.dropFirst())
var root = "Tests/Conformance/xmlconf"
var expectedPath = "Tests/Conformance/expected-failures.txt"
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
if !args.isEmpty {
    FileHandle.standardError.write("error: unknown argument(s): \(args.joined(separator: " "))\n".data(using: .utf8)!)
    exit(2)
}

let catalog = ConformanceCatalog(root: root)
let expected = try ConformanceHarness.loadExpectedFailures(path: expectedPath)
let harness = ConformanceHarness(catalog: catalog, expectedFailures: expected)

let results = try harness.run(parser: NoParser())
let counts = ConformanceHarness.counts(results)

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
