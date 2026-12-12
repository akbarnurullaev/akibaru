// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AkibaruHost",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "AkibaruHost",
            targets: ["AkibaruHost"]
        )
    ],
    dependencies: [
        .package(path: "../Packages/SharedKit")
    ],
    targets: [
        .executableTarget(
            name: "AkibaruHost",
            dependencies: [
                .product(name: "SharedKit", package: "SharedKit")
            ],
            path: "Sources/AkibaruHost"
        ),
        .testTarget(
            name: "AkibaruHostTests",
            dependencies: [
                "AkibaruHost",
                .product(name: "SharedKit", package: "SharedKit")
            ],
            path: "Tests/AkibaruHostTests"
        )
    ]
)
