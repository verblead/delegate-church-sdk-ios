// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Delegate",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "DelegateCore", targets: ["DelegateCore"]),
        .library(name: "DelegateUI", targets: ["DelegateUI"]),
        .library(name: "DelegatePush", targets: ["DelegatePush"]),
        .library(name: "Delegate", targets: ["Delegate"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "DelegateCore",
            resources: [.process("Resources")]
        ),
        .target(
            name: "DelegateUI",
            dependencies: ["DelegateCore"]
        ),
        .target(
            name: "DelegatePush",
            dependencies: ["DelegateCore"]
        ),
        .target(
            name: "Delegate",
            dependencies: ["DelegateCore", "DelegateUI", "DelegatePush"]
        ),
        .testTarget(
            name: "DelegateCoreTests",
            dependencies: ["DelegateCore"]
        ),
    ]
)
