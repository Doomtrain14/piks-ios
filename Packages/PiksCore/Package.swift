// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PiksCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "PiksCore",
            targets: ["PiksCore"]
        ),
    ],
    dependencies: [
        .package(
            url: "https://github.com/P-H-C/phc-winner-argon2.git",
            revision: "f57e61e19229e23c4445b85494dbf7c07de721cb"
        ),
    ],
    targets: [
        .target(
            name: "PiksCore",
            dependencies: [
                .product(name: "argon2", package: "phc-winner-argon2"),
            ],
            path: "Sources/PiksCore"
        ),
        .testTarget(
            name: "PiksCoreTests",
            dependencies: ["PiksCore"],
            path: "Tests/PiksCoreTests"
        ),
    ]
)
