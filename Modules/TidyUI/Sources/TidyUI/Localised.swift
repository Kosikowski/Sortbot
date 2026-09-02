internal import Foundation
internal import SwiftUI

/// Looks a string up in this module's own catalog.
///
/// For strings a view model produces. Views use `Text(_:bundle:)` directly,
/// since SwiftUI otherwise looks in the *app's* bundle and would silently
/// render the key.
func localised(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

extension Text {
    /// `Text` that reads from this module rather than from whatever app happens
    /// to host it.
    init(module key: LocalizedStringKey) {
        self.init(key, bundle: .module)
    }
}
