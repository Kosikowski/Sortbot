internal import Foundation

/// The sixteen rules that sort files by kind, in the order the shipped list
/// holds them (first match wins).
///
/// Order is load-bearing, because UTI conformance is broader than it looks:
///   * `.psd` conforms to `public.image` and `.ai` conforms to `com.adobe.pdf`,
///     so Design must outrank Images and PDFs.
///   * source files and `.csv` conform to `public.plain-text`, so Code and
///     Spreadsheets must outrank Documents — and Documents matches an explicit
///     extension allow-list rather than a plain-text conformance test.
///   * `.epub`, `.usdz` and friends are zip containers, so they must outrank
///     Archives.
/// Changing this order changes where files land; the ordering tests guard it.
/// The user can reorder the copies in their list — the caption under it says
/// what that costs — but what ships is this.
public enum KindRules {
    /// The prefix every one of these rules' ids carries, in the fixed set and
    /// in the editable copies the user's list starts with — which is how a
    /// file placed by one is told from a file placed by a rule the user wrote.
    public static let idPrefix = "builtin."

    /// The sixteen rules as the user's list starts with them: the same ids,
    /// names, folders and conditions, but ordinary rules the user can edit,
    /// reorder and delete.
    ///
    /// Named at this moment, in the language the user reads, like the example
    /// rules — once written down they are the user's to rename.
    public static var editableRules: [TidyRule] {
        defaultRules.map { rule in
            TidyRule(
                id: rule.id,
                name: rule.name,
                destinationSubpath: rule.destinationSubpath,
                condition: rule.condition,
                isEnabled: rule.isEnabled,
                renameStyle: rule.renameStyle,
                destinationStyle: rule.destinationStyle
            )
        }
    }

    public static let defaultRules: [TidyRule] = [
        screenshots,
        design,
        images,
        videos,
        audio,
        pdfs,
        ebooks,
        fonts,
        models3D,
        installers,
        applications,
        spreadsheets,
        presentations,
        code,
        documents,
        archives
    ]

    public static let screenshots = rule(
        "screenshots",
        name: localisedName("screenshots"),
        destination: "Screenshots",
        condition: .all([
            .conformsToType("public.image"),
            .any(ScreenshotPatterns.all.map { .nameMatchesGlob($0) })
        ])
    )

    public static let design = rule(
        "design",
        name: localisedName("design"),
        destination: "Design",
        condition: .pathExtensionIn([
            "psd", "ai", "sketch", "fig", "xd", "afdesign", "afphoto", "afpub", "indd"
        ])
    )

    public static let images = rule(
        "images",
        name: localisedName("images"),
        destination: "Images",
        condition: .conformsToType("public.image")
    )

    public static let videos = rule(
        "videos",
        name: localisedName("videos"),
        destination: "Videos",
        condition: .conformsToType("public.movie")
    )

    public static let audio = rule(
        "audio",
        name: localisedName("audio"),
        destination: "Audio",
        condition: .conformsToType("public.audio")
    )

    public static let pdfs = rule(
        "pdfs",
        name: localisedName("pdfs"),
        destination: "PDFs",
        condition: .conformsToType("com.adobe.pdf")
    )

    public static let ebooks = rule(
        "ebooks",
        name: localisedName("ebooks"),
        destination: "Ebooks",
        condition: .pathExtensionIn(["epub", "mobi", "azw", "azw3", "ibooks"])
    )

    public static let fonts = rule(
        "fonts",
        name: localisedName("fonts"),
        destination: "Fonts",
        condition: .any([
            .conformsToType("public.font"),
            .pathExtensionIn(["ttf", "otf", "ttc", "woff", "woff2"])
        ])
    )

    public static let models3D = rule(
        "models3d",
        name: localisedName("models3d"),
        destination: "3D Models",
        condition: .pathExtensionIn([
            "usdz", "usda", "usdc", "obj", "stl", "blend", "fbx", "dae", "gltf", "glb", "3mf"
        ])
    )

    public static let installers = rule(
        "installers",
        name: localisedName("installers"),
        destination: "Installers",
        condition: .pathExtensionIn(["dmg", "pkg", "mpkg", "iso"])
    )

    public static let applications = rule(
        "applications",
        name: localisedName("applications"),
        destination: "Apps",
        // The type, not "a package named .app": an application bundle is what
        // the uniform type says it is, and it is a condition the rule editor
        // can show — which is what lets this rule be edited like any other.
        condition: .conformsToType("com.apple.application-bundle")
    )

    public static let spreadsheets = rule(
        "spreadsheets",
        name: localisedName("spreadsheets"),
        destination: "Spreadsheets",
        condition: .pathExtensionIn(["xlsx", "xls", "xlsm", "numbers", "csv", "tsv", "ods"])
    )

    public static let presentations = rule(
        "presentations",
        name: localisedName("presentations"),
        destination: "Presentations",
        condition: .pathExtensionIn(["pptx", "ppt", "key", "odp"])
    )

    public static let code = rule(
        "code",
        name: localisedName("code"),
        destination: "Code",
        condition: .any([
            .conformsToType("public.source-code"),
            .conformsToType("public.shell-script"),
            .pathExtensionIn([
                "json", "yaml", "yml", "toml", "xml", "plist", "ipynb", "sql", "gradle",
                "kt", "kts", "rs", "go", "ts", "tsx", "jsx", "vue", "svelte"
            ])
        ])
    )

    public static let documents = rule(
        "documents",
        name: localisedName("documents"),
        destination: "Documents",
        condition: .pathExtensionIn([
            "doc", "docx", "pages", "txt", "text", "rtf", "rtfd", "md", "markdown",
            "odt", "tex", "log"
        ])
    )

    public static let archives = rule(
        "archives",
        name: localisedName("archives"),
        destination: "Archives",
        condition: .any([
            .conformsToType("public.archive"),
            .pathExtensionIn(["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst"])
        ])
    )

    /// A sweep rather than a kind: everything loose goes into a dated
    /// archive instead of being sorted by kind. Offered, never on by default —
    /// it is a different intent from tidying, and the user picks which they want.
    public static func desktopArchive(
        destination: String = "Desktop Archive",
        granularity: DateGranularity = .month
    ) -> TidyRule {
        TidyRule(
            id: RuleID("builtin.desktoparchive"),
            name: localisedName("desktoparchive"),
            destinationSubpath: destination,
            // Matches anything: a sweep is defined by where files go, not by
            // what they are.
            condition: .all([]),
            isEnabled: true,
            isBuiltIn: true,
            destinationStyle: .dated(field: .modified, granularity: granularity)
        )
    }

    /// A kind's name in the language the user reads, looked up when the list is
    /// first written — after that the name is the user's. The destination stays
    /// English, because a folder that renamed itself when the user changed
    /// language would scatter their files across two sets of folders.
    static func localisedName(_ identifier: String) -> String {
        // Looked up through the bundle rather than `String(localized:)`, because
        // the key is composed at runtime. `String.LocalizationValue` is
        // expressible by string interpolation, so a composed key silently becomes
        // the *format* "category.%@.name" with the identifier as an argument —
        // a key that exists in no catalog, and which fails by returning itself.
        let key = "category.\(identifier).name"
        return Bundle.module.localizedString(forKey: key, value: key, table: nil)
    }

    /// What one of the sixteen kinds takes, in words, or `nil` for any other rule.
    ///
    /// Written out rather than derived from the condition: a list of uniform
    /// type identifiers is accurate and tells a person nothing.
    public static func matchSummary(for id: RuleID) -> String? {
        guard id.rawValue.hasPrefix(idPrefix) else { return nil }
        let key = "category.\(id.rawValue.dropFirst(idPrefix.count)).matches"
        let summary = Bundle.module.localizedString(forKey: key, value: key, table: nil)
        return summary == key ? nil : summary
    }

    private static func rule(
        _ identifier: String,
        name: String,
        destination: String,
        condition: FileCondition
    ) -> TidyRule {
        TidyRule(
            id: RuleID("builtin.\(identifier)"),
            name: name,
            destinationSubpath: destination,
            condition: condition,
            isBuiltIn: true
        )
    }
}
