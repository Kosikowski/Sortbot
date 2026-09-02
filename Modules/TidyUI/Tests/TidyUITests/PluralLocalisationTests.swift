import Foundation
import Testing
@testable import TidyUI

@Suite("Counted things read correctly in both languages")
struct PluralLocalisationTests {
    private func format(_ key: String, _ language: String, _ counts: Int...) throws -> String {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(
            format: template,
            locale: Locale(identifier: language),
            arguments: counts.map { $0 as any CVarArg }
        )
    }

    @Test("English singular and plural")
    func english() throws {
        #expect(try format("%lld files", "en", 1) == "1 file")
        #expect(try format("%lld files", "en", 5) == "5 files")
    }

    /// Polish has three forms where English has two: 1 plik, 2 pliki, 5 plików.
    /// A `count == 1 ? … : …` ternary gets two of these wrong, which is why the
    /// counts go through a stringsdict rather than through Swift.
    @Test("Polish inflects across all three forms")
    func polish() throws {
        #expect(try format("%lld files", "pl", 1) == "1 plik")
        #expect(try format("%lld files", "pl", 2) == "2 pliki")
        #expect(try format("%lld files", "pl", 3) == "3 pliki")
        #expect(try format("%lld files", "pl", 5) == "5 plików")
        #expect(try format("%lld files", "pl", 12) == "12 plików")
        #expect(try format("%lld files", "pl", 22) == "22 pliki")
    }

    @Test("Rules and folders inflect too")
    func otherNouns() throws {
        #expect(try format("%lld rules", "pl", 1) == "1 regułę")
        #expect(try format("%lld rules", "pl", 3) == "3 reguły")
        #expect(try format("%lld rules", "pl", 7) == "7 reguł")
        #expect(try format("%lld folders", "pl", 1) == "1 folder")
        #expect(try format("%lld folders", "pl", 4) == "4 foldery")
        #expect(try format("%lld folders", "pl", 9) == "9 folderów")
    }

    /// A plural placed after a positional argument must carry its own position.
    /// Without one it silently restarts at argument 1 and reports the file count
    /// as the folder count — which reads perfectly and is wrong.
    @Test("A sentence with two counts binds each to the right number", arguments: ["en", "pl"])
    func twoCountsBindCorrectly(language: String) throws {
        let sentence = try format(
            "%lld of %lld files will move into %lld folders",
            language,
            2, 3, 1
        )

        #expect(sentence.contains("2"))
        #expect(sentence.contains("3"))
        if language == "en" {
            #expect(sentence == "2 of 3 files will move into 1 folder")
        } else {
            #expect(sentence.hasSuffix("1 folderu"))
        }
    }

    @Test("The across-folders summary binds both counts", arguments: ["en", "pl"])
    func acrossFoldersBinds(language: String) throws {
        let sentence = try format("%lld files ready across %lld folders", language, 7, 2)

        #expect(sentence.contains("7"))
        #expect(sentence.contains("2"))
    }

    @Test("Every plural key exists in both languages with all Polish forms")
    func everyPluralIsComplete() throws {
        let english = try Self.stringsdict("en")
        let polish = try Self.stringsdict("pl")

        #expect(Set(english.keys) == Set(polish.keys))
        #expect(!english.isEmpty)

        for (key, entry) in polish {
            for (name, value) in entry where name != "NSStringLocalizedFormatKey" {
                let forms = try #require(value as? [String: Any], "\(key).\(name)")
                for category in ["one", "few", "many", "other"] {
                    #expect(forms[category] != nil, "\(key).\(name) has no \(category)")
                }
            }
        }
    }

    static func stringsdict(_ language: String) throws -> [String: [String: Any]] {
        let url = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))?
                .url(forResource: "Localizable", withExtension: "stringsdict")
        )
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: [String: Any]])
    }
}
