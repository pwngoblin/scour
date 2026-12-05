// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Scour",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Scour", targets: ["Scour"])
    ],
    targets: [
        // Pure logic (no UI) so it can be unit-tested.
        .target(
            name: "ScourCore",
            path: "Sources/ScourCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Scour",
            dependencies: ["ScourCore"],
            path: "Sources/Scour",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ScourTests",
            dependencies: ["ScourCore"],
            path: "Tests/ScourTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
