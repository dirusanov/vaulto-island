// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Islet",
    platforms: [.macOS(.v14)],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "Islet",
            dependencies: [],
            path: "Sources/Islet"
        )
    ],
    // Swift 5 mode: strict-concurrency diagnostics stay warnings, so the app builds
    // the same on every Xcode 16+ toolchain (CI runners lag behind local Xcode).
    swiftLanguageModes: [.v5]
)
