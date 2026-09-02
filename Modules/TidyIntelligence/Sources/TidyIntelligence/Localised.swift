internal import Foundation

/// Looks a string up in this module's own catalog.
///
/// Only what the *user* reads goes through here. The model's instructions and
/// prompts stay in English deliberately: they are addressed to a model that was
/// trained in it, not to the person, and translating them would change the
/// answers rather than the wording.
func localised(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}
