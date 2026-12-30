// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "FileWeb",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FileWebCore"),
        .executableTarget(name: "FileWeb", dependencies: ["FileWebCore"]),
        .executableTarget(name: "FileWebChecks", dependencies: ["FileWebCore"]),
    ]
)
