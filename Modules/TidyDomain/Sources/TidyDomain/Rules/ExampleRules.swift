internal import Foundation

/// Rules the app ships with, switched off.
///
/// A blank rule list is the failing that makes rule-based organisers hard to
/// adopt: the user is asked to invent a rule before they have seen one. These
/// arrive disabled, so nothing behaves differently until the user says so, and
/// they are ordinary custom rules — enable one, reorder it, edit it, delete it,
/// or copy its shape into a rule of your own.
///
/// Between them they use every clause the sentence builder offers, which is
/// what makes them its documentation: a person can open one, see the shape, and
/// copy it. When a clause is added to the builder, an example should follow it.
///
/// Every one of them opens in the editor. `RuleRoundTrip.editableDrafts(for:)`
/// offers an Edit button only where decomposing a rule and compiling it back
/// yields the very same rule, and an example that failed that would be
/// documentation nobody could open — the example tests hold them to it.
/// The list a first run starts with, and what Restore Default Rules puts back:
/// the specific example rules, switched off, ahead of the sixteen kinds they
/// narrow, and Large files after them — so, when switched on, it takes only the
/// big files no kind claimed and a long film still goes to Videos.
public enum ShippedRules {
    public static var all: [TidyRule] {
        let examples = ExampleRules.all
        let catchAll = examples.filter { $0.id == ExampleRules.largeFiles.id }
        let specific = examples.filter { $0.id != ExampleRules.largeFiles.id }
        return specific + KindRules.editableRules + catchAll
    }
}

public enum ExampleRules {
    /// Seeded on a first run only. Localised at that moment rather than looked
    /// up on every read, because unlike a fixed default these become the
    /// user's own rules the instant they are written down — renaming them
    /// afterwards is the user's business, not the app's.
    public static var all: [TidyRule] {
        [invoices, receipts, contracts, scans, drafts, finals, cameraImports,
         taggedForReview, smallImages, miniatures, wallpapers, recentDownloads,
         oldInstallers, datedScreenshots, largeFiles]
    }

    public static var invoices: TidyRule {
        rule(
            "invoices",
            destination: "Finance/Invoices",
            condition: .all([
                .conformsToType("com.adobe.pdf"),
                .nameContains(localisedWord("invoices"))
            ])
        )
    }

    public static var receipts: TidyRule {
        rule(
            "receipts",
            destination: "Finance/Receipts",
            condition: .nameContains(localisedWord("receipts"))
        )
    }

    public static var contracts: TidyRule {
        rule(
            "contracts",
            destination: "Legal/Contracts",
            condition: .nameContains(localisedWord("contracts"))
        )
    }

    /// A scanner names everything it produces the same way, which is what
    /// "begins with" is for — "Scan" anywhere in the name would also catch
    /// "Rescanned notes".
    public static var scans: TidyRule {
        rule(
            "scans",
            destination: "Documents/Scans",
            condition: .nameBeginsWith("Scan")
        )
    }

    /// The other end of the name: a suffix people add by hand, before the
    /// extension. A pattern rather than "ends with", because "ends with" reads
    /// the whole name, extension included — "Report-draft.docx" ends with
    /// ".docx" — so "-draft" alone would only ever have matched a file with no
    /// extension at all.
    public static var drafts: TidyRule {
        rule(
            "drafts",
            destination: "Drafts",
            condition: .nameMatchesGlob("*\(localisedWord("drafts")).*")
        )
    }

    /// The clause that reads a name's tail, used for what it is good at: the
    /// tail includes the extension, so "ends with -final.pdf" takes the PDF
    /// that was signed off and leaves the "-final.docx" it was made from.
    public static var finals: TidyRule {
        rule(
            "finals",
            destination: "Final",
            condition: .nameEndsWith("\(localisedWord("finals")).pdf")
        )
    }

    /// Cameras and phones name their files this way, and they arrive in bulk.
    public static var cameraImports: TidyRule {
        rule(
            "camera-imports",
            destination: "Photos/Camera",
            condition: .nameMatchesGlob("IMG_*")
        )
    }

    /// The tag is the user's own signal, which is why the rule does not try to
    /// guess what belongs in it.
    public static var taggedForReview: TidyRule {
        rule(
            "tagged-for-review",
            destination: "Review",
            condition: .hasTag(localisedWord("tagged-for-review"))
        )
    }

    public static var largeFiles: TidyRule {
        rule(
            "large-files",
            destination: "Large Files",
            // 1024 MB, not a decimal billion bytes: the editor counts whole
            // megabytes, and a size it cannot show is a rule it cannot open.
            condition: .largerThan(bytes: 1_073_741_824)
        )
    }

    /// Thumbnails and icons that came down with something else, told apart
    /// from real pictures by size rather than by name.
    public static var smallImages: TidyRule {
        rule(
            "small-images",
            destination: "Images/Small",
            condition: .all([
                .conformsToType("public.image"),
                // A whole megabyte, so the sentence builder can hold it.
                .smallerThan(bytes: 1_048_576)
            ])
        )
    }

    /// Small by what is shown rather than what is stored: thumbnails and
    /// icons, smaller than 800×600 — narrower than 800 and shorter than 600,
    /// measured as displayed.
    public static var miniatures: TidyRule {
        rule(
            "miniatures",
            destination: "Miniatures",
            condition: .all([
                .conformsToType("public.image"),
                .narrowerThan(pixels: 800),
                .shorterThan(pixels: 600)
            ])
        )
    }

    /// The other two sides: pictures at least the size of a 1920×1080 screen,
    /// which is what a wallpaper is. A limit is strict, so "at least 1920"
    /// is "wider than 1919" — written "wider than 1920", the commonest
    /// wallpaper of all, exactly 1920×1080, would not be one. The name says
    /// "1920×1080 or larger", so the 1919 in its sentence explains itself.
    public static var wallpapers: TidyRule {
        rule(
            "wallpapers",
            destination: "Images/Wallpapers",
            condition: .all([
                .conformsToType("public.image"),
                .widerThan(pixels: 1_919),
                .tallerThan(pixels: 1_079)
            ])
        )
    }

    /// The awkward one, and worth shipping for exactly that reason: this app's
    /// whole posture is to leave new files alone, so "newer than" earns its
    /// place only where the point is to *find* what just arrived rather than to
    /// file it away. Switched off like the rest, and a folder to look in.
    public static var recentDownloads: TidyRule {
        rule(
            "recent-downloads",
            destination: "This Week",
            condition: .newerThan(days: 7, field: .added)
        )
    }

    /// Installers are worth keeping for a while and worth not keeping forever.
    public static var oldInstallers: TidyRule {
        rule(
            "old-installers",
            destination: "Installers/Old",
            condition: .all([
                .pathExtensionIn(["dmg", "pkg"]),
                .olderThan(days: 90, field: .added)
            ])
        )
    }

    /// The one example that shows a rule doing more than choosing a folder: it
    /// also files by month and rewrites the name to sort. It takes exactly what
    /// the Screenshots kind takes, recordings included, so switching it on
    /// changes how captures are filed and never which files count as one.
    public static var datedScreenshots: TidyRule {
        rule(
            "dated-screenshots",
            destination: "Screenshots",
            condition: KindRules.screenCapture,
            renameStyle: .sortableDate(field: .created),
            destinationStyle: .dated(field: .created, granularity: .month)
        )
    }

    /// Destinations stay English on purpose, exactly as the kinds' folders
    /// do: a translated folder name would scatter a user's files across two sets
    /// of folders the first time they changed the app's language.
    private static func rule(
        _ identifier: String,
        destination: String,
        condition: FileCondition,
        renameStyle: RenameStyle = .keepOriginal,
        destinationStyle: DestinationStyle = .fixed
    ) -> TidyRule {
        TidyRule(
            id: RuleID("example.\(identifier)"),
            name: localisedName(identifier),
            destinationSubpath: destination,
            condition: condition,
            isEnabled: false,
            renameStyle: renameStyle,
            destinationStyle: destinationStyle
        )
    }

    /// The word a rule looks for in a name or a tag, in the language the
    /// user reads: someone reading Polish names a file "Faktura", not
    /// "Invoice". Unlike a destination, it moves nothing when the language
    /// changes — the rule is written down once, at seeding. A scanner's
    /// "Scan" and a camera's "IMG_" stay as the devices write them.
    private static func localisedWord(_ identifier: String) -> String {
        let key = "example.\(identifier).word"
        return Bundle.module.localizedString(forKey: key, value: key, table: nil)
    }

    /// Composed at runtime, so looked up through the bundle rather than
    /// `String(localized:)` — see the note on `KindRules.localisedName`
    /// for what interpolating a key into a `LocalizationValue` silently does.
    private static func localisedName(_ identifier: String) -> String {
        let key = "example.\(identifier).name"
        return Bundle.module.localizedString(forKey: key, value: key, table: nil)
    }
}
