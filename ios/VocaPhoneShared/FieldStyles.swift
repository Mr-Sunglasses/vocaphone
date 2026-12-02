import Foundation
import UIKit

/// The kind of field a dictation goes into, as far as a keyboard can tell.
///
/// iOS never tells a keyboard which app it is typing into, so a style "per
/// app" (as the Android keyboard offers) is not possible here. The field's own
/// traits are the next best thing: a Send return key is a chat, a search box
/// says so, and an email or link field asks for an address. Everything else
/// is `nil` and follows the global writing style.
enum DictationFieldKind: String, CaseIterable, Identifiable, Sendable {
    case chat
    case search
    case address

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chat: "Chat fields"
        case .search: "Search fields"
        case .address: "Email and web addresses"
        }
    }

    var detail: String {
        switch self {
        case .chat: "Fields whose return key says Send, as in Messages and WhatsApp."
        case .search: "Search boxes."
        case .address: "Fields that ask for an email address or a link."
        }
    }

    /// Resolved from raw trait values, so every combination can be tested
    /// without a text document. An address field wins over a search key: a URL
    /// bar is both, and an address is what is being typed into it.
    static func resolve(
        keyboardType: UIKeyboardType,
        contentType: UITextContentType?,
        returnKeyType: UIReturnKeyType
    ) -> DictationFieldKind? {
        if keyboardType == .emailAddress || keyboardType == .URL
            || contentType == .emailAddress || contentType == .URL {
            return .address
        }
        if keyboardType == .webSearch { return .search }
        switch returnKeyType {
        case .search, .google, .yahoo: return .search
        case .send: return .chat
        default: return nil
        }
    }

    @MainActor
    static func resolve(for proxy: UITextDocumentProxy) -> DictationFieldKind? {
        resolve(
            keyboardType: proxy.keyboardType ?? .default,
            contentType: proxy.textContentType,
            returnKeyType: proxy.returnKeyType ?? .default
        )
    }
}

/// Which writing style a dictation uses: the field kind's own when the user
/// chose one, otherwise the global style. Pure, for the tests.
enum FieldStyles {
    static func resolve(
        global: WritingStyle,
        overrides: [DictationFieldKind: WritingStyle],
        kind: DictationFieldKind?
    ) -> WritingStyle {
        guard let kind, let style = overrides[kind] else { return global }
        return style
    }
}

extension KeyboardPreferences {
    /// One App Group key per field kind. Absent, or not a style this version
    /// knows (Settings stores "" for "Same as everywhere"), means no override.
    static func writingStyleKey(for kind: DictationFieldKind) -> String {
        "writingStyle.\(kind.rawValue)"
    }

    static func fieldWritingStyle(_ kind: DictationFieldKind) -> WritingStyle? {
        defaults?.string(forKey: writingStyleKey(for: kind)).flatMap(WritingStyle.init(rawValue:))
    }

    static func setFieldWritingStyle(_ style: WritingStyle?, for kind: DictationFieldKind) {
        if let style {
            defaults?.set(style.rawValue, forKey: writingStyleKey(for: kind))
        } else {
            defaults?.removeObject(forKey: writingStyleKey(for: kind))
        }
    }

    /// The style a dictation into a field of `kind` is written in
    /// (``FieldStyles/resolve(global:overrides:kind:)``). Reads only that
    /// kind's key: the keyboard asks several times a second.
    static func writingStyle(for kind: DictationFieldKind?) -> WritingStyle {
        let overrides = kind.flatMap { kind in fieldWritingStyle(kind).map { [kind: $0] } } ?? [:]
        return FieldStyles.resolve(global: writingStyle, overrides: overrides, kind: kind)
    }

    /// The field kind whose own style is in force here, or nil when the
    /// global style is.
    static func overridingKind(_ kind: DictationFieldKind?) -> DictationFieldKind? {
        guard let kind, fieldWritingStyle(kind) != nil else { return nil }
        return kind
    }

    /// What the keyboard's style picker changes: the style that is in force in
    /// this field. That is the field kind's own when it has one (so the tile
    /// that lights up is the one the next dictation uses), and the global
    /// style everywhere else.
    static func pickWritingStyle(_ style: WritingStyle, for kind: DictationFieldKind?) {
        if let kind = overridingKind(kind) {
            setFieldWritingStyle(style, for: kind)
        } else {
            writingStyle = style
        }
    }
}
