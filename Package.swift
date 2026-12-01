// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MarkdownOS",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
        .package(url: "https://github.com/mgriebling/SwiftMath.git", from: "1.4.0"),
    ],
    targets: [
        .executableTarget(
            name: "MarkdownOS",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
                .product(name: "Yams", package: "Yams"),
                .product(name: "SwiftMath", package: "SwiftMath"),
            ],
            path: "Sources/MarkdownOS",
            resources: []
        )
    ]
)
