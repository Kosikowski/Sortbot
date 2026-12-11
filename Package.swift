// swift-tools-version: 6.2
import PackageDescription

// Sortbot's modules as one package, for other apps to depend on by URL:
//
//     .package(url: "https://github.com/Kosikowski/Sortbot.git", from: "…")
//     .product(name: "TidyWorkflow", package: "Sortbot")
//
// Each module keeps its own Package.swift under Modules/, which is what the
// Xcode project and scripts/test-modules.sh build; this manifest points at the
// same sources and adds nothing of its own. Change a module's targets in both.
//
// Unlike the module manifests it uses no unsafe flags: SwiftPM refuses a
// dependency that has them. Warnings are errors through the warning-control
// setting instead, which SwiftPM applies when this package is the one being
// built and drops when it is someone else's dependency.

// Above `package`: a manifest is top-level code, run in order, and declared
// after it this was still empty when the targets were made.
let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .swiftLanguageMode(.v6),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "Sortbot",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TidyDomain", targets: ["TidyDomain"]),
        .library(name: "TidyApplication", targets: ["TidyApplication"]),
        .library(name: "TidyFileSystem", targets: ["TidyFileSystem"]),
        .library(name: "TidyIntelligence", targets: ["TidyIntelligence"]),
        .library(name: "TidyPersistence", targets: ["TidyPersistence"]),
        .library(name: "TidyWatch", targets: ["TidyWatch"]),
        .library(name: "TidyLoginItem", targets: ["TidyLoginItem"]),
        .library(name: "TidyNotifications", targets: ["TidyNotifications"]),
        .library(name: "TidyUI", targets: ["TidyUI"]),
        .library(name: "TidyWorkflow", targets: ["TidyWorkflow"]),
    ],
    dependencies: [
        // The same pins as project.yml and the module manifests.
        .package(url: "https://github.com/Kosikowski/swift-bookmarks.git", exact: "0.2.1"),
        .package(url: "https://github.com/Kosikowski/swift-storekit.git", exact: "0.3.0"),
    ],
    targets: [
        module("TidyDomain", resources: true),
        module("TidyApplication", dependencies: ["TidyDomain"], resources: true),
        module(
            "TidyFileSystem",
            dependencies: [
                "TidyDomain", "TidyApplication",
                .product(name: "Bookmarks", package: "swift-bookmarks"),
            ],
            resources: true
        ),
        module("TidyIntelligence", dependencies: ["TidyDomain", "TidyApplication"]),
        module("TidyPersistence", dependencies: ["TidyDomain", "TidyApplication"]),
        module("TidyWatch", dependencies: ["TidyDomain", "TidyApplication"]),
        module("TidyLoginItem", resources: true),
        module("TidyNotifications", dependencies: ["TidyDomain"], resources: true),
        module(
            "TidyUI",
            dependencies: [
                "TidyDomain", "TidyApplication",
                .product(name: "PurchaseCore", package: "swift-storekit"),
                .product(name: "PurchaseUI", package: "swift-storekit"),
            ],
            resources: true
        ),
        module(
            "TidyWorkflow",
            dependencies: [
                "TidyDomain", "TidyApplication", "TidyFileSystem", "TidyPersistence", "TidyUI",
                .product(name: "Bookmarks", package: "swift-bookmarks"),
            ]
        ),

        tests("TidyDomain"),
        tests("TidyApplication"),
        tests("TidyFileSystem", dependencies: [.product(name: "BookmarksTesting", package: "swift-bookmarks")]),
        tests("TidyIntelligence"),
        tests("TidyPersistence"),
        tests("TidyWatch"),
        tests("TidyLoginItem"),
        tests("TidyNotifications"),
        tests("TidyUI", dependencies: [.product(name: "PurchaseTestKit", package: "swift-storekit")]),
        tests("TidyWorkflow"),
    ]
)

private func module(
    _ name: String,
    dependencies: [Target.Dependency] = [],
    resources: Bool = false
) -> Target {
    .target(
        name: name,
        dependencies: dependencies,
        path: "Modules/\(name)/Sources/\(name)",
        resources: resources ? [.process("Resources")] : nil,
        swiftSettings: swiftSettings
    )
}

private func tests(_ module: String, dependencies: [Target.Dependency] = []) -> Target {
    .testTarget(
        name: "\(module)Tests",
        dependencies: [.target(name: module)] + dependencies,
        path: "Modules/\(module)/Tests/\(module)Tests",
        swiftSettings: swiftSettings
    )
}
