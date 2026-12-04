// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Jumplist",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "JumplistCore", targets: ["JumplistCore"]),
        .executable(name: "Jumplist", targets: ["Jumplist"]),
    ],
    targets: [
        .target(name: "JumplistCore"),
        .executableTarget(name: "Jumplist", dependencies: ["JumplistCore"]),
        .testTarget(name: "JumplistCoreTests", dependencies: ["JumplistCore"]),
    ]
)
