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
        .package(path: "../TidyIntelligence")
    ],
    targets: [
        .target(
            name: "TidyUI",
            dependencies: [
                .product(name: "TidyDomain", package: "TidyDomain"),
                .product(name: "TidyApplication", package: "TidyApplication"),
                .product(name: "TidyIntelligence", package: "TidyIntelligence")
            ],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyUITests",
            dependencies: ["TidyUI"],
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
