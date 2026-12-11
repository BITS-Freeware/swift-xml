// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "swift-xml",
    products: [
        .library(name: "XML", targets: ["XML"]),
    ],
    targets: [
        .target(name: "XML", path: "Sources/XML"),
        .executableTarget(name: "XMLConformance", dependencies: ["XML"], path: "Sources/XMLConformance"),
        .executableTarget(name: "XMLBench", dependencies: ["XML"], path: "Sources/XMLBench"),
        .testTarget(name: "XMLTests", dependencies: ["XML"], path: "Tests/XMLTests"),
    ]
)
