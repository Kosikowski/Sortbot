internal import Foundation
internal import TidyApplication
internal import FoundationModels

/// Whether the on-device model can be asked anything, and in the user's own
/// language.
///
/// One answer for both features rather than a copy each. They ask the system the
/// same question, and while the answer was written out twice, one mistake in it
/// was two mistakes to fix.
enum ModelAvailability {
    static func current(in locale: Locale) -> IntelligenceAvailability {
        let model = SystemLanguageModel.default

        switch model.availability {
        case .available:
            break
        case let .unavailable(reason):
            return switch reason {
            case .deviceNotEligible: .deviceNotEligible
            case .appleIntelligenceNotEnabled: .notEnabled
            case .modelNotReady: .modelNotReady
            @unknown default: .unknown
            }
        @unknown default:
            return .unknown
        }

        // Checked separately from availability: the model reports itself
        // available on a Mac set to an unsupported language, and prompting it
        // anyway produces answers its own guardrails were not built for.
        guard model.supportsLocale(locale) else {
            // Empty rather than a stand-in phrase. A locale with no language
            // code has no name to give, and `languageName` has a translated
            // sentence for exactly that case — one any non-empty placeholder
            // would step over, leaving an English phrase inside a Polish one.
            return .languageNotSupported(
                languageCode: locale.language.languageCode?.identifier ?? ""
            )
        }
        return .available
    }
}
