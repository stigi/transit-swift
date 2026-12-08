// swift-tools-version:6.0
// Builds against transit-swift in the Swift 6 language mode, with complete
// concurrency checking, the way an app would use it. CI builds it; it has
// nothing to run. The dependency is found by its directory name, transit-swift.
import PackageDescription

let package = Package(
    name: "Swift6Client",
    platforms: [.macOS(.v13), .iOS(.v16)],
    dependencies: [.package(path: "..")],
    targets: [
        .target(name: "Swift6Client", dependencies: [.product(name: "Transit", package: "transit-swift")]),
    ]
)
