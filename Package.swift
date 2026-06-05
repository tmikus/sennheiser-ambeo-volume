// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SennheiserVolume",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "SennheiserVolume",
            path: "Sources/SennheiserVolume"
        )
    ]
)
