// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GitViewer",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "GitViewerCore"),
        .executableTarget(name: "GitViewer", dependencies: ["GitViewerCore"]),
        .testTarget(name: "GitViewerCoreTests", dependencies: ["GitViewerCore"]),
    ]
)
