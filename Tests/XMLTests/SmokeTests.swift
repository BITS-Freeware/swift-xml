import XCTest
@testable import XML

final class SmokeTests: XCTestCase {
    func testVersion() {
        XCTAssertEqual(XML.version, "0.1.0-dev")
    }
    func testWorkingDirectory() {
        print("CWD: \(FileManager.default.currentDirectoryPath)")
    }
}
