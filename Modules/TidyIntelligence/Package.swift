// swift-tools-version: 6.0
import PackageDescription

/// On-device understanding: turning a sentence into a rule the user can read and
/// edit before it does anything.
///
/// Its own module so the rest of the app depends on the idea rather than on
/// Foundation Models, and so everything downstream stays testable on a machine
/// where the model is unavailable.
let package = Package(
    name: "TidyIntelligence",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyIntelligence", targets: ["TidyIntelligence"])
    ],
    dependencies: [
        .package(path: "../TidyDomain")
    ],
    targets: [
        .target(
            name: "TidyIntelligence",
            dependencies: [.product(name: "TidyDomain", package: "TidyDomain")],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyIntelligenceTests",
            dependencies: ["TidyIntelligence"],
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
