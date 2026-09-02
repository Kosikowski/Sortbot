// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TidyApplication",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyApplication", targets: ["TidyApplication"])
    ],
    dependencies: [
        .package(path: "../TidyDomain"),
        .package(path: "../TidyIntelligence")
    ],
    targets: [
        .target(
            name: "TidyApplication",
            dependencies: [
                .product(name: "TidyDomain", package: "TidyDomain"),
                .product(name: "TidyIntelligence", package: "TidyIntelligence")
            ],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyApplicationTests",
            dependencies: ["TidyApplication"],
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
