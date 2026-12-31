// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Nhip",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "NhipCore"),
        .executableTarget(name: "Nhip", dependencies: ["NhipCore"]),
        .testTarget(name: "NhipCoreTests", dependencies: ["NhipCore"]),
    ]
)
