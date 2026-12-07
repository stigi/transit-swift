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
        .executable(name: "transit-roundtrip", targets: ["transit-roundtrip"]),
    ],
    targets: [
        .target(name: "Transit"),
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
