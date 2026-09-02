// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TidyPersistence",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyPersistence", targets: ["TidyPersistence"])
    ],
    dependencies: [
        .package(path: "../TidyDomain"),
        .package(path: "../TidyApplication"),
        .package(path: "../TidyFileSystem")
    ],
    targets: [
        .target(
            name: "TidyPersistence",
            dependencies: [
                .product(name: "TidyDomain", package: "TidyDomain"),
                .product(name: "TidyApplication", package: "TidyApplication"),
                .product(name: "TidyFileSystem", package: "TidyFileSystem")
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyPersistenceTests",
            dependencies: ["TidyPersistence"],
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
