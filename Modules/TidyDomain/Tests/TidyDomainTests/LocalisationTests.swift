import Foundation
import Testing
@testable import TidyDomain

@Suite("Screenshot patterns as a resource")
struct ScreenshotPatternTests {
    @Test("The resource is actually in the bundle")
    func resourceIsPresent() {
        #expect(ScreenshotPatterns.resourceIsPresent)
    }

    @Test("Patterns are loaded from the resource, not from the fallback")
    func loadsFromResource() throws {
        let byLanguage = try #require(ScreenshotPatterns.patternsByLanguage())

        #expect(byLanguage.count > 5)
        #expect(ScreenshotPatterns.all.count > ScreenshotPatterns.fallback.count)
    }

    @Test("Every language listed contributes at least one pattern")
    func everyLanguageHasPatterns() throws {
        let byLanguage = try #require(ScreenshotPatterns.patternsByLanguage())

        for (language, patterns) in byLanguage {
            #expect(!patterns.isEmpty, "no patterns for \(language)")
        }
    }

    @Test("All languages match at once, whatever the reader's own language")
    func matchesEveryLanguage() {
        let candidates = [
            "Screenshot 2026-08-30 at 10.15.png",
            "Zrzut ekranu 2026-08-30 o 10.15.png",
            "Bildschirmfoto 2026-08-30 um 10.15.png",
            "Captura de pantalla 2026-08-30.png",
            "CleanShot 2026-08-30 at 10.15.png"
        ]

        for name in candidates {
            let candidate = FileCandidate(
                relativePath: name,
                type: FileTypeDescriptor(
                    identifier: "public.png",
                    conformsTo: ["public.png", "public.image"]
                )
            )
            #expect(
                BuiltInCategories.screenshots.matches(candidate, now: Date()),
                "did not match \(name)"
            )
        }
    }

    @Test("An ordinary image is still not a screenshot")
    func doesNotOvermatch() {
        let candidate = FileCandidate(
            relativePath: "holiday sunset.jpg",
            type: FileTypeDescriptor(
                identifier: "public.jpeg",
                conformsTo: ["public.jpeg", "public.image"]
            )
        )

        #expect(!BuiltInCategories.screenshots.matches(candidate, now: Date()))
    }

    @Test("Patterns are stable between runs, so the rule can be diffed")
    func patternsAreOrdered() {
        #expect(ScreenshotPatterns.all == ScreenshotPatterns.all.sorted())
    }

    @Test("Patterns are lowercased, since glob matching is case-folded")
    func patternsAreLowercased() {
        #expect(ScreenshotPatterns.all.allSatisfy { $0 == $0.lowercased() })
    }
}

@Suite("Example rule names come from the catalog")
struct ExampleRuleLocalisationTests {
    @Test("Every example resolves to a real name, never to its key")
    func namesResolve() {
        for rule in ExampleRules.all {
            #expect(!rule.name.isEmpty)
            #expect(!rule.name.hasPrefix("example."), "unresolved key for \(rule.id.rawValue)")
        }
    }

    @Test("Polish is actually translated, not just declared")
    func polishResolves() throws {
        let polish = try #require(CategoryNameLocalisationTests.bundle(for: "pl"))
        let english = try #require(CategoryNameLocalisationTests.bundle(for: "en"))

        for rule in ExampleRules.all {
            // The key is the id with the prefix the rule builder gave it.
            let key = "\(rule.id.rawValue).name"
            let translated = polish.localizedString(forKey: key, value: key, table: nil)
            #expect(translated != key, "no Polish for \(key)")
            #expect(!translated.isEmpty)
            let source = english.localizedString(forKey: key, value: key, table: nil)
            #expect(translated != source, "\(key) looks untranslated")
        }
    }

    /// A Polish reader names a file "Faktura", so an example looking for
    /// "invoice" would match nothing on their Mac.
    @Test("The words an example looks for are Polish in Polish")
    func matchWordsTranslate() throws {
        let polish = try #require(CategoryNameLocalisationTests.bundle(for: "pl"))
        let english = try #require(CategoryNameLocalisationTests.bundle(for: "en"))

        for identifier in ["invoices", "receipts", "contracts", "drafts", "tagged-for-review"] {
            let key = "example.\(identifier).word"
            let source = english.localizedString(forKey: key, value: key, table: nil)
            let translated = polish.localizedString(forKey: key, value: key, table: nil)
            #expect(source != key, "no English for \(key)")
            #expect(translated != key, "no Polish for \(key)")
            #expect(translated != source, "\(key) looks untranslated")
        }
    }

    @Test("Every example ships switched off")
    func examplesAreOff() {
        // The catalog test is the natural place to notice this too: a name that
        // resolves on a rule that is already doing something would be the app
        // filing files by a rule nobody wrote.
        #expect(ExampleRules.all.allSatisfy { !$0.isEnabled })
        #expect(ExampleRules.all.allSatisfy { !$0.isBuiltIn })
    }

    @Test("Ids are unique, so two examples cannot claim the same rule")
    func idsAreUnique() {
        #expect(Set(ExampleRules.all.map(\.id)).count == ExampleRules.all.count)
    }
}

@Suite("Built-in category names come from the catalog")
struct CategoryNameLocalisationTests {
    @Test("Every category resolves to a real name, never to its key")
    func namesResolve() {
        for rule in BuiltInCategories.defaultRules {
            #expect(!rule.name.isEmpty)
            #expect(!rule.name.hasPrefix("category."), "unresolved key for \(rule.id.rawValue)")
        }
    }

    @Test("The dated sweep is named from the catalog too")
    func sweepIsNamed() {
        let rule = BuiltInCategories.desktopArchive()

        #expect(!rule.name.hasPrefix("category."))
    }

    @Test("Every category the catalog is asked for has an entry", arguments: [
        "screenshots", "design", "images", "videos", "audio", "pdfs", "ebooks",
        "fonts", "models3d", "installers", "applications", "spreadsheets",
        "presentations", "code", "documents", "archives", "desktoparchive"
    ])
    func catalogCoversEveryCategory(identifier: String) {
        #expect(BuiltInCategories.localisedName(identifier) != "category.\(identifier).name")
    }

    @Test("Every category says what it takes")
    func everyCategoryIsSummarised() {
        for rule in BuiltInCategories.defaultRules {
            #expect(BuiltInCategories.matchSummary(for: rule.id) != nil, "no summary for \(rule.id.rawValue)")
        }
        #expect(BuiltInCategories.matchSummary(for: RuleID("custom.invoices")) == nil)
    }

    @Test("Polish is actually translated, not just declared")
    func polishResolves() throws {
        let polish = try #require(Self.bundle(for: "pl"))
        let english = try #require(Self.bundle(for: "en"))

        for identifier in Self.everyIdentifier {
            let key = "category.\(identifier).name"
            let translated = polish.localizedString(forKey: key, value: key, table: nil)
            #expect(translated != key, "no Polish for \(key)")
            #expect(!translated.isEmpty)
            // "Audio" and "Kod" aside, a Polish name that matches the English one
            // usually means the row was copied and never translated.
            if !["audio", "code"].contains(identifier) {
                let source = english.localizedString(forKey: key, value: key, table: nil)
                #expect(translated != source, "\(key) looks untranslated")
            }
        }
    }

    @Test("Both languages carry exactly the same keys")
    func languagesAgreeOnKeys() throws {
        let byLanguage = try Self.keysByLanguage()

        #expect(byLanguage["en"] == byLanguage["pl"])
        #expect(byLanguage["en"]?.isEmpty == false)
    }

    static let everyIdentifier = [
        "screenshots", "design", "images", "videos", "audio", "pdfs", "ebooks",
        "fonts", "models3d", "installers", "applications", "spreadsheets",
        "presentations", "code", "documents", "archives", "desktoparchive"
    ]

    static func bundle(for language: String) -> Bundle? {
        Bundle.module.url(forResource: language, withExtension: "lproj")
            .flatMap(Bundle.init(url:))
    }

    static func keysByLanguage() throws -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for language in ["en", "pl"] {
            let url = try #require(
                bundle(for: language)?.url(forResource: "Localizable", withExtension: "strings")
            )
            let contents = try #require(
                NSDictionary(contentsOf: url) as? [String: String]
            )
            result[language] = Set(contents.keys)
        }
        return result
    }

    @Test("Folder names on disk stay put, so changing language cannot scatter files")
    func destinationsAreNotLocalised() {
        let destinations = BuiltInCategories.defaultRules.map(\.destinationSubpath)

        #expect(destinations.contains("Screenshots"))
        #expect(destinations.contains("Documents"))
        #expect(destinations.contains("Images"))
    }
}
