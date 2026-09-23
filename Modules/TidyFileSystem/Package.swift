// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TidyFileSystem",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyFileSystem", targets: ["TidyFileSystem"])
    ],
    dependencies: [
        .package(path: "../TidyDomain"),
        .package(path: "../TidyApplication"),
        // Bookmarks and security-scoped access. A sibling checkout until it is published.
        .package(path: "../../../swift-bookmarks")
    ],
    targets: [
        .target(
            name: "TidyFileSystem",
            dependencies: [
                .product(name: "TidyDomain", package: "TidyDomain"),
                .product(name: "TidyApplication", package: "TidyApplication"),
                .product(name: "Bookmarks", package: "swift-bookmarks")
            ],
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyFileSystemTests",
            dependencies: [
                "TidyFileSystem",
                .product(name: "BookmarksTesting", package: "swift-bookmarks")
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
