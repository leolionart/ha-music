// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HAMusic",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "HAMusicCore"),
        .executableTarget(name: "HAMusic", dependencies: ["HAMusicCore"]),
        .testTarget(name: "HAMusicCoreTests", dependencies: ["HAMusicCore"]),
    ]
)
