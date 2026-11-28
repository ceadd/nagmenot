// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "nagmenot",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "NagMeNotCore"),
        .executableTarget(name: "nagmenot", dependencies: ["NagMeNotCore"]),
        .testTarget(name: "NagMeNotCoreTests", dependencies: ["NagMeNotCore"]),
    ],
    swiftLanguageModes: [.v5]
)
