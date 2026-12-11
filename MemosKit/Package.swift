// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MemosKit",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
        .tvOS(.v15),
        .watchOS(.v8),
        .visionOS(.v1),
    ],
    products: [
        .library(name: "MemosKit", targets: ["MemosKit"]),
    ],
    targets: [
        .target(name: "MemosKit"),
        .testTarget(
            name: "MemosKitTests",
            dependencies: ["MemosKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
