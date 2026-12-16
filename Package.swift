// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Wing",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "WingCore"),
        .target(name: "WingArt", dependencies: ["WingCore"]),
        .executableTarget(name: "Wing", dependencies: ["WingCore", "WingArt"]),
        .executableTarget(name: "wing-art", dependencies: ["WingArt"]),
        .testTarget(name: "WingCoreTests", dependencies: ["WingCore"]),
    ],
    swiftLanguageModes: [.v5]
)
