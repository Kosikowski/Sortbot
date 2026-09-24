import AppKit
import SwiftUI
import Testing
@testable import TidyUI

/// SwiftUI's title initialisers look a key up in the app's bundle, which for a
/// package means rendering the key itself. The `module:` wrappers say which
/// catalogue to read. What is pinned here is that each wrapper's title comes
/// out in the reader's language: rendered in Polish, it takes exactly the room
/// the Polish words take, and not the room of the English key.
@MainActor
@Suite("Every control's title comes from this module's catalogue, in the reader's language")
struct LocalisedControlTests {
    enum Control: CaseIterable, Sendable {
        case text, button, buttonWithRole, label, toggle, textField, section, picker, disclosureGroup
    }

    private static let key: LocalizedStringKey = "Drop a folder to tidy"
    private static let polish = "Upuść folder, aby go uporządkować"
    private static let polishLocale = Locale(identifier: "pl")

    /// The control titled through its wrapper, and the same control titled
    /// with the Polish words written out.
    private func views(for control: Control) -> (wrapped: AnyView, spelledOut: AnyView) {
        let key = Self.key
        let words = Text(verbatim: Self.polish)
        switch control {
        case .text:
            return (AnyView(Text(module: key)), AnyView(words))
        case .button:
            return (
                AnyView(Button(module: key) {}.buttonStyle(.plain)),
                AnyView(Button {} label: { words }.buttonStyle(.plain))
            )
        case .buttonWithRole:
            return (
                AnyView(Button(module: key, role: .cancel) {}.buttonStyle(.plain)),
                AnyView(Button(role: .cancel) {} label: { words }.buttonStyle(.plain))
            )
        case .label:
            return (
                AnyView(Label(module: key, systemImage: "folder").labelStyle(.titleOnly)),
                AnyView(Label { words } icon: { Image(systemName: "folder") }.labelStyle(.titleOnly))
            )
        case .toggle:
            return (
                AnyView(Toggle(module: key, isOn: .constant(true)).toggleStyle(.checkbox)),
                AnyView(Toggle(isOn: .constant(true)) { words }.toggleStyle(.checkbox))
            )
        case .textField:
            return (
                AnyView(TextField(module: key, text: .constant(""))),
                AnyView(TextField(text: .constant(""), prompt: words) { words })
            )
        case .section:
            return (
                AnyView(VStack { Section(module: key) { EmptyView() } }),
                AnyView(VStack { Section { EmptyView() } header: { words } })
            )
        case .picker:
            return (
                AnyView(Picker(module: key, selection: .constant(1)) { Text(verbatim: "1").tag(1) }),
                AnyView(Picker(selection: .constant(1)) { Text(verbatim: "1").tag(1) } label: { words })
            )
        case .disclosureGroup:
            return (
                AnyView(DisclosureGroup(module: key) { EmptyView() }),
                AnyView(DisclosureGroup { EmptyView() } label: { words })
            )
        }
    }

    private func width(_ view: AnyView, in locale: Locale) throws -> CGFloat {
        let renderer = ImageRenderer(content: view.fixedSize().environment(\.locale, locale))
        return CGFloat(try #require(renderer.cgImage).width)
    }

    @Test("Rendered in Polish, a control's title is the Polish words", arguments: Control.allCases)
    func titleIsTranslated(control: Control) throws {
        let (wrapped, spelledOut) = views(for: control)

        let inPolish = try width(wrapped, in: Self.polishLocale)
        #expect(inPolish == (try width(spelledOut, in: Self.polishLocale)))
        #expect(inPolish != (try width(wrapped, in: Locale(identifier: "en"))))
    }

    /// Why the wrappers exist: without the module's bundle, the key is looked
    /// up where it is not, and shown as it was written.
    @Test("A title given without the module's bundle stays as its English key")
    func withoutTheBundle() throws {
        let unwrapped = AnyView(Toggle(Self.key, isOn: .constant(true)).toggleStyle(.checkbox))
        let wrapped = AnyView(Toggle(module: Self.key, isOn: .constant(true)).toggleStyle(.checkbox))

        #expect(try width(unwrapped, in: Self.polishLocale) == (try width(wrapped, in: Locale(identifier: "en"))))
    }
}
