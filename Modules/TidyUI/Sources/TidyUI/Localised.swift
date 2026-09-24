internal import Foundation
internal import SwiftUI

/// Looks a string up in this module's own catalog.
///
/// For strings a view model produces. Views use the `module:` initialisers
/// below.
func localised(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

// SwiftUI's title initialisers take a `LocalizedStringKey` and no bundle, so
// inside a package they look in the *app's* bundle and quietly render the key
// itself. These wrappers say which catalog to read, and exist for every control
// the views actually use so no call site has to remember.

extension Text {
    init(module key: LocalizedStringKey) {
        self.init(key, bundle: .module)
    }
}

extension Button where Label == Text {
    init(module key: LocalizedStringKey, action: @escaping () -> Void) {
        self.init(action: action) { Text(module: key) }
    }

    init(module key: LocalizedStringKey, role: ButtonRole?, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Text(module: key) }
    }
}

extension Label where Title == Text, Icon == Image {
    init(module key: LocalizedStringKey, systemImage name: String) {
        self.init { Text(module: key) } icon: { Image(systemName: name) }
    }
}

extension Toggle where Label == Text {
    init(module key: LocalizedStringKey, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Text(module: key) }
    }
}

extension TextField where Label == Text {
    /// The title doubles as the placeholder. Every field here is titled with
    /// an example ("Folder, e.g. Finance/Invoices"), which a grouped `Form`
    /// would otherwise set beside the field as a label; there, hide the label
    /// with `.labelsHidden()` and the prompt still shows inside the field.
    init(module key: LocalizedStringKey, text: Binding<String>) {
        self.init(text: text, prompt: Text(module: key)) { Text(module: key) }
    }
}

extension Section where Parent == Text, Content: View, Footer == EmptyView {
    init(module key: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(module: key) }
    }
}

extension Picker where Label == Text {
    init(
        module key: LocalizedStringKey,
        selection: Binding<SelectionValue>,
        @ViewBuilder content: () -> Content
    ) {
        self.init(selection: selection, content: content) { Text(module: key) }
    }
}

extension DisclosureGroup where Label == Text {
    init(module key: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Text(module: key) }
    }
}
