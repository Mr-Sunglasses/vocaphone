import Foundation
import Testing

/// The answer the shipped dictionaries give on the keystroke, before the
/// system checker is asked anything, and what the strip does with it.
@Suite(.serialized)
@MainActor
struct LocalSpellingTests {
    private static let spelling = WritingCheckTests.spelling
    private static let list = TypingWordList(
        words: ["the", "and", "hand", "tomorrow", "they", "then"],
        bigrams: ["thank": ["you"]]
    )

    /// A checker that knows nothing and guesses nothing, so whatever the
    /// strip offers came from the shipped dictionaries.
    private final class SilentSpellChecker: SpellChecking {
        private(set) var wordsAsked: [String] = []
        func completions(for prefix: String, language: String) -> [String] { [] }
        func guesses(for word: String, language: String) -> [String] {
            wordsAsked.append(word)
            return []
        }
        func isKnown(_ word: String, language: String) -> Bool { false }
    }

    private func withEngine(
        checker: any SpellChecking = SilentSpellChecker(),
        _ body: (TypingEngine) async -> Void
    ) async {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        let autocorrect = KeyboardPreferences.autocorrectEnabled
        let prediction = KeyboardPreferences.nextWordPredictionEnabled
        let strength = KeyboardPreferences.autocorrectStrength
        let emoji = KeyboardPreferences.emojiSuggestionsEnabled
        defer {
            KeyboardPreferences.typingSuggestionsEnabled = suggestions
            KeyboardPreferences.autocorrectEnabled = autocorrect
            KeyboardPreferences.nextWordPredictionEnabled = prediction
            KeyboardPreferences.autocorrectStrength = strength
            KeyboardPreferences.emojiSuggestionsEnabled = emoji
        }
        KeyboardPreferences.typingSuggestionsEnabled = true
        KeyboardPreferences.autocorrectEnabled = true
        KeyboardPreferences.nextWordPredictionEnabled = true
        KeyboardPreferences.autocorrectStrength = .normal
        KeyboardPreferences.emojiSuggestionsEnabled = true
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: Self.list,
            availableLanguages: { ["en_US"] }
        )
        engine.localSpelling = Self.spelling
        defer { engine.suspend() }
        await body(engine)
    }

    /// Waits for the answer from the other thread, which takes milliseconds.
    private func settle(_ engine: TypingEngine, until done: (TypingStrip) -> Bool) async {
        for _ in 0..<400 where !done(engine.strip) {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - The answer

    @Test func aTypoGetsItsWordAndAKnownWordStands() {
        let typo = LocalSpellingAnswer.make(for: "teh", spelling: Self.spelling, wordList: Self.list)
        #expect(!typo.isKnown)
        #expect(typo.guesses.first == "the")
        #expect(typo.isSure)

        // In the word list.
        #expect(LocalSpellingAnswer.make(for: "Hand", spelling: Self.spelling, wordList: Self.list).isKnown)
        // Only in the dictionary: the ten thousand do not have "backend",
        // and "backed" is one letter away.
        let dictionaryOnly = LocalSpellingAnswer.make(for: "backend", spelling: Self.spelling, wordList: Self.list)
        #expect(dictionaryOnly.isKnown)
        #expect(dictionaryOnly.guesses.isEmpty)
    }

    /// The dictionary reads ASCII and waves everything else through. That
    /// is not a word it knows, and the system checker must still be free to
    /// correct it.
    @Test func anAccentedWordIsLeftToTheSystemChecker() {
        let answer = LocalSpellingAnswer.make(for: "caffé", spelling: Self.spelling, wordList: Self.list)
        #expect(!answer.isKnown)
        #expect(answer.guesses.isEmpty)
        #expect(!answer.isSure)
    }

    // MARK: - On the strip

    /// The dictionary loads off the main thread and can arrive after the
    /// first word is under way. That word is asked about then, not at the
    /// next key.
    @Test func aWordBegunBeforeTheDictionaryLoadedIsStillCorrected() async {
        await withEngine { engine in
            engine.localSpelling = nil
            engine.insert("teh", document: DocumentSnapshot(before: "teh"))
            #expect(engine.strip.autocorrection == nil)
            engine.localSpelling = Self.spelling
            await settle(engine) { $0.autocorrection != nil }
            #expect(engine.strip.autocorrection == "the")
        }
    }

    /// Short of memory the system checker is not asked, and the dictionaries
    /// already loaded take over: a typo used to be offered its word and left
    /// standing at the space.
    @Test func aTypoIsStillCorrectedWithoutTheSystemChecker() async {
        let checker = SilentSpellChecker()
        await withEngine(checker: checker) { engine in
            engine.reduceMemoryUsage()
            engine.insert("recieve", document: DocumentSnapshot(before: "recieve"))
            await settle(engine) { $0.autocorrection != nil }
            #expect(engine.strip.autocorrection == "receive")
            try? await Task.sleep(for: .milliseconds(350))
            #expect(checker.wordsAsked.isEmpty)
        }
    }

    /// "and", "to", "the" are English. A list in another language brings none.
    @Test func anotherLanguagesListGetsNoEnglishFallback() async {
        await withEngine { engine in
            engine.installResources(
                wordList: TypingWordList(words: ["le", "la"], bigrams: [:], language: "fr"),
                emojiTable: .empty
            )
            engine.resetComposition(document: DocumentSnapshot(before: "bonjour "))
            #expect(engine.strip.isEmpty)
        }
    }

    /// A space that comes before the other thread has answered settles it
    /// there. It used to leave the typo, with its word in the row.
    @Test func aSpaceDoesNotWaitForTheAnswer() async {
        await withEngine { engine in
            for (typed, meant) in [("recieve", "receive"), ("Beleive", "Believe"), ("teh", "the")] {
                engine.resetComposition(document: DocumentSnapshot(before: ""))
                engine.insert(typed, document: DocumentSnapshot(before: typed))
                #expect(engine.strip.autocorrection == nil)
                engine.settleCorrection()
                #expect(engine.strip.autocorrectionTarget == typed)
                let correction = engine.strip.autocorrection
                #expect(correction.map { engine.strip.replacement(for: typed, applying: $0) } == meant)
            }
            // A word it knows, and one with two likely readings, still stand.
            for typed in ["backend", "wich"] {
                engine.resetComposition(document: DocumentSnapshot(before: ""))
                engine.insert(typed, document: DocumentSnapshot(before: typed))
                engine.settleCorrection()
                #expect(engine.strip.autocorrection == nil, "\(typed)")
            }
            // Inside a longer word nothing is corrected, so nothing is asked.
            engine.resetComposition(document: DocumentSnapshot(before: ""))
            engine.insert("taht", document: DocumentSnapshot(before: "taht", after: "s"))
            engine.settleCorrection()
            #expect(engine.strip.autocorrection == nil)
            KeyboardPreferences.autocorrectEnabled = false
            engine.resetComposition(document: DocumentSnapshot(before: ""))
            engine.insert("adn", document: DocumentSnapshot(before: "adn"))
            engine.settleCorrection()
            #expect(engine.strip.autocorrection == nil)
        }
    }

    /// The space after a typo used to find no correction unless the hand had
    /// rested a quarter of a second first.
    @Test func aTypoIsCorrectedWithoutWaitingForTheChecker() async {
        let checker = SilentSpellChecker()
        await withEngine(checker: checker) { engine in
            engine.insert("teh", document: DocumentSnapshot(before: "teh"))
            await settle(engine) { $0.autocorrection != nil }
            #expect(engine.strip.autocorrection == "the")
            #expect(engine.strip.autocorrectionTarget == "teh")
            #expect(checker.wordsAsked.isEmpty)

            // The checker's own answer, with nothing to add, does not take
            // the correction away again.
            for _ in 0..<200 where checker.wordsAsked.isEmpty {
                try? await Task.sleep(for: .milliseconds(10))
            }
            #expect(checker.wordsAsked == ["teh"])
            #expect(engine.strip.autocorrection == "the")
        }
    }

    /// "tomor" is one letter from "tumor", and still the start of "tomorrow".
    @Test func aWordStillBeingTypedIsNotCorrected() async {
        await withEngine { engine in
            engine.insert("tomor", document: DocumentSnapshot(before: "tomor"))
            await settle(engine) { $0.candidates.count > 1 }
            #expect(engine.strip.autocorrection == nil)
            #expect(engine.strip.candidates.first?.text == "tomorrow")
        }
    }

    /// The checker does not know "thx"; this keyboard's own dictionary does,
    /// and so the checker is not asked.
    @Test func aWordTheDictionaryAcceptsIsNotCorrectedByTheChecker() async {
        final class GuessingChecker: SpellChecking {
            private(set) var asked = false
            func completions(for prefix: String, language: String) -> [String] { [] }
            func guesses(for word: String, language: String) -> [String] {
                asked = true
                return ["the"]
            }
            func isKnown(_ word: String, language: String) -> Bool { false }
        }
        let checker = GuessingChecker()
        await withEngine(checker: checker) { engine in
            engine.insert("thx", document: DocumentSnapshot(before: "thx"))
            // Well past the pause after which the checker is asked.
            try? await Task.sleep(for: .milliseconds(600))
            #expect(!checker.asked)
            #expect(engine.strip.autocorrection == nil)
        }
    }

    // MARK: - Names

    /// The lexicon is the address book too. Names used to take every slot
    /// from the first letter.
    @Test func aContactsNameWaitsForTheThirdLetter() async {
        await withEngine { engine in
            engine.installLexicon([
                .init(userInput: "theodora", documentText: "Theodora"),
                .init(userInput: "theo", documentText: "Theo"),
                .init(userInput: "thanks", documentText: "Thanks a lot"),
            ])
            engine.insert("th", document: DocumentSnapshot(before: "th"))
            #expect(engine.strip.candidates.map(\.text) == ["Thanks a lot", "the", "they"])

            engine.insert("e", document: DocumentSnapshot(before: "the"))
            // One name, the shortest, ahead of the words.
            #expect(engine.strip.candidates.map(\.text).first == "Theo")
            #expect(!engine.strip.candidates.contains { $0.text == "Theodora" })
        }
    }

    // MARK: - After the word

    @Test func theEmojiForAFinishedWordFollowsThePredictions() async {
        await withEngine { engine in
            engine.installResources(wordList: Self.list, emojiTable: EmojiStripTable(entries: ["pizza": ["🍕"]]))
            engine.resetComposition(document: DocumentSnapshot(before: "pizza "))
            #expect(engine.strip.candidates.map(\.text) == ["and", "to", "🍕"])
            #expect(engine.strip.candidates.last?.kind == .emoji)

            // Not across a line break or a second space, and not when the
            // emoji chip is switched off.
            engine.resetComposition(document: DocumentSnapshot(before: "pizza  "))
            #expect(!engine.strip.candidates.contains { $0.kind == .emoji })
            KeyboardPreferences.emojiSuggestionsEnabled = false
            engine.resetComposition(document: DocumentSnapshot(before: "pizza "))
            #expect(engine.strip.candidates.map(\.text) == ["and", "to", "the"])
        }
    }

    @Test func oneSpaceAfterAWordIsWhereItsEmojiGoes() {
        #expect(EmojiSuggestions.match(before: "pizza ") != nil)
        #expect(EmojiSuggestions.match(before: "pizza  ") == nil)
        #expect(EmojiSuggestions.match(before: "pizza\n ") == nil)
        #expect(EmojiSuggestions.match(before: " ") == nil)
    }
}
