import Testing
import UIKit

/// A writing style per kind of field: the iOS half of "Casual in WhatsApp,
/// Formal in Gmail", since a keyboard is never told the host app.
@Suite(.serialized)
struct FieldStylesTests {
    @Test func aSendReturnKeyIsAChat() {
        #expect(DictationFieldKind.resolve(keyboardType: .default, contentType: nil, returnKeyType: .send) == .chat)
    }

    @Test func searchBoxesAreSearchFields() {
        #expect(DictationFieldKind.resolve(keyboardType: .webSearch, contentType: nil, returnKeyType: .default) == .search)
        for key: UIReturnKeyType in [.search, .google, .yahoo] {
            #expect(DictationFieldKind.resolve(keyboardType: .default, contentType: nil, returnKeyType: key) == .search)
        }
    }

    @Test func emailAndLinkFieldsAreAddresses() {
        #expect(DictationFieldKind.resolve(keyboardType: .emailAddress, contentType: nil, returnKeyType: .next) == .address)
        #expect(DictationFieldKind.resolve(keyboardType: .default, contentType: .emailAddress, returnKeyType: .send) == .address)
        // A URL bar is both a link field and a search; the address wins.
        #expect(DictationFieldKind.resolve(keyboardType: .URL, contentType: nil, returnKeyType: .go) == .address)
        #expect(DictationFieldKind.resolve(keyboardType: .webSearch, contentType: .URL, returnKeyType: .search) == .address)
    }

    @Test func anOrdinaryFieldHasNoKind() {
        for key: UIReturnKeyType in [.default, .done, .next, .go, .continue] {
            #expect(DictationFieldKind.resolve(keyboardType: .default, contentType: nil, returnKeyType: key) == nil)
        }
    }

    @Test func noOverridesKeepTheGlobalStyle() {
        let kinds: [DictationFieldKind?] = DictationFieldKind.allCases.map { $0 } + [nil]
        for kind in kinds {
            #expect(FieldStyles.resolve(global: .clean, overrides: [:], kind: kind) == .clean)
        }
    }

    @Test func aFieldKindsOwnStyleWins() {
        let overrides: [DictationFieldKind: WritingStyle] = [.chat: .veryCasual, .address: .raw]
        #expect(FieldStyles.resolve(global: .formal, overrides: overrides, kind: .chat) == .veryCasual)
        #expect(FieldStyles.resolve(global: .formal, overrides: overrides, kind: .address) == .raw)
        #expect(FieldStyles.resolve(global: .formal, overrides: overrides, kind: .search) == .formal)
        #expect(FieldStyles.resolve(global: .formal, overrides: overrides, kind: nil) == .formal)
    }

    @Test func storedFieldStylesResolveAndPickingChangesThem() {
        let saved = KeyboardPreferences.fieldWritingStyle(.chat)
        defer { KeyboardPreferences.setFieldWritingStyle(saved, for: .chat) }

        KeyboardPreferences.setFieldWritingStyle(nil, for: .chat)
        #expect(KeyboardPreferences.overridingKind(.chat) == nil)
        #expect(KeyboardPreferences.writingStyle(for: .chat) == KeyboardPreferences.writingStyle)

        KeyboardPreferences.setFieldWritingStyle(.excited, for: .chat)
        #expect(KeyboardPreferences.overridingKind(.chat) == .chat)
        #expect(KeyboardPreferences.writingStyle(for: .chat) == .excited)

        // With an override in force, the keyboard's picker changes it and
        // leaves the global style alone.
        let global = KeyboardPreferences.writingStyle
        KeyboardPreferences.pickWritingStyle(.formal, for: .chat)
        #expect(KeyboardPreferences.fieldWritingStyle(.chat) == .formal)
        #expect(KeyboardPreferences.writingStyle == global)

        // Settings' "Same as everywhere" stores an empty string.
        KeyboardPreferences.defaults?.set("", forKey: KeyboardPreferences.writingStyleKey(for: .chat))
        #expect(KeyboardPreferences.overridingKind(.chat) == nil)
    }
}
