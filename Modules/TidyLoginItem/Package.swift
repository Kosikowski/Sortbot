// swift-tools-version: 6.0
import PackageDescription

/// Wraps `ServiceManagement.SMAppService.mainApp` so the app can offer an
/// "open at login" toggle without the rest of the code touching the framework.
///
/// Its own module because the status state machine — including the approval and
/// not-found paths a user really hits — is worth unit-testing, and `SMAppService`
/// cannot be faked without a protocol seam.
let package = Package(
    name: "TidyLoginItem",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyLoginItem", targets: ["TidyLoginItem"])
    ],
    targets: [
        .target(
            name: "TidyLoginItem",
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyLoginItemTests",
            dependencies: ["TidyLoginItem"],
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
