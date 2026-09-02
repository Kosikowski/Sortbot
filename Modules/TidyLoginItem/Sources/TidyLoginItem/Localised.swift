internal import Foundation

/// Looks a string up in this module's own catalog.
///
/// Each package owns the words it says, so a module can be read, tested and
/// translated without the app it happens to be built into.
func localised(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}
