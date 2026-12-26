// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Clipy",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Clipy", targets: ["Clipy"])],
    targets: [
        .executableTarget(name: "Clipy", path: "Sources"),
        .testTarget(name: "ClipyTests", dependencies: ["Clipy"], path: "Tests")
    ],
    swiftLanguageModes: [.v5]
)
