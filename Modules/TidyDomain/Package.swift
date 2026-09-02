// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TidyDomain",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyDomain", targets: ["TidyDomain"])
    ],
    targets: [
        .target(
            name: "TidyDomain",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyDomainTests",
            dependencies: ["TidyDomain"],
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
