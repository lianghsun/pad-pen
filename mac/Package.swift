// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SlidePenMac",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "SlidePenMac", path: "Sources/SlidePenMac")
    ]
)
