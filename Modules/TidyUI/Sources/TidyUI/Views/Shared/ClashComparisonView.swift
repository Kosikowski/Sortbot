internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// What the comparison of a clash says, worked out from the two files: the
/// lines of facts, which of them differ, and what to call each side.
///
/// Apart from the views so it can be tested without drawing anything.
struct ClashComparisonFacts: Equatable {
    /// One kind of fact, in the order the lines are shown.
    enum Fact: CaseIterable, Hashable {
        case kind
        case size
        case modified
        case dimensions
        case duration
        case pages
    }

    /// A line: a fact about each file, either of which may be unknown.
    struct Row: Identifiable, Equatable {
        let fact: Fact
        let incoming: String?
        let other: String?
        /// Told apart so the eye goes to what is not the same — by the facts
        /// themselves, not by how they are written.
        let differs: Bool

        var id: Fact { fact }
    }

    /// Only the facts at least one of the files has: a photo has no pages,
    /// and a line of two dashes says nothing.
    let rows: [Row]

    init(_ comparison: ClashComparison) {
        rows = Fact.allCases.compactMap { fact in
            let incoming = comparison.incoming
            let other = comparison.other
            guard Self.raw(fact, of: incoming) != nil || Self.raw(fact, of: other) != nil else { return nil }
            let differs = Self.raw(fact, of: incoming) != Self.raw(fact, of: other)
            // Two sizes a few bytes apart are both "3.1 MB", two times a few
            // seconds apart the same minute: written as they are, the
            // difference would be drawn and not be seen.
            var shownIncoming = Self.value(of: fact, for: incoming)
            var shownOther = Self.value(of: fact, for: other)
            if differs, shownIncoming == shownOther {
                shownIncoming = Self.value(of: fact, for: incoming, precisely: true)
                shownOther = Self.value(of: fact, for: other, precisely: true)
            }
            return Row(fact: fact, incoming: shownIncoming, other: shownOther, differs: differs)
        }
    }

    /// A fact as it is, to tell two files apart by: a size to the byte, a time
    /// to the second, a length to the tenth of a second.
    static func raw(_ fact: Fact, of file: FileDetails) -> AnyHashable? {
        switch fact {
        case .kind:
            file.isFolder ? AnyHashable("folder") : file.kind.map(AnyHashable.init)
        case .size:
            file.byteSize.map(AnyHashable.init)
        case .modified:
            file.modifiedAt.map { AnyHashable(Int($0.timeIntervalSince1970.rounded(.down))) }
        case .dimensions:
            file.pixelSize.map(AnyHashable.init)
        case .duration:
            file.duration.map { AnyHashable(Int(($0 * 10).rounded())) }
        case .pages:
            file.pageCount.map(AnyHashable.init)
        }
    }

    /// A fact as the line writes it: as the Finder would, or `precisely` —
    /// every byte, every second — where that is the only way two different
    /// facts read differently.
    static func value(of fact: Fact, for file: FileDetails, precisely: Bool = false) -> String? {
        switch fact {
        case .kind:
            file.isFolder ? localised("Folder") : file.kind
        case .size:
            file.byteSize.map { precisely ? exactSize($0) : FileSizeText.string($0) }
        case .modified:
            file.modifiedAt.map {
                $0.formatted(date: .abbreviated, time: precisely ? .standard : .shortened)
            }
        case .dimensions:
            file.pixelSize.map(dimensions)
        case .duration:
            file.duration.map { duration($0, precisely: precisely) }
        case .pages:
            file.pageCount.map { pages in localised("\(pages) pages") }
        }
    }

    /// Every byte, as the Finder's Get Info writes it beside the rounded size.
    static func exactSize(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, allowedUnits: .bytes))
    }

    static func title(of fact: Fact) -> String {
        switch fact {
        case .kind: localised("Kind")
        case .size: localised("Size")
        case .modified: localised("Modified")
        case .dimensions: localised("Dimensions")
        case .duration: localised("Duration")
        case .pages: localised("Pages")
        }
    }

    /// Width by height, as the Finder's Get Info writes it.
    static func dimensions(_ size: PixelSize) -> String {
        "\(size.width) × \(size.height)"
    }

    /// Minutes and seconds, and hours once there are any — with tenths of a
    /// second, `precisely`.
    static func duration(_ seconds: TimeInterval, precisely: Bool = false) -> String {
        let tenths = precisely ? 1 : 0
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600
            ? .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: tenths)
            : .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: tenths)
        return Duration.seconds(seconds).formatted(.time(pattern: pattern))
    }

    /// Whether reading both to the end could find them the same: two files
    /// here, of one size. Anything else is told without reading.
    static func couldBeIdentical(_ comparison: ClashComparison) -> Bool {
        let incoming = comparison.incoming
        let other = comparison.other
        guard let size = incoming.byteSize, size == other.byteSize else { return false }
        return !incoming.isFolder && !other.isFolder && !incoming.isInCloud && !other.isInCloud
    }

    /// The line over the two files: whose name, and where.
    ///
    /// - Parameter root: the folder the plan files into, by name.
    static func heading(for entry: PlanEntry, root: String) -> String {
        let folder = folderName(of: entry, root: root)
        return entry.conflict == .planCollision
            ? localised("Two files want “\(entry.intendedName)” in “\(folder)”")
            : localised("“\(entry.intendedName)” is already in “\(folder)”")
    }

    /// The folder the name is taken in, as the tree names it: the folder the
    /// plan files into itself, for a file renamed where it stands.
    static func folderName(of entry: PlanEntry, root: String) -> String {
        entry.destinationDirectory.isEmpty ? root : RelativePath.lastComponent(of: entry.destinationDirectory)
    }

    /// Where another file of the plan is now: its folder within the one being
    /// tidied, or that folder itself for a file at its top.
    static func origin(of path: String, in folderName: String) -> String {
        let parent = RelativePath.parent(of: path)
        return parent.isEmpty ? folderName : parent
    }

    /// The line under another file of the plan: where it comes from, or, for
    /// one staying put, where it stays.
    static func originLine(of path: String, in folderName: String, moves: Bool) -> String {
        let folder = origin(of: path, in: folderName)
        return moves ? localised("from \(folder)") : localised("in \(folder)")
    }

    /// What the other file is to the one moving: already there, moving there
    /// too — or, unticked or skipped, staying where it is though the plan
    /// still holds the name for it.
    static func otherTitle(for entry: PlanEntry, partner: PlanEntry?) -> String {
        guard entry.conflict == .planCollision else { return localised("Already there") }
        return partner.map(PlanDigest.moves) == false
            ? localised("Staying where it is")
            : localised("Also moving here")
    }

    /// The button's words for each way of settling the clash.
    static func name(of resolution: ConflictResolution) -> String {
        switch resolution {
        case .keepBoth: localised("Keep Both")
        case .skip: localised("Skip")
        case .replace: localised("Replace")
        }
    }

    /// The ways this clash can be settled: Replace only where it is offered.
    static func resolutions(for entry: PlanEntry) -> [ConflictResolution] {
        entry.offersReplace ? [.keepBoth, .skip, .replace] : [.keepBoth, .skip]
    }
}

/// A clashing file's Compare button, which opens the two files side by side.
struct ClashCompareButton: View {
    let entry: PlanEntry
    @Bindable var viewModel: MainViewModel
    @State private var isShown = false

    var body: some View {
        Button {
            isShown.toggle()
        } label: {
            Label(module: "Compare", systemImage: "square.split.2x1")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .tint(Theme.secondaryLabel)
        .help(help)
        .accessibilityLabel(help)
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            ClashComparisonView(entryID: entry.id, viewModel: viewModel) { isShown = false }
        }
    }

    private var help: Text {
        entry.conflict == .planCollision
            ? Text(module: "Compare with the other file going there")
            : Text(module: "Compare with the file already there")
    }
}

/// The two files of a clash side by side, and the choice that settles it.
///
/// Opens on what the plan already knows, so it is never empty, then fills in
/// what the files themselves say. Whether they are the same file is read last,
/// since it can take a while. Closing the popover stops all of it — the read
/// of the files, their thumbnails and lengths, and the comparison of bytes —
/// and the folders' grants close with it.
///
/// Everything shown is of the clash as it is now: a re-plan can change it
/// under an open popover — the other file another one, or the clash now with
/// a file already there — and what was read about the last one is not shown
/// for it, but read again.
struct ClashComparisonView: View {
    let entryID: PlanEntry.ID
    @Bindable var viewModel: MainViewModel
    let close: () -> Void

    /// What the plan knows, worked out once for each clash rather than on
    /// every drawing.
    @State private var planned: ClashComparison?
    @State private var loaded: ClashComparison?
    /// Whether the files `loaded` was read from hold the same bytes.
    @State private var sameContents: Bool?
    @State private var isReading = true

    var body: some View {
        let subject = viewModel.clashSubject(forEntry: entryID)
        VStack(alignment: .leading, spacing: 14) {
            if let subject, let entry, let comparison = shown(for: subject) {
                content(entry: entry, comparison: comparison)
            } else {
                Text(module: "This file no longer clashes with another.")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 440)
        .task(id: subject) { await read(subject) }
    }

    private var entry: PlanEntry? {
        viewModel.plan?.allEntries.first { $0.id == entryID }
    }

    /// What is known of the clash as it is now: what was read, else what the
    /// plan knows — each only when it is of this clash.
    private func shown(for subject: ClashSubject) -> ClashComparison? {
        if let loaded, loaded.subject == subject { return loaded }
        if let planned, planned.subject == subject { return planned }
        return viewModel.plannedComparison(forEntry: entryID)
    }

    private func read(_ subject: ClashSubject?) async {
        loaded = nil
        sameContents = nil
        planned = viewModel.plannedComparison(forEntry: entryID)
        guard let subject else { return }
        isReading = true
        defer { isReading = false }
        guard let comparison = await viewModel.comparison(forEntry: entryID),
              comparison.subject == subject
        else { return }
        loaded = comparison
        // Only two files read from disk, of one size, could be the same: one
        // described from the plan alone could not be read, and would not be
        // read through either.
        guard !Task.isCancelled, comparison.wasRead, ClashComparisonFacts.couldBeIdentical(comparison) else { return }
        sameContents = await viewModel.sameContents(forEntry: entryID)
    }

    @ViewBuilder
    private func content(entry: PlanEntry, comparison: ClashComparison) -> some View {
        let facts = ClashComparisonFacts(comparison)
        let symbol = FileIcon.symbol(for: entry.candidate)
        let partner = viewModel.plan?.clashPartner(of: entry)

        Text(verbatim: ClashComparisonFacts.heading(for: entry, root: root))
            .font(.headline)
            .lineLimit(2)
            .truncationMode(.middle)
            .fixedSize(horizontal: false, vertical: true)

        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                ClashFileCard(
                    title: localised("Moving in"),
                    file: comparison.incoming,
                    symbol: symbol,
                    origin: nil
                )
                ClashFileCard(
                    title: ClashComparisonFacts.otherTitle(for: entry, partner: partner),
                    file: comparison.other,
                    symbol: symbol,
                    origin: comparison.otherSource.map {
                        ClashComparisonFacts.originLine(
                            of: $0,
                            in: sourceName,
                            moves: partner.map(PlanDigest.moves) ?? true
                        )
                    }
                )
            }
            ForEach(facts.rows) { row in
                GridRow {
                    Text(verbatim: ClashComparisonFacts.title(of: row.fact))
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    value(row.incoming, differs: row.differs)
                    value(row.other, differs: row.differs)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout)

        identity(comparison)

        Divider()

        HStack(spacing: 8) {
            Text(module: "When a file of the same name exists")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            ForEach(ClashComparisonFacts.resolutions(for: entry), id: \.self) { resolution in
                resolutionButton(resolution, entry: entry)
            }
        }
    }

    @ViewBuilder
    private func value(_ text: String?, differs: Bool) -> some View {
        Text(verbatim: text ?? "—")
            .foregroundStyle(differs ? .primary : .secondary)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.middle)
    }

    /// Whether they are the same file: said only when it is known, and while
    /// it is being found out, only where it could be.
    @ViewBuilder
    private func identity(_ comparison: ClashComparison) -> some View {
        if sameContents == true, loaded?.subject == comparison.subject {
            Label {
                Text(module: "Identical copies — nothing is lost whichever you keep.")
            } icon: {
                Image(systemName: "equal.circle")
                    .foregroundStyle(Theme.mint)
            }
            .font(.callout)
        } else if isReading, ClashComparisonFacts.couldBeIdentical(comparison) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(module: "Checking whether they’re identical…")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func resolutionButton(_ resolution: ConflictResolution, entry: PlanEntry) -> some View {
        let isChosen = entry.resolution == resolution
        return Button {
            viewModel.setResolution(resolution, entryID: entry.id)
            close()
        } label: {
            HStack(spacing: 4) {
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                Text(verbatim: ClashComparisonFacts.name(of: resolution))
            }
        }
        .buttonStyle(.bordered)
        // The one choice that destroys something, in red as in the menu.
        .tint(resolution == .replace ? Theme.danger : nil)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// The folder being tidied, by name.
    private var sourceName: String {
        if case let .preview(folder, _, _, _) = viewModel.state { return folder.displayName }
        return ""
    }

    /// The folder the plan files into, by name.
    private var root: String {
        if let elsewhere = viewModel.destinationFolderName { return elsewhere }
        if case let .preview(folder, _, _, _) = viewModel.state { return folder.displayName }
        return ""
    }
}

/// One of the two files: its picture, what it is to the other, and its name.
private struct ClashFileCard: View {
    let title: String
    let file: FileDetails
    let symbol: String
    /// Where the file is now, for another file of the plan.
    let origin: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            picture
                .frame(width: 128, height: 128)
            Text(verbatim: file.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if let origin {
                Text(verbatim: origin)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(width: 160, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var picture: some View {
        if let thumbnail = file.thumbnail {
            Image(decorative: thumbnail, scale: 2)
                .resizable()
                .scaledToFit()
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary.opacity(0.5))
                Image(systemName: file.isInCloud ? "icloud" : file.isFolder ? "folder" : symbol)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
        }
    }
}
