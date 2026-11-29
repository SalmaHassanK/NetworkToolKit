// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "NetworkToolKit",
    platforms: [.iOS(.v13)],
    products: [
        .library(name: "NetworkToolKit", targets: ["NetworkToolKit"])
    ],
    targets: [
        .target(
            name: "NetworkToolKit",
            path: "NetworkInspector/NetworkInspector"
        ),
        .testTarget(
            name: "NetworkToolKitTests",
            dependencies: ["NetworkToolKit"],
            path: "Tests/NetworkToolKitTests"
        )
    ]
)
