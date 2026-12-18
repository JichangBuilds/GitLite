// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GitLite",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "GitLiteCore", targets: ["GitLiteCore"]),
        .executable(name: "GitLite", targets: ["GitLite"])
    ],
    targets: [
        .target(
            name: "GitLiteCore",
            path: "Sources/GitLiteCore"
        ),
        .executableTarget(
            name: "GitLite",
            dependencies: ["GitLiteCore"],
            path: "Sources/GitLite"
        ),
        .testTarget(
            name: "GitLiteCoreTests",
            dependencies: ["GitLiteCore", "GitLite"],
            path: "Tests/GitLiteCoreTests"
        )
    ]
)
