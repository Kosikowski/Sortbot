/// Spots files the user has put back where they wanted them.
///
/// Dragging a file out of a category folder is an unmistakable instruction, and
/// the only one the app gets without asking. A file sitting at a path a past
/// tidy moved it *away* from is taken as exactly that.
///
/// The reading can be wrong — a different file could later take the same name —
/// but the consequence of being wrong is that the app leaves a file alone, which
/// is the direction to err in.
public enum RescuedFileDetector {
    public static func rescuedPaths(
        candidates: [FileCandidate],
        records: [TidyRecord]
    ) -> Set<String> {
        guard !candidates.isEmpty, !records.isEmpty else { return [] }

        let presentPaths = Set(candidates.map(\.relativePath))
        var rescued: Set<String> = []

        for record in records {
            for entry in record.entries where !entry.isUndone {
                // The file is back where the tidy took it from, and the tidy was
                // never undone — so it did not get there by our doing.
                if presentPaths.contains(entry.sourceRelativePath) {
                    rescued.insert(entry.sourceRelativePath)
                }
            }
        }
        return rescued
    }
}
