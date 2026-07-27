// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "IdempotencyKit",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
        .tvOS(.v16),
        .watchOS(.v9)
    ],
    products: [
        .library(name: "IdempotencyKit", targets: ["IdempotencyKit"]),
        .executable(name: "IdempotencyDemo", targets: ["IdempotencyDemo"])
    ],
    targets: [
        .target(
            name: "IdempotencyKit"
        ),
        .executableTarget(
            name: "IdempotencyDemo",
            dependencies: ["IdempotencyKit"]
        ),
        .testTarget(
            name: "IdempotencyKitTests",
            dependencies: ["IdempotencyKit"]
        )
    ]
)
