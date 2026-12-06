import XCTest
@testable import XML

/// Regression test for the M2 namespace well-formedness rules (Decision 0004).
/// Each of these eduni NS1.0 cases is `not-wf`, so the parser must reject it.
/// The conformance harness enforces this too, but this focused test names the
/// rule each case exercises.
final class NS10NotWellFormedTests: XCTestCase {
    /// The 14 not-wf cases from Decision 0004, by their file number.
    private static let notWellFormed = [
        "013", "014", "015", "016", // QName syntax
        "042", // PI target with a colon
        "023", // 1.1-style unbinding
        "025", "026", // unbound element/attribute prefix
        "029", "030", "031", "032", "033", // reserved prefix/URI bindings
        "036", // duplicate attribute by expanded name
    ]

    func testAllNotWellFormedCasesAreRejected() throws {
        let dir = "Tests/Conformance/xmlconf/eduni/namespaces/1.0"
        for n in Self.notWellFormed {
            let path = "\(dir)/\(n).xml"
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let parser = try XMLParser(bytes: [UInt8](data))
            XCTAssertThrowsError(try Array(parser.events()),
                                 "case \(n) is not-wf and must be rejected") { error in
                XCTAssertTrue(error is XMLParserError,
                              "case \(n) must throw XMLParserError, got \(error)")
            }
        }
    }
}
