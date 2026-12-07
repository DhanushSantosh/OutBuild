// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OutBuildDesktop",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "OutBuildDesktop"),
        .testTarget(name: "OutBuildDesktopTests", dependencies: ["OutBuildDesktop"])
    ]
)
