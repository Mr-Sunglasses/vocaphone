import Foundation

/// The five taps `UIImpactFeedbackGenerator` can play, named for the hand
/// rather than for the API: they differ in how hard and how sharp they are.
enum TypingHapticStyle: String, CaseIterable, Identifiable, Sendable {
    case light
    case soft
    case medium
    case heavy
    case rigid

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .light: "Light"
        case .soft: "Soft"
        case .medium: "Medium"
        case .heavy: "Heavy"
        case .rigid: "Rigid"
        }
    }

    /// What each one feels like, so the picker is not five words in a row.
    var detail: String {
        switch self {
        case .light: "A nudge. The softest and most diffuse."
        case .soft: "Rounded and slow — a cushion rather than a click."
        case .medium: "The middle of the range."
        case .heavy: "The hardest hit the engine has."
        case .rigid: "Short and sharp. What the system keyboard uses."
        }
    }

}

/// What every typing and dictation switch is before anyone touches it.
///
/// One list, read by the getters in `KeyboardPreferences` and by the switches
/// in Settings, so the two cannot disagree — a Settings switch drawn off over a
/// keyboard that behaves as on is a switch that lies. `KeyboardDefaultsTests`
/// pins the values.
enum KeyboardDefaults {
    /// On, like the system keyboard. Autocorrect only runs while the row is
    /// showing — it is where a correction is announced before it lands — so a
    /// row that starts off is an autocorrect that starts off, and a tester's
    /// every typo stayed in the text.
    static let typingSuggestions = true
    static let autocorrect = true
    /// The thresholds autocorrect used before there was a choice.
    static let autocorrectStrength = AutocorrectStrength.normal
    static let nextWordPrediction = true
    static let learnAsIType = true
    /// Off, as on Apple's keyboard and for the App Store's 4+ rating. Slurs are
    /// never suggested either way.
    static let suggestSwearWords = false
    /// Off: holding a letter then opens on its main accent rather than on the
    /// letter, which changes what a still hold types.
    static let quickAccents = false
    static let smartPunctuation = true
    /// On, like the system keyboard.
    static let autoCapitalization = true
    static let emojiSuggestions = true
    static let emojiSkinTone = EmojiSkinTone.none
    /// Off, like the system keyboard's own Haptic switch, which iOS ships off.
    /// A keyboard cannot read that switch, so it matches its default instead.
    static let typingHaptics = false
    static let swipeTyping = true
    /// Off: Apple's iPhone keyboard has no number row, and a fifth row is
    /// height taken from the app being typed into.
    static let numberRow = false
    /// Full width, as Apple's keyboard starts.
    static let oneHandedKeyboard = OneHandedKeyboard.off
    /// Off: keeping what was copied is keeping things people copied, and that
    /// is asked for, never assumed.
    static let clipboardHistory = false
    static let clipboardRetention = ClipboardRetention.day
    static let spacebarCursor = true
    /// Off: Apple's keyboard never changes a selection's case from Shift, and
    /// someone who selects a word, taps Shift and types a capital expects the
    /// capital — not their selection rewritten.
    static let shiftChangesSelectionCase = false
    static let numbersAsDigits = true
    /// Off: digits stay what they were until the user asks for newspaper style.
    static let smallNumbersAsWords = false
    static let spokenEmoji = true
    static let repairSpeech = true
    /// On: Clean up speech joins a sentence split at a thinking pause. No
    /// switch in Settings; the key is there to turn it off for a release.
    static let pauseStopRepair = true
    /// Off: "comma", "period" and "new line" are ordinary words too, and
    /// VocaMac writes them as marks only when asked (`SpokenPunctuation`).
    static let spokenPunctuation = false
    /// Off: "first", "one" and "scratch that" are ordinary words too, and a
    /// rule that reads them as a list or a command will sometimes be wrong
    /// (`SpokenLists`).
    static let spokenLists = false
    /// Off: a 28 MB download that can change a sentence that was right.
    static let fixGrammar = false
    /// Off: it reads what is typed, and needs the same 28 MB model.
    static let typingGrammar = false
    /// Off: "Balanced" is what v2.0 was tuned for.
    static let grammarSureOnly = false
    static let writingClarity = true
    /// Off: a style opinion, not a mistake.
    static let writingEngagement = false
    /// Off: a style opinion, not a mistake.
    static let writingDelivery = false
    /// Suggest the serial (Oxford) comma: a style choice, off by default.
    static let writingSerialComma = false
    static let writingTone = true
    /// Off: it changes text without a tap.
    static let typoAutoFix = false
    static let liveWords = false
}

/// Presentation only. No style adds, removes or substitutes a word, and
/// numbers, times, addresses and contractions are always left as the model
/// transcribed them.
enum WritingStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case raw
    case clean
    case formal
    case casual
    case veryCasual = "very_casual"
    case excited

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .raw: "Raw"
        case .clean: "Clean"
        case .formal: "Formal"
        case .casual: "Casual"
        case .veryCasual: "Very Casual"
        case .excited: "Excited"
        }
    }

    var detail: String {
        switch self {
        case .raw:
            "Exactly what the model returned, with nothing changed."
        case .clean:
            "Spacing tidied and a closing full stop. Random capitals from the model are flattened; names like iPhone stay."
        case .formal:
            "Sentence capitalization and a closing full stop. Mid-sentence Title Case from the model is flattened."
        case .casual:
            "Sentences kept, but no closing full stop."
        case .veryCasual:
            "All lowercase, sentences joined with commas."
        case .excited:
            "Every statement ends with an exclamation mark."
        }
    }

    /// A short worked example, so the choice is obvious before dictating.
    ///
    /// Each style has its own source on purpose. One sentence pushed through
    /// every style only changes a full stop, so the picker reads as six
    /// identical captions. These still go through ``TranscriptStyler`` — they
    /// are not invented results — but each source is chosen so that style's
    /// signature is the whole line.
    var example: String {
        TranscriptStyler.apply(exampleSource, style: self)
    }

    private var exampleSource: String {
        switch self {
        case .raw:
            "ok so  this is vocaphone. it is a Keyboard"
        case .clean:
            "all done for today"
        case .formal:
            "please send the report today"
        case .casual:
            "I'll be there in ten."
        case .veryCasual:
            "Yeah all good. See you in ten."
        case .excited:
            "this is going to be great"
        }
    }

    /// Everyday objects rather than typographic notation.
    ///
    /// The set this replaces described the *genre* of the text — a document, a
    /// wand, two speech bubbles — while what actually separates these styles is
    /// punctuation and capitalisation. Nobody tells `textformat` from
    /// `textformat.abc` at 17 pt, and nobody should have to: an eraser, a
    /// briefcase and sunglasses are read without being decoded.
    var symbolName: String {
        switch self {
        // What was said, unedited.
        case .raw: "waveform"
        // Tidied: spacing, a closing full stop, stray capitals rubbed out.
        case .clean: "eraser"
        // Sentence case and a full stop — the way work writing looks.
        case .formal: "briefcase"
        // A line in a conversation, which does not end in a full stop.
        case .casual: "bubble.left"
        // Lowercase throughout, clauses run together.
        case .veryCasual: "sunglasses"
        // Everything ends in an exclamation mark.
        case .excited: "party.popper"
        }
    }
}

enum TranscriptionLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic = "auto"
    case arabic = "ar"
    case assamese = "as"
    case bengali = "bn"
    case bulgarian = "bg"
    case cantonese = "yue"
    case catalan = "ca"
    case croatian = "hr"
    case czech = "cs"
    case danish = "da"
    case dutch = "nl"
    case english = "en"
    case estonian = "et"
    case filipino = "tl"
    case finnish = "fi"
    case french = "fr"
    case german = "de"
    case greek = "el"
    case gujarati = "gu"
    case hebrew = "he"
    case hindi = "hi"
    case hungarian = "hu"
    case indonesian = "id"
    case italian = "it"
    case japanese = "ja"
    case kannada = "kn"
    case korean = "ko"
    case latvian = "lv"
    case lithuanian = "lt"
    case malay = "ms"
    case malayalam = "ml"
    case maltese = "mt"
    case mandarinChinese = "zh"
    case marathi = "mr"
    case nepali = "ne"
    case norwegian = "no"
    case persian = "fa"
    case polish = "pl"
    case portuguese = "pt"
    case punjabi = "pa"
    case romanian = "ro"
    case russian = "ru"
    case serbian = "sr"
    case slovak = "sk"
    case slovenian = "sl"
    case spanish = "es"
    case swahili = "sw"
    case swedish = "sv"
    case tamil = "ta"
    case telugu = "te"
    case thai = "th"
    case turkish = "tr"
    case ukrainian = "uk"
    case urdu = "ur"
    case vietnamese = "vi"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .automatic: "Automatic"
        case .arabic: "Arabic"
        case .assamese: "Assamese"
        case .bengali: "Bengali"
        case .bulgarian: "Bulgarian"
        case .cantonese: "Cantonese"
        case .catalan: "Catalan"
        case .croatian: "Croatian"
        case .czech: "Czech"
        case .danish: "Danish"
        case .dutch: "Dutch"
        case .english: "English"
        case .estonian: "Estonian"
        case .filipino: "Filipino"
        case .finnish: "Finnish"
        case .french: "French"
        case .german: "German"
        case .greek: "Greek"
        case .gujarati: "Gujarati"
        case .hebrew: "Hebrew"
        case .hindi: "Hindi"
        case .hungarian: "Hungarian"
        case .indonesian: "Indonesian"
        case .italian: "Italian"
        case .japanese: "Japanese"
        case .kannada: "Kannada"
        case .korean: "Korean"
        case .latvian: "Latvian"
        case .lithuanian: "Lithuanian"
        case .malay: "Malay"
        case .malayalam: "Malayalam"
        case .maltese: "Maltese"
        case .mandarinChinese: "Mandarin Chinese"
        case .marathi: "Marathi"
        case .nepali: "Nepali"
        case .norwegian: "Norwegian"
        case .persian: "Persian"
        case .polish: "Polish"
        case .portuguese: "Portuguese"
        case .punjabi: "Punjabi"
        case .romanian: "Romanian"
        case .russian: "Russian"
        case .serbian: "Serbian"
        case .slovak: "Slovak"
        case .slovenian: "Slovenian"
        case .spanish: "Spanish"
        case .swahili: "Swahili"
        case .swedish: "Swedish"
        case .tamil: "Tamil"
        case .telugu: "Telugu"
        case .thai: "Thai"
        case .turkish: "Turkish"
        case .ukrainian: "Ukrainian"
        case .urdu: "Urdu"
        case .vietnamese: "Vietnamese"
        }
    }

    /// The chip label. Derived from the code rather than switched over, so a new
    /// language is one line in the case list and not three.
    var shortLabel: String {
        self == .automatic ? "Auto" : rawValue.uppercased()
    }

    var detail: String {
        switch self {
        case .automatic:
            "Uses the language of the model selected on your gateway."
        default:
            "Requires a matching multilingual or \(displayName) model on your gateway."
        }
    }
}

enum MicrophonePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case iPhone = "iphone"

    var id: String { rawValue }

    /// The iPhone's own microphone, so a car's or headphones' music keeps
    /// playing instead of the route dropping into call audio, and the models
    /// hear full-bandwidth sound rather than a headset's telephone line.
    static let `default` = MicrophonePreference.iPhone

    var displayName: String {
        switch self {
        case .automatic: "Automatic"
        case .iPhone: "iPhone Microphone"
        }
    }

    /// Only iOS 26 can ask AirPods for full-bandwidth recording, so only there
    /// is it promised; older systems are told plainly what a headset costs.
    static func automaticDetail(fullQualityAirPods: Bool) -> String {
        let headsets = fullQualityAirPods
            ? "AirPods that support it record at full quality; other headsets send "
            : "A headset sends "
        return "iOS chooses the input and may use a Bluetooth headset's microphone when "
            + "connected. " + headsets + "telephone-quality audio, which on-device models "
            + "transcribe less accurately than the iPhone's own microphone."
    }

    var detail: String {
        switch self {
        case .automatic:
            Self.automaticDetail(fullQualityAirPods: {
                if #available(iOS 26.0, *) { return true }
                return false
            }())
        case .iPhone:
            "Always use the microphone built into this iPhone. Music in your car or "
                + "headphones keeps playing while you dictate."
        }
    }
}

/// How tall the keyboard draws itself in portrait.
///
/// Comfort here is genuinely personal — thumb reach, hand size, and how much of
/// the host app someone wants to keep in view all pull in different directions —
/// and it is the kind of choice iOS itself does not offer, so vocaphone does.
/// ``standard`` reproduces the geometry the keyboard shipped with, so an
/// existing install notices nothing.
///
/// Landscape is deliberately not derived from this. A compact-height phone has
/// almost no room to give away, and multiplying an already-tight layout by
/// `.tall` would cover the field being typed into.
/// How readily the keyboard replaces a word it does not recognise when space
/// is pressed. A picker rather than a slider: three settings somebody can
/// tell apart beat a continuum nobody can.
///
/// The thresholds themselves live with the rule they tune, in the keyboard
/// (`AutocorrectStrength.maximumEdits` and its neighbours). ``normal`` is the
/// keyboard as it behaved before this setting existed.
enum AutocorrectStrength: String, CaseIterable, Identifiable, Sendable {
    case mild
    case normal
    case aggressive

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mild: "Mild"
        case .normal: "Normal"
        case .aggressive: "Aggressive"
        }
    }

    var detail: String {
        switch self {
        case .mild: "Only clear slips, in words of four letters or more."
        case .normal: "Fixes a typo when one word is the obvious reading."
        case .aggressive: "Also fixes a typo when the likelier word only just wins."
        }
    }
}

/// Apple's one-handed keyboard: the keys pushed toward one thumb, with a
/// chevron in the space left over that puts them back. iPhone portrait only;
/// landscape and iPad ignore it, as Apple's does.
enum OneHandedKeyboard: String, CaseIterable, Identifiable, Sendable {
    case off
    case left
    case right

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .left: "Left"
        case .right: "Right"
        }
    }
}

/// How long a copied clip stays in the keyboard's clipboard history. Pinned
/// clips stay until they are unpinned or cleared.
enum ClipboardRetention: String, CaseIterable, Identifiable, Sendable {
    case hour
    case day
    case week

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hour: "1 Hour"
        case .day: "1 Day"
        case .week: "1 Week"
        }
    }

    var interval: TimeInterval {
        switch self {
        case .hour: 60 * 60
        case .day: 24 * 60 * 60
        case .week: 7 * 24 * 60 * 60
        }
    }
}

enum KeyboardHeightPreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case compact
    case standard
    case tall

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compact: "Compact"
        case .standard: "Standard"
        case .tall: "Tall"
        }
    }

    var detail: String {
        switch self {
        case .compact: "Smaller keys, so more of the app you are typing into stays visible."
        case .standard: "The balanced default, close to the system keyboard."
        case .tall: "Larger key targets, at the cost of covering more of the screen."
        }
    }
}

/// A letter arrangement the keyboard can put under the fingers.
///
/// Data, not cases. The first version of this was an enum with `qwerty` and
/// `jcuken` in it, which meant every language after the second one was three
/// `switch` statements and a recompile — and a keyboard whose answer to "add
/// Ukrainian" is "add a case" will never have Ukrainian. A layout is its rows,
/// its name and the dictionary it corrects against, so that is what it is.
///
/// The rows carry no widths. How wide eleven columns make a key is
/// ``KeyGridView``'s question and it answers it from the rows it is handed;
/// nothing here has to be kept in step with anything there.
/// Finds the bundle the layout file ships in when this code is compiled into
/// the unit-test bundle rather than the app or the keyboard.
private final class TypingLayoutBundleToken {}

struct TypingLayout: Identifiable, Hashable, Sendable {
    let id: String
    /// What the language key says: two letters, written in the language's own
    /// script.
    ///
    /// Cyrillic rather than a transliteration, because a Russian layout
    /// labelled `RU` reads like a sticker somebody else put on it. Two letters
    /// because the key is one column wide — the same column `123` fits in.
    let shortName: String
    /// Written in its own language, as iOS writes them: somebody reaching for
    /// Russian is not looking for the word "Russian".
    let displayName: String
    /// Shown beside the name in the picker. A flag is a poor symbol for a
    /// language and a good one for finding a row in a list of forty while
    /// scrolling — which is the only job it has here.
    let flag: String
    /// The dictionary ``UITextChecker`` should answer in. It reads the user's
    /// own installed dictionaries, so this is the whole of what a layout needs
    /// for completion and correction — no shipped word list required.
    let checkerLanguage: String
    /// The three letter rows, top to bottom, unshifted.
    let rows: [String]
    /// Every letter the language writes, including the ones the rows have no
    /// column for.
    ///
    /// Its only job is to be checked: a layout whose alphabet contains a letter
    /// that is neither on a key nor behind one is a layout that cannot type its
    /// own language, and that is a test rather than a code review.
    let alphabet: String

    /// The layouts the keyboard knows, in the order Settings lists them.
    ///
    /// Read from `assets/keyboard/layouts/layouts.json`, the same file the
    /// Android keyboard reads, so the two cannot drift and adding a layout is
    /// an entry in that file rather than code on two platforms. Swift's lazy
    /// `static let` reads it once, on first use, never per keystroke.
    ///
    /// Every entry is checked by ``KeyAlternativesTests`` for the only thing
    /// that really matters here — that each letter of its alphabet is on a key
    /// or behind one — so a wrong row is a failing test rather than a keyboard
    /// that cannot spell its own language.
    static let catalogue: [TypingLayout] = bundled() ?? [english]

    /// The layout every keyboard starts with, and the one that cannot be turned
    /// off: a keyboard with no layouts types nothing.
    static let fallback = catalogue.first { $0.id == english.id } ?? english

    /// Only if the bundled file cannot be read: a keyboard with one layout
    /// beats a keyboard that cannot type. Tests pin the file's contents.
    private static let english = TypingLayout(
        id: "en", shortName: "EN", displayName: "English", flag: "🇺🇸",
        checkerLanguage: "en_US", rows: ["qwertyuiop", "asdfghjkl", "zxcvbnm"],
        alphabet: "abcdefghijklmnopqrstuvwxyz"
    )

    /// The copy in the app's or keyboard's bundle (or the test bundle's).
    /// XcodeGen may flatten `layouts/` into the bundle root, so both names.
    static func bundled() -> [TypingLayout]? {
        for bundle in [Bundle.main, Bundle(for: TypingLayoutBundleToken.self)] {
            for name in ["layouts", "layouts/layouts"] {
                guard let url = bundle.url(forResource: name, withExtension: "json"),
                      let data = try? Data(contentsOf: url),
                      let layouts = try? parse(data),
                      layouts.contains(where: { $0.id == english.id })
                else { continue }
                return layouts
            }
        }
        return nil
    }

    /// `layouts.json` to layouts. Fields only Android reads (`accents`; iOS
    /// keeps one general table in ``KeyAlternatives``) are ignored.
    static func parse(_ data: Data) throws -> [TypingLayout] {
        struct File: Decodable {
            struct Entry: Decodable {
                let id, shortName, displayName, flag, checkerLanguage, alphabet: String
                let rows: [String]
            }
            let layouts: [Entry]
        }
        return try JSONDecoder().decode(File.self, from: data).layouts.map {
            TypingLayout(
                id: $0.id, shortName: $0.shortName, displayName: $0.displayName, flag: $0.flag,
                checkerLanguage: $0.checkerLanguage, rows: $0.rows, alphabet: $0.alphabet
            )
        }
    }

    static func layout(id: String) -> TypingLayout? {
        catalogue.first { $0.id == id }
    }

    /// What a fresh install starts with: the layouts for the languages the
    /// phone is already set up in, and English if none of them are known.
    ///
    /// The first version of this defaulted to the whole catalogue, which
    /// handed somebody who only types English a language key, a labelled
    /// spacebar and four languages they never asked for. Somebody whose phone
    /// is set to Russian and English, meanwhile, should not have to go and
    /// find the setting to get what iOS would have given them.
    static func forPreferredLanguages(
        _ preferred: [String] = Locale.preferredLanguages
    ) -> [TypingLayout] {
        let subtags = preferred.map { $0.split(separator: "-").first.map(String.init) ?? $0 }
        let matched = catalogue.filter { subtags.contains($0.id) }
        return matched.isEmpty ? [fallback] : matched
    }

    /// The layout after `current` in `enabled`, wrapping.
    ///
    /// `nil` when there is nowhere to go, which is also the answer to "should
    /// the spacebar say anything" and "is the gesture available" — one question
    /// asked once rather than three flags kept in agreement.
    static func next(
        after current: TypingLayout,
        in enabled: [TypingLayout],
        forward: Bool = true
    ) -> TypingLayout? {
        guard enabled.count > 1, let index = enabled.firstIndex(of: current) else { return nil }
        let step = forward ? 1 : enabled.count - 1
        return enabled[(index + step) % enabled.count]
    }
}

enum KeyboardPreferences {
    static let autoInsertKey = "autoInsertTranscripts"
    static let copyShortcutTranscriptsKey = "copyShortcutTranscripts"
    static let keyboardHeightKey = "keyboardHeight"
    static let typingSuggestionsKey = "typingSuggestionsEnabled"
    static let autocorrectKey = "autocorrectEnabled"
    static let nextWordPredictionKey = "nextWordPredictionEnabled"
    static let learnAsITypeKey = "learnAsITypeEnabled"
    static let suggestSwearWordsKey = "suggestSwearWords"
    static let quickAccentsKey = "quickAccentsEnabled"
    static let smartPunctuationKey = "smartPunctuationEnabled"
    static let autoCapitalizationKey = "autoCapitalizationEnabled"
    static let emojiSuggestionsKey = "emojiSuggestionsEnabled"
    static let emojiSkinToneKey = "emojiSkinTone"
    /// Emoji tapped on the suggestion strip, newest first. See ``suggestedEmojiRecents``.
    static let suggestedEmojiRecentsKey = "suggestedEmojiRecents"
    /// Custom tactile feedback for committed typing. Input clicks are governed
    /// by iOS's Keyboard Clicks setting and deliberately do not share this
    /// preference.
    static let typingHapticsKey = "typingHapticsEnabled"
    /// The default-on switch this preference replaced. Kept only so the
    /// migration below has a name to clear; nothing reads its value.
    static let legacyKeyboardHapticsKey = "keyboardHapticsEnabled"
    /// Marks the release that stopped treating the old, default-on keyboard
    /// haptic setting as a user's affirmative choice. We cannot distinguish an
    /// inherited default from an explicit toggle, so the one-time migration
    /// picks the quieter default and leaves the new control opt-in.
    static let typingHapticsMigrationKey = "typingHapticsMigrationV1"
    /// The first emoji panel's recently used emoji, up to thirty glyphs. The page
    /// that came after it shows `suggestedEmojiRecents` instead.
    /// Kept only so ``removeRetiredEmojiRecents()`` has a name to clear.
    static let retiredEmojiRecentsKey = "recentEmoji"
    static let swipeTypingKey = "swipeTypingEnabled"
    static let autocorrectStrengthKey = "autocorrectStrength"
    static let numberRowKey = "numberRowEnabled"
    static let oneHandedKeyboardKey = "oneHandedKeyboard"
    static let clipboardHistoryKey = "clipboardHistoryEnabled"
    static let clipboardRetentionKey = "clipboardRetention"
    /// Debug-only touch and frame instrumentation. Kept off unless a developer
    /// explicitly arms it in the keyboard lab.
    static let touchTraceKey = "touchTraceEnabled"
    /// Holding or sliding the spacebar to move the cursor.
    static let spacebarCursorKey = "spacebarCursorEnabled"
    /// Shift over a selection cycles its case (``CaseCycle``).
    static let shiftChangesSelectionCaseKey = "shiftChangesSelectionCase"
    /// The compact dictation row: More, Start, and the dashboard behind More.
    /// On by default. The lab switch is an off-ramp, not the way it ships; the
    /// key keeps its lab name so a switch someone already flipped still counts.
    static let compactControlsKey = "lab.usesCompactControls"
    /// The layout currently under the fingers.
    static let typingLayoutKey = "typingLayout"
    /// Every layout the user has turned on, in the order the space bar and the
    /// globe walk through them.
    static let enabledTypingLayoutsKey = "enabledTypingLayouts"
    static let quickDictationKey = "quickDictationEnabled"
    static let quickDictationDurationKey = "quickDictationDuration"
    static let maximumRecordingLengthKey = "maximumRecordingLength"
    /// A stop from the Live Activity is a pause, not a preference change: the
    /// user is silencing this window, not saying they never want Quick
    /// Dictation again. Reopening vocaphone clears it. Kept in the App Group so
    /// the Live Activity's intent, which runs in its own process, can set it.
    static let quickDictationPausedKey = "quickDictationPausedUntilRelaunch"
    /// Whether Home still owes this install the one-time offer to turn Quick
    /// Dictation back on. See ``QuickDictationRecoveryOffer``.
    static let quickDictationRecoveryOfferKey = "quickDictationRecoveryOfferPending"
    /// Marks the release that stopped letting the Live Activity write the
    /// durable preference, so the offer above is raised exactly once per
    /// install rather than every launch.
    static let quickDictationRecoveryMigrationKey = "quickDictationRecoveryMigrationV1"
    static let writingStyleKey = "writingStyle"
    static let numbersAsDigitsKey = "numbersAsDigitsEnabled"
    static let smallNumbersAsWordsKey = "smallNumbersAsWordsEnabled"
    static let spokenEmojiKey = "spokenEmojiEnabled"
    static let repairSpeechKey = "speechRepairEnabled"
    static let pauseStopRepairKey = "dictationPauseStopRepair"
    static let hinglishKey = "dictationHinglish"
    static let spokenPunctuationKey = "spokenPunctuationEnabled"
    static let spokenListsKey = "spokenListsEnabled"
    static let fixGrammarKey = "fixGrammarEnabled"
    static let typingGrammarKey = "typingGrammarEnabled"
    static let grammarSureOnlyKey = "grammarSureOnly"
    static let grammarModelReadyKey = "grammarModelReady"
    static let grammarModelRequestedKey = "grammarModelRequested"
    static let writingClarityKey = "writingClarity"
    static let writingEngagementKey = "writingEngagement"
    static let writingDeliveryKey = "writingDelivery"
    static let writingSerialCommaKey = "writingSerialComma"
    static let writingToneKey = "writingTone"
    static let typoAutoFixKey = "typoAutoFix"
    static let liveWordsKey = "liveWordsEnabled"
    static let transcriptionLanguageKey = "transcriptionLanguage"
    static let translateToKey = "translateTo"
    static let chineseScriptKey = "chineseScript"
    static let serbianLatinKey = "serbianLatin"
    static let microphonePreferenceKey = "microphonePreference"
    static let recordingSoundsKey = "recordingSoundsEnabled"
    static let stopAfterPauseKey = "stopAfterPause"
    static let containingAppForegroundKey = "containingAppForeground"
    static let containingAppForegroundHeartbeatKey = "containingAppForegroundHeartbeat"
    static let setupCompletedKey = "setupCompleted"
    /// The exact first-run page to restore if iOS terminates the app while the
    /// user is in Settings. Setup is mandatory, so a relaunch must continue the
    /// task instead of replaying Welcome or falling through to Home.
    static let onboardingStageKey = "onboardingStage"
    static let onboardingMotionIntroSeenKey = "onboardingMotionIntroSeen"
    /// Set before onboarding opens iOS Settings for the keyboard. Unlike view
    /// state, this survives iOS reclaiming the app while Settings is in front,
    /// so the first return can reveal the confirmation action immediately.
    static let keyboardSettingsRoundTripKey = "keyboardSettingsRoundTripStarted"
    /// When the keyboard last reported that it ran without Full Access.
    ///
    /// Written by the containing app on the keyboard's Darwin signal, because
    /// the keyboard itself cannot write anything in that state. Kept durable so
    /// that iOS reclaiming the app mid-setup does not turn a diagnosed problem
    /// back into an unexplained wait.
    static let keyboardLackedFullAccessKey = "keyboardLackedFullAccessAt"
    /// The last ended session a keyboard has already told the user about.
    /// See ``acknowledgedEndedSessionID``.
    static let acknowledgedEndedSessionKey = "keyboardAcknowledgedEndedSession"
    static let firstDictationKey = "hasCompletedFirstDictation"
    /// Separate from the first transcript milestone: this proves the user has
    /// seen a transcript make the complete trip through the keyboard and into a
    /// field hosted by vocaphone.
    static let keyboardPracticeKey = "hasCompletedKeyboardPractice"
    /// Lets an upgrade distinguish an existing first transcript from a new user
    /// completing a diagnostic microphone test after this key was introduced.
    static let keyboardPracticeMigrationKey = "hasMigratedKeyboardPractice"
    static let modelLanguagesKey = "gatewayModelLanguages"
    static let modelDetectsLanguageKey = "gatewayModelDetectsLanguage"
    static let recentLanguagesKey = "recentTranscriptionLanguages"

    nonisolated(unsafe) static let defaults = UserDefaults(
        suiteName: AppConfiguration.appGroupIdentifier
    )

    /// A dictation from Shortcuts, Siri, the Action button or a hardware-key
    /// combination is copied to this device's clipboard when it is ready, so
    /// ⌘V or Paste puts it in any app. Local only: never Universal Clipboard.
    static var copyShortcutTranscripts: Bool {
        get {
            guard let defaults else { return true }
            guard defaults.object(forKey: copyShortcutTranscriptsKey) != nil else { return true }
            return defaults.bool(forKey: copyShortcutTranscriptsKey)
        }
        set {
            defaults?.set(newValue, forKey: copyShortcutTranscriptsKey)
        }
    }

    static var autoInsertTranscripts: Bool {
        get {
            guard let defaults else { return true }
            guard defaults.object(forKey: autoInsertKey) != nil else { return true }
            return defaults.bool(forKey: autoInsertKey)
        }
        set {
            defaults?.set(newValue, forKey: autoInsertKey)
        }
    }

    /// The durable switch. Only the Settings toggle writes it, so a stop from
    /// the Dynamic Island can never leave a user wondering why Quick Dictation
    /// stayed off for days.
    static var quickDictationEnabled: Bool {
        get {
            guard let defaults else { return true }
            guard defaults.object(forKey: quickDictationKey) != nil else { return true }
            return defaults.bool(forKey: quickDictationKey)
        }
        set {
            defaults?.set(newValue, forKey: quickDictationKey)
        }
    }

    /// Ten minutes for every existing install: the preference is new, and that
    /// is the window those users already have.
    static var quickDictationDuration: QuickDictationDuration {
        get {
            guard let rawValue = defaults?.string(forKey: quickDictationDurationKey),
                  let duration = QuickDictationDuration(rawValue: rawValue)
            else { return .tenMinutes }
            return duration
        }
        set {
            defaults?.set(newValue.rawValue, forKey: quickDictationDurationKey)
        }
    }

    /// How long one dictation may record. Read by the app as each recording
    /// starts; the keyboard never needs it.
    static var maximumRecordingLength: MaximumRecordingLength {
        get {
            defaults?.string(forKey: maximumRecordingLengthKey)
                .flatMap(MaximumRecordingLength.init(rawValue:)) ?? .default
        }
        set {
            defaults?.set(newValue.rawValue, forKey: maximumRecordingLengthKey)
        }
    }

    /// Set by the Live Activity's stop button, cleared the next time vocaphone
    /// comes to the foreground. See ``quickDictationPausedKey``.
    static var quickDictationPausedUntilRelaunch: Bool {
        get { defaults?.bool(forKey: quickDictationPausedKey) ?? false }
        set { defaults?.set(newValue, forKey: quickDictationPausedKey) }
    }

    /// Whether the app may arm standby right now — the durable switch and the
    /// temporary pause together. Every arming path asks this, not the switch.
    static var quickDictationArmable: Bool {
        quickDictationEnabled && !quickDictationPausedUntilRelaunch
    }

    static var quickDictationRecoveryOfferPending: Bool {
        get { defaults?.bool(forKey: quickDictationRecoveryOfferKey) ?? false }
        set { defaults?.set(newValue, forKey: quickDictationRecoveryOfferKey) }
    }

    /// Queues the recovery offer for installs that arrive at this release with
    /// Quick Dictation already off, which older builds could do to somebody who
    /// only meant to release the microphone once.
    ///
    /// The stored value is deliberately left alone. It cannot be told apart
    /// from a deliberate Settings choice, and turning a microphone back on for
    /// a person who chose to turn it off is not a fix. Running this repeatedly
    /// is safe, and a user who is already on is never asked anything.
    static func markQuickDictationRecoveryOfferIfNeeded() {
        guard let defaults,
              defaults.object(forKey: quickDictationRecoveryMigrationKey) == nil
        else { return }
        defaults.set(true, forKey: quickDictationRecoveryMigrationKey)
        guard !quickDictationEnabled else { return }
        quickDictationRecoveryOfferPending = true
    }

    /// Defaults to ``KeyboardHeightPreference/standard`` when absent, which is
    /// every existing install: the preference is new, and the geometry it names
    /// is the geometry those keyboards already draw.
    static var keyboardHeight: KeyboardHeightPreference {
        get {
            guard let rawValue = defaults?.string(forKey: keyboardHeightKey),
                  let preference = KeyboardHeightPreference(rawValue: rawValue)
            else { return .standard }
            return preference
        }
        set {
            defaults?.set(newValue.rawValue, forKey: keyboardHeightKey)
        }
    }

    /// Every typing-intelligence switch, each defaulting explicitly so that a
    /// keyboard running **without Full Access** — which cannot read the App
    /// Group at all — behaves the same as one that has never been configured.
    /// The values themselves live in `KeyboardDefaults`.
    static var typingSuggestionsEnabled: Bool {
        get { boolean(typingSuggestionsKey, default: KeyboardDefaults.typingSuggestions) }
        set { defaults?.set(newValue, forKey: typingSuggestionsKey) }
    }

    /// Meaningless on its own — the strip is where a correction is shown before
    /// it is applied, so autocorrect without suggestions would replace words
    /// with no warning at all. Callers read ``autocorrectIsActive``.
    static var autocorrectEnabled: Bool {
        get { boolean(autocorrectKey, default: KeyboardDefaults.autocorrect) }
        set { defaults?.set(newValue, forKey: autocorrectKey) }
    }

    static var autocorrectIsActive: Bool { typingSuggestionsEnabled && autocorrectEnabled }

    /// Read with the rest of a keystroke's context, so a change in Settings
    /// reaches the next word without the keyboard being reloaded.
    static var autocorrectStrength: AutocorrectStrength {
        get {
            defaults?.string(forKey: autocorrectStrengthKey)
                .flatMap(AutocorrectStrength.init(rawValue:)) ?? KeyboardDefaults.autocorrectStrength
        }
        set { defaults?.set(newValue.rawValue, forKey: autocorrectStrengthKey) }
    }

    static var nextWordPredictionEnabled: Bool {
        get { boolean(nextWordPredictionKey, default: KeyboardDefaults.nextWordPrediction) }
        set { defaults?.set(newValue, forKey: nextWordPredictionKey) }
    }

    static var learnAsITypeEnabled: Bool {
        get { boolean(learnAsITypeKey, default: KeyboardDefaults.learnAsIType) }
        set { defaults?.set(newValue, forKey: learnAsITypeKey) }
    }

    /// Whether swear words may be suggested (`OffensiveWords`).
    static var suggestSwearWords: Bool {
        get { boolean(suggestSwearWordsKey, default: KeyboardDefaults.suggestSwearWords) }
        set { defaults?.set(newValue, forKey: suggestSwearWordsKey) }
    }

    /// Whether a held letter opens on its main accent (`KeyAlternativesView`).
    static var quickAccentsEnabled: Bool {
        get { boolean(quickAccentsKey, default: KeyboardDefaults.quickAccents) }
        set { defaults?.set(newValue, forKey: quickAccentsKey) }
    }

    /// Curly quotes, em dashes and ellipses. On by default, but the *field*
    /// outranks it: a code editor turns smart quotes off precisely so that a
    /// keyboard does not curl them.
    static var smartPunctuationEnabled: Bool {
        get { boolean(smartPunctuationKey, default: KeyboardDefaults.smartPunctuation) }
        set { defaults?.set(newValue, forKey: smartPunctuationKey) }
    }

    /// Shift turning itself on at the start of a sentence. A field that asks
    /// for no capitals, or for all of them, is obeyed either way.
    static var autoCapitalizationEnabled: Bool {
        get { boolean(autoCapitalizationKey, default: KeyboardDefaults.autoCapitalization) }
        set { defaults?.set(newValue, forKey: autoCapitalizationKey) }
    }

    /// An emoji offered beside the word candidates while typing — "lol" offers
    /// 😂. On by default: it adds a chip the user may ignore and never changes
    /// text on its own, which is the bar for a suggestion being on.
    static var emojiSuggestionsEnabled: Bool {
        get { boolean(emojiSuggestionsKey, default: KeyboardDefaults.emojiSuggestions) }
        set { defaults?.set(newValue, forKey: emojiSuggestionsKey) }
    }

    static var emojiSkinTone: EmojiSkinTone {
        get {
            defaults?.string(forKey: emojiSkinToneKey)
                .flatMap(EmojiSkinTone.init(rawValue:)) ?? KeyboardDefaults.emojiSkinTone
        }
        set { defaults?.set(newValue.rawValue, forKey: emojiSkinToneKey) }
    }

    /// The last few emoji tapped on the strip, so the one someone prefers for
    /// a word leads next time. Only the emoji, never the word or the app.
    /// Written only with Learn as I type on; "Reset learned words" clears it.
    static var suggestedEmojiRecents: [String] {
        get { defaults?.stringArray(forKey: suggestedEmojiRecentsKey) ?? [] }
        set { defaults?.set(Array(newValue.prefix(30)), forKey: suggestedEmojiRecentsKey) }
    }

    static func clearSuggestedEmojiRecents() {
        defaults?.removeObject(forKey: suggestedEmojiRecentsKey)
    }

    /// Per-key haptics, off by default like the system keyboard's own Haptic
    /// switch — see ``KeyboardDefaults/typingHaptics``. They also need Full
    /// Access; without it the standard input click is what iOS Keyboard Clicks
    /// gives.
    static var typingHapticsEnabled: Bool {
        get { boolean(typingHapticsKey, default: KeyboardDefaults.typingHaptics) }
        set { defaults?.set(newValue, forKey: typingHapticsKey) }
    }

    /// Existing releases stored a default-on `keyboardHapticsEnabled` value,
    /// but that key did not tell us whether a person had ever chosen it. A buzz
    /// on every character is disruptive enough that preserving the old default
    /// would be worse than asking an interested person to opt in again, so the
    /// stale value is discarded rather than carried over — `typingHapticsKey`
    /// has its own default, and writing it explicitly would say nothing the
    /// getter does not. Calling this repeatedly is safe.
    static func migrateTypingHapticsIfNeeded() {
        guard let defaults,
              defaults.object(forKey: typingHapticsMigrationKey) == nil
        else { return }
        defaults.removeObject(forKey: legacyKeyboardHapticsKey)
        defaults.set(true, forKey: typingHapticsMigrationKey)
    }

    /// Nothing reads the first emoji panel's recents any more, or offers a way
    /// to clear them. What someone picked stays theirs only
    /// while a feature uses it. Calling this repeatedly is safe.
    static func removeRetiredEmojiRecents() {
        defaults?.removeObject(forKey: retiredEmojiRecentsKey)
    }

    /// On by default. Tapping still types exactly as before — a swipe only
    /// starts when a finger travels across keys — so someone who never swipes
    /// loses nothing, and someone who does finds it already there.
    static var swipeTypingEnabled: Bool {
        get { boolean(swipeTypingKey, default: KeyboardDefaults.swipeTyping) }
        set { defaults?.set(newValue, forKey: swipeTypingKey) }
    }

    /// Digits above the letters on the letters plane. Off by default, as on
    /// Apple's keyboard, which has none; on, the keyboard is one row taller.
    static var numberRowEnabled: Bool {
        get { boolean(numberRowKey, default: KeyboardDefaults.numberRow) }
        set { defaults?.set(newValue, forKey: numberRowKey) }
    }

    /// Which thumb the keys lean toward on an iPhone held upright.
    static var oneHandedKeyboard: OneHandedKeyboard {
        get {
            defaults?.string(forKey: oneHandedKeyboardKey).flatMap(OneHandedKeyboard.init(rawValue:))
                ?? KeyboardDefaults.oneHandedKeyboard
        }
        set { defaults?.set(newValue.rawValue, forKey: oneHandedKeyboardKey) }
    }

    /// Whether the keyboard keeps recent text clips. Needs Full Access, as
    /// any clipboard does; see ``ClipboardHistoryStore``.
    static var clipboardHistoryEnabled: Bool {
        get { boolean(clipboardHistoryKey, default: KeyboardDefaults.clipboardHistory) }
        set { defaults?.set(newValue, forKey: clipboardHistoryKey) }
    }

    static var clipboardRetention: ClipboardRetention {
        get {
            defaults?.string(forKey: clipboardRetentionKey).flatMap(ClipboardRetention.init(rawValue:))
                ?? KeyboardDefaults.clipboardRetention
        }
        set { defaults?.set(newValue.rawValue, forKey: clipboardRetentionKey) }
    }

    static var touchTraceEnabled: Bool {
        get { boolean(touchTraceKey, default: false) }
        set { defaults?.set(newValue, forKey: touchTraceKey) }
    }

    /// The spacebar's cursor trackpad. On by default: it is what the system
    /// keyboard does, and somebody who has never heard of it loses nothing by
    /// having it — the gesture that reaches it is one nobody performs by
    /// accident.
    static var spacebarCursorEnabled: Bool {
        get { boolean(spacebarCursorKey, default: KeyboardDefaults.spacebarCursor) }
        set { defaults?.set(newValue, forKey: spacebarCursorKey) }
    }

    /// Shift over selected text changes its case. Off by default; see
    /// ``KeyboardDefaults/shiftChangesSelectionCase``.
    static var shiftChangesSelectionCase: Bool {
        get { boolean(shiftChangesSelectionCaseKey, default: KeyboardDefaults.shiftChangesSelectionCase) }
        set { defaults?.set(newValue, forKey: shiftChangesSelectionCaseKey) }
    }

    /// Read by the keyboard itself, not only by the lab.
    ///
    /// This is the bug the flag was born with: the lab set it straight onto its
    /// own preview object, so the switch changed the picture on the settings
    /// screen and nothing else. Tapping into a real field brought up the
    /// extension, which had never heard of it, and drew the old row — which
    /// looks exactly like a switch that does not work.
    static var compactControlsEnabled: Bool {
        get { boolean(compactControlsKey, default: true) }
        set { defaults?.set(newValue, forKey: compactControlsKey) }
    }

    /// The layouts the user has turned on, in the order the key and the swipe
    /// walk through them. Never empty.
    ///
    /// Stored as ids rather than as indices into the catalogue, so reordering
    /// or retiring a layout cannot silently point an existing install at a
    /// different language than the one it chose.
    static var enabledTypingLayouts: [TypingLayout] {
        get {
            let stored = defaults?.stringArray(forKey: enabledTypingLayoutsKey) ?? []
            let resolved = stored.compactMap(TypingLayout.layout(id:))
            return resolved.isEmpty ? TypingLayout.forPreferredLanguages() : resolved
        }
        set {
            let unique = newValue.reduce(into: [TypingLayout]()) { list, layout in
                if !list.contains(layout) { list.append(layout) }
            }
            let resolved = unique.isEmpty ? [TypingLayout.fallback] : unique
            defaults?.set(resolved.map(\.id), forKey: enabledTypingLayoutsKey)
            // A layout that has just been turned off cannot stay the current
            // one, or the keyboard comes up on a language the settings say is
            // not there.
            if !resolved.contains(typingLayout) { typingLayout = resolved[0] }
        }
    }

    /// The layout the keyboard shows, clamped to what is actually enabled.
    static var typingLayout: TypingLayout {
        get {
            let enabled = enabledTypingLayouts
            let stored = defaults?.string(forKey: typingLayoutKey)
            guard let resolved = stored.flatMap(TypingLayout.layout(id:)),
                  enabled.contains(resolved)
            else { return enabled.first ?? .fallback }
            return resolved
        }
        set { defaults?.set(newValue.id, forKey: typingLayoutKey) }
    }

    /// An absent key means "never set", which is the default — not `false`,
    /// which is what `UserDefaults.bool(forKey:)` would say.
    private static func boolean(_ key: String, default fallback: Bool) -> Bool {
        guard let defaults, defaults.object(forKey: key) != nil else { return fallback }
        return defaults.bool(forKey: key)
    }

    static var recordingSoundsEnabled: Bool {
        get { defaults?.bool(forKey: recordingSoundsKey) ?? false }
        set { defaults?.set(newValue, forKey: recordingSoundsKey) }
    }

    /// Whether a dictation finishes by itself after a pause in speech. Off by
    /// default: people pause to think, and a recording that stops under them
    /// is worse than one they stop themselves. See ``PauseDetector``.
    static var stopAfterPause: Bool {
        get { defaults?.bool(forKey: stopAfterPauseKey) ?? false }
        set { defaults?.set(newValue, forKey: stopAfterPauseKey) }
    }

    /// Whether dictated number words are written as digits — "six pm" as
    /// "6 pm". On by default: typed text writes numbers as digits, and a lone
    /// "one", ordinals and spoken times are already left alone.
    /// Whether the keyboard shows the words heard so far while recording on
    /// this iPhone.
    ///
    /// Off by default: it is a preview the finished text can differ from, and
    /// it puts words in the App Group before the dictation is over.
    static var liveWords: Bool {
        get { boolean(liveWordsKey, default: KeyboardDefaults.liveWords) }
        set { defaults?.set(newValue, forKey: liveWordsKey) }
    }

    static var numbersAsDigits: Bool {
        get { boolean(numbersAsDigitsKey, default: KeyboardDefaults.numbersAsDigits) }
        set { defaults?.set(newValue, forKey: numbersAsDigitsKey) }
    }

    static var smallNumbersAsWords: Bool {
        get { boolean(smallNumbersAsWordsKey, default: KeyboardDefaults.smallNumbersAsWords) }
        set { defaults?.set(newValue, forKey: smallNumbersAsWordsKey) }
    }

    /// Whether "crying emoji" becomes 😭.
    ///
    /// On by default. It only fires on a whole emoji name followed by the word
    /// "emoji", and "emoji" on its own is left alone, so talking *about* emoji
    /// is still typed as said.
    static var spokenEmoji: Bool {
        get { boolean(spokenEmojiKey, default: KeyboardDefaults.spokenEmoji) }
        set { defaults?.set(newValue, forKey: spokenEmojiKey) }
    }

    /// Whether hesitation sounds, false starts, and missing sentence
    /// punctuation are repaired before the writing style is applied.
    ///
    /// On by default. One of three settings in this file that change the words
    /// in a transcript rather than its formatting. It earns that because the
    /// words it removes are not words: "um" is a sound someone makes while
    /// deciding what to say, and nobody dictating meant to type it.
    static var repairSpeech: Bool {
        get { boolean(repairSpeechKey, default: KeyboardDefaults.repairSpeech) }
        set { defaults?.set(newValue, forKey: repairSpeechKey) }
    }

    /// Whether Clean up speech joins an English sentence the engine split at
    /// a thinking pause (``FalseStopRepair``). Hidden: no row in Settings, on
    /// unless `dictationPauseStopRepair` is false in the App Group defaults.
    /// A kill switch for the release that introduces it.
    static var pauseStopRepair: Bool {
        get { boolean(pauseStopRepairKey, default: KeyboardDefaults.pauseStopRepair) }
        set { defaults?.set(newValue, forKey: pauseStopRepairKey) }
    }

    static var spokenPunctuation: Bool {
        get { boolean(spokenPunctuationKey, default: KeyboardDefaults.spokenPunctuation) }
        set { defaults?.set(newValue, forKey: spokenPunctuationKey) }
    }

    /// "Format spoken lists and commands". The keyboard's gateway route reads
    /// it too: the stage is rules only.
    static var spokenLists: Bool {
        get { boolean(spokenListsKey, default: KeyboardDefaults.spokenLists) }
        set { defaults?.set(newValue, forKey: spokenListsKey) }
    }

    /// "Fix grammar (English)". Only the containing app reads it: the keyboard
    /// never runs the grammar model.
    static var fixGrammar: Bool {
        get { boolean(fixGrammarKey, default: KeyboardDefaults.fixGrammar) }
        set { defaults?.set(newValue, forKey: fixGrammarKey) }
    }

    /// "Only sure fixes": the grammar model offers and applies only the edits
    /// it is surest of. Off means "Balanced". Only the app reads it.
    static var grammarSureOnly: Bool {
        get { boolean(grammarSureOnlyKey, default: KeyboardDefaults.grammarSureOnly) }
        set { defaults?.set(newValue, forKey: grammarSureOnlyKey) }
    }

    /// Whether the app has a verified grammar model, so the keyboard knows
    /// it is worth asking. Written by the app; read by the keyboard.
    static var grammarModelReady: Bool {
        get { boolean(grammarModelReadyKey, default: false) }
        set { defaults?.set(newValue, forKey: grammarModelReadyKey) }
    }

    /// Whether the person agreed to download the grammar model, from Fix
    /// grammar or Writing check's download offer; nil when no build has
    /// written it yet. App launch fetches a missing model (a moved pin, a
    /// failed attempt) only while this or `fixGrammar` is on; "Check while
    /// typing" alone never does. See `GrammarModelConsent`. Only the app
    /// reads it.
    static var grammarModelRequested: Bool? {
        get {
            guard let defaults, defaults.object(forKey: grammarModelRequestedKey) != nil else { return nil }
            return defaults.bool(forKey: grammarModelRequestedKey)
        }
        set {
            if let newValue {
                defaults?.set(newValue, forKey: grammarModelRequestedKey)
            } else {
                defaults?.removeObject(forKey: grammarModelRequestedKey)
            }
        }
    }

    /// Writing check's blue group: wordy phrases, passive voice, long sentences.
    static var writingClarity: Bool {
        get { boolean(writingClarityKey, default: KeyboardDefaults.writingClarity) }
        set { defaults?.set(newValue, forKey: writingClarityKey) }
    }

    /// Writing check's green group: weak intensifiers, a word used too often.
    static var writingEngagement: Bool {
        get { boolean(writingEngagementKey, default: KeyboardDefaults.writingEngagement) }
        set { defaults?.set(newValue, forKey: writingEngagementKey) }
    }

    /// Writing check's purple group: hedging.
    static var writingDelivery: Bool {
        get { boolean(writingDeliveryKey, default: KeyboardDefaults.writingDelivery) }
        set { defaults?.set(newValue, forKey: writingDeliveryKey) }
    }

    static var writingSerialComma: Bool {
        get { boolean(writingSerialCommaKey, default: KeyboardDefaults.writingSerialComma) }
        set { defaults?.set(newValue, forKey: writingSerialCommaKey) }
    }

    /// The rules the user turned on that are off by default (`WritingCheck.Options.optIn`).
    static var writingOptIn: Set<String> {
        writingSerialComma ? ["serial_comma"] : []
    }

    /// Whether Writing check says how the text sounds.
    static var writingTone: Bool {
        get { boolean(writingToneKey, default: KeyboardDefaults.writingTone) }
        set { defaults?.set(newValue, forKey: writingToneKey) }
    }

    /// "Fix obvious typos as I type": the one change Writing check makes
    /// without a tap, with Undo in the strip.
    static var typoAutoFix: Bool {
        get { boolean(typoAutoFixKey, default: KeyboardDefaults.typoAutoFix) }
        set { defaults?.set(newValue, forKey: typoAutoFixKey) }
    }

    /// "Check while typing" (Writing check) for typed text. The keyboard reads it to
    /// decide whether to ask; the app reads it again before it answers, so
    /// turning it off in Settings stops the checks even from a keyboard that
    /// has not been reopened since.
    static var typingGrammar: Bool {
        get { boolean(typingGrammarKey, default: KeyboardDefaults.typingGrammar) }
        set { defaults?.set(newValue, forKey: typingGrammarKey) }
    }

    static let surfaceAnimationResponseKey = "surfaceAnimationResponse2"
    static let surfaceAnimationDampingKey = "surfaceAnimationDamping2"

    /// The spring the dictation surface changes phase with.
    ///
    /// Stored rather than hardcoded so the keyboard lab can tune it against a
    /// thumb: the lab writes here, the extension reads here, and the value
    /// survives leaving the screen. Nothing in a shipping build writes these —
    /// the lab is the only writer and it is debug-only — so the defaults below
    /// are what every user gets.
    static var surfaceAnimationResponse: Double {
        get {
            let stored = defaults?.double(forKey: surfaceAnimationResponseKey) ?? 0
            return stored > 0 ? stored : 0.15
        }
        set { defaults?.set(newValue, forKey: surfaceAnimationResponseKey) }
    }

    static var surfaceAnimationDamping: Double {
        get {
            let stored = defaults?.double(forKey: surfaceAnimationDampingKey) ?? 0
            return stored > 0 ? stored : 1.0
        }
        set { defaults?.set(newValue, forKey: surfaceAnimationDampingKey) }
    }

    static let lastShownWritingStyleKey = "lastShownWritingStyle"

    /// The style the dictation surface was showing when it last appeared.
    ///
    /// The one signal that iOS's cached picture of the keyboard is out of date:
    /// the style changed while the keyboard was up, so the snapshot taken
    /// before that change still carries the previous icon.
    static var lastShownWritingStyle: WritingStyle? {
        get {
            guard let raw = defaults?.string(forKey: lastShownWritingStyleKey) else { return nil }
            return WritingStyle(rawValue: raw)
        }
        set { defaults?.set(newValue?.rawValue, forKey: lastShownWritingStyleKey) }
    }

    static let keyPreviewAnimatesKey = "keyPreviewAnimates"

    /// Whether the magnified key above a press grows into place, or is simply
    /// there.
    ///
    /// The balloon scales up over about a tenth of a second and back down on
    /// release. That is the animation a fast typist has several of in flight at
    /// once, and it is the one thing on the press path that is not instant:
    /// the touch handler itself measures under a millisecond.
    static var keyPreviewAnimates: Bool {
        get { defaults?.object(forKey: keyPreviewAnimatesKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: keyPreviewAnimatesKey) }
    }

    static let keyReleaseFadeKey = "keyReleaseFade"

    /// Whether a character key fades back to its resting colour when the finger
    /// leaves, or snaps.
    ///
    /// A switch rather than a constant because it is a suspect: every release
    /// starts a tenth-of-a-second animation, and a fast typist has several of
    /// them in flight at once. Whether that is what makes speed feel heavy is a
    /// question for a thumb, not for an argument.
    static var keyReleaseFade: Bool {
        get { defaults?.object(forKey: keyReleaseFadeKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: keyReleaseFadeKey) }
    }

    static let typingHapticStyleKey = "typingHapticStyle"
    static let typingHapticIntensityKey = "typingHapticIntensity"

    /// How hard a key hits back.
    ///
    /// Stored because "strong enough" is a matter of hands and cases, not of
    /// argument: the same generator that reads as a crisp press through a bare
    /// phone is a rumour through a thick case.
    static var typingHapticStyle: TypingHapticStyle {
        get {
            guard let raw = defaults?.string(forKey: typingHapticStyleKey),
                  let style = TypingHapticStyle(rawValue: raw)
            else { return .rigid }
            return style
        }
        set { defaults?.set(newValue.rawValue, forKey: typingHapticStyleKey) }
    }

    /// 0 to 1, where 1 is the whole engine.
    static var typingHapticIntensity: Double {
        get {
            guard let stored = defaults?.object(forKey: typingHapticIntensityKey) as? Double,
                  stored.isFinite
            else { return 1 }
            return min(max(stored, 0), 1)
        }
        set { defaults?.set(min(max(newValue, 0), 1), forKey: typingHapticIntensityKey) }
    }

    static var writingStyle: WritingStyle {
        get {
            guard let rawValue = defaults?.string(forKey: writingStyleKey),
                  let style = WritingStyle(rawValue: rawValue)
            else { return .casual }
            return style
        }
        set {
            defaults?.set(newValue.rawValue, forKey: writingStyleKey)
        }
    }

    /// Languages picked recently, most recent first. Shared through the App Group
    /// so the keyboard's short menu and the app agree on what to surface, and
    /// capped because the point is to keep the keyboard menu to a glance.
    static let recentLanguageLimit = 3

    static var recentTranscriptionLanguages: [TranscriptionLanguage] {
        get {
            (defaults?.stringArray(forKey: recentLanguagesKey) ?? [])
                .compactMap(TranscriptionLanguage.init(rawValue:))
        }
        set {
            defaults?.set(newValue.map(\.rawValue), forKey: recentLanguagesKey)
        }
    }

    /// Records a pick. Automatic is excluded: it is always shown first anyway, so
    /// listing it again would spend one of three scarce slots on a duplicate.
    static func noteTranscriptionLanguageUse(_ language: TranscriptionLanguage) {
        guard language != .automatic else { return }
        var recents = recentTranscriptionLanguages.filter { $0 != language }
        recents.insert(language, at: 0)
        recentTranscriptionLanguages = Array(recents.prefix(recentLanguageLimit))
    }

    /// What the gateway's loaded model can be asked for, written by the app after
    /// each health check. Stored in the App Group so the keyboard's own language
    /// menu reaches the same conclusion as the containing app rather than
    /// offering choices the app has already ruled out.
    static var modelLanguages: Set<String> {
        get { Set(defaults?.stringArray(forKey: modelLanguagesKey) ?? []) }
        set { defaults?.set(Array(newValue).sorted(), forKey: modelLanguagesKey) }
    }

    static var modelDetectsLanguage: Bool {
        get { defaults?.bool(forKey: modelDetectsLanguageKey) ?? false }
        set { defaults?.set(newValue, forKey: modelDetectsLanguageKey) }
    }

    /// The language claim that governs the picker.
    ///
    /// With on-device transcription on, the gateway's last engine report is
    /// irrelevant and often wrong in both directions: it can hide languages the
    /// local model supports, or offer ones it does not.
    private static var activeLocalModel: LocalModelDescriptor? {
        guard LocalTranscriptionPreferences.enabled, !AppleSpeechRoute.isActive else { return nil }
        return LocalModelCatalog.descriptor(for: LocalTranscriptionPreferences.modelIdentifier)
    }

    static var activeModelLanguages: Set<String> {
        // Apple's own list, never the gateway's last answer.
        if AppleSpeechRoute.isActive { return AppleSpeechRoute.languages }
        return activeLocalModel?.selectableLanguageCodes ?? modelLanguages
    }

    static var activeModelDetectsLanguage: Bool {
        // Apple's Automatic is the iPhone's own languages, not detection.
        if AppleSpeechRoute.isActive { return false }
        return activeLocalModel?.detectsLanguageAutomatically ?? modelDetectsLanguage
    }

    /// What Automatic listens for on this iPhone's model, given `spoken`; see
    /// `LocalModelDescriptor.automaticLanguages`.
    static func automaticListensFor(spoken: [String]) -> [String] {
        activeLocalModel?.automaticLanguages(spoken: spoken) ?? []
    }

    /// The language to actually dictate in, after discarding a stored choice the
    /// current model cannot honour.
    static var effectiveTranscriptionLanguage: TranscriptionLanguage {
        ModelLanguageSupport.resolve(
            transcriptionLanguage,
            modelLanguages: activeModelLanguages
        )
    }

    static var transcriptionLanguage: TranscriptionLanguage {
        get {
            guard let rawValue = defaults?.string(forKey: transcriptionLanguageKey),
                  let language = TranscriptionLanguage(rawValue: rawValue)
            else { return .automatic }
            return language
        }
        set {
            defaults?.set(newValue.rawValue, forKey: transcriptionLanguageKey)
        }
    }

    /// The language dictation should come out in, or `ModelTranslationSupport.off`
    /// to keep the language that was spoken.
    ///
    /// Deliberately a second setting rather than a meaning layered onto
    /// `transcriptionLanguage`. That one says what is being spoken, which is
    /// what a decoder needs; this one says what should come back, which only
    /// two models can honour at all.
    static var translateTo: TranscriptionLanguage {
        get {
            guard let rawValue = defaults?.string(forKey: translateToKey),
                  let language = TranscriptionLanguage(rawValue: rawValue)
            else { return ModelTranslationSupport.off }
            return language
        }
        set {
            defaults?.set(newValue.rawValue, forKey: translateToKey)
        }
    }

    /// Hindi dictation written in Latin letters, as people text it
    /// (``HinglishRomanizer``). Off by default; only for Hindi.
    static var hinglish: Bool {
        get { boolean(hinglishKey, default: false) }
        set { defaults?.set(newValue, forKey: hinglishKey) }
    }

    /// Which characters Chinese dictation is written in. See ``ChineseScript``.
    static var chineseScript: ChineseScript {
        get {
            defaults?.string(forKey: chineseScriptKey).flatMap(ChineseScript.init(rawValue:))
                ?? .unchanged
        }
        set {
            defaults?.set(newValue.rawValue, forKey: chineseScriptKey)
        }
    }

    /// Whether Serbian dictation is written in Latin letters. See ``SerbianLatin``.
    static var serbianLatin: Bool {
        get { boolean(serbianLatinKey, default: false) }
        set { defaults?.set(newValue, forKey: serbianLatinKey) }
    }

    /// Languages the active model can translate into; empty when it cannot.
    ///
    /// Empty for a gateway too, and not by omission: translation lives entirely
    /// in the on-device engines and the gateway protocol has no field for it.
    static var activeModelTranslationTargets: Set<String> {
        activeLocalModel?.translationTargets ?? []
    }

    /// Whether translating needs the spoken language set to something real.
    static var activeModelTranslationNeedsSource: Bool {
        activeLocalModel?.translationNeedsExplicitSource ?? false
    }

    /// The picker's own selection, corrected for a model that cannot honour it.
    static var effectiveTranslateTo: TranscriptionLanguage {
        ModelTranslationSupport.resolve(translateTo, targets: activeModelTranslationTargets)
    }

    /// What the engines take: a language code, or empty for no translation.
    static var translationTarget: String {
        ModelTranslationSupport.target(translateTo, targets: activeModelTranslationTargets)
    }

    /// Maintained by the containing app across foreground transitions. A custom
    /// keyboard only runs inside the frontmost app, so finding vocaphone in the
    /// foreground tells the keyboard that vocaphone is its own host.
    ///
    /// Not to be trusted on its own for that, though: a crash or a jetsam kill
    /// while on screen leaves it saying "on screen" with nobody left to clear
    /// it. The keyboard asks ``containingAppIsVerifiablyForeground(now:)``.
    static var containingAppIsForeground: Bool {
        get { defaults?.bool(forKey: containingAppForegroundKey) ?? false }
        set {
            defaults?.set(newValue, forKey: containingAppForegroundKey)
            if newValue { stampContainingAppForeground() }
        }
    }

    /// How long a foreground stamp vouches for the flag. Three missed beats of
    /// the app's two-second heartbeat.
    static let containingAppForegroundHeartbeatMaximumAge: TimeInterval = 6

    /// Written by the containing app every couple of seconds while on screen.
    static func stampContainingAppForeground(at date: Date = Date()) {
        defaults?.set(date.timeIntervalSince1970, forKey: containingAppForegroundHeartbeatKey)
    }

    static var containingAppForegroundHeartbeat: Date? {
        guard let seconds = defaults?.object(forKey: containingAppForegroundHeartbeatKey) as? Double
        else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// Whether vocaphone is on screen *and* has said so recently.
    ///
    /// The keyboard stamps this answer on every dictation, and "yes" is the one
    /// answer that skips the swipe-back screen — so a flag left behind by a
    /// process that died on screen used to hide that screen from every
    /// dictation after it, until vocaphone happened to be opened again.
    static func containingAppIsVerifiablyForeground(now: Date = Date()) -> Bool {
        isVerifiablyForeground(
            flag: containingAppIsForeground,
            heartbeat: containingAppForegroundHeartbeat,
            now: now
        )
    }

    static func isVerifiablyForeground(flag: Bool, heartbeat: Date?, now: Date) -> Bool {
        guard flag, let heartbeat else { return false }
        let age = now.timeIntervalSince(heartbeat)
        return age >= -1 && age <= containingAppForegroundHeartbeatMaximumAge
    }

    /// Set only after every required setup proof and the real keyboard practice
    /// insertion have succeeded. It is no longer a dismiss/seen flag.
    static var setupCompleted: Bool {
        get { defaults?.bool(forKey: setupCompletedKey) ?? false }
        set { defaults?.set(newValue, forKey: setupCompletedKey) }
    }

    /// One transcript has made it back from the gateway, which is the only
    /// proof that recording, upload, and transcription all work together.
    static var hasCompletedFirstDictation: Bool {
        get { defaults?.bool(forKey: firstDictationKey) ?? false }
        set { defaults?.set(newValue, forKey: firstDictationKey) }
    }

    /// See ``keyboardLackedFullAccessKey``. `nil` means the keyboard has never
    /// reported running without Full Access on this install.
    static var keyboardLackedFullAccessAt: Date? {
        get { defaults?.object(forKey: keyboardLackedFullAccessKey) as? Date }
        set { defaults?.set(newValue, forKey: keyboardLackedFullAccessKey) }
    }

    /// A session whose failure or timeout a keyboard has already reported.
    ///
    /// The report is shown once, by whichever keyboard instance comes up first
    /// — often a fresh one, because iOS tears the extension down while
    /// vocaphone is in front. Kept in the App Group so the next instance, or
    /// the next field, does not say it again. Only an identifier: nothing about
    /// what was said, or where.
    static var acknowledgedEndedSessionID: UUID? {
        get { defaults?.string(forKey: acknowledgedEndedSessionKey).flatMap(UUID.init(uuidString:)) }
        set { defaults?.set(newValue?.uuidString, forKey: acknowledgedEndedSessionKey) }
    }

    /// A successful keyboard insertion into vocaphone's own practice field.
    /// This powers the stronger onboarding confirmation without changing the
    /// existing first-transcript activation milestone.
    ///
    /// The containing app cannot trust App Group `UserDefaults` alone: another
    /// process's write is often invisible until the suite is reread, and
    /// `@AppStorage` will not notice it. A marker file in the group container
    /// plus a Darwin ping is what guided setup actually waits on.
    static var hasCompletedKeyboardPractice: Bool {
        get {
            if defaults?.bool(forKey: keyboardPracticeKey) == true { return true }
            return keyboardPracticeProofExists
        }
        set {
            defaults?.set(newValue, forKey: keyboardPracticeKey)
            writeKeyboardPracticeProof(newValue)
            if newValue {
                VocaPhoneDarwinCenter.post(.keyboardPracticeCompleted)
            }
        }
    }

    /// Re-read after a Darwin ping. Forces the suite to notice another
    /// process's write, then falls back to the marker file.
    static func refreshKeyboardPracticeProof() -> Bool {
        defaults?.synchronize()
        let completed = hasCompletedKeyboardPractice
        if completed, defaults?.bool(forKey: keyboardPracticeKey) != true {
            defaults?.set(true, forKey: keyboardPracticeKey)
        }
        return completed
    }

    private static var keyboardPracticeProofURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppConfiguration.appGroupIdentifier)?
            .appendingPathComponent("hasCompletedKeyboardPractice")
    }

    private static var keyboardPracticeProofExists: Bool {
        guard let url = keyboardPracticeProofURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func writeKeyboardPracticeProof(_ completed: Bool) {
        guard let url = keyboardPracticeProofURL else { return }
        if completed {
            FileManager.default.createFile(atPath: url.path, contents: Data(), attributes: nil)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Existing users already proved a working transcript before the guided
    /// keyboard exercise existed. Preserve that experience on upgrade, but run
    /// the migration once so a later in-app diagnostic recording cannot satisfy
    /// the new keyboard-practice proof by accident.
    static func migrateKeyboardPracticeIfNeeded() {
        guard defaults?.bool(forKey: keyboardPracticeMigrationKey) != true else { return }
        defaults?.set(hasCompletedFirstDictation, forKey: keyboardPracticeKey)
        defaults?.set(true, forKey: keyboardPracticeMigrationKey)
    }

    static var microphonePreference: MicrophonePreference {
        get {
            guard let rawValue = defaults?.string(forKey: microphonePreferenceKey),
                  let preference = MicrophonePreference(rawValue: rawValue)
            else { return .default }
            return preference
        }
        set {
            defaults?.set(newValue.rawValue, forKey: microphonePreferenceKey)
        }
    }
}
