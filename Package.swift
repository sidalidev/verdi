// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Verdi",
    platforms: [.macOS("14.4")],
    targets: [
        .target(name: "VerdiCore"),
        .executableTarget(name: "Verdi", dependencies: ["VerdiCore"]),
        .testTarget(
            name: "VerdiCoreTests",
            dependencies: ["VerdiCore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
