import Foundation
import Testing

/// The table is the feature. Matching is three lines; what decides whether the
/// strip reads as clever or as broken is which words are in it — slang,
/// obvious associations, and the distinctive Unicode name of almost every
/// emoji, but never ordinary prose.
struct EmojiSuggestionsTests {
    @Test func theWordsPeopleExpectAreOffered() {
        #expect(EmojiSuggestions.glyph(for: "happy") == "😊")
        #expect(EmojiSuggestions.glyph(for: "sad") == "😢")
        #expect(EmojiSuggestions.glyph(for: "lol") == "😂")
        #expect(EmojiSuggestions.glyph(for: "pizza") == "🍕")
        #expect(EmojiSuggestions.glyph(for: "birthday") == "🎂")
        #expect(EmojiSuggestions.glyph(for: "thanks") == "🙏")
        #expect(EmojiSuggestions.glyph(for: "fire") == "🔥")
        #expect(EmojiSuggestions.glyph(for: "flamingo") == "🦩")
        #expect(EmojiSuggestions.glyph(for: "saxophone") == "🎷")
        #expect(EmojiSuggestions.glyph(for: "thumbsup") == "👍")
        #expect(EmojiSuggestions.glyph(for: "trex") == "🦖")
        #expect(EmojiSuggestions.glyph(for: "laugh") == "😂")
    }

    /// Case is not part of the word. "LOL" is the same trigger as "lol".
    @Test func matchingIgnoresCase() {
        #expect(EmojiSuggestions.glyph(for: "LOL") == "😂")
        #expect(EmojiSuggestions.glyph(for: "Pizza") == "🍕")
    }

    /// Whole words only. A prefix match would put an emoji on the strip while
    /// the user is still two letters into a different word — "car" offering 🚗
    /// to someone typing "carefully".
    @Test func onlyWholeWordsMatch() {
        #expect(EmojiSuggestions.glyph(for: "lolly") == nil)
        #expect(EmojiSuggestions.glyph(for: "carefully") == nil)
        #expect(EmojiSuggestions.glyph(for: "car") == "🚗")
        #expect(EmojiSuggestions.glyph(for: "l") == nil)
        #expect(EmojiSuggestions.glyph(for: "") == nil)
    }

    /// The failure mode that would make this unusable. A keyword lookup into
    /// the emoji catalog answers every one of these — "the" with 🤣, "is" with
    /// a flag — because appearing in a description is not the same as being
    /// what the word means.
    @Test func ordinaryProseGetsNothing() {
        for word in [
            "the", "and", "is", "was", "of", "to", "it", "that", "this", "with",
            "have", "from", "they", "there", "about", "would", "should",
            // Excluded on purpose: common in sentences that have nothing to do
            // with the emoji they would otherwise attract.
            "good", "yes", "no", "time", "work", "day", "code", "check", "key",
        ] {
            #expect(EmojiSuggestions.glyph(for: word) == nil, "\(word) should offer nothing")
        }
    }

    /// Every entry has to be a single glyph the strip can draw. A stray word or
    /// an empty value would render as a chip with text in it.
    @Test func everyEntryIsOneEmojiForOneLowercaseWord() {
        for (word, glyph) in EmojiSuggestions.triggers {
            #expect(word == word.lowercased(), "\(word) is not lowercased")
            #expect(word.count >= EmojiSuggestions.minimumLength)
            // Letters, or digits for the handful of curated keys that are a
            // number — "100" is 💯, and `SpokenEmoji` needs it because a model
            // writes a spoken "hundred" that way. The generator still refuses
            // anything else, and its auto path is alphabetic regardless.
            // `allSatisfy` is rethrowing too, so it is answered here rather
            // than inside the macro.
            let isPlainWord = word.allSatisfy { $0.isLetter || $0.isNumber }
            #expect(isPlainWord, "\(word) is not a plain word")
            #expect(!glyph.isEmpty)
            // One grapheme, so the chip is a glyph rather than a phrase. Flags
            // and skin-tone variants are single graphemes too, which is the
            // point of counting characters rather than scalars.
            #expect(glyph.count == 1, "\(word) maps to \(glyph.count) characters")
            // Answered outside the macro: `contains(where:)` is rethrowing, and
            // `#expect` will not take a call it thinks can throw.
            let carriesAnEmojiScalar = glyph.unicodeScalars.contains { $0.properties.isEmoji }
            #expect(carriesAnEmojiScalar, "\(word) maps to something that is not an emoji")
        }
    }

    /// The strip never offers an age-restricted or sexual/obscene glyph. Their
    /// Unicode names are everyday words: "middle" and "finger" were 🖕, "lip"
    /// and "biting" 🫦, "eighteen" 🔞. Mirrors `STRIP_NEVER` in
    /// tools/generate-emoji-catalog.py; the panel still carries all of them.
    @Test func adultOrObsceneEmojiAreNeverOffered() {
        let neverOffered: Set<String> = ["🔞", "🍆", "🍑", "💦", "👅", "🫦", "🥵", "🖕"]
        for word in [
            "noon", "middle", "finger", "lip", "biting", "eighteen", "noone",
            "undereighteen", "peach", "eggplant", "tongue", "droplets", "hotface",
        ] {
            let glyph = EmojiSuggestions.glyph(for: word) ?? ""
            let offered = neverOffered.contains(glyph)
            #expect(!offered, "\(word) offered \(glyph)")
        }
        var offending: [String] = []
        for (word, glyph) in EmojiSuggestions.triggers where neverOffered.contains(glyph) {
            offending.append(word)
        }
        #expect(offending.isEmpty, "\(offending.sorted())")
        // Everyday words that the regenerated table must leave alone.
        #expect(EmojiSuggestions.glyph(for: "noon") == nil)
        #expect(EmojiSuggestions.glyph(for: "one") == nil)
        #expect(EmojiSuggestions.glyph(for: "pile") == nil)
    }

    /// Distinctive Unicode names are generated; the curated list is only the
    /// slang and the cases where the obvious glyph is not the literal name.
    @Test func distinctiveNamesAreOffered() {
        #expect(EmojiSuggestions.glyph(for: "cactus") == "🌵")
        #expect(EmojiSuggestions.glyph(for: "penguin") == "🐧")
        #expect(EmojiSuggestions.glyph(for: "unicorn") == "🦄")
        #expect(EmojiSuggestions.glyph(for: "abacus") == "🧮")
        #expect(EmojiSuggestions.glyph(for: "dragon") == "🐉")
        #expect(EmojiSuggestions.glyph(for: "hotdog") == "🌭")
    }

    /// Most of the catalog is reachable by typing a name. The uncovered rest
    /// are long phrases and ambiguous generics (`face`, `person` sequences).
    @Test func theTableCoversMostNamedEmoji() {
        #expect(EmojiSuggestions.triggers.count > 2_000)
        let glyphs = Set(EmojiSuggestions.triggers.values)
        #expect(glyphs.count > 1_500)
    }
}

@MainActor
@Suite(.serialized)
struct EmojiSuggestionLoadingTests {
    private let triggers = ["happy": "😊", "sad": "😢"]

    private func withEngine(_ body: (TypingEngine) -> Void) {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        let emoji = KeyboardPreferences.emojiSuggestionsEnabled
        defer {
            KeyboardPreferences.typingSuggestionsEnabled = suggestions
            KeyboardPreferences.emojiSuggestionsEnabled = emoji
        }
        KeyboardPreferences.typingSuggestionsEnabled = true
        KeyboardPreferences.emojiSuggestionsEnabled = true
        let engine = TypingEngine(
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        defer { engine.suspend() }
        body(engine)
    }

    @Test(arguments: ["happy", "sad", "Happy", "SAD"])
    func aFinishedWordGetsItsEmojiWhenLoadingCompletes(word: String) {
        withEngine { engine in
            engine.insert(word, document: DocumentSnapshot(before: word))
            #expect(!engine.strip.candidates.contains { $0.kind == .emoji })
            // Deliver the background result without another keystroke.
            engine.installResources(wordList: .empty, emojiTriggers: triggers)
            #expect(engine.strip.candidates.contains {
                $0.kind == .emoji && $0.text == triggers[word.lowercased()]
            })
        }
    }

    @Test func returningToAFieldRestoresItsEmojiWithoutTyping() {
        withEngine { engine in
            engine.installResources(wordList: .empty, emojiTriggers: triggers)
            engine.documentChanged(policy: .allowed)
            engine.reconcile(document: DocumentSnapshot(before: "I am happy"))
            #expect(engine.strip.candidates.contains { $0.text == "😊" && $0.kind == .emoji })
            #expect(engine.strip.autocorrection == nil)
        }
    }

    @Test func loadingUsesTheNewFieldsWord() {
        withEngine { engine in
            engine.insert("happy", document: DocumentSnapshot(before: "happy"))
            engine.documentChanged(policy: .allowed)
            engine.reconcile(document: DocumentSnapshot(before: "sad"))
            engine.installResources(wordList: .empty, emojiTriggers: triggers)
            #expect(engine.strip.candidates.contains { $0.text == "😢" && $0.kind == .emoji })
            #expect(!engine.strip.candidates.contains { $0.text == "😊" })
        }
    }

    @Test func loadingAfterDismissalDoesNotRestoreOldSuggestions() {
        withEngine { engine in
            engine.insert("happy", document: DocumentSnapshot(before: "happy"))
            engine.suspend()
            engine.installResources(wordList: .empty, emojiTriggers: triggers)
            #expect(engine.strip.isEmpty)
        }
    }

    @Test func disablingEmojiDuringLoadingIsRespected() {
        withEngine { engine in
            engine.insert("happy", document: DocumentSnapshot(before: "happy"))
            KeyboardPreferences.emojiSuggestionsEnabled = false
            engine.installResources(wordList: .empty, emojiTriggers: triggers)
            #expect(!engine.strip.candidates.contains { $0.kind == .emoji })
        }
    }

    @Test func loadingInASensitiveFieldKeepsSuggestionsHidden() {
        withEngine { engine in
            engine.insert("happy", document: DocumentSnapshot(before: "happy"))
            engine.documentChanged(policy: TypingFieldPolicy(
                allowsTypingIntelligence: false, reason: .secureEntry
            ))
            engine.reconcile(document: DocumentSnapshot(before: "sad"))
            engine.installResources(wordList: .empty, emojiTriggers: triggers)
            #expect(engine.strip.isEmpty)
        }
    }

    @Test func loadingDoesNotReplaceSwipeAlternatesOrRevert() {
        withEngine { engine in
            engine.insert("happy", document: DocumentSnapshot(before: "happy"))
            engine.noteSwipeWord("sad", alternates: ["sad", "said"])
            let alternates = engine.strip
            engine.installResources(wordList: .empty, emojiTriggers: triggers)
            #expect(engine.strip == alternates)
            engine.documentChanged(policy: .allowed)
            engine.insert("the ", document: DocumentSnapshot(before: "the "))
            engine.noteCorrection(typed: "teh", replacement: "the", boundary: " ")
            let revert = engine.strip
            engine.installResources(wordList: .empty, emojiTriggers: triggers)
            #expect(engine.strip == revert)
        }
    }
}
