// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TeleprompterCore",
    products: [
        .library(name: "TeleprompterCore", targets: ["TeleprompterCore"]),
    ],
    targets: [
        .target(name: "TeleprompterCore"),
        .testTarget(
            name: "TeleprompterCoreTests",
            dependencies: ["TeleprompterCore"]
        ),
    ]
)
