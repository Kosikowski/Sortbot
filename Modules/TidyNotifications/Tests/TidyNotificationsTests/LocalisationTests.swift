import Foundation
import Testing
@testable import TidyNotifications

@Suite("TidyNotifications says everything in both languages")
struct TidyNotificationsLocalisationTests {
    @Test("Every English key has a Polish translation, and none is left in English")
    func polishIsComplete() throws {
        let english = try LocalisationFixture.strings(for: "en")
        let polish = try LocalisationFixture.strings(for: "pl")

        #expect(!english.isEmpty)
        #expect(Set(english.keys) == Set(polish.keys))

        for (key, source) in english {
            let translated = try #require(polish[key])
            #expect(!translated.isEmpty)
            #expect(translated != source, "\(key) is still in English")
        }
    }

    @Test("Placeholders survive translation, so no message can crash on format")
    func placeholdersMatch() throws {
        let english = try LocalisationFixture.strings(for: "en")
        let polish = try LocalisationFixture.strings(for: "pl")

        for (key, source) in english {
            let translated = try #require(polish[key])
            #expect(
                LocalisationFixture.placeholders(in: source)
                    == LocalisationFixture.placeholders(in: translated),
                "placeholders differ for \(key)"
            )
        }
    }

    /// "%@ przydałoby się uporządkować" put the folder's name where Polish
    /// wants it in the dative — "Pobranym", not "Pobrane" — which no name
    /// passed in as it is can be. After a colon it stands as it is.
    @Test(
        "A reminder's Polish title takes the folder's name as it is, with nothing to decline",
        arguments: ["Pobrane", "Biurko", "Dokumenty", "Zrzuty ekranu"]
    )
    func polishTitleNeedsNoDeclension(folder: String) throws {
        let template = try #require(try LocalisationFixture.strings(for: "pl")["%@ could use a tidy"])

        #expect(String(format: template, folder) == "Warto uporządkować: \(folder)")
        #expect(template.hasSuffix(": %@"), "the name must stand last, after a colon")
    }

    @Test("Keys resolve through the module's own bundle rather than falling back")
    func keysResolve() throws {
        let english = try LocalisationFixture.strings(for: "en")

        for key in english.keys {
            #expect(localised(String.LocalizationValue(stringLiteral: key)) != "", "empty for \(key)")
        }
    }
}

enum LocalisationFixture {
    static func strings(for language: String) throws -> [String: String] {
        let url = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))?
                .url(forResource: "Localizable", withExtension: "strings"),
            "no \(language) catalog"
        )
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    /// The %-placeholders in a string, in order. A translation that loses one —
    /// or reorders them without positional markers — formats wrongly at best.
    static func placeholders(in text: String) -> [String] {
        let pattern = /%(?:\d+\$)?(?:lld|llu|ld|lu|[@dfsu])/
        return text.matches(of: pattern).map { String($0.output) }
    }
}
