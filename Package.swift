// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Chalky",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Chalky",
            path: "Sources/Chalky"
        )
    ]
)
