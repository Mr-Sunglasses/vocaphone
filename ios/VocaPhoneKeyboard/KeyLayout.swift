import UIKit

enum KeyPlane: Equatable {
    case letters
    case numbers
    case symbols
    /// The three numeric layouts iOS gives a field that asks for one.
    ///
    /// These are not "the numbers plane with a different starting point", which
    /// is what a `.numberPad` field used to get: a full QWERTY symbols row
    /// reading `-/:;()$&@"` above a phone-number box does not read as a
    /// variant, it reads as a keyboard that has not noticed where it is. They
    /// have no plane switch, because there is nowhere else for them to go.
    case numberPad
    case phonePad
    case decimalPad

    /// Whether this plane is one of the numeric keypads, which share a shape
    /// and share the rule that the user cannot leave them.
    var isKeypad: Bool {
        switch self {
        case .numberPad, .phonePad, .decimalPad: true
        case .letters, .numbers, .symbols: false
        }
    }
}

/// The space around the keys that belongs to the keyboard rather than to any
/// key, in points.
///
/// Three views have to agree about these two numbers, and they used to hold
/// five copies between two files, tied together by a comment. The stack lays
/// the gap out, the grid claims it — a stack's spacing belongs to no subview,
/// so a touch landing there is delivered to nobody — and the stack's own hit
/// test forwards from both. Changing one copy and not the others is silent:
/// the stack simply starts claiming a strip the grid does not answer for.
enum KeyboardChrome {
    /// Whether iOS draws the keyboard's panel itself (iOS 26 and later).
    ///
    /// There it can also add a band of its own, about 17 pt, above a
    /// third-party keyboard's view in portrait: the keyboard's frame is that
    /// much taller than the height this extension asks for, and nothing can
    /// be drawn in it. Measured in the iPhone 17 simulator (iOS 26.5) over
    /// the same field, Apple's keyboard is 335 pt, 51 pt from panel top to
    /// first row.
    ///
    /// The band is not always there. A field whose app attaches its composer
    /// to the keyboard (an input accessory view, which is how chat apps hold
    /// their message box) gets none, and so can a field focused while its
    /// app is still launching. The band comes and goes between two fields of
    /// one app without this view being laid out again, and nothing the
    /// extension can read differs: its view, window and scene are the same
    /// size either way. So the room above the keys is one number that has to
    /// stand in both cases.
    static let systemDrawsPanel: Bool = {
        if #available(iOS 26, *) { true } else { false }
    }()

    /// Between the strip and the top row. Apple's is 8 pt under a 44 pt bar.
    static let gapAboveKeys: CGFloat = systemDrawsPanel ? 6 : 8
    /// The one-row strip above the keys on an iPhone: Apple's 44 pt bar where
    /// this view is the whole panel, and 38 pt on iOS 26.
    ///
    /// With the gap that is 44 pt above the keys: 9 pt more than Apple's
    /// keyboard when the system's band is there, 8 pt less when it is not.
    /// It was 30 pt over 5, Apple's height exactly with the band, and
    /// without it the keyboard was 17 pt short with its controls hard under
    /// the app's composer. Its controls are 32 pt glass circles with 4 pt of
    /// the strip above them, so they clear whatever sits on top.
    static let phoneStripHeight = phoneStripHeight(systemDrawsPanel: systemDrawsPanel)
    static func phoneStripHeight(systemDrawsPanel: Bool) -> CGFloat { systemDrawsPanel ? 38 : 44 }
    /// Above the strip. None: the strip's own controls carry their margin
    /// (`SurfaceStripMetrics.topInset`).
    static let topInset: CGFloat = 0
    /// Under the last row of keys. The system draws its globe band below this
    /// view, and Apple's bottom row ended 3 pt above it on iOS 26. On iOS 27
    /// it is lower: 7 pt below where ours stood upright, of which these 3 are
    /// all an extension can take back, and 1 pt on its side.
    static func bottomInset(for traits: UITraitCollection, apple: AppleKeyboard = .current) -> CGFloat {
        guard apple == .ios27, traits.horizontalSizeClass != .regular || traits.verticalSizeClass == .compact
        else { return 3 }
        return traits.verticalSizeClass == .compact ? 2 : 0
    }
    /// A landscape iPhone's strip. iOS adds no band above the keyboard there
    /// (measured: Apple's frame is 208 pt, its first row 50 pt below the top),
    /// so the strip is Apple's whole 44 pt bar.
    static let landscapeStripHeight: CGFloat = 44

    /// The gap for these traits: Apple's 6 pt in landscape on iOS 26, where
    /// there is no band, and ``gapAboveKeys`` everywhere else.
    static func gapAboveKeys(for traits: UITraitCollection) -> CGFloat {
        systemDrawsPanel && traits.verticalSizeClass == .compact ? 6 : gapAboveKeys
    }

    /// What the keyboard asks for with `gridHeight` of keys: the strip, the
    /// gap and the bottom inset around them.
    static func phoneHeight(
        gridHeight: CGFloat,
        stripHeight: CGFloat = phoneStripHeight,
        gap: CGFloat = gapAboveKeys,
        bottomInset: CGFloat
    ) -> CGFloat {
        topInset + stripHeight + gap + gridHeight + bottomInset
    }
    /// The whole of an upright iPhone's keyboard, for Settings to show.
    static func uprightPhoneHeight(
        for preference: KeyboardHeightPreference,
        numberRow: Bool = false,
        apple: AppleKeyboard = .current
    ) -> CGFloat {
        let traits = UITraitCollection(verticalSizeClass: .regular)
        let grid = KeyboardMetrics.resolved(for: traits, preference: preference, apple: apple)
            .withNumberRow(numberRow)
        let bar = DictationBarMetrics.resolved(for: traits, preference: preference)
        return phoneHeight(
            gridHeight: grid.gridHeight,
            stripHeight: bar.stripHeight,
            bottomInset: bottomInset(for: traits, apple: apple)
        )
    }
    /// Between the screen's sides and the strip and the keys.
    static let edgeInset: CGFloat = 3
    /// Beyond the grid's left and right edges, out into the keyboard's own
    /// margin — wider than that margin, so a thumb landing on the bezel side
    /// of `a` or `l` is not thrown away.
    static let sideMargin: CGFloat = 8
}

enum KeyCap: Equatable {
    /// Stores the unshifted form. Letters resolve through the current shift
    /// state; digits and punctuation ignore it.
    case character(String)
    case shift
    case delete
    case space
    case newline
    case plane(KeyPlane)
    case globe
    /// Steps to the next enabled layout. Distinct from ``globe``, which leaves
    /// for somebody else's keyboard: these are two different destinations and
    /// sharing one key made the common one cost a long press.
    case layoutSwitch
    /// Opens this keyboard's own emoji page (`EmojiPageView`). iOS gives a
    /// keyboard no way to open Apple's.
    case emoji
    /// A hole in the grid. The numeric keypads are a 3x4 block with one empty
    /// corner, and iOS leaves that corner genuinely empty rather than
    /// stretching its neighbours across it.
    case blank

    /// Character keys are the only ones that show a preview and accept a finger
    /// sliding in from a neighbour, matching the system keyboard.
    var isCharacter: Bool {
        if case .character = self { return true }
        return false
    }

    /// Whether this key can be pressed at all. A blank is laid out and drawn as
    /// nothing, and must never take a touch from the keys either side of it.
    var isInteractive: Bool { self != .blank }

    /// A name for this key in a touch trace. Not user-facing.
    var traceName: String {
        switch self {
        case let .character(base): base
        default: String(describing: self).prefix(12).description
        }
    }

    func resolvedText(shift: ShiftState) -> String? {
        guard case let .character(value) = self else { return nil }
        // `.com` is one key and has no capitals.
        return shift == .off || value.count > 1 ? value : value.uppercased()
    }

    func accessibilityLabel(shift: ShiftState) -> String {
        switch self {
        case let .character(value):
            return Self.spokenNames[value] ?? resolvedText(shift: shift) ?? value
        case .shift: return "Shift"
        case .delete: return "Delete"
        case .space: return "Space"
        case .newline: return "Return"
        case .globe: return "Next keyboard"
        case .layoutSwitch: return "Next language"
        case .emoji: return "Emoji"
        case .blank: return ""
        case let .plane(plane):
            switch plane {
            case .letters: return "Letters"
            case .numbers: return "Numbers"
            case .symbols: return "Symbols"
            case .numberPad, .phonePad, .decimalPad: return "Numbers"
            }
        }
    }

    private static let spokenNames: [String: String] = [
        ".": "Period", ",": "Comma", "?": "Question mark", "!": "Exclamation mark",
        "'": "Apostrophe", "\"": "Quotation mark", "-": "Hyphen", "/": "Slash",
        ":": "Colon", ";": "Semicolon", "(": "Left parenthesis", ")": "Right parenthesis",
        "$": "Dollar sign", "&": "Ampersand", "@": "At sign", "#": "Number sign",
        "%": "Percent", "^": "Caret", "*": "Asterisk", "+": "Plus", "=": "Equals",
        "_": "Underscore", "\\": "Backslash", "|": "Vertical bar", "~": "Tilde",
        "<": "Less than", ">": "Greater than", "[": "Left bracket", "]": "Right bracket",
        "{": "Left brace", "}": "Right brace", "•": "Bullet", "€": "Euro sign",
        "£": "Pound sign", "¥": "Yen sign", "\u{066B}": "Decimal separator",
    ]
}

enum ShiftState: Equatable {
    case off
    case on
    case locked

    var isUppercase: Bool { self != .off }
}

/// Widths are expressed in letter columns so every row resolves against the
/// same unit. That is what keeps the columns aligned between rows, which fixed
/// point widths could not do across devices.
enum KeyWidth: Equatable {
    case unit
    case multiple(CGFloat)
    /// Shares whatever the fixed keys leave with the other filling keys in the
    /// row, so shift and delete absorb the slack exactly like the system layout.
    case fill
}

enum KeyStyle: Equatable {
    case standard
    case function
    case accent
}

struct KeySpec: Equatable {
    let cap: KeyCap
    var width: KeyWidth = .unit
    var style: KeyStyle = .standard
    /// `123` where Shift stands, on the symbols: Apple sets it smaller than
    /// the one on the bottom row.
    var hasSmallLabel = false

    static func letter(_ value: String) -> KeySpec {
        KeySpec(cap: .character(value))
    }
}

struct KeyRow: Equatable {
    enum Alignment: Equatable {
        case fill
        /// Keys keep their natural width and the row centres itself, producing
        /// the home row's half-column indent without hardcoding a value.
        case centered
    }

    let keys: [KeySpec]
    var alignment: Alignment = .fill
    /// How many columns this row is measured against, when that is not the
    /// alphabet's own count.
    ///
    /// The letter rows set the unit — ten for QWERTY, eleven for ЙЦУКЕН — and
    /// every row that is *made of letters* should follow it, so the columns
    /// line up. The bottom row is not made of letters: the spacebar, Return
    /// and the plane key are the same keys in every language, and letting a
    /// wider alphabet shrink them means the whole bottom of the keyboard moves
    /// under the thumb when the language changes. It stays on ten.
    var columnReference: CGFloat?
}

enum KeyLayout {
    /// `#+=` and Delete either side of the punctuation: the columns Shift and
    /// Delete have beside `z` and `m`, so both stay where they are when 123 is
    /// tapped, and the five between them share what the seven letters had.
    ///
    /// The same whatever the alphabet. Where eleven letters leave Shift a
    /// single column, Apple's 123 still has this row (Russian, iOS 26.5:
    /// Shift 30 pt wide, `#+=` 45).
    static let sideKeyColumns: CGFloat = 1.5

    /// `leadingPunctuation` is `nil` on the plain letters plane, and that is
    /// what the system keyboard does: an iPhone QWERTY bottom row is `123`,
    /// the globe, space and return — no comma, no full stop. It reappears only
    /// in the fields where iOS puts it back, which are email (`@` and `.`) and
    /// URL (`/` and `.`).
    static func rows(
        for plane: KeyPlane,
        layout: TypingLayout = .fallback,
        includesGlobe: Bool,
        includesLayoutSwitch: Bool = false,
        includesEmoji: Bool = false,
        returnIsProminent: Bool,
        punctuation: BottomRowPunctuation? = nil,
        numberRow: Bool = false,
        decimalSeparator: String = localeDecimalSeparator
    ) -> [KeyRow] {
        switch plane {
        case .numberPad, .phonePad, .decimalPad:
            return keypadRows(
                for: plane,
                includesGlobe: includesGlobe,
                decimalSeparator: decimalSeparator
            )
        case .letters:
            return (numberRow ? [numberRowKeys] : []) + letterRows(for: layout) + [
                bottomRow(
                    planeSwitch: .numbers,
                    punctuation: punctuation,
                    includesGlobe: includesGlobe,
                    includesLayoutSwitch: includesLayoutSwitch,
                    includesEmoji: includesEmoji,
                    returnIsProminent: returnIsProminent
                ),
            ]
        case .numbers:
            return [
                KeyRow(keys: map("1234567890")),
                KeyRow(keys: map("-/:;()$&@\"")),
                KeyRow(keys: [
                    KeySpec(cap: .plane(.symbols), width: .multiple(sideKeyColumns), style: .function)
                ]
                    + fillMap(".,?!'")
                    + [KeySpec(cap: .delete, width: .multiple(sideKeyColumns), style: .function)]),
                bottomRow(
                    planeSwitch: .letters,
                    punctuation: nil,
                    includesGlobe: includesGlobe,
                    includesLayoutSwitch: includesLayoutSwitch,
                    includesEmoji: includesEmoji,
                    returnIsProminent: returnIsProminent
                ),
            ]
        case .symbols:
            return [
                KeyRow(keys: map("[]{}#%^*+=")),
                KeyRow(keys: map("_\\|~<>€£¥•")),
                KeyRow(keys: [
                    KeySpec(
                        cap: .plane(.numbers), width: .multiple(sideKeyColumns), style: .function,
                        hasSmallLabel: true
                    )
                ]
                    + fillMap(".,?!'")
                    + [KeySpec(cap: .delete, width: .multiple(sideKeyColumns), style: .function)]),
                bottomRow(
                    planeSwitch: .letters,
                    punctuation: nil,
                    includesGlobe: includesGlobe,
                    includesLayoutSwitch: includesLayoutSwitch,
                    includesEmoji: includesEmoji,
                    returnIsProminent: returnIsProminent
                ),
            ]
        }
    }

    /// The return key's title that is drawn as a ✓, which ends an emoji search.
    static let checkmarkTitle = "✓"

    /// The digits above the letters, when Settings asks for them.
    ///
    /// Apple's iPhone keyboard has no such row; this is the one Android
    /// keyboards offer. The digits share the width evenly and are measured
    /// against ten columns whatever the alphabet: an eleven-key ЙЦУКЕН row
    /// below must not squeeze `0` off the end, and ten keys a tenth of the
    /// row apiece line up with QWERTY's columns exactly.
    static let numberRowKeys = KeyRow(keys: fillMap("1234567890"), columnReference: 10)

    /// Apple's iPhone bottom row gives Return two and a half letter columns.
    /// Besides matching its visual weight, this keeps longer return labels such
    /// as "Continue" from becoming a much smaller target than users expect.
    static let minimumReturnColumns: CGFloat = 2.5

    /// Return's width once a language key has joined the row.
    ///
    /// Below Apple's 2.5, and deliberately: the spacebar is the key this row
    /// exists to carry, and a Return that keeps a quarter of the row while the
    /// spacebar shrinks to a thumb's width has the priorities backwards. At
    /// 1.75 a "Continue" label still fits — it is the same width Return has on
    /// the numbers plane, where nobody has ever called it small.
    static let crowdedReturnColumns: CGFloat = 1.75

    /// The width below which the spacebar stops reading as one.
    ///
    /// Apple's plain row gives it five columns of ten. Four is the point where
    /// a thumb aiming for the middle of the bar can still miss by a column and
    /// land on it, which is what the key is for; below that it is a wide comma.
    static let minimumSpacebarColumns: CGFloat = 4

    /// What a kind of field adds to the bottom row of the letters, as Apple's
    /// keyboard does: after the spacebar, or in its place. Every other field,
    /// and every 123 page, has `123`, space and Return alone.
    ///
    /// Measured in Safari and in native fields on iOS 26.5 (iPhone 17), and
    /// for email and URL fields on iOS 27.3 (iPhone 14 Pro), where they are
    /// the same.
    struct BottomRowPunctuation: Equatable {
        let keys: [String]
        var keepsSpacebar = true
        /// How wide each key is, where the spacebar is there to give way.
        var columns: CGFloat = 1.25
        var newline = KeyLayout.minimumReturnColumns

        static let email = BottomRowPunctuation(keys: ["@", "."])
        /// No spacebar: an address has no spaces. It is still on the 123 page.
        static let url = BottomRowPunctuation(keys: [".", "/", ".com"], keepsSpacebar: false)
        /// Safari's address bar on iOS 26, with Go narrowed to make room.
        static let webSearch = BottomRowPunctuation(
            keys: ["."], columns: 1, newline: KeyLayout.crowdedReturnColumns
        )
        /// Apple puts these two in Return's place; here Return stays.
        static let handles = BottomRowPunctuation(keys: ["@", "#"])
        /// An iPad keeps its keys; Apple's was not measured there.
        static let iPadAddress = BottomRowPunctuation(keys: ["/", "."])

        static func resolved(
            for type: UIKeyboardType,
            isPad: Bool,
            apple: AppleKeyboard = .current
        ) -> BottomRowPunctuation? {
            switch type {
            case .emailAddress: email
            case .URL: isPad ? iPadAddress : url
            // iOS 27 adds nothing in Safari's address bar.
            case .webSearch: isPad ? iPadAddress : apple == .ios27 ? nil : webSearch
            case .twitter: handles
            default: nil
            }
        }
    }

    /// Column widths that put the spacebar's visible centre on the keyboard's
    /// centre in a plain field.
    ///
    /// Every key of `c` columns is `c · unit + (c − 1) · gap` wide, and each side
    /// of the spacebar also carries one gap per key. So the span from the row's
    /// leading edge to the spacebar is `C · (unit + gap)` for a group totalling
    /// `C` columns, and the same on the other side — the gaps cancel, and the
    /// spacebar is centred exactly when **the column totals either side of it
    /// are equal**. That identity is the whole calculation; it holds at every
    /// width, which point-based nudging never did. A field with keys of its own
    /// has them all after the spacebar, off centre, as Apple's has.
    struct BottomRowColumns: Equatable {
        var planeSwitch: CGFloat
        var globe: CGFloat?
        var layoutSwitch: CGFloat?
        var emoji: CGFloat?
        /// Each of the field's own keys, and how many there are.
        var punctuation: CGFloat = 0
        var punctuationCount = 0
        var newline: CGFloat

        var leading: CGFloat { planeSwitch + (globe ?? 0) + (layoutSwitch ?? 0) + (emoji ?? 0) }
        var trailing: CGFloat { punctuation * CGFloat(punctuationCount) + newline }
        /// How far the spacebar's centre sits from the keyboard's, in columns.
        /// Zero is the goal; the sign says which way it leans.
        var centreOffset: CGFloat { (leading - trailing) / 2 }
        /// What is left for the spacebar, which is the key this row exists to
        /// carry and the only one whose width is decided by subtraction.
        var spacebar: CGFloat { 10 - leading - trailing }

        static func resolved(
            includesGlobe: Bool,
            includesLayoutSwitch: Bool = false,
            includesEmoji: Bool = false,
            punctuation: BottomRowPunctuation? = nil
        ) -> BottomRowColumns {
            let columns = widths(
                includesGlobe: includesGlobe,
                includesLayoutSwitch: includesLayoutSwitch,
                includesEmoji: includesEmoji,
                punctuation: punctuation
            )
            // An address needs its own keys more than it needs an emoji. Where
            // a globe and a language key already crowd them, the emoji key goes
            // rather than leave Space, or `.com`, too thin to hit.
            let isTooThin = punctuation?.keepsSpacebar == false
                ? columns.punctuation < 1
                : columns.spacebar < minimumEmojiSpacebarColumns
            guard includesEmoji, isTooThin else { return columns }
            return widths(
                includesGlobe: includesGlobe,
                includesLayoutSwitch: includesLayoutSwitch,
                includesEmoji: false,
                punctuation: punctuation
            )
        }

        /// The spacebar on Apple's email row, which has an emoji key too.
        private static let minimumEmojiSpacebarColumns: CGFloat = 2.5

        private static func widths(
            includesGlobe: Bool,
            includesLayoutSwitch: Bool,
            includesEmoji: Bool,
            punctuation: BottomRowPunctuation?
        ) -> BottomRowColumns {
            // Measured on Apple's iOS 26 keyboard at the same 402pt width:
            //   plain:  2.5 |       5       | 2.5
            //   globe:  1.25 | 1.25 | 5     | 2.5
            //   email:  1.25 | 1.25 | 2.5 | 1.25 | 1.25 | 2.5
            //   URL:    1.25 | 1.25 | 1.67 | 1.67 | 1.67 | 2.5
            //   web:    1.25 | 1.25 | 4.75 | 1 | 1.75
            // iOS usually supplies the globe in its own row below the
            // extension, and the emoji key has that slot, as on Apple's. With
            // neither, 123 occupies the two native leading slots instead of
            // leaving Space unnaturally wide.
            // A language key is a fifth thing on a row Apple balances with
            // four, and something has to give. The first attempt gave the
            // same thing away every time — every function key trimmed to a
            // column, Return to 1.75 — which on a row with no punctuation
            // handed the spacebar six and a quarter columns against Apple's
            // five, and left the keys either side of it visibly thin. Wrong
            // in both directions at once.
            //
            // So nothing is trimmed until the row is actually short of room.
            // Apple's widths are tried first; Return gives way before the
            // function keys do, because Return has the most to spare and is
            // the least often aimed at; and the trimming stops as soon as the
            // spacebar is back above the width below which it stops reading
            // as a spacebar.
            func row(plane: CGFloat, function: CGFloat, newline: CGFloat) -> BottomRowColumns {
                var row = BottomRowColumns(
                    planeSwitch: plane,
                    globe: includesGlobe ? function : nil,
                    layoutSwitch: includesLayoutSwitch ? function : nil,
                    emoji: includesEmoji ? function : nil,
                    newline: min(newline, punctuation?.newline ?? newline)
                )
                guard let punctuation else { return row }
                let count = CGFloat(punctuation.keys.count)
                let room = 10 - row.leading - row.newline
                row.punctuation = punctuation.keepsSpacebar
                    ? min(function, punctuation.columns)
                    : room / count
                row.punctuationCount = punctuation.keys.count
                return row
            }
            let isCrowded = includesLayoutSwitch || (includesGlobe && includesEmoji)
            guard isCrowded, punctuation?.keepsSpacebar != false else {
                let plane: CGFloat = includesGlobe || includesLayoutSwitch || includesEmoji ? 1.25 : 2.5
                return row(plane: plane, function: 1.25, newline: minimumReturnColumns)
            }
            let candidates = [
                row(plane: 1.25, function: 1.25, newline: minimumReturnColumns),
                row(plane: 1.25, function: 1.25, newline: crowdedReturnColumns),
                row(plane: 1, function: 1, newline: minimumReturnColumns),
                row(plane: 1, function: 1, newline: crowdedReturnColumns),
            ]
            // Of the rows that leave the spacebar wide enough, the one whose
            // column totals either side of it come closest to equal — which is
            // the identity that puts its visible centre on the keyboard's, and
            // the thing a ladder of "trim this, then that" quietly destroys.
            let roomy = candidates.filter { $0.spacebar >= minimumSpacebarColumns }
            return roomy.min { abs($0.centreOffset) < abs($1.centreOffset) }
                ?? candidates[candidates.count - 1]
        }
    }

    /// The three letter rows of a layout, above the bottom row every plane
    /// shares.
    ///
    /// The rows are the layout's own, and their *lengths* are what differs:
    /// QWERTY is 10/9/7, ЙЦУКЕН is 11/11/9, AZERTY is 10/10/6. Nothing here
    /// sets a width — ``KeyGridView`` reads its column unit off the rows it is
    /// handed, so an eleven-key row simply produces narrower keys.
    ///
    /// The middle row centres itself only when it is shorter than the row above
    /// it. That is the derivation behind QWERTY's familiar half-column indent,
    /// and it is why Spanish, whose middle row is the longer one at ten keys
    /// with ñ on the end, correctly does not indent.
    private static func letterRows(for layout: TypingLayout) -> [KeyRow] {
        let letters = layout.rows
        let top = letters.first?.count ?? 0
        return letters.enumerated().map { index, row in
            if index == letters.count - 1 {
                return KeyRow(keys: [KeySpec(cap: .shift, width: .fill, style: .function)]
                    + map(row)
                    + [KeySpec(cap: .delete, width: .fill, style: .function)])
            }
            return KeyRow(
                keys: map(row),
                alignment: row.count < top ? .centered : .fill
            )
        }
    }

    private static func bottomRow(
        planeSwitch: KeyPlane,
        punctuation: BottomRowPunctuation?,
        includesGlobe: Bool,
        includesLayoutSwitch: Bool,
        includesEmoji: Bool,
        returnIsProminent: Bool
    ) -> KeyRow {
        let columns = BottomRowColumns.resolved(
            includesGlobe: includesGlobe,
            includesLayoutSwitch: includesLayoutSwitch,
            includesEmoji: includesEmoji,
            punctuation: punctuation
        )
        var keys = [
            KeySpec(
                cap: .plane(planeSwitch),
                width: .multiple(columns.planeSwitch),
                style: .function
            )
        ]
        if let globe = columns.globe {
            keys.append(KeySpec(cap: .globe, width: .multiple(globe), style: .function))
        }
        if let emoji = columns.emoji {
            keys.append(KeySpec(cap: .emoji, width: .multiple(emoji), style: .function))
        }
        if let layoutSwitch = columns.layoutSwitch {
            keys.append(
                KeySpec(cap: .layoutSwitch, width: .multiple(layoutSwitch), style: .function)
            )
        }
        if punctuation?.keepsSpacebar != false {
            keys.append(KeySpec(cap: .space, width: .fill))
        }
        for text in punctuation?.keys ?? [] {
            keys.append(KeySpec(cap: .character(text), width: .multiple(columns.punctuation)))
        }
        keys.append(
            KeySpec(
                cap: .newline,
                width: .multiple(columns.newline),
                style: returnIsProminent ? .accent : .function
            )
        )
        return KeyRow(keys: keys, columnReference: 10)
    }

    /// The three-column numeric block iOS shows for a `.numberPad`,
    /// `.phonePad` or `.decimalPad` field.
    ///
    /// Four rows, so it occupies exactly the height the letters plane does and
    /// the keyboard does not resize under the user when the cursor moves from a
    /// name field to a phone-number one. The bottom-left slot carries the globe
    /// where iOS asks for one and is genuinely empty otherwise, which is what
    /// the system keypad does — a stretched `0` there would be a target people
    /// hit by accident reaching for nothing.
    ///
    /// The decimal pad has one separator key and no other plane, so it types
    /// the region's own: an amount field in Germany reads "12,50" and refuses
    /// "12.50", and there was no key for the comma.
    static func keypadRows(
        for plane: KeyPlane,
        includesGlobe: Bool,
        decimalSeparator: String = localeDecimalSeparator
    ) -> [KeyRow] {
        // Three columns in every row. The system keypad is a regular block and
        // reads as one; a bottom row of four keys under three is a grid that has
        // come apart.
        //
        // The bottom row is the exception, and only where it has to be. A
        // decimal pad's "." and a phone pad's "+" are the *only* way to type
        // those characters — these layouts have no second plane and no duplicate
        // key — so when iOS also demands a globe there are four things that must
        // be reachable and three slots. Giving the corner to the globe left a
        // decimal pad that could not type a decimal point, which is not a
        // narrower keyboard, it is a broken one. The row takes a fourth key
        // instead; the digits above it stay on three.
        var last: [KeySpec] = []
        if includesGlobe {
            last.append(KeySpec(cap: .globe, width: .multiple(keypadColumns), style: .function))
        }
        switch plane {
        case .decimalPad:
            last.append(KeySpec(cap: .character(decimalSeparator), width: .multiple(keypadColumns)))
        case .phonePad:
            last.append(KeySpec(cap: .character("+"), width: .multiple(keypadColumns)))
        default:
            break
        }
        // A plain number pad with no globe has nothing for the corner, and iOS
        // leaves it genuinely empty rather than stretching the zero across it —
        // a target people would hit reaching for nothing.
        if last.isEmpty {
            last.append(KeySpec(cap: .blank, width: .multiple(keypadColumns)))
        }
        last.append(KeySpec(cap: .character("0"), width: .multiple(keypadColumns)))
        last.append(KeySpec(cap: .delete, width: .multiple(keypadColumns), style: .function))

        return [
            keypadRow("123"),
            keypadRow("456"),
            keypadRow("789"),
            KeyRow(keys: last, alignment: .centered),
        ]
    }

    /// The decimal separator of the region the phone is set to.
    static var localeDecimalSeparator: String { decimalSeparator(for: .current) }

    static func decimalSeparator(for locale: Locale) -> String {
        guard let separator = locale.decimalSeparator, separator.count == 1 else { return "." }
        return separator
    }

    /// How wide one keypad key is, in letter columns. Three of them plus their
    /// gaps come to a little over two thirds of the keyboard, which is where the
    /// system keypad sits: wide enough to be unmissable, narrow enough that the
    /// block still reads as a keypad rather than as a stretched row.
    static let keypadColumns: CGFloat = 2.4

    private static func keypadRow(_ digits: String) -> KeyRow {
        KeyRow(keys: keypadSpecs(digits), alignment: .centered)
    }

    private static func keypadSpecs(_ digits: String) -> [KeySpec] {
        digits.map {
            KeySpec(cap: .character(String($0)), width: .multiple(keypadColumns))
        }
    }

    private static func map(_ characters: String) -> [KeySpec] {
        characters.map { KeySpec.letter(String($0)) }
    }

    /// Character keys that share the row's slack instead of standing at one
    /// letter column each.
    ///
    /// The punctuation row of the numbers and symbols planes has seven keys
    /// against the ten columns above it. Leaving the five characters at a
    /// column apiece handed all three spare columns to `#+=` and Delete, which
    /// came out at two and a half columns each — two slabs on either side of
    /// five narrow punctuation keys. The system divides that row evenly, and
    /// the keys people actually reach for there are the punctuation.
    private static func fillMap(_ characters: String) -> [KeySpec] {
        characters.map { KeySpec(cap: .character(String($0)), width: .fill) }
    }

    /// Title shown on the plane-switch key, mirroring the system keyboard.
    static func planeTitle(_ plane: KeyPlane) -> String {
        switch plane {
        case .letters: "ABC"
        case .numbers: "123"
        case .symbols: "#+="
        // The keypads have no plane key to put a title on; the case exists so
        // adding a plane later cannot silently inherit the wrong label.
        case .numberPad, .phonePad, .decimalPad: "123"
        }
    }
}

/// Which letters a field gets, when that is not simply the layout in use.
///
/// An address, a link or a field that asks for ASCII cannot take Cyrillic, and
/// Apple's keyboard shows it Latin letters whatever language was last typed.
/// The saved choice is left alone: the next ordinary field is Russian again.
struct FieldTypingLayouts: Equatable {
    /// What this field opens on.
    let current: TypingLayout
    /// What the language key and the spacebar swipe step through here.
    let choices: [TypingLayout]
    /// Whether stepping changes the saved layout too. Not while the field is
    /// standing in for a layout it cannot use.
    let savesChoice: Bool

    static func resolve(
        keyboardType: UIKeyboardType,
        saved: TypingLayout,
        enabled: [TypingLayout]
    ) -> FieldTypingLayouts {
        guard needsLatin(keyboardType) else {
            return FieldTypingLayouts(current: saved, choices: enabled, savesChoice: true)
        }
        let latin = enabled.filter(\.isLatin)
        return FieldTypingLayouts(
            current: saved.isLatin ? saved : latin.first ?? .fallback,
            choices: latin,
            savesChoice: saved.isLatin
        )
    }

    static func needsLatin(_ keyboardType: UIKeyboardType) -> Bool {
        switch keyboardType {
        case .asciiCapable, .emailAddress, .URL: true
        default: false
        }
    }
}

extension TypingLayout {
    /// Every key is a Latin letter. The accented ones (ñ) end at U+024F.
    var isLatin: Bool {
        rows.allSatisfy { $0.unicodeScalars.allSatisfy { $0.value <= 0x24F } }
    }
}

/// Whose keyboard this one stands beside. Apple moved a few things by a point
/// or two in iOS 27, and each version keeps its own.
enum AppleKeyboard: CaseIterable {
    case ios26, ios27

    static let current: AppleKeyboard = {
        if #available(iOS 27, *) { .ios27 } else { .ios26 }
    }()
}

/// A size and weight for a word on a key.
struct KeyLabelFont: Equatable {
    var size: CGFloat
    var weight: UIFont.Weight
}

/// How far above the middle of the key each kind of label sits, in points.
/// Measured on Apple's keyboard: iPhone 17 with iOS 26.5, iPhone 14 Pro with
/// iOS 27.3.
struct KeyLifts: Equatable {
    /// From where the middle of an `x` is the middle of the key.
    var letters: CGFloat = 0
    /// From where the middle of a digit is the middle of the key.
    var digits: CGFloat = 1
    var planes: CGFloat = 1
    var symbolsPlane: CGFloat = 0.6
    var returnArrow: CGFloat = 0.6

    static func resolved(isCompactHeight: Bool, apple: AppleKeyboard) -> KeyLifts {
        switch (apple, isCompactHeight) {
        case (.ios26, false): KeyLifts()
        case (.ios26, true): KeyLifts(digits: 0, planes: 0, symbolsPlane: 1.3, returnArrow: 0.6)
        case (.ios27, false): KeyLifts(letters: -2, digits: -1, planes: 1, symbolsPlane: -0.6, returnArrow: 1.3)
        case (.ios27, true): KeyLifts(letters: -1.3, digits: -0.5, planes: 0.5, symbolsPlane: 0, returnArrow: 1.3)
        }
    }
}

/// Geometry for one rendering of the grid. Everything scales from the trait
/// collection so landscape and iPad stop inheriting portrait iPhone sizing.
struct KeyboardMetrics: Equatable {
    var keyHeight: CGFloat
    var rowGap: CGFloat
    var columnGap: CGFloat
    var sideInset: CGFloat
    var letterFontSize: CGFloat
    var functionFontSize: CGFloat
    var cornerRadius: CGFloat
    /// How many rows of keys the keyboard is tall: four, or five with the
    /// number row. Every plane is laid out in this height — a plane with
    /// fewer rows than this stretches its keys to fill it — so the keyboard
    /// does not change size under the host app when `123` is tapped.
    var rowCount: Int = 4
    /// Digits and punctuation; the letters' size where this is `nil`.
    var digitFontSize: CGFloat?
    /// `123`, on the letters. `ABC` and `#+=` are the same at every size.
    var numbersLabel: KeyLabelFont?
    /// Shift, Delete, Return and the globe.
    var symbolSize: CGFloat
    /// How much wider than a letter Shift and Delete are drawn.
    var modifierPadding: CGFloat = 12
    var lifts = KeyLifts()

    var showsPreview: Bool { keyHeight >= 34 }

    var gridHeight: CGFloat {
        CGFloat(rowCount) * keyHeight + CGFloat(max(rowCount - 1, 0)) * rowGap
    }

    /// How tall each key is on a plane of `rows` rows, inside ``gridHeight``.
    /// Exactly ``keyHeight`` when the plane has ``rowCount`` rows.
    func keyHeight(forRows rows: Int) -> CGFloat {
        guard rows > 0, rows != rowCount else { return keyHeight }
        return (gridHeight - CGFloat(rows - 1) * rowGap) / CGFloat(rows)
    }

    /// The same geometry, with or without the number row.
    func withNumberRow(_ shows: Bool) -> KeyboardMetrics {
        var copy = self
        copy.rowCount = shows ? 5 : 4
        return copy
    }

    /// Portrait iPhone geometry for one height preference.
    ///
    /// Regular-width iPads and landscape phones are resolved from their traits
    /// instead: a regular/regular canvas has room the preference was never
    /// scaled for, and a compact-height phone has none to give.
    /// The glyph sizes and radii are read off the system keyboard rather than
    /// derived: a letter is roughly 0.56 of the key's height and the corner is
    /// roughly 0.16 of it (iOS 26; it was set to 0.23 before that was
    /// measured). The keyboard before that sat at 0.51 and 0.14.
    ///
    /// Note that the system does *not* scale its key glyphs with Dynamic Type.
    /// ``KeyFont/scaled(_:maximum:weight:)`` still does, within a bound, which
    /// is a deliberate difference and the reason the maximum exists.
    static func resolved(
        for traits: UITraitCollection,
        preference: KeyboardHeightPreference = KeyboardPreferences.keyboardHeight,
        apple: AppleKeyboard = .current
    ) -> KeyboardMetrics {
        if traits.horizontalSizeClass == .regular, traits.verticalSizeClass == .regular {
            return KeyboardMetrics(
                keyHeight: 56,
                rowGap: 12,
                columnGap: 11,
                sideInset: 8,
                letterFontSize: 25,
                functionFontSize: 18,
                cornerRadius: 10,
                symbolSize: 20
            )
        }
        if traits.verticalSizeClass == .compact {
            // Apple's landscape keyboard, measured in the iPhone 17 simulator
            // (iOS 26.5) over the same field: keys 82 px (27.33 pt) tall,
            // 24 px (8 pt) apart, 18 px (6 pt) between columns, and the first
            // column at 79 pt, which with the 3 pt chrome inset and the safe
            // area leaves one point here. Ours were 30 pt keys 6 pt apart.
            //
            // On iOS 27 (iPhone 14 Pro, 27.3) its keys are 31.67 pt, 40 pt
            // from row to row. The fonts are the same on both.
            let isNew = apple == .ios27
            return KeyboardMetrics(
                keyHeight: isNew ? 95.0 / 3 : 82.0 / 3,
                rowGap: isNew ? 25.0 / 3 : 8,
                columnGap: 6,
                sideInset: 1,
                letterFontSize: 21,
                functionFontSize: 14,
                cornerRadius: 7,
                digitFontSize: 18.5,
                numbersLabel: KeyLabelFont(size: 14.5, weight: .medium),
                symbolSize: isNew ? 18 : 19,
                modifierPadding: 21,
                lifts: .resolved(isCompactHeight: true, apple: apple)
            )
        }
        let lifts = KeyLifts.resolved(isCompactHeight: false, apple: apple)
        switch preference {
        // Across, every height uses Apple's own iOS 26 spacing, measured in
        // the iPhone 17 simulator (402 pt) with this keyboard and Apple's
        // side by side over the same field, at 3x: Apple's Q starts 20 px
        // (6.67 pt) in and the gap between two is 18 px (6 pt), on iOS 26.5
        // and 27.3 alike. The 3 pt `chromeInset` plus this side inset puts Q
        // on that 6.67 pt. Our keys had been 34 pt wide from 3.67 pt in.
        //
        // The corner was 21 px (7 pt) on Apple's key against 30 px on ours;
        // the radius keeps that 0.16 of the key height at every size.
        case .compact:
            return KeyboardMetrics(
                keyHeight: 39,
                rowGap: 9,
                columnGap: Self.nativeColumnGap,
                sideInset: Self.nativeSideInset,
                letterFontSize: 23,
                functionFontSize: 16,
                cornerRadius: 6.5,
                digitFontSize: 20,
                symbolSize: 18,
                lifts: lifts
            )
        case .standard:
            // Down: 43 pt keys and 11 pt gaps, exactly Apple's (129 px and
            // 33 px at 3x).
            return KeyboardMetrics(
                keyHeight: 43,
                rowGap: 11,
                columnGap: Self.nativeColumnGap,
                sideInset: Self.nativeSideInset,
                letterFontSize: 24.5,
                functionFontSize: 17,
                cornerRadius: 7,
                digitFontSize: 21,
                symbolSize: 19,
                lifts: lifts
            )
        case .tall:
            return KeyboardMetrics(
                keyHeight: 49,
                rowGap: 12,
                columnGap: Self.nativeColumnGap,
                sideInset: Self.nativeSideInset,
                // 0.55 of the key, like the other two heights. It was 0.51
                // here — the tall keyboard kept the old proportion when the
                // others were corrected, which is the sort of thing nobody
                // notices until the ratio is written down as a test.
                letterFontSize: 27,
                functionFontSize: 17,
                cornerRadius: 8,
                digitFontSize: 23.5,
                symbolSize: 22,
                lifts: lifts
            )
        }
    }

    /// Apple's gap between two keys on an upright iPhone: 18 px at 3x.
    static let nativeColumnGap: CGFloat = 6
    /// What puts the first key 6.67 pt from the screen's edge, as Apple's
    /// is, once the keyboard's own 3 pt chrome inset is added.
    static let nativeSideInset: CGFloat = 11 / 3
}

/// Concrete colours for one appearance. Resolving eagerly lets the keyboard
/// follow `UITextDocumentProxy.keyboardAppearance`, which a dynamic `UIColor`
/// tied to the trait collection cannot do.
///
/// The keys stay close to the system keyboard's luminance rather than adopting
/// the app's warm paper canvas: a keyboard is a high-frequency input surface
/// that has to read as part of iOS, not as the marketing site. What the brand
/// contributes here is the *accent* — an editor-prominent return and the swipe
/// trail — and nothing else.
struct KeyboardPalette: Equatable {
    let isDark: Bool
    var apple: AppleKeyboard = .current
    /// Whether every key has the one fill iOS 26 gave them. A test can ask for
    /// either look on whichever iOS it runs.
    var usesUnifiedSystemKeyFill = Self.systemUnifiesKeyFill

    static let systemUnifiesKeyFill: Bool = {
        if #available(iOS 26.0, *) { return true }
        return false
    }()

    /// Whether the extension may leave the surface behind the keys unpainted
    /// and let `UIInputView`'s keyboard style draw it.
    ///
    /// ``background`` below is this project's guess at the colour iOS puts
    /// behind a keyboard, and a guess is exactly what makes a keyboard read as
    /// somebody else's product: it is one grey nothing else on the phone uses.
    /// The input view the extension is handed already draws the real thing, in
    /// every host, both appearances, and the next iOS as well.
    ///
    /// ``background`` stays for the surfaces that have no input view to borrow
    /// it from — the settings preview and the SwiftUI canvases.
    var usesSystemKeyboardBackdrop: Bool { usesUnifiedSystemKeyFill }

    /// Neutral charcoal in dark, neutral grey in light. Both were previously
    /// tinted toward blue, which is the drift the design standard names.
    var background: UIColor {
        if usesUnifiedSystemKeyFill {
            return isDark
                ? UIColor(white: 23 / 255, alpha: 1)
                : UIColor(red: 226 / 255, green: 228 / 255, blue: 232 / 255, alpha: 1)
        }
        return isDark ? UIColor(white: 0.086, alpha: 1) : UIColor(white: 0.827, alpha: 1)
    }

    var cardBorder: UIColor {
        isDark
            ? UIColor.white.withAlphaComponent(0.08)
            : UIColor.black.withAlphaComponent(0.07)
    }

    /// The brightest key in either appearance, because a character key is what
    /// the eye should land on first.
    ///
    /// In dark this is *translucent*, and that is the whole point. The 61/255
    /// this replaces was read off a screenshot of the system keyboard sitting
    /// on its own near-black backdrop — a true pixel, but a composite one. The
    /// system draws a light film over whatever is behind the keyboard, so on
    /// Spotlight or over a bright wallpaper its keys lift and stay legible,
    /// while an opaque 61/255 stays flat black wherever it is put. That is the
    /// difference between this keyboard and the system one on a home screen.
    ///
    /// The alpha is chosen to reproduce the measured pixel exactly against the
    /// backdrop it was measured on: 23 + (255 − 23) × 0.164 ≈ 61.
    var standardKey: UIColor {
        if usesUnifiedSystemKeyFill {
            // Declared in RGB rather than `UIColor(white:alpha:)`: the
            // contrast maths reads colours through `getRed`, which reports
            // nothing for a translucent monochrome colour and silently scores
            // it as black. Everything else in this palette is RGB for the same
            // reason.
            //
            // Light is a film too. Apple's light key is white only over a
            // light app: over the same glass it measures 235 on a black
            // screen and 219 (green) on a magenta one, where an opaque white
            // key stays 255 and reads as a sticker on the panel. 0.8 lands on
            // 235 over black and 250 over white (iPhone 17, iOS 26.5).
            //
            // iOS 27.3 lets less through: 246 over a black app and 255 over a
            // white one, where 0.8 gave 243 and 249 (iPhone 14 Pro).
            return isDark
                ? UIColor(red: 1, green: 1, blue: 1, alpha: 0.164)
                : UIColor(red: 1, green: 1, blue: 1, alpha: apple == .ios27 ? 0.9 : 0.8)
        }
        return isDark ? UIColor(white: 0.29, alpha: 1) : .white
    }

    /// The fill for a surface that floats *above* the keys — the magnified
    /// preview balloon and the accent popover.
    ///
    /// Flattened, not filmed. ``standardKey`` is translucent in dark so a key
    /// can pick up whatever the keyboard is standing on, but a balloon lifted
    /// over the row is standing on the keys themselves: left translucent, it
    /// shows the letters it exists to cover, which is what a magnified preview
    /// is for.
    ///
    /// In dark the system's balloon is a step lighter than its keys, 83
    /// against 61 on the same backdrop (iPhone 17, iOS 26.5), which is what
    /// lets it read as lifted where it overlaps the row above.
    var raisedKey: UIColor {
        if usesUnifiedSystemKeyFill {
            return isDark ? UIColor(red: 83 / 255, green: 83 / 255, blue: 83 / 255, alpha: 1) : .white
        }
        return standardKey.compositedOver(background)
    }

    /// ``standardKey`` as it looks on the keyboard, for a system control that
    /// has to be opaque and still match the keys around it.
    var opaqueKey: UIColor { standardKey.compositedOver(background) }

    /// Visibly a step down from ``standardKey``, and neutral — a muddy or blue
    /// function key is what made the old palette read as someone else's product.
    var functionKey: UIColor {
        if usesUnifiedSystemKeyFill { return standardKey }
        return isDark
            ? UIColor(white: 0.184, alpha: 1)
            : UIColor(white: 0.686, alpha: 1)
    }

    /// Behind the accent the finger is on. Grey, as Apple's is: 228 on its
    /// white row and 97 on its dark one of 84 (iPhone 14 Pro, iOS 27.3).
    var accentHighlight: UIColor {
        UIColor(white: isDark ? 1 : 0, alpha: isDark ? 0.077 : 0.106)
    }

    /// The rule between two suggestions: 208 to 211 on Apple's light panel of
    /// 226, 50 on its dark one of 23. The separator colour was three times that.
    var suggestionRule: UIColor {
        UIColor(white: isDark ? 1 : 0, alpha: isDark ? 0.116 : 0.073)
    }

    /// The product accent, used only where a key is genuinely prominent, such
    /// as a Send/Search return, or for the swipe trail.
    var accentKey: UIColor { BrandPalette.accent(isDark: isDark) }

    var keyForeground: UIColor { isDark ? .white : .black }

    /// The stroke a swipe leaves behind it. Opaque by design: ``SwipeTrailView``
    /// fades each piece of the line by its own age, and a colour that arrived
    /// pre-faded would be multiplied by that a second time and disappear.
    ///
    /// The accent rather than a neutral grey, because this is the one gesture
    /// where the keyboard is visibly *interpreting* rather than transcribing,
    /// and it is drawn over keys that are already grey in both appearances.
    var swipeTrail: UIColor { accentKey }

    var label: UIColor { isDark ? .white : .black }

    var secondaryLabel: UIColor {
        isDark
            ? UIColor.white.withAlphaComponent(0.6)
            : UIColor.black.withAlphaComponent(0.55)
    }

    func background(for style: KeyStyle) -> UIColor {
        return switch style {
        case .standard: standardKey
        case .function: functionKey
        case .accent: accentKey
        }
    }

    /// Contrast-tested rather than assumed. The dark-appearance accent is a light
    /// mint, so a hardcoded white label on it sat near 1.7:1.
    func foreground(for style: KeyStyle) -> UIColor {
        style == .accent ? ContrastMath.legibleLabel(on: accentKey) : keyForeground
    }

    /// A press always reads as a change even when no preview is shown. Unified
    /// iOS 26 keys darken or lighten; earlier palettes swap their two neutral
    /// fills. No glow: the fill change is the signal.
    func pressedBackground(for style: KeyStyle) -> UIColor {
        if usesUnifiedSystemKeyFill, style != .accent {
            // Apple's held key on iOS 27.3 is 229 in light and 105 in dark,
            // over panels of 226 and 32; 0.16 gave 215 and 98.
            let onNew: CGFloat = isDark ? 0.195 : 0.1
            return background(for: style).blended(
                with: isDark ? .white : .black,
                amount: apple == .ios27 ? onNew : 0.16
            )
        }
        return switch style {
        case .standard: functionKey
        case .function: standardKey
        // Shifting toward the appearance's own extreme rather than fading, so a
        // pressed accent key stays opaque and keeps a label contrast at least as
        // good as the one the unpressed key was tested for.
        case .accent: accentKey.blended(with: isDark ? .white : .black, amount: 0.16)
        }
    }
}

private extension UIColor {
    /// A straight linear mix, used for the pressed accent. `withAlphaComponent`
    /// would have let the key background show through a key that is meant to
    /// stay solid.
    func blended(with other: UIColor, amount: CGFloat) -> UIColor {
        // Through `ContrastMath.rgba`, which falls back to `getWhite`.
        //
        // `getRed` answers nothing for a monochrome colour, and the two this is
        // always mixed with — `.white` and `.black` — are exactly that. The
        // guard then returned the colour unchanged, so on any build where that
        // happens a pressed key kept its resting fill: the press had no visible
        // effect at all. This is the same trap the luminance maths was just
        // taken out of, one file away.
        guard let base = ContrastMath.rgba(self),
              let mixer = ContrastMath.rgba(other)
        else { return self }
        let (red, green, blue, alpha) = base
        let (otherRed, otherGreen, otherBlue, otherAlpha) = mixer
        let mix = min(max(amount, 0), 1)
        return UIColor(
            red: red + (otherRed - red) * mix,
            green: green + (otherGreen - green) * mix,
            blue: blue + (otherBlue - blue) * mix,
            // Alpha mixes with everything else. Pinning it to 1 was safe while
            // every fill here was opaque; against the translucent dark key it
            // turned a press into solid white — with white labels on it. The
            // accent this was written for still comes out solid, because its
            // own alpha is 1 and mixing 1 with 1 is 1.
            alpha: alpha + (otherAlpha - alpha) * mix
        )
    }
}

enum KeyFont {
    /// Key glyphs scale with Dynamic Type but stay bounded, because an unbounded
    /// glyph would overflow a key whose height the grid has already fixed.
    ///
    /// Only the ratio comes from the metrics. `scaledFont` rounds to a whole
    /// point, which made 24.5 pt letters 25 and an 18.25 pt `123` 18, and
    /// under Bold Text on iOS 27.3 it bolded a font a second time.
    /// `scaledValue` rounds as well, by whichever screen is current, so it is
    /// asked about a size that rounding cannot change much.
    static func scaled(
        _ size: CGFloat,
        maximum: CGFloat,
        weight: UIFont.Weight = .regular,
        compatibleWith traits: UITraitCollection? = nil
    ) -> UIFont {
        // Follows Bold Text on its own, as every system font does.
        .systemFont(ofSize: pointSize(size, maximum: maximum, traits), weight: weight)
    }

    private static func pointSize(
        _ size: CGFloat,
        maximum: CGFloat,
        _ traits: UITraitCollection?
    ) -> CGFloat {
        let metrics = UIFontMetrics(forTextStyle: .body)
        let ratio = metrics.scaledValue(for: 1000, compatibleWith: traits) / 1000
        return min(size * ratio, maximum)
    }

    /// A letter in the accent row, which Apple sets smaller than its keys: its
    /// `ß` is 16 pt tall there against 18.3 at the key's size, and it follows
    /// Bold Text as other text does (iPhone 14 Pro, iOS 27.3).
    static func accent(_ metrics: KeyboardMetrics) -> UIFont {
        // An iPad keeps the one size it had; Apple's was not measured there.
        let scale: CGFloat = metrics.digitFontSize == nil ? 1 : 21.0 / 24.5
        let size = metrics.letterFontSize * scale
        return scaled(size, maximum: size + 4)
    }

    /// A letter on a key. Apple draws it regular, and with Bold Text on one
    /// step heavier, medium, where UIKit makes a regular system font semibold.
    /// Its digits, `123` and symbols do follow UIKit's rule. Measured with
    /// the setting off and on (iOS 26.5) and on (iOS 27.3).
    @MainActor static func letter(
        _ size: CGFloat,
        maximum: CGFloat,
        isBoldText: Bool = UIAccessibility.isBoldTextEnabled,
        compatibleWith traits: UITraitCollection? = nil
    ) -> UIFont {
        guard isBoldText else { return scaled(size, maximum: maximum, compatibleWith: traits) }
        // Built from a descriptor that asks for regular legibility, which is
        // what keeps UIKit from making the medium bold.
        let plain = UIFontDescriptor.preferredFontDescriptor(
            withTextStyle: .body,
            compatibleWith: UITraitCollection(legibilityWeight: .regular)
        )
        let medium = plain.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.medium.rawValue],
        ])
        let scaled = pointSize(size, maximum: maximum, traits)
        return UIFont(descriptor: medium.withSize(scaled), size: scaled)
    }
}
