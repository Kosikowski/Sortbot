import Foundation
import Testing
@testable import TidyUI

@Suite("TidyUI says everything in both languages")
struct TidyUICatalogueTests {
    @Test("Every English key has a Polish translation")
    func polishIsComplete() throws {
        let english = try Self.strings("en")
        let polish = try Self.strings("pl")

        #expect(english.count > 150)
        #expect(Set(english.keys) == Set(polish.keys))

        for (key, translated) in polish {
            #expect(!translated.isEmpty, "empty translation for \(key)")
        }
    }

    /// A translation identical to its source is usually a row that was copied
    /// and never translated. The exceptions are words Polish genuinely shares.
    @Test("Almost nothing is left sitting in English")
    func nothingLeftInEnglish() throws {
        let english = try Self.strings("en")
        let polish = try Self.strings("pl")
        let shared: Set<String> = ["PDF", "MB", "px", "Folder", "iCloud", "Pro", "%@ · %@", "%@ %@", "%@, %@", "%@: %@", "Sortbot"]

        let untranslated = english
            .filter { polish[$0.key] == $0.value && !shared.contains($0.key) }
            .keys
            .sorted()

        #expect(untranslated.isEmpty, "still English: \(untranslated)")
    }

    @Test("Placeholders survive translation, so no message formats wrongly")
    func placeholdersMatch() throws {
        let english = try Self.strings("en")
        let polish = try Self.strings("pl")

        for (key, source) in english {
            let translated = try #require(polish[key])
            #expect(
                Self.placeholders(in: source) == Self.placeholders(in: translated),
                "placeholders differ for \(key)"
            )
        }
    }

    /// The catalog is only right if the keys resolve through *this* module's
    /// bundle. Reading from the app's would return the key itself, which looks
    /// like English and passes every other check here.
    @Test("Keys resolve through the module's own bundle")
    func resolvesFromModule() {
        #expect(localised("Cancel") == "Cancel")
        #expect(localised("Drop a folder to tidy") == "Drop a folder to tidy")
        #expect(localised("Nothing waiting") == "Nothing waiting")
    }

    @Test("Polish renders rather than falling back to the key")
    func polishRenders() throws {
        let polish = try #require(
            Bundle.module.url(forResource: "pl", withExtension: "lproj").flatMap(Bundle.init(url:))
        )

        #expect(polish.localizedString(forKey: "Cancel", value: nil, table: nil) == "Anuluj")
        #expect(
            polish.localizedString(forKey: "Drop a folder to tidy", value: nil, table: nil)
                == "Upuść folder, aby go uporządkować"
        )
    }

    static func strings(_ language: String) throws -> [String: String] {
        let url = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))?
                .url(forResource: "Localizable", withExtension: "strings")
        )
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    static func placeholders(in text: String) -> [String] {
        let pattern = /%(?:\d+\$)?(?:lld|llu|ld|lu|[@dfsu])/
        return text.matches(of: pattern).map { String($0.output) }
    }
}
