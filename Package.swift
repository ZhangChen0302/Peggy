// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Peggy",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PeggyCore"),
        .executableTarget(name: "Peggy", dependencies: ["PeggyCore"]),
        .testTarget(name: "PeggyCoreTests", dependencies: ["PeggyCore"])
    ]
)
