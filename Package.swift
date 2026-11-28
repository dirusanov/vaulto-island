// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VaultoIsland",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Same pinned version as Vaulto Note: signed, verified in-app updates.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0"),
    ],
    targets: [
        .executableTarget(
            name: "VaultoIsland",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/VaultoIsland",
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        )
    ],
    // Swift 5 mode: strict-concurrency diagnostics stay warnings, so the app builds
    // the same on every Xcode 16+ toolchain (CI runners lag behind local Xcode).
    swiftLanguageModes: [.v5]
)
