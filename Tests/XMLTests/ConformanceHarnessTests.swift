import XCTest
import XML
import XMLConformanceKit

final class ConformanceHarnessTests: XCTestCase {
    private let root = "Tests/Conformance/xmlconf"
    private let expectedPath = "Tests/Conformance/expected-failures.txt"

    private func harness() throws -> ConformanceHarness {
        let catalog = ConformanceCatalog(root: root)
        let expected = try ConformanceHarness.loadExpectedFailures(path: expectedPath)
        return ConformanceHarness(catalog: catalog, expectedFailures: expected)
    }

    /// The expected-failures list must cover exactly the cases that fail
    /// when the real parser is run over the suite.
    func testHarnessMatchesExpectedFailures() throws {
        let h = try harness()
        let results = try h.run(parser: RealParser())
        let violations = h.check(results)
        XCTAssertTrue(violations.isEmpty,
                      "harness/expected-failures mismatch:\n" + violations.prefix(20).joined(separator: "\n"))
    }

    /// The list must not contain IDs that are not in the catalog.
    func testExpectedFailuresIDsExist() throws {
        let h = try harness()
        let cases = try h.catalog.load()
        let ids = Set(cases.map { $0.id })
        let unknown = h.expectedFailures.keys.filter { !ids.contains($0) }
        XCTAssertTrue(unknown.isEmpty, "unknown IDs in expected-failures.txt: \(unknown.prefix(10))")
    }

    /// The expected-failures file must have a reason on every entry line.
    func testExpectedFailuresHaveReasons() throws {
        let raw = try String(contentsOfFile: expectedPath, encoding: .utf8)
        var missing: [String] = []
        for line in raw.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            if t.firstIndex(of: ":") == nil { missing.append(t) }
        }
        XCTAssertTrue(missing.isEmpty, "entries without a reason: \(missing.prefix(10))")
    }

    /// A parser that rejects everything must fail every valid/invalid case
    /// and pass every not-wf/error case.
    func testRejectingParser() throws {
        let h = try harness()
        let results = try h.run(parser: RejectAllParser())
        let counts = ConformanceHarness.counts(results)
        XCTAssertEqual(counts["valid"]?.0, 0)
        XCTAssertEqual(counts["invalid"]?.0, 0)
        XCTAssertEqual(counts["not-wf"]?.0, counts["not-wf"]?.1)
        XCTAssertEqual(counts["error"]?.0, counts["error"]?.1)
    }

    /// A parser that parses everything must fail every not-wf case and
    /// pass every valid/invalid case. `error` cases are out of the gate
    /// (decision 0013): XML 1.0 makes reporting an error optional, so a
    /// parsing processor counts them as passing.
    func testParsingParser() throws {
        let h = try harness()
        let results = try h.run(parser: ParseAllParser())
        let counts = ConformanceHarness.counts(results)
        XCTAssertEqual(counts["valid"]?.0, counts["valid"]?.1)
        XCTAssertEqual(counts["invalid"]?.0, counts["invalid"]?.1)
        XCTAssertEqual(counts["not-wf"]?.0, 0)
        XCTAssertEqual(counts["error"]?.0, counts["error"]?.1)
    }

    /// A listed case that starts passing must be reported as a violation.
    /// `not-wf-sa-001` is a not-wf case, so it passes when the parser
    /// rejects it — use a rejecting parser.
    func testListedCaseThatPassesIsAViolation() throws {
        let catalog = ConformanceCatalog(root: root)
        let h = ConformanceHarness(catalog: catalog, expectedFailures: ["not-wf-sa-001": "test"])
        let results = try h.run(parser: RejectAllParser())
        let violations = h.check(results)
        XCTAssertTrue(violations.contains { $0.hasPrefix("not-wf-sa-001:") },
                      "expected a violation for not-wf-sa-001")
    }

    func testVersionOneOneCaseIsOutOfScope() throws {
        // The E50 line-endings erratum carries VERSION="1.1" and tests XML
        // 1.1 behaviour; the XML 1.0 parser must not be held to it.
        let c = ConformanceCase(id: "rmt-e2e-50", type: "valid", uri: "x.xml",
                                base: "", entities: "none", output: nil, output3: nil,
                                namespaces: false, recommendation: "XML1.0-errata2e",
                                version: "1.1", edition: nil, sections: "",
                                description: "", relativePath: "x.xml")
        XCTAssertFalse(ConformanceHarness.isInScope(c),
                       "VERSION=1.1 cases are out of scope")
        let c10 = ConformanceCase(id: "x", type: "valid", uri: "x.xml",
                                  base: "", entities: "none", output: nil, output3: nil,
                                  namespaces: false, recommendation: "XML1.0-errata2e",
                                  version: "1.0", edition: nil, sections: "",
                                  description: "", relativePath: "x.xml")
        XCTAssertTrue(ConformanceHarness.isInScope(c10),
                      "VERSION=1.0 cases are in scope")
    }
}

/// M0: no parser yet. Every case fails with "no parser yet".
struct NoParser: ConformanceParser {
    func parse(_ c: ConformanceCase, root: String) throws -> ConformanceOutcome {
        .notImplemented
    }
}

/// Test double: rejects every document.
struct RejectAllParser: ConformanceParser {
    func parse(_ c: ConformanceCase, root: String) throws -> ConformanceOutcome {
        .rejected("test double rejects everything")
    }
}

/// Test double: parses every document.
struct ParseAllParser: ConformanceParser {
    func parse(_ c: ConformanceCase, root: String) throws -> ConformanceOutcome {
        .parsed
    }
}
