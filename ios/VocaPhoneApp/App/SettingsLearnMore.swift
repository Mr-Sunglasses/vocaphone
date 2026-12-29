import SwiftUI

// One sentence under a control, the rest one tap away.
//
// Settings footers had grown into the only place every rule, exception and
// edge case lived: Clean up speech alone carried three paragraphs, and the
// Dictation page was ten sections of them. People read the first line of a
// footer, if that. So each control now says what it does in one line, and the
// full explanation — nothing deleted, only moved — sits behind an ⓘ in its
// section header.

/// A control's title with the one line that says what it does.
struct SettingLabel: View {
    let title: String
    let detail: String?

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The full explanation behind a section's ⓘ.
struct LearnMoreTopic: Identifiable {
    struct Part {
        let heading: String
        let paragraphs: [String]
    }

    let title: String
    let parts: [Part]

    var id: String { title }
}

/// A section header with an ⓘ that opens its topic.
struct LearnMoreHeader: View {
    let title: String
    let topic: LearnMoreTopic
    @Binding var presented: LearnMoreTopic?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button {
                presented = topic
            } label: {
                Image(systemName: "info.circle")
                    .font(.body)
            }
            .buttonStyle(.borderless)
            .textCase(nil)
            .accessibilityLabel("About \(title.lowercased())")
        }
    }
}

struct LearnMoreSheet: View {
    let topic: LearnMoreTopic
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(topic.parts, id: \.heading) { part in
                    Section(part.heading) {
                        ForEach(part.paragraphs, id: \.self) { paragraph in
                            Text(paragraph)
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle(topic.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Where the technical explanation lives: how models are run and checked,
/// what Full Access does, what is kept, what the keyboard sees. Reached from
/// Privacy and from Voice model, so the screens themselves can say it in one
/// plain sentence.
struct HowItWorksView: View {
    var body: some View {
        List {
            ForEach(SettingsHelp.howItWorks.parts, id: \.heading) { part in
                Section(part.heading) {
                    ForEach(part.paragraphs, id: \.self) { paragraph in
                        Text(paragraph)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 2)
                    }
                }
            }
        }
        .navigationTitle(SettingsHelp.howItWorks.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The longer explanations, word for word where they came from a footer.
enum SettingsHelp {
    static let output = LearnMoreTopic(
        title: "How your words are written",
        parts: [
            .init(heading: "Writing style", paragraphs: [
                "Styles only change formatting. Your words, times, links and "
                    + "contractions are never altered by a style; words change only "
                    + "through Clean up speech, Fix grammar, Write numbers as digits "
                    + "and Spoken emoji.",
            ] + WritingStyle.allCases.map { "\($0.displayName): \($0.detail)" }),
            .init(heading: "Clean up speech", paragraphs: [
                "Hesitation sounds and false starts are dropped, and missing "
                    + "sentence punctuation is filled in: “so um we should we should "
                    + "ship it friday” becomes “So we should ship it Friday.”",
                "Only sounds with no meaning go — “um”, “uh”, “er”. Real words "
                    + "stay, including “like”, “you know” and “I mean”, and so do "
                    + "“mhm” and “uh-huh”, which are answers.",
                "Never applied to the Raw writing style.",
            ]),
            .init(heading: "Fix grammar (English)", paragraphs: [
                "Common grammar and spelling slips are corrected after Clean up "
                    + "speech: “he don't know” becomes “he doesn't know”, and “their "
                    + "going” becomes “they're going”.",
                "It runs on this iPhone with a 28 MB model you download once, and "
                    + "your words are never sent anywhere. Names, numbers, links, your "
                    + "custom words and words the keyboard has learned are left alone.",
                "English only, and only for dictation transcribed on this iPhone. It "
                    + "can occasionally change a sentence that was already right. Off by "
                    + "default, and never applied to the Raw writing style.",
            ]),
            .init(heading: "Write numbers as digits", paragraphs: [
                "Numbers you say are written as digits: “six pm at the office” "
                    + "becomes “6 pm at the office”, and “twenty three” becomes “23”.",
                "A lone “one” stays a word unless a unit follows it, so “no one” "
                    + "and “one of them” are left alone. Ordinals such as “first” and "
                    + "spoken times such as “seven thirty” are never rewritten.",
                "English only. Transcripts in other languages are untouched.",
            ]),
            .init(heading: "Spoken emoji", paragraphs: [
                "Say the emoji and then the word “emoji”: “crying emoji” becomes "
                    + "😭. The whole name has to match — a partial suffix is left "
                    + "alone. The same names the keyboard suggests while you type "
                    + "work here.",
                "“Emoji” on its own is left alone, so “send me the emoji” is still "
                    + "typed as you said it.",
                "The emoji names are English. They still work in a transcript in "
                    + "any other language — say the English name and the rest of "
                    + "your sentence is untouched — but only by that name. Never "
                    + "applied to the Raw writing style.",
            ]),
        ]
    )

    static func recording(quickDictation: String) -> LearnMoreTopic {
        LearnMoreTopic(
            title: "About recording",
            parts: [
                .init(heading: "Quick Dictation", paragraphs: [
                    quickDictation,
                    "With it off, the keyboard's first Dictate tap opens vocaphone to "
                        + "record, then you swipe back.",
                ]),
                .init(heading: "Microphone", paragraphs: [
                    "Bluetooth input and output routes are linked by iOS, so "
                        + "choosing a microphone can also change the playback route "
                        + "while recording.",
                ] + MicrophonePreference.allCases.map { "\($0.displayName): \($0.detail)" }),
                .init(heading: "Sounds and pauses", paragraphs: [
                    "Short, quiet tones play outside the captured audio, so they are "
                        + "not included in the transcript. Haptic feedback remains "
                        + "available.",
                    "Stop after a pause finishes a dictation by itself after three "
                        + "seconds of quiet following at least a second of speech. "
                        + "Leave it off if you pause to think while you talk.",
                ]),
                .init(heading: "Maximum recording length", paragraphs: [
                    "A recording that reaches this length finishes by itself and is "
                        + "transcribed as usual.",
                    "Your gateway has its own limit. When it is shorter, recordings "
                        + "sent to it stop there instead. A gateway that does not report "
                        + "its limit is treated as accepting 2 minutes.",
                ]),
            ]
        )
    }

    static let customWords = LearnMoreTopic(
        title: "Custom words",
        parts: [
            .init(heading: "What they do", paragraphs: [
                "Names, places and jargon a speech model is unlikely to know. One "
                    + "per line, or separated by commas.",
                "Each word is spelled your way when the transcript comes close — "
                    + "\"whisper kit\" becomes \"WhisperKit\". Whisper, Qwen3-ASR, "
                    + "Parakeet Unified and Parakeet TDT English models are also nudged "
                    + "toward them while decoding. "
                    + "They have room for only part of a long list, so put the words that "
                    + "matter most first.",
                "Other models cannot be nudged while they decode, so only close "
                    + "matches are corrected. In English that includes spellings that "
                    + "sound like your word, and two or three words heard for one, such "
                    + "as \"cooper netties\" for Kubernetes, when the model was unsure of "
                    + "them. A single ordinary word is never changed.",
            ]),
            .init(heading: "Replacements", paragraphs: [
                "For a word a model always hears as something else, add a replacement: "
                    + "what it writes, and what you want instead, such as \"get hub\" to "
                    + "GitHub. List several heard forms with commas between them.",
                "Replacements match whole words, ignoring case, in every language and "
                    + "on every route except Raw, before custom words are applied. What "
                    + "they write is also passed to Whisper, Qwen3-ASR, Parakeet Unified "
                    + "and Parakeet TDT English models like a custom word. They stay on "
                    + "this iPhone.",
            ]),
            .init(heading: "Nearby text", paragraphs: [
                "When you dictate from the vocaphone keyboard, it reads up to 1,000 "
                    + "characters either side of the cursor in the field you are typing "
                    + "in, and picks out names and code words: capitalized names that "
                    + "are not ordinary words, and words like GitHub, userId or "
                    + "max_retries. The text itself stays in the keyboard.",
                "Only those words go to the vocaphone app, for that one dictation. "
                    + "Whisper and Qwen3-ASR models listen for them, and a word you say "
                    + "whose letters match one exactly is spelled the same way. Your own "
                    + "custom words win when the two disagree, and an ordinary word is "
                    + "never changed.",
                "They pass to the app through vocaphone's own storage on this "
                    + "iPhone, and the app deletes them as it reads them. They are not "
                    + "kept after the dictation, not added to History or your custom "
                    + "words, not logged and not sent anywhere, including your gateway. "
                    + "Nothing is read in password, one-time code, card number or "
                    + "number-pad fields, or with this switch off.",
            ]),
        ]
    )

    static let writing = LearnMoreTopic(
        title: "About Writing check",
        parts: [
            .init(heading: "What it does", paragraphs: [
                "Writing check is a grammar and style checker that runs on this iPhone. "
                    + "When you pause, the keyboard reads the text around the cursor and "
                    + "puts a count at the start of the suggestion row: tap a suggestion to "
                    + "apply it, or tap the count to see each one with its reason, and "
                    + "Accept, Ignore or Add to dictionary.",
                "Suggestions come in four colours: red for correctness (spelling, grammar, "
                    + "punctuation), blue for clarity (wordy phrases, passive voice), green "
                    + "for engagement (weak intensifiers, repeated words) and purple for "
                    + "delivery (hedging). Correctness is always on; the others have their "
                    + "own switches.",
            ]),
            .init(heading: "The grammar model", paragraphs: [
                "Writing check works without a download. The optional 28 MB grammar model, "
                    + "shared with Fix grammar for dictation, catches more slips like “he "
                    + "don't know”. A keyboard is not allowed enough memory to run it, so "
                    + "the keyboard hands sentences to the vocaphone app on this iPhone "
                    + "through the shared container, and the app hands back the model's "
                    + "text. Each is deleted as soon as it is read. This only works while "
                    + "vocaphone is running in the background, which Quick Dictation keeps "
                    + "it doing; without it, the rules still check.",
                "iOS gives a keyboard only part of a long message. “Whole message” in the "
                    + "panel moves the cursor to each end to read the rest, then puts it "
                    + "back.",
            ]),
            .init(heading: "Privacy", paragraphs: [
                "Nothing you type is sent anywhere, there is no account, and nothing "
                    + "changes until you tap — unless you turn on “Fix obvious typos as I "
                    + "type”, which corrects known misspellings and offers Undo. It is off "
                    + "in passwords, addresses and links, leaves your own words, names and "
                    + "links alone, and checks English only.",
            ]),
        ]
    )

    static let typing = LearnMoreTopic(
        title: "About typing",
        parts: [
            .init(heading: "Suggestions", paragraphs: [
                "Suggestions are worked out on this iPhone, by the same dictionary "
                    + "iOS uses everywhere else, plus your own words. Nothing you type "
                    + "is sent anywhere, logged, or included in a diagnostics export — "
                    + "not even to your gateway. Writing check, when it is on, stays on "
                    + "this iPhone too: see its own section.",
                "Nothing is suggested in password, passcode or one-time-code fields, "
                    + "and nothing is learned from them. Swipe to type and Dictate "
                    + "are off there too. A field that turns autocorrection off, "
                    + "such as many username and search boxes, gets no suggestions "
                    + "or corrections either, as with the iPhone keyboard.",
                "Autocorrect strength decides how sure the keyboard must be before "
                    + "space replaces a word. Mild fixes only clear slips in longer "
                    + "words; Normal is the default; Aggressive also fixes a typo when "
                    + "the likelier word only just wins. Your text replacements and "
                    + "the fixes the keyboard has learned from you apply at every "
                    + "strength.",
                "Hold a suggested word to stop it being suggested, or corrected to, "
                    + "again. With VoiceOver, use the “Don’t suggest this word” "
                    + "action. Reset blocked words, below, brings them all back.",
                "Your snippets (Settings › Snippets) work while typing too, the "
                    + "way an iPhone text replacement does: type a one-word trigger "
                    + "and its text is offered first and goes in on space. Tap the "
                    + "word in quotes, or Delete, to keep what you typed.",
                "Type a sum ending in “=”, such as 12*4= or 1,200/3=, and the answer "
                    + "is offered as a suggestion. Plain arithmetic only: no units "
                    + "or currencies.",
                "Shift changes selected text\u{2019}s case is off unless you turn it "
                    + "on, because the iPhone keyboard never does it: with it off, Shift "
                    + "over a selection is just Shift. With it on, each tap of Shift over "
                    + "selected text goes Sentence case, CAPITALS, lowercase, then back "
                    + "to how it was. It works on one line of up to 200 characters, and "
                    + "never in web address, search or email fields, so a selection the "
                    + "keyboard cannot see all of is never rewritten.",
            ]),
            .init(heading: "Learn as I type", paragraphs: [
                "Words you type three times without undoing a correction, and words "
                    + "you tap in the suggestion row, stop being corrected away. They "
                    + "stay on this iPhone and are never added to the system-wide "
                    + "dictionary other apps use.",
                "Without Full Access, learned words last only until the keyboard "
                    + "closes.",
            ]),
            .init(heading: "Height", paragraphs: [
                "Landscape keeps its own compact layout, because a landscape phone "
                    + "has no height to spare whichever size you pick.",
                "Number row puts the digits above the letters, as many Android "
                    + "keyboards do. The keyboard grows by one row, and the numbers "
                    + "and symbols keep that height so it does not jump when you tap 123.",
                "One-handed keyboard pushes the keys toward your left or right thumb, "
                    + "like the iPhone keyboard's own. It applies with the iPhone upright; "
                    + "tap the chevron in the space beside the keys, or choose it again "
                    + "from More, to go back to full width.",
            ]),
            .init(heading: "More typing options", paragraphs: [
                "Auto-capitalization turns Shift on at the start of a sentence. "
                    + "Tap Shift to overrule it for the next letter. A field that "
                    + "asks for no capitals, such as a username, never gets them, "
                    + "and one that asks for all capitals still does with this off.",
                "Smart punctuation curls quotes, turns two hyphens into an em dash "
                    + "and three dots into an ellipsis — except where the field asks "
                    + "it not to, such as a code or address field.",
                "Emoji suggestions offer up to two emoji beside the word candidates when a "
                    + "word or phrase has an obvious one — “happy” offers 😊 and “good night” "
                    + "offers 🌙. Tap one before adding a space to replace the word; after a "
                    + "space or a phrase it is added. The one you tap leads next time, and "
                    + "Emoji skin tone sets the color of hands and people.",
                "Haptic feedback is off by default, as it is on the iPhone keyboard. "
                    + "Key clicks follow the iPhone's Keyboard Clicks setting. When "
                    + "enabled, a light tap confirms each key that types and the "
                    + "occasional keyboard action.",
                "Haptic feedback also needs Full Access. Without it iOS gives the "
                    + "keyboard no way to reach the Taptic Engine, and the switch does "
                    + "nothing. Keyboard clicks are unaffected.",
                "Swipe to type is on by default. Slide from letter to letter "
                    + "without lifting; alternatives appear in the suggestion row. "
                    + "Swiping works on the English keyboard only: the other "
                    + "languages have no word list to match a swipe against yet, "
                    + "so on them a slide types nothing rather than an English word.",
                "Tap Shift with text selected to change its case: Sentence case, "
                    + "then ALL CAPS, then lower case, then back to how it was. Keep "
                    + "tapping to go round.",
                "Space bar cursor: hold the space bar, then slide to move the cursor. "
                    + "With two keyboard languages, a swipe across it switches "
                    + "language instead.",
            ]),
        ]
    )

    static let clipboard = LearnMoreTopic(
        title: "About clipboard history",
        parts: [
            .init(heading: "What it keeps", paragraphs: [
                "With Clipboard history on, the keyboard keeps the last 30 pieces of "
                    + "text you copied, each up to 2,000 characters, for as long as you "
                    + "choose: an hour, a day or a week. Pinned clips stay until you "
                    + "unpin them or clear the history.",
                "Open it from More on the keyboard. Tap a "
                    + "clip to type it, swipe it away to delete it, and use Clear to "
                    + "remove everything not pinned.",
            ]),
            .init(heading: "When it reads the clipboard", paragraphs: [
                "Never in the background and never on a timer. The keyboard looks at "
                    + "the clipboard only when you open the history or tap Paste, and "
                    + "keeps what you cut or copy from its own edit row. Opening the "
                    + "history can make iOS ask whether vocaphone may paste; that is "
                    + "iOS asking on your behalf, as it does for any paste.",
                "Nothing is read or kept in password, one-time-code or card number "
                    + "fields, nor anything that was on the clipboard while one of them "
                    + "had the keyboard. Copies a password manager marks as secret or "
                    + "temporary are skipped.",
            ]),
            .init(heading: "Where it lives", paragraphs: [
                "On this iPhone only, in storage shared by vocaphone and its keyboard. "
                    + "It is never synced, never backed up, never sent anywhere and "
                    + "never in a diagnostics export. Expired clips are deleted when "
                    + "the keyboard next appears or vocaphone opens. Turning the switch "
                    + "off, or Clear clipboard history, deletes all of it, and so does "
                    + "turning Full Access off, once the keyboard has run without it.",
                "It needs Full Access, as every clipboard feature of a keyboard does.",
            ]),
        ]
    )

    static let howItWorks = LearnMoreTopic(
        title: "How it works",
        parts: [
            .init(heading: "Speech to text", paragraphs: [
                "On this iPhone, models run through WhisperKit (Core ML) and "
                    + "sherpa-onnx. Every file, including the tokenizer, is pinned "
                    + "and checked with SHA-256 before it can load, so transcription "
                    + "needs no network at all. The keyboard extension never loads "
                    + "the model itself.",
                "The gateway is a server you run yourself — on your LAN, over "
                    + "Tailscale, or on your own VPS. You choose its speech-to-text "
                    + "model in its own web dashboard. The pairing token is never "
                    + "included in the dashboard link.",
            ]),
            .init(heading: "The keyboard and Full Access", paragraphs: [
                "Recording always happens in the vocaphone app. An iOS keyboard "
                    + "extension cannot use the microphone at all.",
                "Full Access lets the keyboard read the shared session state this "
                    + "app writes, and nothing else. It does not give the keyboard "
                    + "the microphone, and it does not send what you type anywhere.",
            ]),
            .init(heading: "What is kept", paragraphs: [
                "Audio is held on this iPhone until transcription succeeds, then "
                    + "deleted. Your gateway deletes successfully transcribed audio "
                    + "by default. Transcripts stay in the shared container on this "
                    + "phone so the keyboard can insert them.",
                "No third-party transcription or analytics service is used; usage "
                    + "reporting, if you turn it on, goes to a server VocaHQ "
                    + "self-hosts.",
            ]),
            .init(heading: "What the keyboard sees", paragraphs: [
                "Completions, corrections and next-word suggestions are worked out "
                    + "on this iPhone by the same dictionary iOS uses everywhere else, "
                    + "plus your own words. Nothing you type is sent anywhere — not "
                    + "even to your gateway — logged, or included in a diagnostics "
                    + "export. Nothing is suggested or learned in password, passcode "
                    + "or one-time-code fields.",
            ]),
        ]
    )
}
