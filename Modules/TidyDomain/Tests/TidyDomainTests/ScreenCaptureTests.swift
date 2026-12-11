import Foundation
import Testing
@testable import TidyDomain

/// One capture as macOS 26 names it: its title and the "%@ %@ at %@" format
/// from screencaptureui's own string table, filled in with 2026-09-02 and
/// 10.15.44. Copied from the table rather than typed, because the names carry
/// characters nobody types — a soft hyphen in Dutch, a right-to-left mark
/// opening Arabic, no-break spaces in Czech and Russian. Thai's format runs
/// its title and date together with no space, and so do these.
struct MacCapture: Sendable, CustomTestStringConvertible {
    /// The language's key in ScreenshotPatterns.json.
    let language: String
    /// The macOS localisation the name comes from.
    let locale: String
    let isRecording: Bool
    /// What is left of the name once its date and time are gone.
    let title: String
    /// The name without its extension.
    let stem: String

    init(_ language: String, _ locale: String, isRecording: Bool, title: String, stem: String) {
        self.language = language
        self.locale = locale
        self.isRecording = isRecording
        self.title = title
        self.stem = stem
    }

    /// The extension macOS writes unless told otherwise.
    var pathExtension: String { isRecording ? "mov" : "png" }

    var fileName: String { "\(stem).\(pathExtension)" }

    var type: FileTypeDescriptor {
        isRecording ? Self.quickTime : Fixture.UTI.png
    }

    var testDescription: String { "\(locale) \(isRecording ? "recording" : "screenshot")" }

    static let quickTime = FileTypeDescriptor(
        identifier: "com.apple.quicktime-movie",
        conformsTo: ["public.movie", "public.audiovisual-content", "public.data", "public.item"]
    )

    static let all: [MacCapture] = [
        MacCapture("ar", "ar", isRecording: false, title: "\u{200F}لقطة الشاشة",
                   stem: "\u{200F}لقطة الشاشة 2026-09-02 في 10.15.44"),
        MacCapture("ar", "ar", isRecording: true, title: "\u{200F}تسجيل الشاشة",
                   stem: "\u{200F}تسجيل الشاشة 2026-09-02 في 10.15.44"),
        MacCapture("ca", "ca", isRecording: false, title: "Captura de pantalla",
                   stem: "Captura de pantalla 2026-09-02 a les 10.15.44"),
        MacCapture("ca", "ca", isRecording: true, title: "Gravació de pantalla",
                   stem: "Gravació de pantalla 2026-09-02 a les 10.15.44"),
        MacCapture("cs", "cs", isRecording: false, title: "Snímek obrazovky",
                   stem: "Snímek obrazovky 2026-09-02 v\u{A0}10.15.44"),
        MacCapture("cs", "cs", isRecording: true, title: "Záznam obrazovky",
                   stem: "Záznam obrazovky 2026-09-02 v\u{A0}10.15.44"),
        MacCapture("da", "da", isRecording: false, title: "Skærmbillede",
                   stem: "Skærmbillede 2026-09-02 kl. 10.15.44"),
        MacCapture("da", "da", isRecording: true, title: "Skærmoptagelse",
                   stem: "Skærmoptagelse 2026-09-02 kl. 10.15.44"),
        MacCapture("de", "de", isRecording: false, title: "Bildschirmfoto",
                   stem: "Bildschirmfoto 2026-09-02 um 10.15.44"),
        MacCapture("de", "de", isRecording: true, title: "Bildschirmaufnahme",
                   stem: "Bildschirmaufnahme 2026-09-02 um 10.15.44"),
        MacCapture("el", "el", isRecording: false, title: "Στιγμιότυπο οθόνης",
                   stem: "Στιγμιότυπο οθόνης 2026-09-02, 10.15.44"),
        MacCapture("el", "el", isRecording: true, title: "Εγγραφή οθόνης",
                   stem: "Εγγραφή οθόνης 2026-09-02, 10.15.44"),
        MacCapture("en", "en", isRecording: false, title: "Screenshot",
                   stem: "Screenshot 2026-09-02 at 10.15.44"),
        MacCapture("en", "en", isRecording: true, title: "Screen Recording",
                   stem: "Screen Recording 2026-09-02 at 10.15.44"),
        MacCapture("es", "es", isRecording: false, title: "Captura de pantalla",
                   stem: "Captura de pantalla 2026-09-02 a las 10.15.44"),
        MacCapture("es", "es", isRecording: true, title: "Grabación de pantalla",
                   stem: "Grabación de pantalla 2026-09-02 a las 10.15.44"),
        MacCapture("es", "es_419", isRecording: false, title: "Captura de pantalla",
                   stem: "Captura de pantalla 2026-09-02 a la(s) 10.15.44"),
        MacCapture("es", "es_419", isRecording: true, title: "Grabación de pantalla",
                   stem: "Grabación de pantalla 2026-09-02 a la(s) 10.15.44"),
        MacCapture("fi", "fi", isRecording: false, title: "Näyttökuva",
                   stem: "Näyttökuva 2026-09-02 kello 10.15.44"),
        MacCapture("fi", "fi", isRecording: true, title: "Näyttötallennus",
                   stem: "Näyttötallennus 2026-09-02 kello 10.15.44"),
        MacCapture("fr", "fr", isRecording: false, title: "Capture d’écran",
                   stem: "Capture d’écran 2026-09-02 à 10.15.44"),
        MacCapture("fr", "fr", isRecording: true, title: "Enregistrement de l’écran",
                   stem: "Enregistrement de l’écran 2026-09-02 à 10.15.44"),
        MacCapture("fr", "fr_CA", isRecording: false, title: "Capture d’écran",
                   stem: "Capture d’écran, le 2026-09-02 à 10.15.44"),
        MacCapture("fr", "fr_CA", isRecording: true, title: "Enregistrement d’écran",
                   stem: "Enregistrement d’écran, le 2026-09-02 à 10.15.44"),
        MacCapture("he", "he", isRecording: false, title: "צילום מסך",
                   stem: "צילום מסך 2026-09-02 ב-10.15.44"),
        MacCapture("he", "he", isRecording: true, title: "הקלטת מסך",
                   stem: "הקלטת מסך 2026-09-02 ב-10.15.44"),
        MacCapture("hi", "hi", isRecording: false, title: "स्क्रीनशॉट",
                   stem: "स्क्रीनशॉट 2026-09-02, 10.15.44 पर"),
        MacCapture("hi", "hi", isRecording: true, title: "स्क्रीन रिकॉर्डिंग",
                   stem: "स्क्रीन रिकॉर्डिंग 2026-09-02, 10.15.44 पर"),
        MacCapture("hr", "hr", isRecording: false, title: "Slika zaslona",
                   stem: "Slika zaslona 2026-09-02 u 10.15.44"),
        MacCapture("hr", "hr", isRecording: true, title: "Snimka zaslona",
                   stem: "Snimka zaslona 2026-09-02 u 10.15.44"),
        MacCapture("hu", "hu", isRecording: false, title: "Képernyőfotó",
                   stem: "Képernyőfotó 2026-09-02 - 10.15.44"),
        MacCapture("hu", "hu", isRecording: true, title: "Képernyőfelvétel",
                   stem: "Képernyőfelvétel 2026-09-02 - 10.15.44"),
        MacCapture("id", "id", isRecording: false, title: "Tangkapan Layar",
                   stem: "Tangkapan Layar 2026-09-02 pukul 10.15.44"),
        MacCapture("id", "id", isRecording: true, title: "Perekaman Layar",
                   stem: "Perekaman Layar 2026-09-02 pukul 10.15.44"),
        MacCapture("it", "it", isRecording: false, title: "Screenshot",
                   stem: "Screenshot 2026-09-02 alle 10.15.44"),
        MacCapture("it", "it", isRecording: true, title: "Registrazione schermo",
                   stem: "Registrazione schermo 2026-09-02 alle 10.15.44"),
        MacCapture("ja", "ja", isRecording: false, title: "スクリーンショット",
                   stem: "スクリーンショット 2026-09-02 10.15.44"),
        MacCapture("ja", "ja", isRecording: true, title: "画面収録",
                   stem: "画面収録 2026-09-02 10.15.44"),
        MacCapture("ko", "ko", isRecording: false, title: "스크린샷",
                   stem: "스크린샷 2026-09-02 10.15.44"),
        MacCapture("ko", "ko", isRecording: true, title: "화면 기록",
                   stem: "화면 기록 2026-09-02 10.15.44"),
        MacCapture("ms", "ms", isRecording: false, title: "Tangkapan Skrin",
                   stem: "Tangkapan Skrin 2026-09-02 pada 10.15.44"),
        MacCapture("ms", "ms", isRecording: true, title: "Rakaman Skrin",
                   stem: "Rakaman Skrin 2026-09-02 pada 10.15.44"),
        MacCapture("nl", "nl", isRecording: false, title: "Scherm\u{AD}afbeelding",
                   stem: "Scherm\u{AD}afbeelding 2026-09-02 om 10.15.44"),
        MacCapture("nl", "nl", isRecording: true, title: "Schermopname",
                   stem: "Schermopname 2026-09-02 om 10.15.44"),
        MacCapture("no", "no", isRecording: false, title: "Skjermbilde",
                   stem: "Skjermbilde 2026-09-02 kl. 10.15.44"),
        MacCapture("no", "no", isRecording: true, title: "Skjermopptak",
                   stem: "Skjermopptak 2026-09-02 kl. 10.15.44"),
        MacCapture("pl", "pl", isRecording: false, title: "Zrzut ekranu",
                   stem: "Zrzut ekranu 2026-09-02 o 10.15.44"),
        MacCapture("pl", "pl", isRecording: true, title: "Nagranie z ekranu",
                   stem: "Nagranie z ekranu 2026-09-02 o 10.15.44"),
        MacCapture("pt", "pt_BR", isRecording: false, title: "Captura de Tela",
                   stem: "Captura de Tela 2026-09-02 às 10.15.44"),
        MacCapture("pt", "pt_BR", isRecording: true, title: "Gravação de Tela",
                   stem: "Gravação de Tela 2026-09-02 às 10.15.44"),
        MacCapture("pt", "pt_PT", isRecording: false, title: "Captura de ecrã",
                   stem: "Captura de ecrã 2026-09-02, às 10.15.44"),
        MacCapture("pt", "pt_PT", isRecording: true, title: "Gravação do ecrã",
                   stem: "Gravação do ecrã 2026-09-02, às 10.15.44"),
        MacCapture("ro", "ro", isRecording: false, title: "Captură de ecran",
                   stem: "Captură de ecran din 2026-09-02 la 10.15.44"),
        MacCapture("ro", "ro", isRecording: true, title: "Înregistrare ecran",
                   stem: "Înregistrare ecran din 2026-09-02 la 10.15.44"),
        MacCapture("ru", "ru", isRecording: false, title: "Снимок экрана",
                   stem: "Снимок экрана\u{A0}— 2026-09-02 в\u{A0}10.15.44"),
        MacCapture("ru", "ru", isRecording: true, title: "Запись экрана",
                   stem: "Запись экрана\u{A0}— 2026-09-02 в\u{A0}10.15.44"),
        MacCapture("sk", "sk", isRecording: false, title: "Snímka obrazovky",
                   stem: "Snímka obrazovky 2026-09-02 o 10.15.44"),
        MacCapture("sk", "sk", isRecording: true, title: "Záznam obrazovky",
                   stem: "Záznam obrazovky 2026-09-02 o 10.15.44"),
        MacCapture("sl", "sl", isRecording: false, title: "Posnetek zaslona",
                   stem: "Posnetek zaslona 2026-09-02 ob 10.15.44"),
        MacCapture("sl", "sl", isRecording: true, title: "Snemanje zaslona",
                   stem: "Snemanje zaslona 2026-09-02 ob 10.15.44"),
        MacCapture("sv", "sv", isRecording: false, title: "Skärmavbild",
                   stem: "Skärmavbild 2026-09-02 kl. 10.15.44"),
        MacCapture("sv", "sv", isRecording: true, title: "Skärminspelning",
                   stem: "Skärminspelning 2026-09-02 kl. 10.15.44"),
        MacCapture("th", "th", isRecording: false, title: "ภาพถ่ายหน้าจอ",
                   stem: "ภาพถ่ายหน้าจอ2026-09-02เวลา 10.15.44"),
        MacCapture("th", "th", isRecording: true, title: "การบันทึกหน้าจอ",
                   stem: "การบันทึกหน้าจอ2026-09-02เวลา 10.15.44"),
        MacCapture("tr", "tr", isRecording: false, title: "Ekran Resmi",
                   stem: "Ekran Resmi 2026-09-02 10.15.44"),
        MacCapture("tr", "tr", isRecording: true, title: "Ekran Kaydı",
                   stem: "Ekran Kaydı 2026-09-02 10.15.44"),
        MacCapture("uk", "uk", isRecording: false, title: "Знімок екрана",
                   stem: "Знімок екрана 2026-09-02 о 10.15.44"),
        MacCapture("uk", "uk", isRecording: true, title: "Запис екрана",
                   stem: "Запис екрана 2026-09-02 о 10.15.44"),
        MacCapture("vi", "vi", isRecording: false, title: "Ảnh màn hình",
                   stem: "Ảnh màn hình 2026-09-02 lúc 10.15.44"),
        MacCapture("vi", "vi", isRecording: true, title: "Ghi Màn hình",
                   stem: "Ghi Màn hình 2026-09-02 lúc 10.15.44"),
        MacCapture("zh-Hans", "zh_CN", isRecording: false, title: "截屏",
                   stem: "截屏2026-09-02 10.15.44"),
        MacCapture("zh-Hans", "zh_CN", isRecording: true, title: "录屏",
                   stem: "录屏2026-09-02 10.15.44"),
        MacCapture("zh-Hant", "zh_TW", isRecording: false, title: "截圖",
                   stem: "截圖 2026-09-02 10.15.44"),
        MacCapture("zh-Hant", "zh_TW", isRecording: true, title: "螢幕錄影",
                   stem: "螢幕錄影 2026-09-02 10.15.44"),
        MacCapture("zh-Hant", "zh_HK", isRecording: false, title: "螢幕截圖",
                   stem: "螢幕截圖 2026-09-02 10.15.44"),
        MacCapture("zh-Hant", "zh_HK", isRecording: true, title: "螢幕錄製",
                   stem: "螢幕錄製 2026-09-02 10.15.44")
    ]
}

@Suite("Screen captures, as macOS names them in every language")
struct ScreenCaptureTests {
    private func classify(_ candidate: FileCandidate) -> String? {
        RuleSet().firstMatch(for: candidate, now: Fixture.now)?.id.rawValue
    }

    @Test("macOS's own names are Screenshots, recordings included", arguments: MacCapture.all)
    func macOSNamesAreScreenshots(capture: MacCapture) {
        let file = Fixture.file(capture.fileName, type: capture.type)

        #expect(classify(file) == "builtin.screenshots")
    }

    @Test("Every language in the resource has its macOS names here, and nothing else does")
    func tableCoversTheResource() throws {
        let languages = try #require(ScreenshotPatterns.languages)

        #expect(Set(MacCapture.all.map(\.language)) == Set(languages.keys).subtracting(["tools"]))
    }

    @Test(
        "The languages the patterns used to miss are there",
        arguments: ["es", "no", "da", "fi", "cs", "ru", "ja", "zh-Hans", "zh-Hant", "ko"]
    )
    func formerlyMissingLanguages(language: String) throws {
        let languages = try #require(ScreenshotPatterns.languages)

        #expect(languages[language]?.patterns.isEmpty == false)
    }

    /// A soft hyphen and a right-to-left mark are characters of their own to
    /// a glob, so the form people type cannot stand in for the form macOS
    /// writes: both are listed.
    @Test("Invisible characters in macOS's names need patterns of their own")
    func invisibleCharactersNeedTheirOwnPatterns() {
        let dutch = "Scherm\u{AD}afbeelding 2026-09-02 om 10.15.44.png"
        let arabic = "\u{200F}لقطة الشاشة 2026-09-02 في 10.15.44.png"

        #expect(!GlobPattern.matches(pattern: "schermafbeelding*", name: dutch))
        #expect(!GlobPattern.matches(pattern: "لقطة الشاشة*", name: arabic))
        #expect(ScreenshotPatterns.all.contains { GlobPattern.matches(pattern: $0, name: dutch) })
        #expect(ScreenshotPatterns.all.contains { GlobPattern.matches(pattern: $0, name: arabic) })
    }

    /// The rule editor shows a list of patterns separated by commas, and
    /// splits what it is given back on them: a pattern holding one would come
    /// back as two, and the Screenshots kind could no longer be edited.
    @Test("No pattern holds a comma")
    func noPatternHoldsAComma() {
        #expect(ScreenshotPatterns.all.allSatisfy { !$0.contains(",") })
    }

    @Test(
        "A capture tool's recordings are Screenshots too",
        arguments: ["CleanShot 2026-09-02 at 10.15.44.mp4", "Monosnap 2026-09-02 10-15-44.mp4"]
    )
    func toolRecordings(name: String) {
        #expect(classify(Fixture.file(name, type: Fixture.UTI.movie)) == "builtin.screenshots")
    }

    @Test(
        "A name like a capture's is not enough without a capture's format",
        arguments: [
            ("Screen Recording notes.txt", Fixture.UTI.plainText, "builtin.documents"),
            ("Screenshot guide.pdf", Fixture.UTI.pdf, "builtin.pdfs"),
            // A Photoshop file conforms to public.image, which used to be all
            // a screenshot's name needed beside it. It is Design's.
            ("Screenshot mockup.psd", Fixture.UTI.photoshop, "builtin.design")
        ]
    )
    func nameAloneIsNotACapture(name: String, type: FileTypeDescriptor, expected: String) {
        #expect(classify(Fixture.file(name, type: type)) == expected)
    }

    @Test("A film is still a film")
    func ordinaryFilmsAreVideos() {
        let film = Fixture.file("Holiday 2026-09-02.mov", type: MacCapture.quickTime)

        #expect(classify(film) == "builtin.videos")
    }

    @Test("The dated example takes exactly what the kind takes")
    func datedExampleMatchesTheKind() throws {
        let recording = try #require(MacCapture.all.first { $0.locale == "pl" && $0.isRecording })
        let file = Fixture.file(recording.fileName, type: recording.type)

        #expect(ExampleRules.datedScreenshots.condition == KindRules.screenshots.condition)
        #expect(ExampleRules.datedScreenshots.matches(file, now: Fixture.now))
    }
}

/// The sortable rename moves a capture's date to the front, and the words
/// macOS wrote around the date and time have to go with it — in every
/// language the patterns recognise, since a rule recognises them all.
@Suite("Sortable renames of macOS captures, in every language")
struct CaptureRenameTests {
    private func renamed(_ name: String) -> String {
        RenameStyle.sortableDate(field: .created).newName(
            for: FileCandidate(relativePath: name, createdAt: Fixture.instant("2026-08-29T10:00:00Z")),
            calendar: Fixture.utc
        )
    }

    @Test("Nothing of the date, the time or the words around them is left", arguments: MacCapture.all)
    func everyLanguage(capture: MacCapture) {
        #expect(renamed(capture.fileName) == "2026-08-29 \(capture.title).\(capture.pathExtension)")
    }

    @Test(
        "The word between date and time goes with them",
        arguments: [
            ("Zrzut ekranu 2026-09-02 o 10.15.44.png", "2026-08-29 Zrzut ekranu.png"),
            ("Nagranie z ekranu 2026-09-02 o 10.15.44.mov", "2026-08-29 Nagranie z ekranu.mov"),
            ("Bildschirmfoto 2026-09-02 um 10.15.44.png", "2026-08-29 Bildschirmfoto.png"),
            ("Capture d’écran 2026-09-02 à 10.15.44.png", "2026-08-29 Capture d’écran.png"),
            ("Screenshot 2026-09-02 at 10.15.44.png", "2026-08-29 Screenshot.png"),
            // However it is cased.
            ("ZRZUT EKRANU 2026-09-02 O 10.15.44.png", "2026-08-29 ZRZUT EKRANU.png")
        ]
    )
    func connectorGoes(name: String, expected: String) {
        #expect(renamed(name) == expected)
    }

    @Test(
        "A twelve-hour clock's morning and afternoon words go too",
        arguments: [
            ("스크린샷 2026-09-02 오후 2.23.12.png", "2026-08-29 스크린샷.png"),
            ("截屏2026-09-02 下午2.23.12.png", "2026-08-29 截屏.png"),
            ("螢幕快照 2026-09-02 上午9.05.07.png", "2026-08-29 螢幕快照.png"),
            ("スクリーンショット 2026-09-02 午後 2.23.12.png", "2026-08-29 スクリーンショット.png"),
            ("Screenshot 2026-09-02 at 2.23.12\u{202F}PM.png", "2026-08-29 Screenshot.png")
        ]
    )
    func dayPeriodGoes(name: String, expected: String) {
        #expect(renamed(name) == expected)
    }

    /// Written as a twelve-hour Mac in that language writes it: the locale's
    /// own twelve-hour time, with its colons made dots as a file name has
    /// them. The words were English's AM and PM alone, so a Spanish capture
    /// kept its "p. m." and a Greek one its "μμ".
    @Test("A twelve-hour clock's morning or afternoon word goes with the time, in every language", arguments: MacCapture.all)
    func twelveHourClock(capture: MacCapture) throws {
        try #require(capture.stem.contains("10.15.44"))

        for hour in [4, 16] {
            let time = twelveHour(hour, in: capture.locale)
            let name = "\(capture.stem.replacingOccurrences(of: "10.15.44", with: time)).\(capture.pathExtension)"

            #expect(renamed(name) == "2026-08-29 \(capture.title).\(capture.pathExtension)", "\(name)")
        }
    }

    private func twelveHour(_ hour: Int, in locale: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.setLocalizedDateFormatFromTemplate("hmmss")
        let moment = Date(timeIntervalSince1970: TimeInterval(hour * 3_600 + 15 * 60 + 44))
        return formatter.string(from: moment).replacingOccurrences(of: ":", with: ".")
    }

    @Test(
        "A morning or afternoon word goes however it is spaced or cased",
        arguments: [
            ("Captura de pantalla 2026-09-02 a las 4.15.44\u{202F}p.\u{202F}m..png", "2026-08-29 Captura de pantalla.png"),
            ("Captura de pantalla 2026-09-02 a las 4.15.44 p. m..png", "2026-08-29 Captura de pantalla.png"),
            ("Captura de pantalla 2026-09-02 a las 4.15.44 p.m..png", "2026-08-29 Captura de pantalla.png"),
            ("Screenshot 2026-09-02 at 4.15.44 pm.png", "2026-08-29 Screenshot.png"),
            ("Screenshot 2026-09-02 at 4.15.44PM.png", "2026-08-29 Screenshot.png"),
            ("스크린샷 2026-09-02 오후4.15.44.png", "2026-08-29 스크린샷.png"),
            // macOS 27 writes Hindi's twelve-hour time with the part of the
            // day — morning, afternoon, evening, night — where 26 wrote पू/अ.
            ("स्क्रीनशॉट 2026-09-02, सुबह 4.15.44 पर.png", "2026-08-29 स्क्रीनशॉट.png"),
            ("स्क्रीनशॉट 2026-09-02, दोपहर 1.15.44 पर.png", "2026-08-29 स्क्रीनशॉट.png"),
            ("स्क्रीन रिकॉर्डिंग 2026-09-02, शाम 4.15.44 पर.mov", "2026-08-29 स्क्रीन रिकॉर्डिंग.mov"),
            ("स्क्रीनशॉट 2026-09-02, रात 10.15.44 पर.png", "2026-08-29 स्क्रीनशॉट.png")
        ]
    )
    func dayPeriodSpacing(name: String, expected: String) {
        #expect(renamed(name) == expected)
    }

    @Test(
        "A word spelt like a morning or afternoon word is the name's own anywhere else",
        arguments: [
            // Swedish writes "fm" after the time, so before it is a word.
            ("Radio fm 10.30.mp3", "2026-08-29 Radio fm.mp3"),
            // The letters beginning a longer word are not the word.
            ("Notes 10.30 emails.txt", "2026-08-29 Notes emails.txt"),
            ("Plan 10.30 PMS.txt", "2026-08-29 Plan PMS.txt"),
            // Nor with no time beside them.
            ("AM radio.txt", "2026-08-29 AM radio.txt")
        ]
    )
    func dayPeriodLookalikesStay(name: String, expected: String) {
        #expect(renamed(name) == expected)
    }

    @Test(
        "Whatever follows the stamp is the name's, and stays",
        arguments: [
            ("Zrzut ekranu 2026-09-02 o 10.15.44 (2).png", "2026-08-29 Zrzut ekranu (2).png"),
            ("Bildschirmfoto 2026-09-02 um 10.15.44 Entwurf.png", "2026-08-29 Bildschirmfoto Entwurf.png"),
            ("CleanShot 2026-09-02 at 10.15.44@2x.png", "2026-08-29 CleanShot @2x.png")
        ]
    )
    func suffixStays(name: String, expected: String) {
        #expect(renamed(name) == expected)
    }

    @Test(
        "A word that touches no date and time is the name's own",
        arguments: [
            // A date with no time after it is not a capture's stamp, so the
            // word before it is not macOS's.
            ("Kino o 2026-09-02.png", "2026-08-29 Kino o.png"),
            ("Plan u Tomka 2026-09-02 10.15.png", "2026-08-29 Plan u Tomka.png"),
            // A connector's letters ending a word are not the connector.
            ("Kale 2026-09-02 10.15.44.png", "2026-08-29 Kale.png"),
            ("Tomato 2026-09-02 10.15.44.png", "2026-08-29 Tomato.png"),
            ("Dom 2026-09-02 10.15.44.png", "2026-08-29 Dom.png")
        ]
    )
    func otherWordsStay(name: String, expected: String) {
        #expect(renamed(name) == expected)
    }

    @Test("Every language's morning and afternoon words are offered on their side, longest first, once each")
    func dayPeriodsAreGathered() throws {
        let languages = try #require(ScreenshotPatterns.languages)
        let before = Set(languages.values.flatMap(\.dayPeriods.before).map { $0.lowercased() })
        let after = Set(languages.values.flatMap(\.dayPeriods.after).map { $0.lowercased() })

        #expect(Set(ScreenshotPatterns.dayPeriodsBefore.map { $0.lowercased() }) == before)
        #expect(Set(ScreenshotPatterns.dayPeriodsAfter.map { $0.lowercased() }) == after)
        for words in [ScreenshotPatterns.dayPeriodsBefore, ScreenshotPatterns.dayPeriodsAfter] {
            #expect(words.map(\.count) == words.map(\.count).sorted(by: >))
            #expect(Set(words.map { $0.lowercased() }).count == words.count)
            #expect(!words.contains(""))
        }
        #expect(ScreenshotPatterns.dayPeriodsBefore.contains("오후"))
        #expect(ScreenshotPatterns.dayPeriodsAfter.contains("a. m."))
        // A language with a 24-hour clock, or a tool, has none to give.
        #expect(languages["de"]?.dayPeriods.before.isEmpty == true)
        #expect(languages["tools"]?.dayPeriods.after.isEmpty == true)
    }

    @Test("Without the resource, English's AM and PM are still taken after the time")
    func dayPeriodsFallback() {
        #expect(ScreenshotPatterns.fallbackDayPeriodsAfter == ["AM", "PM"])
    }

    @Test("Every language's connectors are offered, longest first")
    func connectorsAreGathered() throws {
        let languages = try #require(ScreenshotPatterns.languages)
        let gathered = Set(languages.values.flatMap(\.connectors))

        #expect(Set(ScreenshotPatterns.connectors) == gathered)
        #expect(ScreenshotPatterns.connectors.map(\.count) == ScreenshotPatterns.connectors.map(\.count).sorted(by: >))
        #expect(ScreenshotPatterns.connectors.contains("o"))
        #expect(ScreenshotPatterns.connectors.contains("um"))
        #expect(ScreenshotPatterns.connectors.contains("à"))
    }
}
