// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TidyUI",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyUI", targets: ["TidyUI"])
    ],
    dependencies: [
        .package(path: "../TidyDomain"),
        .package(path: "../TidyApplication"),
        // The paywall's buttons and the store's standing. Up to the next minor
        // until 1.0, where the package's API may still move.
        .package(
            url: "https://github.com/Kosikowski/swift-storekit.git",
            .upToNextMinor(from: "0.3.0")
        ),
    ],
    targets: [
        .target(
            name: "TidyUI",
            dependencies: [
                .product(name: "TidyDomain", package: "TidyDomain"),
                .product(name: "TidyApplication", package: "TidyApplication"),
                .product(name: "PurchaseCore", package: "swift-storekit"),
                .product(name: "PurchaseUI", package: "swift-storekit")
            ],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyUITests",
            dependencies: [
                "TidyUI",
                .product(name: "PurchaseTestKit", package: "swift-storekit")
            ],
            swiftSettings: swiftSettings
        )
    ]
)

private var swiftSettings: [SwiftSetting] {
    [
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .swiftLanguageMode(.v6),
        .unsafeFlags(["-warnings-as-errors"])
    ]
}
