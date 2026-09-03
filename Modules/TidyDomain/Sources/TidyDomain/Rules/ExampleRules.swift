internal import Foundation

/// Rules the app ships with, switched off.
///
/// A blank rule list is the failing that makes rule-based organisers hard to
/// adopt: the user is asked to invent a rule before they have seen one. These
/// arrive disabled, so nothing behaves differently until the user says so, and
/// they are ordinary custom rules — enable one, edit it, or copy its shape into
/// a rule of your own. Between them they use every clause the sentence builder
/// offers, which makes them the documentation as well as the starting point.
public enum ExampleRules {
    /// Seeded on a first run only. Localised at that moment rather than looked
    /// up on every read, because unlike a built-in category these become the
    /// user's own rules the instant they are written down — renaming them
    /// afterwards is the user's business, not the app's.
    public static var all: [TidyRule] {
        [invoices, receipts, contracts, cameraImports, taggedForReview,
         largeFiles, oldInstallers, datedScreenshots]
    }

    public static var invoices: TidyRule {
        rule(
            "invoices",
            destination: "Finance/Invoices",
            condition: .all([
                .conformsToType("com.adobe.pdf"),
                .nameContains("invoice")
            ])
        )
    }

    public static var receipts: TidyRule {
        rule(
            "receipts",
            destination: "Finance/Receipts",
            condition: .nameContains("receipt")
        )
    }

    public static var contracts: TidyRule {
        rule(
            "contracts",
            destination: "Legal/Contracts",
            condition: .nameContains("contract")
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
            condition: .hasTag("Review")
        )
    }

    public static var largeFiles: TidyRule {
        rule(
            "large-files",
            destination: "Large Files",
            condition: .largerThan(bytes: 1_000_000_000)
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
    /// also files by month and rewrites the name to sort.
    public static var datedScreenshots: TidyRule {
        rule(
            "dated-screenshots",
            destination: "Screenshots",
            condition: .all([
                .conformsToType("public.image"),
                .any(ScreenshotPatterns.all.map { .nameMatchesGlob($0) })
            ]),
            renameStyle: .sortableDate(field: .created),
            destinationStyle: .dated(field: .created, granularity: .month)
        )
    }

    /// Destinations stay English on purpose, exactly as the built-in categories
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

    /// Composed at runtime, so looked up through the bundle rather than
    /// `String(localized:)` — see the note on `BuiltInCategories.localisedName`
    /// for what interpolating a key into a `LocalizationValue` silently does.
    private static func localisedName(_ identifier: String) -> String {
        let key = "example.\(identifier).name"
        return Bundle.module.localizedString(forKey: key, value: key, table: nil)
    }
}
