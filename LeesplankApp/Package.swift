// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LeesplankApp",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../LLM.swift-main")
    ],
    targets: [
        .executableTarget(
            name: "LeesplankApp",
            dependencies: [
                .product(name: "LLM", package: "LLM.swift-main")
            ]
        )
    ]
)
