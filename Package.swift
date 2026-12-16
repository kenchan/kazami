// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Wing",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "WingCore"),
        .executableTarget(name: "Wing", dependencies: ["WingCore"]),
        .testTarget(name: "WingCoreTests", dependencies: ["WingCore"]),
    ],
    swiftLanguageModes: [.v5]
)
