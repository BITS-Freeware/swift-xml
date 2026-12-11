// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "swift-xml",
    products: [
        .library(name: "XML", targets: ["XML"]),
    ],
    targets: [
        .target(name: "XML", path: "Sources/XML"),
        // Test-only support: the conformance harness, the suite catalog
        // reader, and the minimal XML reader they use. NOT a product — the
        // shipped XML library carries no test-only code.
        .target(name: "XMLConformanceKit", dependencies: ["XML"], path: "Sources/XMLConformanceKit"),
        .executableTarget(name: "XMLConformance", dependencies: ["XML", "XMLConformanceKit"], path: "Sources/XMLConformance"),
        .executableTarget(name: "XMLBench", dependencies: ["XML"], path: "Sources/XMLBench"),
        .testTarget(name: "XMLTests", dependencies: ["XML", "XMLConformanceKit"], path: "Tests/XMLTests"),
    ]
)