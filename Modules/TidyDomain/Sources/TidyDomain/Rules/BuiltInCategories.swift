/// The stock categories, in resolution order (first match wins).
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
public enum BuiltInCategories {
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
        name: "Screenshots",
        destination: "Screenshots",
        condition: .all([
            .conformsToType("public.image"),
            .any([
                .nameMatchesGlob("screenshot*"),
                .nameMatchesGlob("screen shot*"),
                .nameMatchesGlob("cleanshot*"),
                .nameMatchesGlob("zrzut ekranu*"),
                .nameMatchesGlob("simulator screenshot*")
            ])
        ])
    )

    public static let design = rule(
        "design",
        name: "Design",
        destination: "Design",
        condition: .pathExtensionIn([
            "psd", "ai", "sketch", "fig", "xd", "afdesign", "afphoto", "afpub", "indd"
        ])
    )

    public static let images = rule(
        "images",
        name: "Images",
        destination: "Images",
        condition: .conformsToType("public.image")
    )

    public static let videos = rule(
        "videos",
        name: "Videos",
        destination: "Videos",
        condition: .conformsToType("public.movie")
    )

    public static let audio = rule(
        "audio",
        name: "Audio",
        destination: "Audio",
        condition: .conformsToType("public.audio")
    )

    public static let pdfs = rule(
        "pdfs",
        name: "PDFs",
        destination: "PDFs",
        condition: .conformsToType("com.adobe.pdf")
    )

    public static let ebooks = rule(
        "ebooks",
        name: "Ebooks",
        destination: "Ebooks",
        condition: .pathExtensionIn(["epub", "mobi", "azw", "azw3", "ibooks"])
    )

    public static let fonts = rule(
        "fonts",
        name: "Fonts",
        destination: "Fonts",
        condition: .any([
            .conformsToType("public.font"),
            .pathExtensionIn(["ttf", "otf", "ttc", "woff", "woff2"])
        ])
    )

    public static let models3D = rule(
        "models3d",
        name: "3D Models",
        destination: "3D Models",
        condition: .pathExtensionIn([
            "usdz", "usda", "usdc", "obj", "stl", "blend", "fbx", "dae", "gltf", "glb", "3mf"
        ])
    )

    public static let installers = rule(
        "installers",
        name: "Installers",
        destination: "Installers",
        condition: .pathExtensionIn(["dmg", "pkg", "mpkg", "iso"])
    )

    public static let applications = rule(
        "applications",
        name: "Apps",
        destination: "Apps",
        condition: .all([.isPackage, .pathExtensionIn(["app"])])
    )

    public static let spreadsheets = rule(
        "spreadsheets",
        name: "Spreadsheets",
        destination: "Spreadsheets",
        condition: .pathExtensionIn(["xlsx", "xls", "xlsm", "numbers", "csv", "tsv", "ods"])
    )

    public static let presentations = rule(
        "presentations",
        name: "Presentations",
        destination: "Presentations",
        condition: .pathExtensionIn(["pptx", "ppt", "key", "odp"])
    )

    public static let code = rule(
        "code",
        name: "Code",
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
        name: "Documents",
        destination: "Documents",
        condition: .pathExtensionIn([
            "doc", "docx", "pages", "txt", "text", "rtf", "rtfd", "md", "markdown",
            "odt", "tex", "log"
        ])
    )

    public static let archives = rule(
        "archives",
        name: "Archives",
        destination: "Archives",
        condition: .any([
            .conformsToType("public.archive"),
            .pathExtensionIn(["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst"])
        ])
    )

    /// A sweep rather than a category: everything loose goes into a dated
    /// archive instead of being sorted by kind. Offered, never on by default —
    /// it is a different intent from tidying, and the user picks which they want.
    public static func desktopArchive(
        destination: String = "Desktop Archive",
        granularity: DateGranularity = .month
    ) -> TidyRule {
        TidyRule(
            id: RuleID("builtin.desktoparchive"),
            name: "Archive by date",
            destinationSubpath: destination,
            // Matches anything: a sweep is defined by where files go, not by
            // what they are.
            condition: .all([]),
            isEnabled: true,
            isBuiltIn: true,
            destinationStyle: .dated(field: .modified, granularity: granularity)
        )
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
