// swift-tools-version: 6.0
// Root manifest so MemosKit can be added straight from this repository's URL.
// The app itself is built from Memosu.xcodeproj; this manifest only exposes the SDK.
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
        .target(name: "MemosKit", path: "MemosKit/Sources/MemosKit"),
        .testTarget(
            name: "MemosKitTests",
            dependencies: ["MemosKit"],
            path: "MemosKit/Tests/MemosKitTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
