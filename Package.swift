// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kazami",
    platforms: [.macOS(.v14)],
    targets: [
        // Why not .copy: the app would need the resource bundle next to its program, and stops without it.
        .target(name: "KazamiCore", resources: [.embedInCode("Python/kazami-watch.py")]),
        .target(name: "KazamiArt", dependencies: ["KazamiCore"]),
        .executableTarget(name: "Kazami", dependencies: ["KazamiCore", "KazamiArt"]),
        .executableTarget(name: "kazami-art", dependencies: ["KazamiArt"]),
        .testTarget(name: "KazamiCoreTests", dependencies: ["KazamiCore"]),
    ],
    swiftLanguageModes: [.v5]
)
