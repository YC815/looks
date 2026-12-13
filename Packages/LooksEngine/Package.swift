// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LooksEngine",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "LooksEngine", targets: ["LooksEngine"]),
        .executable(name: "looks", targets: ["looks"]),
    ],
    targets: [
        .target(name: "LooksEngine", resources: [.copy("Resources/BuiltinLooks")]),
        .executableTarget(name: "looks", dependencies: ["LooksEngine"]),
        .testTarget(name: "LooksEngineTests", dependencies: ["LooksEngine"],
                resources: [.copy("Fixtures")]),
    ]
)
