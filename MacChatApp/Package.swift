// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacChatApp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacChatApp", targets: ["MacChatApp"]),
        .library(name: "MacChatAppCore", targets: ["MacChatAppCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/gonzalezreal/MarkdownUI", from: "2.4.0")
    ],
    targets: [
        .target(
            name: "MacChatAppCore",
            dependencies: [
                .product(name: "MarkdownUI", package: "MarkdownUI")
            ],
            path: "Sources/MacChatAppCore",
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "MacChatApp",
            dependencies: ["MacChatAppCore"],
            path: "Sources/MacChatApp"
        ),
        .testTarget(
            name: "MacChatAppTests",
            dependencies: ["MacChatApp", "MacChatAppCore"],
            path: "Tests"
        )
    ]
)
