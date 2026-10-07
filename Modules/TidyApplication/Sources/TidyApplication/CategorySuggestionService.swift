internal import Foundation
public import TidyDomain

/// Works out what the app has to say about the files in a plan.
///
/// Nothing here changes a plan. It produces remarks the preview may show beside
/// files, each of which the user accepts one at a time or ignores entirely.
public actor CategorySuggestionService {
    /// How many files one preview will read. Reading is the expensive half —
    /// recognising text in a scan costs far more than asking what it is — and a
    /// folder of a thousand strays must not turn the preview into a wait.
    public static let fileLimit = 20

    private let access: any FolderAccessing
    private let extractor: any DocumentTextExtracting
    private let categoriser: any FileCategorising
    private let fileLimit: Int

    public init(
        access: any FolderAccessing,
        extractor: any DocumentTextExtracting,
        categoriser: any FileCategorising,
        fileLimit: Int = CategorySuggestionService.fileLimit
    ) {
        self.access = access
        self.extractor = extractor
        self.categoriser = categoriser
        self.fileLimit = fileLimit
    }

    public var availability: IntelligenceAvailability {
        categoriser.availability
    }

    public func suggestions(
        for plan: TidyPlan,
        rules: RuleSet,
        folder: FolderReference
    ) async -> [CategorySuggestion] {
        guard categoriser.availability.isAvailable else { return [] }

        let candidates = SuggestionScope
            .candidatesOpenToSuggestion(in: plan, rules: rules)
            .filter(\.isMovableAsFile)
            .prefix(fileLimit)
        guard !candidates.isEmpty else { return [] }

        let summaries = await summarise(Array(candidates), in: folder)
        // The preview was closed while its files were read. What was read so
        // far is a part of the folder nobody is looking at, and the model
        // costs seconds a file.
        guard !Task.isCancelled else { return [] }

        // Deliberately outside the grant. Asking what a file is needs only the
        // words already read, and holding a security scope open across a long
        // model call would keep a folder open for no reason.
        return await categoriser.suggestCategories(for: summaries)
    }

    /// Reads the words out of each file, inside the folder's grant.
    ///
    /// A file that yields nothing is still passed on: its name alone is often
    /// enough, and dropping it here would silently narrow what the preview can
    /// remark on.
    private func summarise(
        _ candidates: [FileCandidate],
        in folder: FolderReference
    ) async -> [FileSummary] {
        let extractor = extractor
        let limit = categoriser.usefulTextLength

        do {
            return try await access.withAccess(to: [folder]) { urls in
                guard let root = urls[folder.id] else { return [FileSummary]() }

                var summaries: [FileSummary] = []
                for candidate in candidates {
                    if Task.isCancelled { break }
                    let url = root.appending(path: candidate.relativePath)
                    summaries.append(
                        FileSummary(
                            relativePath: candidate.relativePath,
                            fileName: candidate.name,
                            pathExtension: candidate.pathExtension,
                            extractedText: await extractor.extractText(from: url, limit: limit)
                        )
                    )
                }
                return summaries
            }
        } catch is CancellationError {
            return []
        } catch {
            // The preview goes on without remarks, which is all it can do,
            // but a folder whose grant has gone looks from there exactly like
            // one with nothing worth remarking on.
            let failure = error as NSError
            ApplicationLog.suggestions.error(
                "Opening the folder to read its files failed: \(failure.domain, privacy: .public) \(failure.code)"
            )
            return []
        }
    }
}
