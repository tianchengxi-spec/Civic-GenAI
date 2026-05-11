// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoiceGarden",
    platforms: [.macOS(.v14)],
    dependencies: [
        // llama.cpp prebuilt XCFramework — runs GGUF models on-device (Metal-accelerated).
        // Used for tag generation, theme assignment, and reclustering.
        .package(url: "https://github.com/mattt/llama.swift", .upToNextMajor(from: "2.9030.0"))
    ],
    targets: [
        .executableTarget(
            name: "VoiceGarden",
            dependencies: [
                .product(name: "LlamaSwift", package: "llama.swift")
            ]
        )
    ]
)
