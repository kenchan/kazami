// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kazami",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "KazamiCore"),
        .target(name: "KazamiArt", dependencies: ["KazamiCore"]),
        .executableTarget(name: "Kazami", dependencies: ["KazamiCore", "KazamiArt"]),
        .executableTarget(name: "kazami-art", dependencies: ["KazamiArt"]),
        .testTarget(name: "KazamiCoreTests", dependencies: ["KazamiCore"]),
    ],
    swiftLanguageModes: [.v5]
)
