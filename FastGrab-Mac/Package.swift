// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "FastGrab",
    platforms: [.macOS(.v15)],

    targets: [
        .executableTarget(name: "FastGrab", path: "Sources/FastGrab")
    ],
    swiftLanguageModes: [.v5]
)
