// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DeskGate",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "desk-gate", targets: ["DeskGate"])
    ],
    targets: [
        .executableTarget(
            name: "DeskGate",
            path: "Sources/DeskGate",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
