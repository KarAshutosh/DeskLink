// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "DeskLink",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DeskLinkCore"),
        .executableTarget(name: "DeskLink", dependencies: ["DeskLinkCore"]),
        .testTarget(name: "DeskLinkCoreTests", dependencies: ["DeskLinkCore"]),
    ]
)
