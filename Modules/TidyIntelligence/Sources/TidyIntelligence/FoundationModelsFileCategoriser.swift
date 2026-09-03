public import Foundation
public import TidyApplication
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

    /// A ceiling on how many files one preview will ask about, so a folder of a
    /// thousand strays cannot turn a preview into a several-minute wait.
    private let fileLimit: Int
    private let reader: any DocumentCategoryReading

    public init(locale: Locale = .current, fileLimit: Int = 20) {
        self.init(reader: OnDeviceCategoryReader(locale: locale), fileLimit: fileLimit)
    }

    /// Takes the model as a seam, so everything around it — the file limit, the
    /// cancellation check, what an unrecognised answer comes to — can be tested
    /// on a machine where the model is unavailable, which is most of them.
    init(reader: any DocumentCategoryReading, fileLimit: Int = 20) {
        self.reader = reader
        self.fileLimit = fileLimit
    }

    public var availability: IntelligenceAvailability { reader.availability }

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
        // A file the model could not read is left alone. There is no useful
        // difference here between "no opinion" and "went wrong": both mean the
        // preview shows the file with nothing added.
        guard let reading = await reader.readCategoryName(for: prompt(for: file)) else {
            return nil
        }

        return CategorySuggestion(
            relativePath: file.relativePath,
            // A name this app has no category for says nothing, exactly as a
            // model that declined to answer says nothing.
            category: DocumentCategory(rawValue: reading) ?? .unknown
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
}

/// The model, reduced to the two things categorising asks of it.
///
/// Internal: the app always gets the real one. It exists so the loop around the
/// model can be tested, since the model itself cannot be.
protocol DocumentCategoryReading: Sendable {
    var availability: IntelligenceAvailability { get }
    /// The name of the kind the model read, or `nil` when it had nothing to say.
    func readCategoryName(for prompt: String) async -> String?
}

/// The real model.
struct OnDeviceCategoryReader: DocumentCategoryReading {
    let locale: Locale

    var availability: IntelligenceAvailability { ModelAvailability.current(in: locale) }

    func readCategoryName(for prompt: String) async -> String? {
        let session = LanguageModelSession(instructions: Self.instructions)
        do {
            return try await session
                .respond(to: prompt, generating: DraftCategory.self)
                .content
                .category
                .rawValue
        } catch {
            // Silence is the right answer for the person — the preview simply
            // shows the file with nothing added — but a model that declines
            // every file should leave a trail rather than look like a folder
            // nobody had an opinion about.
            let failure = error as NSError
            IntelligenceLog.model.debug(
                "The model gave no reading: \(failure.domain, privacy: .public) \(failure.code)"
            )
            return nil
        }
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
