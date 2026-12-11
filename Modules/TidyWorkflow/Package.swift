// swift-tools-version: 6.0
import PackageDescription

// The workflow the window drives: `AppTidyWorkflow` and the seams it is built
// on. It was the one class in the app target holding real logic; here it can
// be composed by any app that hosts Sortbot's tidy, not only Sortbot.
//
// It is the composition layer's: it names the concrete file system and
// persistence types and implements TidyUI's `TidyWorkflowProviding`, so it may
// depend on every layer. Nothing app-specific lives here — the menu bar, the
// watch, reminders, launch at login and the App Store stay in the app, and
// reach the workflow only through the callbacks and `TidyAccessGating`.
let package = Package(
    name: "TidyWorkflow",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyWorkflow", targets: ["TidyWorkflow"])
    ],
    dependencies: [
        .package(path: "../TidyDomain"),
        .package(path: "../TidyApplication"),
        .package(path: "../TidyFileSystem"),
        .package(path: "../TidyPersistence"),
        .package(path: "../TidyUI"),
        // The grants a folder handed over is minted from. Pinned to the one
        // release project.yml and TidyFileSystem name: change the three together.
        .package(url: "https://github.com/Kosikowski/swift-bookmarks.git", exact: "0.2.1"),
    ],
    targets: [
        .target(
            name: "TidyWorkflow",
            dependencies: [
                .product(name: "TidyDomain", package: "TidyDomain"),
                .product(name: "TidyApplication", package: "TidyApplication"),
                .product(name: "TidyFileSystem", package: "TidyFileSystem"),
                .product(name: "TidyPersistence", package: "TidyPersistence"),
                .product(name: "TidyUI", package: "TidyUI"),
                .product(name: "Bookmarks", package: "swift-bookmarks"),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "TidyWorkflowTests",
            dependencies: ["TidyWorkflow"],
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
