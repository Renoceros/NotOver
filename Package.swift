// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NotOver",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "NotOverModels", targets: ["NotOverModels"]),
        .library(name: "NotOverPE", targets: ["NotOverPE"]),
        .library(name: "NotOverCore", targets: ["NotOverCore"]),
        .library(name: "NotOverRuntime", targets: ["NotOverRuntime"]),
        .library(name: "NotOverBridges", targets: ["NotOverBridges"]),
        .executable(name: "notover", targets: ["NotOverCLI"]),
        .executable(name: "NotOverApp", targets: ["NotOverApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
    ],
    targets: [
        .target(
            name: "NotOverModels",
            dependencies: []
        ),
        .target(
            name: "NotOverPE",
            dependencies: ["NotOverModels"]
        ),
        .target(
            name: "NotOverCore",
            dependencies: ["NotOverModels", "NotOverPE"]
        ),
        .target(
            name: "NotOverRuntime",
            dependencies: ["NotOverModels", "NotOverCore"]
        ),
        .target(
            name: "NotOverBridges",
            dependencies: ["NotOverModels", "NotOverCore", "NotOverRuntime"]
        ),
        .executableTarget(
            name: "NotOverCLI",
            dependencies: [
                "NotOverModels",
                "NotOverPE",
                "NotOverCore",
                "NotOverRuntime",
                "NotOverBridges"
            ]
        ),
        .executableTarget(
            name: "NotOverApp",
            dependencies: [
                "NotOverModels",
                "NotOverPE",
                "NotOverCore",
                "NotOverRuntime",
                "NotOverBridges",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "NotOverModelsTests",
            dependencies: ["NotOverModels"]
        ),
        .testTarget(
            name: "NotOverPETests",
            dependencies: ["NotOverModels", "NotOverPE"]
        ),
        .testTarget(
            name: "NotOverCoreTests",
            dependencies: ["NotOverModels", "NotOverPE", "NotOverCore"]
        ),
        .testTarget(
            name: "NotOverRuntimeTests",
            dependencies: ["NotOverModels", "NotOverCore", "NotOverRuntime"]
        ),
        .testTarget(
            name: "NotOverBridgesTests",
            dependencies: ["NotOverModels", "NotOverCore", "NotOverRuntime", "NotOverBridges"]
        )
    ],
    swiftLanguageModes: [.v6]
)
