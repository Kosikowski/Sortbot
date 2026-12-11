import Testing

/// Runs `body` as a known issue on macOS 27 and later, and as an ordinary test
/// before it.
///
/// For the few checks that find a control in the drawn window by what AppKit
/// builds under SwiftUI — a 16-point `NSButton` for a checkbox, a menu's title
/// in the accessibility tree. On macOS 27 (first seen on CI's 27.0.1) SwiftUI
/// builds those differently and the checks find nothing, while on macOS 26
/// they pass. What macOS 27 builds instead has not been looked at on a Mac
/// running it. Known rather than skipped: if one starts passing, the run says
/// so, and the wrapper comes off.
@MainActor
func knownOnMacOS27(
    _ comment: Comment,
    _ body: @MainActor () async throws -> Void
) async throws {
    if #available(macOS 27, *) {
        await withKnownIssue(comment) {
            try await body()
        }
    } else {
        try await body()
    }
}
