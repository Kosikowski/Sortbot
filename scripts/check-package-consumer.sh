#!/bin/bash
# Builds a throwaway package that depends on this repository through the root
# Package.swift, the way another app (MCommander) does, and uses TidyWorkflow
# and TidyUI from it.
#
# Catches what the root's own build cannot: a product missing from the
# manifest, a type another app needs left internal, or a setting SwiftPM
# refuses in a dependency.
#
#   scripts/check-package-consumer.sh
#
# Needs: Xcode 26+ (xcrun swift). Network access the first time, for the
# pinned swift-bookmarks and swift-storekit. Builds in a temporary folder,
# which it removes; the only result is the exit status and the build output.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/Sources/Consumer"
cat > "$work/Package.swift" <<MANIFEST
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Consumer",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "$repo")],
    targets: [.target(name: "Consumer", dependencies: [
        .product(name: "TidyWorkflow", package: "Sortbot"),
        .product(name: "TidyUI", package: "Sortbot"),
    ])]
)
MANIFEST
cat > "$work/Sources/Consumer/Use.swift" <<'SOURCE'
import TidyUI
import TidyWorkflow
func makeFinder() -> any FinderRevealing { WorkspaceFinder() }
func home() -> String { UserHome.path }
SOURCE

xcrun swift build --package-path "$work"
echo "PASS: a package depending on this one builds with TidyWorkflow and TidyUI"
