import XCTest
@testable import XML

final class SmokeTests: XCTestCase {
    func testWorkingDirectory() {
        print("CWD: \(FileManager.default.currentDirectoryPath)")
    }
}