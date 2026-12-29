import UIKit

/// What the strip offers in an empty field instead of words: **Code from
/// Messages** in a one-time-code field, and **Passwords** in a username or
/// password field. iOS gives codes from Messages and saved logins only to its
/// own keyboard, so the chip switches to it.
///
/// Paste is not offered here. It stood in every empty field after a copy and
/// was in the way; it is in the edit row behind More.
enum FieldOffer: Equatable {
    case oneTimeCode
    case passwords

    var title: String {
        switch self {
        case .oneTimeCode: "Code from Messages"
        case .passwords: "Passwords"
        }
    }

    static func decide(fieldIsEmpty: Bool, contentType: UITextContentType?) -> FieldOffer? {
        guard fieldIsEmpty else { return nil }
        return switch contentType {
        case .oneTimeCode?: .oneTimeCode
        case .username?, .password?, .newPassword?: .passwords
        default: nil
        }
    }
}
