import Foundation
import Testing
import TidyDomain
@testable import TidyUI

@Suite("RuleSeed — a rule's first draft, from files picked in the plan")
struct RuleSeedTests {
    private let pdf = FileTypeDescriptor(identifier: "com.adobe.pdf", conformsTo: ["com.adobe.pdf", "public.data"])
    private let heic = FileTypeDescriptor(identifier: "public.heic", conformsTo: ["public.heic", "public.image", "public.data"])
    private let png = FileTypeDescriptor(identifier: "public.png", conformsTo: ["public.png", "public.image", "public.data"])
    private let plain = FileTypeDescriptor(identifier: "public.plain-text", conformsTo: ["public.plain-text", "public.text", "public.data"])

    private func file(_ path: String, _ type: FileTypeDescriptor? = nil, tags: [String] = []) -> FileCandidate {
        FileCandidate(relativePath: path, type: type, byteSize: 100, tags: tags)
    }

    @Test("Files of one kind with a shared name start give both clauses")
    func kindAndPrefix() {
        let drafts = RuleSeed.drafts(for: [
            file("Invoice-2026-01.pdf", pdf),
            file("Invoice-2026-02.pdf", pdf)
        ])

        #expect(drafts.map(\.kind) == [.fileKind, .nameBeginsWith])
        #expect(drafts[0].fileKind == .pdf)
        #expect(drafts[1].text == "Invoice-")
    }

    @Test("The most specific kind is chosen, and images mixed by format are still images")
    func mostSpecificKind() {
        #expect(RuleSeed.sharedKind(of: [file("a.heic", heic), file("b.png", png)]) == .image)
        #expect(RuleSeed.sharedKind(of: [file("a.pdf", pdf)]) == .pdf)
    }

    @Test("A camera's names are cut before their numbers")
    func cameraNames() {
        #expect(RuleSeed.sharedNameStart(of: ["IMG_4404", "IMG_4409"]) == "IMG_")
        #expect(RuleSeed.sharedNameStart(of: ["IMG_4404"]) == "IMG_")
    }

    @Test("Names that share too little give no name clause")
    func tooLittleShared() {
        #expect(RuleSeed.sharedNameStart(of: ["notes", "novel"]) == nil)
        #expect(RuleSeed.sharedNameStart(of: ["2026-report", "2026-budget"]) == nil)
    }

    @Test("Without a kind, a short list of extensions describes the files")
    func extensionsWithoutKind() {
        let drafts = RuleSeed.drafts(for: [file("a.sketch"), file("b.fig")])

        #expect(drafts.map(\.kind) == [.fileExtension])
        #expect(drafts[0].text == "fig, sketch")
    }

    @Test("Plain text is too broad a kind to say anything, so extensions say it")
    func textIsNotAKind() {
        let drafts = RuleSeed.drafts(for: [file("a.md", plain), file("b.md", plain)])

        #expect(!drafts.contains { $0.kind == .fileKind })
        #expect(drafts.contains { $0.kind == .fileExtension && $0.text == "md" })
    }

    @Test("A tag every file carries is used")
    func sharedTag() {
        let drafts = RuleSeed.drafts(for: [
            file("x.pdf", pdf, tags: ["Taxes", "Red"]),
            file("y.pdf", pdf, tags: ["taxes"])
        ])

        #expect(drafts.contains { $0.kind == .hasTag && $0.text == "Taxes" })
    }

    @Test("Every clause the seed gives makes a condition the editor can save")
    func draftsAreComplete() {
        let drafts = RuleSeed.drafts(for: [file("Invoice-1.pdf", pdf, tags: ["Bills"])])

        #expect(drafts.allSatisfy { $0.makeCondition() != nil })
    }

    @Test("However many extensions the files have, they are all the rule's")
    func manyExtensions() {
        let drafts = RuleSeed.drafts(for: [
            file("Qwen3-0.6B-Q4_K_M.gguf"), file("SPS.icon"), file("Temp.code-off-snippet"),
            file("a.sketch"), file("b.fig"), file("c.xd")
        ])

        #expect(drafts.map(\.kind) == [.fileExtension])
        #expect(drafts[0].text == "code-off-snippet, fig, gguf, icon, sketch, xd")
        #expect(drafts[0].makeCondition() == .pathExtensionIn(["code-off-snippet", "fig", "gguf", "icon", "sketch", "xd"]))
    }

    @Test("The description gives every extension, then every name — no \"and 3 more\"")
    func descriptionIsComplete() {
        let files = (1 ... 6).map { file("model\($0).gguf") } + [file("SPS.icon")]

        let description = RuleSeed.describe(files)

        #expect(description.hasPrefix("Files with the extensions gguf, icon, named "))
        for index in 1 ... 6 {
            #expect(description.contains("“model\(index).gguf”"))
        }
        #expect(description.contains("“SPS.icon”"))
        #expect(!description.contains("more"))
    }

    @Test("Files without extensions are described by name alone")
    func descriptionWithoutExtensions() {
        #expect(RuleSeed.describe([file("README"), file("LICENSE")]) == "Files named “README”, “LICENSE”")
    }
}
