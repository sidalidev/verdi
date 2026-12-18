// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Verdi",
    platforms: [.macOS("14.4")],
    targets: [
        .executableTarget(name: "Verdi"),
    ],
    swiftLanguageModes: [.v5]
)
