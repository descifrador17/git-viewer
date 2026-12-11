// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GitViewer",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Terminal emulator for the bottom terminal panel (app target only; Core stays dependency-free).
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.6"),
    ],
    targets: [
        .target(name: "GitViewerCore"),
        .executableTarget(name: "GitViewer", dependencies: [
            "GitViewerCore",
            .product(name: "SwiftTerm", package: "SwiftTerm"),
        ]),
        .testTarget(name: "GitViewerCoreTests", dependencies: ["GitViewerCore"]),
    ]
)
