internal import Foundation
public import TidyDomain

/// Puts the two files of a name clash side by side, so the person settling it
/// can see what Keep Both, Skip and Replace each keep.
///
/// Nothing here changes a plan. It reads both files inside their folders'
/// grants, opened together for the one look and closed again: a preview sits
/// on screen for as long as the person likes, and a grant held open for all
/// of it would count against the system's cap for nothing.
public struct ClashComparisonService: Sendable {
    /// The thumbnails' side in pixels: twice the popover's 128 points, for a
    /// Retina screen.
    public static let thumbnailSide = 256

    private let access: any FolderAccessing
    private let inspector: any FileInspecting

    public init(access: any FolderAccessing, inspector: any FileInspecting) {
        self.access = access
        self.inspector = inspector
    }

    /// Which two files `entry`'s clash is between, or nil for an entry with
    /// none — or one whose partner the plan no longer holds.
    public static func subject(of entry: PlanEntry, in plan: TidyPlan) -> ClashSubject? {
        switch entry.conflict {
        case .existingFile:
            return ClashSubject(
                entryID: entry.id,
                kind: .existingFile,
                other: RelativePath.joining(entry.destinationDirectory, entry.intendedName),
                otherPlace: .destination
            )
        case .planCollision:
            guard let partner = plan.clashPartner(of: entry) else { return nil }
            return ClashSubject(
                entryID: entry.id,
                kind: .planCollision,
                other: partner.candidate.relativePath,
                otherPlace: .source
            )
        case nil:
            return nil
        }
    }

    /// What the plan already knows about the two files, with nothing read: the
    /// moving file as the scan saw it, and the one in its way as the planner
    /// fingerprinted it or the scan saw it. Shown at once, while the files
    /// themselves are read.
    public static func planned(_ entry: PlanEntry, in plan: TidyPlan) -> ClashComparison? {
        guard let subject = subject(of: entry, in: plan) else { return nil }
        let other: FileDetails
        if let partner = plan.clashPartner(of: entry) {
            other = details(from: partner.candidate)
        } else {
            // A fingerprint with no size is of something with no file size —
            // a folder, or a package such as a Pages document — and which of
            // the two only reading it can tell.
            let fingerprint = entry.replacing
            other = FileDetails(
                name: entry.intendedName,
                byteSize: fingerprint.flatMap { $0.size >= 0 ? $0.size : nil },
                modifiedAt: fingerprint?.modifiedAt
            )
        }
        return ClashComparison(
            subject: subject,
            incoming: details(from: entry.candidate),
            other: other,
            wasRead: false
        )
    }

    private static func details(from candidate: FileCandidate) -> FileDetails {
        FileDetails(
            name: candidate.name,
            byteSize: candidate.byteSize,
            modifiedAt: candidate.modifiedAt,
            pixelSize: candidate.pixelSize,
            isFolder: candidate.isDirectory && !candidate.isPackage,
            isInCloud: candidate.cloudStatus != .local
        )
    }

    /// Both files of `entry`'s clash as they are on disk, each in place of
    /// what the plan knows about it — or nil when neither can be read: its
    /// folder's grant gone, or both files.
    ///
    /// - Parameter destination: the folder the plan files into, when it is
    ///   not `source`.
    public func comparison(
        of entry: PlanEntry,
        in plan: TidyPlan,
        source: FolderReference,
        destination: FolderReference?
    ) async -> ClashComparison? {
        guard let planned = Self.planned(entry, in: plan) else { return nil }
        let inspector = inspector
        let side = Self.thumbnailSide
        return await withBoth(planned.subject, source: source, destination: destination) { incoming, other in
            // Two files, read side by side: each can wait on Quick Look.
            async let incomingDetails = inspector.details(of: incoming, thumbnailSide: side)
            async let otherDetails = inspector.details(of: other, thumbnailSide: side)
            let (readIncoming, readOther) = await (incomingDetails, otherDetails)
            // Closed on the way: what came back is only part of the files.
            guard !Task.isCancelled, readIncoming != nil || readOther != nil else { return nil }
            // One that could not be read — gone since the plan was made, say —
            // keeps what the plan knows, and the other is still shown as read.
            return ClashComparison(
                subject: planned.subject,
                incoming: readIncoming ?? planned.incoming,
                other: readOther ?? planned.other,
                wasRead: readIncoming != nil && readOther != nil
            )
        }
    }

    /// Whether the two files of `entry`'s clash hold the same bytes: nil when
    /// that cannot be told without downloading one, or either is not a file.
    ///
    /// Apart from `comparison` because it can take a while — two large videos
    /// of one size are read to the end — and the rest is wanted at once.
    public func sameContents(
        of entry: PlanEntry,
        in plan: TidyPlan,
        source: FolderReference,
        destination: FolderReference?
    ) async -> Bool? {
        guard let subject = Self.subject(of: entry, in: plan) else { return nil }
        let inspector = inspector
        return await withBoth(subject, source: source, destination: destination) { incoming, other in
            await inspector.hasSameContents(incoming, other)
        }
    }

    /// The folders a clash's two files are in: the one being tidied, and the
    /// one the plan files into only when the other file is there. Two files
    /// of the folder being tidied need nothing else — and a destination on a
    /// drive since unplugged must not stand in the way of reading them.
    static func folders(
        for subject: ClashSubject,
        source: FolderReference,
        destination: FolderReference?
    ) -> [FolderReference] {
        guard subject.otherPlace == .destination, let destination, destination.id != source.id else {
            return [source]
        }
        return [source, destination]
    }

    /// Opens the grants both files need, together, and hands their URLs over —
    /// nothing at all for a comparison already closed.
    private func withBoth<T: Sendable>(
        _ subject: ClashSubject,
        source: FolderReference,
        destination: FolderReference?,
        perform: @escaping @Sendable (URL, URL) async -> T?
    ) async -> T? {
        guard !Task.isCancelled else { return nil }
        let otherFolder = subject.otherPlace == .destination ? destination ?? source : source
        do {
            return try await access.withAccess(
                to: Self.folders(for: subject, source: source, destination: destination)
            ) { roots in
                guard let sourceRoot = roots[source.id], let otherRoot = roots[otherFolder.id] else { return nil }
                return await perform(
                    sourceRoot.appending(path: subject.entryID),
                    otherRoot.appending(path: subject.other)
                )
            }
        } catch is CancellationError {
            return nil
        } catch {
            // The comparison falls back on what the plan knows, which is all
            // it can do — but a grant gone looks from there like a file that
            // simply had nothing more to say.
            let failure = error as NSError
            ApplicationLog.comparison.error(
                "Opening the folders to compare a clash failed: \(failure.domain, privacy: .public) \(failure.code)"
            )
            return nil
        }
    }
}
