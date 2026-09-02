public import Foundation
internal import FoundationModels

/// Reads what each file appears to be, using the on-device model.
///
/// One file per request rather than a batch. A batch is cheaper, but it lets one
/// confident reading colour the rest, and it makes cancelling halfway through
/// mean losing everything already worked out.
public struct FoundationModelsFileCategoriser: FileCategorising {
    /// Beyond this the answer stops improving and the wait does not. A receipt
    /// announces itself in the first few lines.
    public let usefulTextLength = 1200

    private let locale: Locale
    /// A ceiling on how many files one preview will ask about, so a folder of a
    /// thousand strays cannot turn a preview into a several-minute wait.
    private let fileLimit: Int

    public init(locale: Locale = .current, fileLimit: Int = 20) {
        self.locale = locale
        self.fileLimit = fileLimit
    }

    public var availability: IntelligenceAvailability {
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

        guard model.supportsLocale(locale) else {
            return .languageNotSupported(
                languageCode: locale.language.languageCode?.identifier ?? "this language"
            )
        }
        return .available
    }

    public func suggestCategories(for files: [FileSummary]) async -> [CategorySuggestion] {
        guard availability.isAvailable else { return [] }

        var suggestions: [CategorySuggestion] = []
        for file in files.prefix(fileLimit) {
            // Checked each time round: the user can close the preview, and a
            // reading nobody will see is not worth the battery.
            if Task.isCancelled { break }
            if let suggestion = await suggestCategory(for: file) {
                suggestions.append(suggestion)
            }
        }
        return suggestions
    }

    private func suggestCategory(for file: FileSummary) async -> CategorySuggestion? {
        let session = LanguageModelSession(instructions: Self.instructions)
        guard let reading = try? await session.respond(
            to: prompt(for: file),
            generating: DraftCategory.self
        ).content else {
            // A file the model could not read is left alone. There is no useful
            // difference here between "no opinion" and "went wrong": both mean
            // the preview shows the file with nothing added.
            return nil
        }

        return CategorySuggestion(
            relativePath: file.relativePath,
            category: DocumentCategory(rawValue: reading.category.rawValue) ?? .unknown
        )
    }

    func prompt(for file: FileSummary) -> String {
        var prompt = "File name: \(file.fileName)"
        if let text = file.extractedText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            prompt += "\n\nText in the file:\n\(String(text.prefix(usefulTextLength)))"
        }
        return prompt
    }

    /// "Unknown is a real answer" earns its place: without it the model files
    /// holiday photos as reports rather than decline, and a suggestion nobody
    /// asked for is worse than none.
    private static let instructions = """
    You are told a file's name, and sometimes some of the words inside it. Say \
    which of the listed kinds of document it is.

    Unknown is a real answer, and the right one whenever the file could be \
    several of these or none of them. Only name a kind when the name or the \
    words plainly say so.
    """
}

/// The reading, constrained to the categories the app knows where to put.
@Generable
private struct DraftCategory {
    @Generable
    enum Category: String {
        case receipt
        case invoice
        case bankStatement
        case contract
        case ticket
        case manual
        case report
        case letter
        case unknown
    }

    @Guide(description: "What kind of document this is, or unknown if it is not clear")
    var category: Category
}
