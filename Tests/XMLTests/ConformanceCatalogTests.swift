import XCTest
import XML
import XMLConformanceKit

final class ConformanceCatalogTests: XCTestCase {
    private func load() throws -> [ConformanceCase] {
        try ConformanceCatalog.vendored().load()
    }

    func testLoadsAllCases() throws {
        let cases = try load()
        // The vendored xmlts20130923 suite has 2585 active TEST elements.
        // (One TEST, ibm-1-1-not-wf-P02-ibm02n13, is commented out in the
        // upstream file, so a naive grep overcounts by one.)
        XCTAssertEqual(cases.count, 2585, "expected 2585 cases, got \(cases.count)")
    }

    func testCaseTypes() throws {
        let cases = try load()
        var counts: [String: Int] = [:]
        for c in cases { counts[c.type, default: 0] += 1 }
        XCTAssertEqual(counts["valid"] ?? 0, 812)
        XCTAssertEqual(counts["invalid"] ?? 0, 242)
        XCTAssertEqual(counts["not-wf"] ?? 0, 1498)
        XCTAssertEqual(counts["error"] ?? 0, 33)
    }

    func testIDsAreUnique() throws {
        let cases = try load()
        let ids = Set(cases.map { $0.id })
        XCTAssertEqual(ids.count, cases.count, "duplicate case IDs found")
    }

    func testResolvedPathsExist() throws {
        let cases = try load()
        let fm = FileManager.default
        let root = "Tests/Conformance/xmlconf"
        var missing: [String] = []
        for c in cases {
            let path = root + "/" + c.relativePath
            if !fm.fileExists(atPath: path) { missing.append(c.id + " -> " + c.relativePath) }
        }
        XCTAssertEqual(missing.count, 0, "missing case files: \(missing.prefix(10))")
    }
}
