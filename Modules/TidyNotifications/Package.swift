// swift-tools-version: 6.0
import PackageDescription

/// Reminders that a folder could be tidied.
///
/// Its own module for the same reason the login item is: the authorisation and
/// scheduling state machine is worth testing, and `UNUserNotificationCenter`
/// cannot be faked without a protocol seam.
let package = Package(
    name: "TidyNotifications",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyNotifications", targets: ["TidyNotifications"])
    ],
    dependencies: [
        .package(path: "../TidyDomain")
    ],
    targets: [
        .target(
            name: "TidyNotifications",
            dependencies: [.product(name: "TidyDomain", package: "TidyDomain")],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyNotificationsTests",
            dependencies: ["TidyNotifications"],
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
