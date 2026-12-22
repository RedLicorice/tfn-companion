// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "tfn_link",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "tfn-link", targets: ["tfn_link"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        // The Go relay core, built by CI with `gomobile bind` into this directory (core/mobile).
        .binaryTarget(name: "TfnCore", path: "TfnCore.xcframework"),
        .target(
            name: "tfn_link",
            dependencies: [
                "TfnCore",
                .product(name: "FlutterFramework", package: "FlutterFramework"),
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ]
        ),
    ]
)
