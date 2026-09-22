// swift-tools-version: 6.0
import PackageDescription

// Design mocks for TidyFolder's main window. Self-contained on purpose: no
// dependency on the app's modules, so the mocks build on their own and can
// never drift into the product.
let package = Package(
    name: "MainWindowMocks",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "MainWindowMocks", targets: ["MainWindowMocks"]),
    ],
    targets: [
        .target(name: "MainWindowMocks"),
        .testTarget(
            name: "MainWindowMocksRenderTests",
            dependencies: ["MainWindowMocks"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
