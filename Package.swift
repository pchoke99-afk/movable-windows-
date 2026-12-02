// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MovableWindows",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MovableWindows",
            path: "Sources/MovableWindows"
        )
    ]
)
