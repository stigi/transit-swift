// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Transit",
    platforms: [
        .iOS(.v13),
        .macOS(.v10_15),
        .tvOS(.v13),
        .watchOS(.v6),
    ],
    products: [
        .library(name: "Transit", targets: ["Transit"]),
    ],
    targets: [
        .target(name: "Transit"),
        // Used by bin/verify. Not a product, so packages that depend on
        // Transit don't see it; `swift build --product transit-roundtrip`
        // still builds it here.
        .executableTarget(name: "transit-roundtrip", dependencies: ["Transit"]),
        .testTarget(
            name: "TransitTests",
            dependencies: ["Transit"],
            exclude: []
        ),
        .testTarget(
            name: "TransitPerformanceTests",
            dependencies: ["Transit"]
        ),
    ]
)
