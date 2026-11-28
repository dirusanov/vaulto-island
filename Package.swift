// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VaultoIsland",
    platforms: [.macOS(.v14)],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "VaultoIsland",
            dependencies: [],
            path: "Sources/VaultoIsland"
        )
    ],
    // Swift 5 mode: strict-concurrency diagnostics stay warnings, so the app builds
    // the same on every Xcode 16+ toolchain (CI runners lag behind local Xcode).
    swiftLanguageModes: [.v5]
)
