/// Spots files the user has put back where they wanted them.
///
/// Dragging a file out of a category folder is an unmistakable instruction, and
/// the only one the app gets without asking. A file sitting where a past tidy
/// took one *from*, while the one that tidy filed is no longer where it was
/// filed, is taken as exactly that.
///
/// Both halves matter. A name alone is not a file: `invoice.pdf` downloaded
/// today is not the `invoice.pdf` a tidy filed last month, and while that one is
/// still in its category folder, today's is plainly a newcomer. Without the
/// second half every common name — `document.pdf`, `IMG_0001.JPG` — became a
/// permanent exception the first time a second file of that name arrived.
///
/// The reading can still be wrong, which is why the exceptions are listed in
/// Settings with a way to forget each one: a file deleted from its category
/// folder by hand, followed by a newcomer of the same name, looks exactly like
/// a rescue.
public enum RescuedFileDetector {
    /// Whether the file a tidy filed is still where that tidy put it.
    public enum Filing: Sendable {
        case stillFiled
        case gone
        /// The folder it was filed into cannot be looked at from here.
        case unknown
    }

    /// One recorded move that a file now present could be the return of.
    public struct PossibleReturn: Sendable {
        public let record: TidyRecord
        public let entry: TidyRecordEntry
        fileprivate let paths: [ReturnedPath]
    }

    /// The paths, relative to the folder the records were tidied from, of
    /// files the user has moved back.
    ///
    /// - Parameters:
    ///   - filing: where each recorded move stands now. Asked only about
    ///     entries a present file could be the return of.
    ///   - counts: whether a record is still evidence about a path — false for
    ///     one the user told the app to forget (`WatchPolicy.forgottenReturns`).
    public static func rescuedPaths(
        candidates: [FileCandidate],
        records: [TidyRecord],
        counts: (TidyRecord, String) -> Bool = { _, _ in true },
        filing: (TidyRecord, TidyRecordEntry) -> Filing
    ) -> Set<String> {
        rescuedPaths(
            from: possibleReturns(candidates: candidates, records: records, counts: counts),
            filing: filing
        )
    }

    /// The recorded moves a file now present could be the return of — the
    /// only ones worth finding out about, which is why they are separate: the
    /// caller has to look in the folders they were filed into before it can
    /// answer, and should look nowhere else.
    public static func possibleReturns(
        candidates: [FileCandidate],
        records: [TidyRecord],
        counts: (TidyRecord, String) -> Bool = { _, _ in true }
    ) -> [PossibleReturn] {
        guard !candidates.isEmpty, !records.isEmpty else { return [] }

        let presentPaths = Set(candidates.map(\.relativePath))
        return records.flatMap { record in
            // Undo would have marked the entry undone, so a file back where an
            // entry says it was taken from did not get there by our hand.
            record.entries.filter { !$0.isUndone }.compactMap { entry in
                let returned = returnedPaths(of: entry, in: record).filter {
                    presentPaths.contains($0.path) && counts(record, $0.path)
                }
                return returned.isEmpty ? nil : PossibleReturn(record: record, entry: entry, paths: returned)
            }
        }
    }

    public static func rescuedPaths(
        from returns: [PossibleReturn],
        filing: (TidyRecord, TidyRecordEntry) -> Filing
    ) -> Set<String> {
        var rescued: Set<String> = []
        for possible in returns {
            switch filing(possible.record, possible.entry) {
            case .stillFiled:
                // The filed file is still filed, so whatever stands at its old
                // address is something else that arrived since.
                continue
            case .gone:
                rescued.formUnion(possible.paths.map(\.path))
            case .unknown:
                // Without a look at where it was filed, only the plainest case
                // is taken: the file back under the very name it left with. A
                // renamed one could as easily be a stranger, and the error to
                // make is leaving a file alone, not inventing an exception.
                rescued.formUnion(possible.paths.filter { !$0.isRenamed }.map(\.path))
            }
        }
        return rescued
    }

    fileprivate struct ReturnedPath: Sendable {
        let path: String
        /// Under the name the tidy gave it rather than the one it left with.
        let isRenamed: Bool
    }

    /// Where a file the user moved back would now be found: under the name it
    /// left with, or — for a tidy that renamed it, or numbered it to keep both
    /// — under the name the tidy gave it, dragged back into the folder it
    /// came from.
    private static func returnedPaths(of entry: TidyRecordEntry, in record: TidyRecord) -> [ReturnedPath] {
        var paths = [ReturnedPath(path: entry.sourceRelativePath, isRenamed: false)]

        let filedName = RelativePath.lastComponent(of: entry.destinationRelativePath)
        guard filedName != RelativePath.lastComponent(of: entry.sourceRelativePath) else { return paths }

        let renamed = RelativePath.joining(RelativePath.parent(of: entry.sourceRelativePath), filedName)
        // A rename where the file stood names the filed file itself: finding it
        // there is finding it still filed, never finding it returned.
        let isTheFiledFile = record.destinationFolderID == record.sourceFolderID
            && renamed == entry.destinationRelativePath
        if !isTheFiledFile {
            paths.append(ReturnedPath(path: renamed, isRenamed: true))
        }
        return paths
    }
}
