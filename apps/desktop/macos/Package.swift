// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OutBuildDesktop",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "OutBuildDesktop",
            path: "Sources/OutBuildDesktop",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "OutBuildDesktopTests",
            dependencies: ["OutBuildDesktop"],
            path: "Tests/OutBuildDesktopTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
