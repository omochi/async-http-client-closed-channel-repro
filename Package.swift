// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "async-http-client-closed-channel-repro",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/swift-server/async-http-client.git", exact: "1.37.1"),
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.101.0"),
    ],
    targets: [
        .executableTarget(
            name: "Repro",
            dependencies: [
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ]
        )
    ]
)
