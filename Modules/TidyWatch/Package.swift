// swift-tools-version: 6.0
import PackageDescription

/// Watches granted folders for change, so the app can offer to tidy them again
/// without moving anything on its own.
let package = Package(
    name: "TidyWatch",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyWatch", targets: ["TidyWatch"])
    ],
    dependencies: [
        .package(path: "../TidyDomain"),
        .package(path: "../TidyApplication")
    ],
    targets: [
        .target(
            name: "TidyWatch",
            dependencies: [
                .product(name: "TidyDomain", package: "TidyDomain"),
                .product(name: "TidyApplication", package: "TidyApplication")
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyWatchTests",
            dependencies: ["TidyWatch"],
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
