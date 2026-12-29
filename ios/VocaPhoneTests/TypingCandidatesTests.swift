import Testing

/// Ranking and the autocorrect rules.
///
/// Every autocorrect rule gets a test written so that **deleting the rule
/// fails it**. An autocorrect that fires wrongly is worse than none: it
/// takes a word the user typed deliberately and replaces it after they have
/// stopped looking, and they find out later, in someone else's message.
struct TypingCandidatesTests {
    private static func context(
        composition: String,
        origin: WordComposer.Origin = .typed,
        guesses: [String] = [],
        completions: [String] = [],
        listCompletions: [String] = [],
        lexicon: [String] = [],
        custom: [String] = [],
        learned: [String] = [],
        predictions: [String] = [],
        preceding: String? = nil,
        isKnownToChecker: Bool = false,
        isInWordList: Bool = false,
        asserted: Set<String> = [],
        suggestions: Bool = true,
        autocorrect: Bool = true,
        prediction: Bool = true,
        allowed: Bool = true,
        followers: [String] = [],
        expansion: String? = nil,
        isMidWord: Bool = false,
        ranks: [String: Int] = [:],
        hasCheckerAnswer: Bool = true
    ) -> TypingCandidates.Context {
        var context = TypingCandidates.Context()
        context.composition = composition
        context.origin = origin
        context.systemGuesses = guesses
        context.systemCompletions = completions
        context.listCompletions = listCompletions
        context.lexiconEntries = lexicon
        context.customWords = custom
        context.learnedWords = learned
        context.predictions = predictions
        context.precedingWord = preceding
        context.listRanks = ranks
        context.hasCheckerAnswer = hasCheckerAnswer
        context.isKnownToChecker = isKnownToChecker
        context.isInWordList = isInWordList
        context.assertedWords = asserted
        context.suggestionsEnabled = suggestions
        context.autocorrectEnabled = autocorrect
        context.predictionEnabled = prediction
        context.allowsTypingIntelligence = allowed
        context.contextualFollowers = followers
        context.lexiconExpansion = expansion
        context.isMidWord = isMidWord
        return context
    }

    // MARK: - The touch model

    /// The corrections a spell checker will never make, because nothing is
    /// misspelled. Every one of these is blocked by a rule that is individually
    /// right — too short, already a word, case-only — and every one of them is
    /// something the system keyboard fixes.
    @Test func theCuratedShortWordsAreCorrected() {
        let expected = [
            "i": "I",
            "im": "I'm",
            "ive": "I've",
            "dont": "don't",
            "cant": "can't",
            "youre": "you're",
            "thats": "that's",
        ]
        for (typed, replacement) in expected {
            #expect(
                TypingCandidates.autocorrection(
                    Self.context(composition: typed, isKnownToChecker: true, isInWordList: true)
                ) == replacement,
                "\(typed) should become \(replacement)"
            )
        }
    }

    /// Someone shouting has still chosen their letters. The curated table must
    /// not rewrite a contraction typed with caps lock on, for the same reason
    /// "WIP" is not a misspelling of "wip".
    @Test func aShoutedContractionIsNotRewritten() {
        for token in ["DONT", "CANT", "IM", "YOURE"] {
            #expect(
                TypingCandidates.autocorrection(
                    Self.context(composition: token, isKnownToChecker: true)
                ) == nil,
                "\(token) should stand"
            )
        }
    }

    /// A text replacement is an instruction the user configured, so it expands
    /// whatever case it is typed in. This is the deliberate split from the rule
    /// above.
    @Test func aShoutedShortcutStillExpands() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(
                    composition: "OMW",
                    isKnownToChecker: true,
                    expansion: "On my way!"
                )
            ) == "On my way!"
        )
    }

    /// The words deliberately left out, because only grammar could tell them
    /// apart and a keyboard has none.
    @Test func ambiguousContractionsAreLeftAlone() {
        for token in ["its", "were", "well", "hell", "shell", "wed", "ill", "lets", "id", "hows", "whos"] {
            #expect(
                TypingCandidates.autocorrection(
                    Self.context(composition: token, isKnownToChecker: true)
                ) == nil,
                "\(token) should stand"
            )
        }
    }

    /// A contraction whose typed form is a word is offered, never applied.
    @Test func aContractionThatIsAlsoAWordIsOnlyOffered() {
        for (typed, contraction) in ["ill": "I'll", "lets": "let's", "id": "I'd"] {
            var context = Self.context(composition: typed, isKnownToChecker: true, isInWordList: true)
            context.hasCheckerAnswer = true
            #expect(TypingCandidates.autocorrection(context) == nil, "\(typed)")
            #expect(TypingCandidates.rankedSuggestions(context).first == contraction, "\(typed)")
        }
    }

    /// The user's own assertion outranks the table. Someone who put "im" back
    /// once has answered the question.
    @Test func anAssertedShortWordIsNotCorrected() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "im", asserted: ["im"])
            ) == nil
        )
    }

    /// A text replacement is an instruction, not a guess: the user told Settings
    /// what "omw" means. It used to reach the strip as a chip and stop there, so
    /// the expansion only happened if they noticed and tapped it.
    @Test func aTextReplacementExpandsOnItsOwn() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(
                    composition: "omw",
                    isKnownToChecker: true,
                    expansion: "On my way!"
                )
            ) == "On my way!"
        )
    }

    /// The bug from the recording: typing "world" produced "World".
    ///
    /// `UILexicon` is not only the shortcuts someone typed into Settings — it
    /// also carries Contacts names and system proper nouns as a lowercase
    /// `userInput` mapped to a properly-cased `documentText`. Applying those on
    /// an exact match silently capitalised any ordinary word that happened to be
    /// in the user's address book, mid-sentence, with no way to predict which.
    @Test func aLexiconEntryNeverAppliesAMereCapitalization() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(
                    composition: "world",
                    isKnownToChecker: true,
                    expansion: "World"
                )
            ) == nil
        )
        // The words from the original report, for the same reason.
        for (typed, cased) in [("are", "Are"), ("the", "The"), ("hello", "Hello")] {
            #expect(
                TypingCandidates.autocorrection(
                    Self.context(composition: typed, isKnownToChecker: true, expansion: cased)
                ) == nil,
                "\(typed) must not be capitalised into \(cased)"
            )
        }
    }

    /// A genuine expansion still applies on its own — that is what the lexicon
    /// is handed to keyboards for.
    @Test func aGenuineExpansionStillApplies() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(
                    composition: "omw",
                    isKnownToChecker: true,
                    expansion: "On my way!"
                )
            ) == "On my way!"
        )
        // A case change *plus* a real edit is an expansion, not a capitalization.
        #expect(
            TypingCandidates.autocorrection(
                Self.context(
                    composition: "kp",
                    isKnownToChecker: true,
                    expansion: "Kanishk"
                )
            ) == "Kanishk"
        )
    }

    /// The curated table keeps its case-only power, because every entry in it is
    /// a word whose capital is unambiguous. This is the line between the two.
    @Test func theCuratedTableStillCapitalisesI() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "i", isKnownToChecker: true, isInWordList: true)
            ) == "I"
        )
    }

    /// A replacement carrying its own capitalization is a substitution, not a
    /// spelling of the typed word. Caps lock must not shout it.
    @Test func anExpansionKeepsItsOwnCapitalization() {
        #expect(
            TypingCandidates.matchingCase(of: "OMW", applyingTo: "On my way!") == "On my way!"
        )
        #expect(TypingCandidates.matchingCase(of: "i", applyingTo: "I") == "I")
        // An ordinary correction still follows the typed word's case.
        #expect(TypingCandidates.matchingCase(of: "Teh", applyingTo: "the") == "The")
    }

    /// Nothing may be replaced when the cursor is inside a longer word: the
    /// composition is a prefix of something the keyboard can only see half of,
    /// and rewriting it corrupts a word the user never finished.
    @Test func nothingIsCorrectedInTheMiddleOfAWord() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "teh", guesses: ["the"], isMidWord: true)
            ) == nil
        )
    }

    /// The preceding word is evidence the checker never had. Two guesses the
    /// same distance away, and the bigram says which one the sentence wants.
    @Test func contextBreaksATieTheCheckerCannot() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(
                    composition: "hend",
                    guesses: ["hand", "bend"],
                    preceding: "please",
                    followers: ["hand"]
                )
            ) == "hand"
        )
    }

    /// Proximity settles a contest the dictionary rates equally; it never
    /// manufactures a winner where there genuinely is not one.
    @Test func proximityBreaksTiesWithoutCreatingThem() {
        // Adjacent keys cost less than a letter from the other side of the
        // keyboard: "w" is beside "e", "p" is not.
        #expect(KeyProximity.areAdjacent("w", "e"))
        #expect(!KeyProximity.areAdjacent("q", "p"))
        #expect(KeyProximity.rowOffsets(for: TypingLayout.layout(id: "en")!.rows) == [0, 0.5, 1])
        // AZERTY puts a and z next to each other on the top row. The QWERTY
        // table used to call them two rows apart, and discount a/q instead.
        let azerty = TypingLayout.layout(id: "fr")!.rows
        // z and e sit next to each other on AZERTY's top row. QWERTY puts z
        // on the bottom, two rows from e, so the old table missed this pair.
        #expect(KeyProximity.areAdjacent("z", "e", rows: azerty))
        #expect(!KeyProximity.areAdjacent("z", "e"))
        let russian = TypingLayout.layout(id: "ru")!.rows
        #expect(KeyProximity.areAdjacent("й", "ц", rows: russian))
        #expect(!KeyProximity.areAdjacent("й", "ц"))
        #expect(
            KeyProximity.substitutionCost(typed: "w", intended: "e")
                < KeyProximity.substitutionCost(typed: "q", intended: "p")
        )
        // Still no correction when both readings are one plain edit away.
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "hend", guesses: ["hand", "bend"])
            ) == nil
        )
        // But a runner-up needing strictly more edits still loses, which is the
        // rule proximity weighting must not have taken away.
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "hend", guesses: ["hand", "blend"])
            ) == "hand"
        )
    }

    // MARK: - Autocorrect rules

    @Test func anObviousTypoIsCorrected() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "teh", guesses: ["the", "tech"])
            ) == "the"
        )
    }

    @Test func correctionRequiresBothSwitches() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "teh", guesses: ["the"], autocorrect: false)
            ) == nil
        )
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "teh", guesses: ["the"], suggestions: false)
            ) == nil
        )
    }

    @Test func aSensitiveFieldIsNeverCorrected() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "teh", guesses: ["the"], allowed: false)
            ) == nil
        )
    }

    /// A dictated word came from a model that already had its say; a swipe word
    /// and a tapped suggestion were both chosen from something visible.
    @Test func onlyTypedWordsAreCorrected() {
        for origin in [WordComposer.Origin.dictated, .suggestion, .swipe] {
            #expect(
                TypingCandidates.autocorrection(
                    Self.context(composition: "teh", origin: origin, guesses: ["the"])
                ) == nil
            )
        }
    }

    /// The shorter the word, the more words sit within one edit of it — and
    /// two-letter words are nearly always deliberate.
    @Test func veryShortWordsAreLeftAlone() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "te", guesses: ["the"])
            ) == nil
        )
    }

    @Test func aWordAnySourceRecognisesIsLeftAlone() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "hte", guesses: ["the"], isKnownToChecker: true)
            ) == nil
        )
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "hte", guesses: ["the"], isInWordList: true)
            ) == nil
        )
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "kanishk", guesses: ["banish"], custom: ["kanishk"])
            ) == nil
        )
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "vocaphone", guesses: ["megaphone"], learned: ["vocaphone"])
            ) == nil
        )
    }

    /// A word the user put back once must not be taken away again. This is the
    /// behaviour people rely on without knowing its name.
    @Test func anAssertedWordIsNeverCorrectedAgain() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "teh", guesses: ["the"], asserted: ["teh"])
            ) == nil
        )
    }

    /// Identifiers, handles, paths and code are not misspellings.
    @Test func tokensThatAreNotWordsAreLeftAlone() {
        for token in ["abc123", "user@host", "src/main", "snake_case", "#tag"] {
            #expect(
                TypingCandidates.autocorrection(
                    Self.context(composition: token, guesses: ["something"])
                ) == nil,
                "\(token) should not be corrected"
            )
        }
    }

    @Test func acronymsStand() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "WIP", guesses: ["wip", "whip"])
            ) == nil
        )
    }

    /// Two equally good guesses means the checker does not know either, and
    /// picking one is a coin toss played with the user's sentence.
    @Test func aTiedGuessIsNotAppliedWithoutAMargin() {
        // Both one edit away: no margin, no correction.
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "hend", guesses: ["hand", "bend"])
            ) == nil
        )
        // The runner-up is further away, so the best one wins.
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "hend", guesses: ["hand", "blend"])
            ) == "hand"
        )
    }

    @Test func aDistantGuessIsNotATypo() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "zqx", guesses: ["through"])
            ) == nil
        )
    }

    /// Capitalization is the shift key's job. An autocorrect that only changes
    /// case is the keyboard fighting the user's own capitalization.
    @Test func aCaseOnlyDifferenceIsNotACorrection() {
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "iphone", guesses: ["iPhone"])
            ) == nil
        )
    }

    @Test func noGuessMeansNoCorrection() {
        #expect(
            TypingCandidates.autocorrection(Self.context(composition: "qwrtp")) == nil
        )
    }

    // MARK: - Strip

    /// The literal is only worth a slot when something is about to replace it.
    /// Echoing the user's own word back on every keystroke would spend a third
    /// of the strip saying nothing.
    @Test func theLiteralAppearsOnlyWhenACorrectionIsPending() {
        let correcting = TypingCandidates.strip(
            Self.context(composition: "teh", guesses: ["the", "tech"])
        )
        #expect(correcting.candidates.first?.kind == .literal)
        #expect(correcting.candidates.first?.text == "teh")
        #expect(correcting.autocorrection == "the")

        let completing = TypingCandidates.strip(
            Self.context(composition: "hel", completions: ["hello", "help"], isKnownToChecker: true)
        )
        let showsLiteral = completing.candidates.contains { $0.kind == .literal }
        #expect(!showsLiteral)
        #expect(completing.autocorrection == nil)
    }

    /// Exactly one chip is emphasised, and only when a boundary key really would
    /// apply it. An emphasised chip that space does not apply is a lie the user
    /// only catches after losing a word.
    @Test func emphasisMeansSpaceWillApplyIt() {
        let correcting = TypingCandidates.strip(
            Self.context(composition: "teh", guesses: ["the", "tech"])
        )
        #expect(correcting.candidates.filter(\.isEmphasised).count == 1)
        #expect(correcting.candidates.first(where: \.isEmphasised)?.text == "the")

        let completing = TypingCandidates.strip(
            Self.context(composition: "hel", completions: ["hello"], isKnownToChecker: true)
        )
        let anyEmphasised = completing.candidates.contains(where: \.isEmphasised)
        #expect(!anyEmphasised)
    }

    @Test func theStripNeverShowsMoreThanThreeChips() {
        let strip = TypingCandidates.strip(
            Self.context(
                composition: "teh",
                guesses: ["the", "tech", "ten"],
                completions: ["tehran"],
                listCompletions: ["tehsil"]
            )
        )
        #expect(strip.candidates.count <= TypingCandidates.slotCount)
    }

    @Test func theSameWordIsNeverShownTwice() {
        let strip = TypingCandidates.strip(
            Self.context(
                composition: "hel",
                completions: ["hello", "Hello"],
                listCompletions: ["hello"],
                learned: ["hello"],
                isKnownToChecker: true
            )
        )
        let texts = strip.candidates.map { $0.text.lowercased() }
        #expect(Set(texts).count == texts.count)
    }

    @Test func theTypedWordIsNeverOfferedBackAsASuggestion() {
        let ranked = TypingCandidates.rankedSuggestions(
            Self.context(composition: "hello", completions: ["hello", "hellos"])
        )
        let echoesTypedWord = ranked.contains { $0.caseInsensitiveCompare("hello") == .orderedSame }
        #expect(!echoesTypedWord)
    }

    /// Someone who taught the app their surname should not have to scroll past
    /// the dictionary to find it.
    @Test func personalSourcesOutrankTheSystemList() {
        let ranked = TypingCandidates.rankedSuggestions(
            Self.context(
                composition: "kan",
                completions: ["kangaroo"],
                lexicon: ["Kanishk"],
                custom: ["Kandinsky"],
                learned: ["kanban"]
            )
        )
        #expect(ranked.first == "Kanishk")
        #expect(ranked.firstIndex(of: "kangaroo")! > ranked.firstIndex(of: "kanban")!)
    }

    /// A longer version of what is already typed is nearly always closer to
    /// intent than a different word.
    @Test func completionsOutrankCorrections() {
        let ranked = TypingCandidates.rankedSuggestions(
            Self.context(composition: "hel", guesses: ["heel"], completions: ["hello"])
        )
        #expect(ranked.firstIndex(of: "hello")! < ranked.firstIndex(of: "heel")!)
    }

    // MARK: - Prediction

    @Test func predictionsFillTheStripAfterAWord() {
        let strip = TypingCandidates.strip(
            Self.context(composition: "", predictions: ["you", "the", "it"], preceding: "see")
        )
        #expect(strip.candidates.map(\.text) == ["you", "the", "it"])
        let allPredictions = strip.candidates.allSatisfy { $0.kind == .prediction }
        #expect(allPredictions)
        #expect(strip.autocorrection == nil)
    }

    /// The next-word table knows a few hundred words. After any other the
    /// strip was empty; now the words that follow almost anything stand in.
    @Test func commonWordsFollowAWordTheTableDoesNotKnow() {
        var unknown = Self.context(composition: "", preceding: "salad")
        // A keyboard in another language is handed no English to fall back on.
        #expect(TypingCandidates.strip(unknown).isEmpty)
        unknown.fallbackPredictions = TypingCandidates.commonFollowers
        let none = TypingCandidates.strip(unknown)
        #expect(none.candidates.map(\.text) == ["and", "to", "the"])
        let allPredictions = none.candidates.allSatisfy { $0.kind == .prediction }
        #expect(allPredictions)
        // What the table does know leads, and nothing is offered twice or
        // repeats the word just typed.
        var known = Self.context(composition: "", predictions: ["you", "the"], preceding: "to")
        known.fallbackPredictions = TypingCandidates.commonFollowers
        #expect(TypingCandidates.strip(known).candidates.map(\.text) == ["you", "the", "and"])
        // Nothing before the first word: there is nothing to follow.
        var first = Self.context(composition: "")
        first.fallbackPredictions = TypingCandidates.commonFollowers
        #expect(TypingCandidates.strip(first).isEmpty)
    }

    @Test func theFinishedWordsEmojiTakesTheLastSlot() {
        var ctx = Self.context(composition: "", predictions: ["with", "and", "for"], preceding: "pizza")
        ctx.precedingEmoji = "🍕"
        let strip = TypingCandidates.strip(ctx)
        #expect(strip.candidates.map(\.text) == ["with", "and", "🍕"])
        #expect(strip.candidates.last?.kind == .emoji)
        // The emoji answers to its own switch, not to next-word prediction's.
        ctx.predictionEnabled = false
        #expect(TypingCandidates.strip(ctx).candidates == [TypingCandidate(text: "🍕", kind: .emoji)])
        ctx.predictionEnabled = true
        ctx.emojiEnabled = false
        #expect(TypingCandidates.strip(ctx).candidates.map(\.text) == ["with", "and", "for"])
    }

    /// The list answers on the keystroke, in frequency order; the checker
    /// answers a pause later. Its words used to go in front and replace the
    /// ones already under the thumb.
    @Test func theCheckersCompletionsDoNotDisplaceTheLists() {
        let early = Self.context(composition: "hel", listCompletions: ["hello", "help", "held"])
        let late = Self.context(
            composition: "hel", completions: ["helium", "helix", "hello"],
            listCompletions: ["hello", "help", "held"]
        )
        #expect(TypingCandidates.strip(early).candidates == TypingCandidates.strip(late).candidates)
        // Where the list runs out, the checker's fill the rest.
        let sparse = Self.context(composition: "heli", completions: ["helium", "helix"], listCompletions: ["helicopter"])
        #expect(TypingCandidates.rankedSuggestions(sparse) == ["helicopter", "helium", "helix"])
    }

    /// A guess the shipped dictionaries are not sure of is offered, and a
    /// space leaves the word alone until the checker has answered.
    @Test func aTentativeGuessIsOfferedButNotApplied() {
        var ctx = Self.context(composition: "wierd", guesses: ["weird"], hasCheckerAnswer: false)
        #expect(TypingCandidates.autocorrection(ctx) == "weird")
        ctx.guessesAreTentative = true
        #expect(TypingCandidates.autocorrectDecision(ctx) == .refused("waiting for the checker"))
        #expect(TypingCandidates.strip(ctx).candidates.map(\.text) == ["weird"])
    }

    @Test func predictionRespectsItsSwitch() {
        #expect(
            TypingCandidates.strip(
                Self.context(composition: "", predictions: ["you"], prediction: false)
            ).isEmpty
        )
    }

    // MARK: - Off switches

    @Test func everythingIsSilentWhenSuggestionsAreOffOrTheFieldIsSensitive() {
        #expect(
            TypingCandidates.strip(
                Self.context(composition: "teh", guesses: ["the"], suggestions: false)
            ).isEmpty
        )
        #expect(
            TypingCandidates.strip(
                Self.context(composition: "teh", guesses: ["the"], allowed: false)
            ).isEmpty
        )
    }

    // MARK: - Helpers

    @Test func editDistanceCountsATranspositionAsOne() {
        #expect(TypingCandidates.editDistance("teh", "the", maximum: 2) == 1)
        #expect(TypingCandidates.editDistance("abc", "abc", maximum: 2) == 0)
        #expect(TypingCandidates.editDistance("", "abc", maximum: 2) == 3)
        #expect(TypingCandidates.editDistance("abc", "", maximum: 2) == 3)
        // Bounded: anything past the maximum only has to be "too far".
        #expect(TypingCandidates.editDistance("abc", "xyzzy", maximum: 2) > 2)
    }

    @Test func replacementsInheritTheTypedWordsCase() {
        #expect(TypingCandidates.matchingCase(of: "Teh", applyingTo: "the") == "The")
        #expect(TypingCandidates.matchingCase(of: "TEH", applyingTo: "the") == "THE")
        #expect(TypingCandidates.matchingCase(of: "teh", applyingTo: "the") == "the")
    }

    // MARK: - A word that is two words

    /// The space that never registered is put back.
    ///
    /// This is the correction the typing in front of me actually needed —
    /// "howit", "sothis", "worksn" — and the one a spell checker cannot make,
    /// because its job is to spell one word rather than to notice there are
    /// two. It answers them with a hyphen instead.
    @Test func aMissedSpaceIsPutBack() {
        let context = Self.context(
            composition: "howit",
            ranks: ["how": 40, "it": 20]
        )
        #expect(TypingCandidates.autocorrection(context) == "how it")
    }

    /// Both halves have to be words, and common ones.
    ///
    /// A rare word beside a rare word is how "themes" becomes "the mes": the
    /// cut exists, the dictionary allows it, and nobody meant it.
    @Test func aSplitNeedsTwoCommonWords() {
        // The list has never heard of the second half.
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "howzt", ranks: ["how": 40])
            ) == nil
        )
        // It has, but only barely — far outside the words people write.
        #expect(
            TypingCandidates.autocorrection(
                Self.context(composition: "howit", ranks: ["how": 40, "it": 9000])
            ) == nil
        )
    }

    /// Two ways to cut it means the keyboard does not know which.
    ///
    /// The same rule the margin below lives by: an ambiguity is refused rather
    /// than settled by a coin toss in somebody's sentence.
    @Test func anAmbiguousSplitIsRefused() {
        let context = Self.context(
            composition: "tobeat",
            ranks: ["to": 5, "beat": 300, "tobe": 900, "at": 30]
        )
        #expect(TypingCandidates.autocorrection(context) == nil)
    }

    /// And only once the checker has answered.
    ///
    /// It is asked when the hand pauses, so for the length of a brisk keystroke
    /// there is no answer and every word looks unknown. The shipped ten
    /// thousand contains neither "sometime" nor "backend" nor "logout", so a
    /// split fired in that window is not a correction, it is damage.
    @Test func noSplitBeforeTheCheckerHasSpoken() {
        let waiting = Self.context(
            composition: "sometime",
            ranks: ["some": 60, "time": 90],
            hasCheckerAnswer: false
        )
        #expect(TypingCandidates.autocorrection(waiting) == nil)
        // The same word, once the checker has been heard from and does not
        // know it either, is a genuine candidate.
        let answered = Self.context(
            composition: "sometime",
            ranks: ["some": 60, "time": 90]
        )
        #expect(TypingCandidates.autocorrection(answered) == "some time")
    }

    // MARK: - Which guesses count

    /// The list says what the checker cannot: which of two is a word people
    /// write.
    ///
    /// `UITextChecker` ranks nothing, so it offers "coth" beside "both" as
    /// equal readings and the margin rule — rightly unwilling to toss a coin —
    /// declined both. Measured on a session of real typing, that refusal fired
    /// seventy-five times.
    @Test func aGuessTheListHasNeverHeardOfStopsCountingAsAnEqual() {
        let context = Self.context(
            composition: "coth",
            guesses: ["both", "coth-", "cloth"],
            ranks: ["both": 120]
        )
        #expect(TypingCandidates.autocorrection(context) == "both")
    }

    /// One word typed becomes one word corrected.
    ///
    /// The checker answers "howit" with "how-it" and "sothis" with "so-this" —
    /// it splits at a hyphen because that is a spelling, and a keyboard that
    /// turns "howit" into "how-it" is not helping.
    @Test func aHyphenatedGuessIsNotACorrectionOfOneWord() {
        let context = Self.context(
            composition: "hwit",
            guesses: ["how-it"],
            ranks: ["how-it": 50]
        )
        #expect(TypingCandidates.autocorrection(context) == nil)
    }

    /// A word typed in lowercase does not become a proper noun.
    ///
    /// The checker's dictionary carries place names and abbreviations — "Sotho"
    /// for "sothi", "IoW" for "sow" — and a sentence being typed in lowercase
    /// did not ask for one. Capitalisation that *is* wanted comes from the
    /// curated table and the lexicon, which have already had their say.
    @Test func aLowercaseWordDoesNotBecomeAProperNoun() {
        let context = Self.context(
            composition: "sothi",
            guesses: ["Sotho"],
            ranks: ["sotho": 4000]
        )
        #expect(TypingCandidates.autocorrection(context) == nil)
    }

    /// A capital typed deliberately still gets the checker's proper nouns.
    @Test func aCapitalisedWordMayStillBecomeAProperNoun() {
        let context = Self.context(
            composition: "Sothi",
            guesses: ["Sotho"],
            ranks: ["sotho": 400]
        )
        #expect(TypingCandidates.autocorrection(context) == "Sotho")
    }
}
// MARK: - Emoji

/// The emoji chip is an extra, not a competitor. The three word slots are what
/// the strip is for, and spending one on decoration is a bad trade even when
/// the emoji is right.
@Suite struct EmojiCandidateTests {
    private func context(_ composition: String, emoji: String?) -> TypingCandidates.Context {
        var context = TypingCandidates.Context()
        context.composition = composition
        context.emojiSuggestion = emoji
        context.typedIsEmojiName = emoji != nil
        context.isKnownToChecker = true
        context.isInWordList = true
        return context
    }

    @Test func theEmojiIsAppendedAfterTheWordCandidates() {
        var ctx = context("lol", emoji: "😂")
        ctx.listCompletions = ["lolly", "lollipop"]
        let strip = TypingCandidates.strip(ctx)
        #expect(strip.candidates.last?.kind == .emoji)
        #expect(strip.candidates.last?.text == "😂")
        // Every word candidate that would have been shown is still shown.
        let words = strip.candidates.filter { $0.kind != .emoji }
        #expect(words.count == 2)
        #expect(words.allSatisfy { $0.text != "😂" })
    }

    @Test func aWordWithNoEmojiIsUnchanged() {
        let strip = TypingCandidates.strip(context("ship", emoji: nil))
        #expect(!strip.candidates.contains { $0.kind == .emoji })
    }

    @Test func theSettingRemovesTheChipEntirely() {
        var ctx = context("lol", emoji: "😂")
        ctx.emojiEnabled = false
        #expect(!TypingCandidates.strip(ctx).candidates.contains { $0.kind == .emoji })
    }

    /// Nothing is being typed, so there is no word for an emoji to stand for.
    /// The prediction row is about the *next* word.
    @Test func predictionsNeverCarryAnEmoji() {
        var ctx = context("", emoji: "😂")
        ctx.predictions = ["the", "a"]
        #expect(!TypingCandidates.strip(ctx).candidates.contains { $0.kind == .emoji })
    }

    /// A word with a curated emoji is never autocorrected away.
    ///
    /// Most triggers are informal and absent from the shipped word list, so
    /// without this the keyboard offers 😱 for "omg" and then replaces it with
    /// a dictionary word on the next space — disagreeing with itself, in a way
    /// the user only discovers after sending the message.
    @Test func aWordWithAnEmojiIsNotCorrectedAway() {
        var ctx = context("omg", emoji: "😱")
        ctx.isKnownToChecker = false
        ctx.isInWordList = false
        ctx.systemGuesses = ["org"]
        #expect(TypingCandidates.autocorrection(ctx) == nil)
        #expect(TypingCandidates.strip(ctx).autocorrection == nil)
        // The literal chip exists to warn about a pending replacement, so with
        // nothing pending it does not take a slot either.
        #expect(!TypingCandidates.strip(ctx).candidates.contains { $0.kind == .literal })
    }

    /// The exemption is the *word*, not the setting. Turning the chip off stops
    /// a chip being drawn; it does not make "omg" a typo again.
    @Test func theExemptionSurvivesTheSettingBeingOff() {
        var ctx = context("omg", emoji: "😱")
        ctx.emojiEnabled = false
        ctx.isKnownToChecker = false
        ctx.isInWordList = false
        ctx.systemGuesses = ["org"]
        #expect(TypingCandidates.autocorrection(ctx) == nil)
    }

    /// Offering an emoji does not make a word deliberate: only an emoji's
    /// name or a chat spelling is exempt.
    @Test func anOfferAloneDoesNotStopACorrection() {
        var ctx = context("teh", emoji: "😂")
        ctx.typedIsEmojiName = false
        ctx.isKnownToChecker = false
        ctx.isInWordList = false
        ctx.systemGuesses = ["the"]
        #expect(TypingCandidates.autocorrection(ctx) == "the")
    }

    @Test func twoEmojiShareTheLastSlot() {
        var ctx = context("sad", emoji: "😢")
        ctx.moreEmoji = ["😭", "😞"]
        ctx.listCompletions = ["sadly", "sadness", "saddle"]
        let candidates = TypingCandidates.strip(ctx).candidates
        #expect(candidates.map(\.text) == ["sadly", "sadness", "😢", "😭"])
        #expect(CandidateRowLayout.usesEqualCells(candidates))
        #expect(CandidateRowLayout.maximumCellWidth(of: candidates[0], in: candidates) == .infinity)
        #expect(CandidateRowLayout.maximumCellWidth(of: candidates[3], in: candidates) == CandidateRowLayout.sharedEmojiWidth)
    }

    /// And a genuine typo that happens to be near a trigger is still corrected.
    @Test func aTypoWithNoEmojiIsStillCorrected() {
        var ctx = context("teh", emoji: nil)
        ctx.isKnownToChecker = false
        ctx.isInWordList = false
        ctx.systemGuesses = ["the"]
        #expect(TypingCandidates.autocorrection(ctx) == "the")
    }

    /// The strip is off entirely in a password or code field, and the emoji
    /// must not be the one thing that survives that.
    @Test func aFieldThatRefusesIntelligenceGetsNoEmoji() {
        var ctx = context("lol", emoji: "😂")
        ctx.allowsTypingIntelligence = false
        #expect(TypingCandidates.strip(ctx).candidates.isEmpty)
    }
}

/// A revert deletes a fixed number of characters and types the original in
/// their place, which is only meaningful where the replacement actually is.
struct AppliedCorrectionArmingTests {
    private static let correction = TypingEngine.AppliedCorrection(
        typed: "teh",
        replacement: "the",
        boundary: " "
    )

    /// Immediately after the correction, with it still in front of the cursor.
    @Test func aCorrectionInFrontOfTheCursorIsArmed() {
        #expect(Self.correction.isArmed(documentBefore: "the "))
        #expect(Self.correction.isArmed(documentBefore: "I saw the "))
    }

    /// The cursor has moved on. Reverting here would delete four characters of
    /// unrelated text and insert a word from a paragraph ago.
    @Test func aCorrectionTheCursorHasLeftIsNotArmed() {
        #expect(!Self.correction.isArmed(documentBefore: "the quick brown fox"))
        #expect(!Self.correction.isArmed(documentBefore: "somewhere else entirely"))
        #expect(!Self.correction.isArmed(documentBefore: ""))
    }

    /// The host declining to answer is not permission to delete on faith.
    @Test func anUnansweredContextIsNotArmed() {
        #expect(!Self.correction.isArmed(documentBefore: nil))
    }

    /// The boundary counts. "the" alone is a word the user typed, not the
    /// correction plus the space that applied it.
    @Test func theBoundaryIsPartOfWhatMustStillBeThere() {
        #expect(!Self.correction.isArmed(documentBefore: "the"))
        let punctuated = TypingEngine.AppliedCorrection(
            typed: "teh",
            replacement: "the",
            boundary: "."
        )
        #expect(punctuated.isArmed(documentBefore: "the."))
        #expect(!punctuated.isArmed(documentBefore: "the "))
    }

}

/// A field switch must drop work that still belongs to the previous document.
@MainActor
@Suite(.serialized)
struct TypingEngineDocumentChangeTests {
    @Test func memoryRecoveryRestoresChecksLazily() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty,
            availableLanguages: { ["en_US"] }
        )
        engine.hasMemoryHeadroom = { true }
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        engine.reduceMemoryUsage()
        engine.resumeAfterMemoryPressure()
        #expect(!engine.isMemoryConstrained)
        #expect(checker.prefixesAsked.isEmpty)
        engine.insert("p", document: DocumentSnapshot(before: "help"))
        try await Task.sleep(for: .milliseconds(350))
        #expect(checker.prefixesAsked == ["help"])
        engine.reduceMemoryUsage()
        #expect(checker.releaseCount == 2)
    }

    @Test func memoryPressurePreservesCorrectionUndo() {
        let engine = TypingEngine(
            checker: RecordingSpellChecker(),
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        engine.noteCorrection(typed: "teh", replacement: "the", boundary: " ")
        let undo = engine.pendingRevert
        let strip = engine.strip
        engine.reduceMemoryUsage()
        #expect(engine.pendingRevert == undo)
        #expect(engine.strip == strip)
        #expect(engine.takeRevert(documentBefore: "the ") == undo)
    }

    @Test func memoryPressureCancelsChecksAndPreservesTyping() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        engine.reduceMemoryUsage()
        #expect(engine.composer.text == "hel")
        #expect(checker.releaseCount == 1)
        engine.insert("p", document: DocumentSnapshot(before: "help"))
        try await Task.sleep(for: .milliseconds(350))
        #expect(engine.composer.text == "help")
        #expect(checker.prefixesAsked.isEmpty)
        engine.documentChanged(policy: .allowed)
        engine.reduceMemoryUsage()
        #expect(engine.isMemoryConstrained)
        #expect(checker.releaseCount == 1)
    }

    @Test func lowHeadroomPreventsDictionaryLoading() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty,
            availableLanguages: { Issue.record("Must not load languages under pressure"); return [] }
        )
        engine.hasMemoryHeadroom = { false }
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        try await Task.sleep(for: .milliseconds(350))
        #expect(engine.isMemoryConstrained)
        #expect(checker.prefixesAsked.isEmpty)
        #expect(engine.composer.text == "hel")
    }
    /// The checker blocks the main actor for 50-135 ms on a cold prefix. A
    /// debounce shorter than the interval between ordinary keystrokes starts
    /// that block just before the next finger lands, which is exactly the lag
    /// the debounce is meant to prevent.
    @Test func briskTypingNeverRunsTheCheckerBetweenLetters() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )

        var document = ""
        for character in "hell" {
            document.append(character)
            engine.insert(String(character), document: DocumentSnapshot(before: document))
            try await Task.sleep(for: .milliseconds(120))
        }

        #expect(checker.prefixesAsked.isEmpty)
        try await Task.sleep(for: .milliseconds(300))
        #expect(checker.prefixesAsked == ["hell"])
    }

    @Test func firstKeyDefersSystemDictionariesUntilTheQuietPeriod() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        var languageQueries = 0
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            availableLanguages: {
                languageQueries += 1
                return ["en_US"]
            }
        )
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        #expect(languageQueries == 0)
        #expect(checker.prefixesAsked.isEmpty)
        try await Task.sleep(for: .milliseconds(350))
        #expect(languageQueries == 1)
        #expect(checker.prefixesAsked == ["hel"])
    }

    @Test func hidingKeyboardCancelsCheckerAndClearsTouchPrediction() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: TypingWordList(words: ["hello", "help"], bigrams: [:])
        )
        var weights: [Character: Double] = [:]
        engine.onNextCharacters = { weights = $0 }
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        #expect(!weights.isEmpty)
        engine.suspend()
        #expect(weights.isEmpty)
        #expect(engine.composer.isEmpty)
        try await Task.sleep(for: .milliseconds(350))
        #expect(checker.prefixesAsked.isEmpty)
        #expect(engine.strip.isEmpty)
        // The reused engine must still work when another field appears.
        engine.documentChanged(policy: .allowed)
        engine.insert("wo", document: DocumentSnapshot(before: "wo"))
        try await Task.sleep(for: .milliseconds(350))
        #expect(checker.prefixesAsked == ["wo"])
    }

    /// A key the keyboard took for the wrong one is deleted and typed again.
    /// The second time it is taken as pressed.
    @Test func theLetterAfterADeleteIsTakenAsPressed() {
        let engine = TypingEngine(
            checker: RecordingSpellChecker(),
            learned: LearnedWordStore(containerURL: nil),
            wordList: TypingWordList(words: ["hello", "help"], bigrams: [:])
        )
        var odds: [Character: Double] = [:]
        engine.onNextCharacters = { odds = $0 }
        engine.insert("h", document: DocumentSnapshot(before: "h"))
        engine.insert("e", document: DocumentSnapshot(before: "he"))
        #expect(odds == ["l": 1])
        engine.deleteBackward(document: DocumentSnapshot(before: "h"))
        #expect(odds.isEmpty)
        engine.reconcile(document: DocumentSnapshot(before: "h"))
        #expect(odds.isEmpty)
        engine.insert("e", document: DocumentSnapshot(before: "he"))
        #expect(odds == ["l": 1])
    }

    /// An address or a login is not words, so its keys are where they are drawn.
    @Test func aFieldForAnAddressHasNoExpectedLetter() {
        let engine = TypingEngine(
            checker: RecordingSpellChecker(),
            learned: LearnedWordStore(containerURL: nil),
            wordList: TypingWordList(words: ["hello"], bigrams: [:])
        )
        var odds: [Character: Double] = [:]
        engine.onNextCharacters = { odds = $0 }
        engine.documentChanged(policy: .resolve(isSecureTextEntry: false, contentType: nil, keyboardType: .emailAddress))
        engine.insert("h", document: DocumentSnapshot(before: "h"))
        #expect(odds.isEmpty)
    }

    /// Its first question loads the system's dictionaries, which waits for
    /// more than the pause between two words.
    @Test func theCheckerLoadsOnlyOnceTheHandRests() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        checker.isLoaded = false
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty,
            availableLanguages: { ["en_US"] }
        )
        engine.hasMemoryHeadroom = { true }
        engine.checkerLoadPeriod = .milliseconds(500)
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        try await Task.sleep(for: .milliseconds(450))
        #expect(checker.loads == 0)
        engine.insert("k", document: DocumentSnapshot(before: "helk"))
        try await Task.sleep(for: .milliseconds(1200))
        #expect(checker.loads == 1)
        #expect(checker.prefixesAsked == ["helk"])

        // A rest after the word does as well, and once is enough.
        checker.isLoaded = false
        engine.resetComposition(document: DocumentSnapshot(before: "helk "))
        #expect(checker.loads == 1)
        try await Task.sleep(for: .milliseconds(900))
        #expect(checker.loads == 2)
        engine.resetComposition(document: DocumentSnapshot(before: "helk  "))
        try await Task.sleep(for: .milliseconds(900))
        #expect(checker.loads == 2)
    }

    /// Asking the system checker holds the keyboard up, so it is not asked
    /// what the row has no room for or what a correct word might have been.
    @Test func theCheckerIsAskedOnlyWhatCanShow() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        checker.known = ["the"]
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: TypingWordList(words: ["there", "they", "them", "then", "these", "theme"], bigrams: [:]),
            availableLanguages: { ["en_US"] }
        )
        engine.hasMemoryHeadroom = { true }
        engine.insert("the", document: DocumentSnapshot(before: "the"))
        try await Task.sleep(for: .milliseconds(400))
        #expect(checker.prefixesAsked.isEmpty)
        #expect(checker.guessesAsked.isEmpty)
        engine.insert("k", document: DocumentSnapshot(before: "thek"))
        try await Task.sleep(for: .milliseconds(400))
        #expect(checker.prefixesAsked == ["thek"])
        #expect(checker.guessesAsked == ["thek"])
    }

    /// A word of ours with little to go on with still gets the system's words
    /// for the rest of the row, and nobody asks how else it might be spelled.
    /// So does one whose own continuations the user has blocked.
    @Test func aShortRowIsFilledByTheChecker() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        checker.known = ["the"]
        checker.completionsByPrefix = ["the": ["theatre"]]
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: TypingWordList(words: ["there", "they", "them", "then"], bigrams: [:]),
            availableLanguages: { ["en_US"] }
        )
        engine.hasMemoryHeadroom = { true }
        for word in ["they", "them"] { engine.block(word) }
        engine.insert("the", document: DocumentSnapshot(before: "the"))
        try await Task.sleep(for: .milliseconds(400))
        #expect(checker.prefixesAsked == ["the"])
        #expect(checker.guessesAsked.isEmpty)
        #expect(engine.strip.candidates.contains { $0.text == "theatre" })
    }

    /// A row our own words filled once may be short after another word.
    @Test func aRowThatIsShortAfterAnotherWordIsAskedAboutAgain() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        let swears = KeyboardPreferences.suggestSwearWords
        defer {
            KeyboardPreferences.typingSuggestionsEnabled = suggestions
            KeyboardPreferences.suggestSwearWords = swears
        }
        KeyboardPreferences.typingSuggestionsEnabled = true
        KeyboardPreferences.suggestSwearWords = false
        let checker = RecordingSpellChecker()
        checker.known = ["the"]
        checker.completionsByPrefix = ["the": ["theatre"]]
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: TypingWordList(words: ["there", "they", "them"], bigrams: [:]),
            availableLanguages: { ["en_US"] }
        )
        engine.hasMemoryHeadroom = { true }
        engine.offensive = .parse("en\tswear\tsee them")
        engine.insert("the", document: DocumentSnapshot(before: "the"))
        try await Task.sleep(for: .milliseconds(400))
        #expect(checker.prefixesAsked.isEmpty)
        engine.resetComposition(document: DocumentSnapshot(before: "see "))
        engine.insert("the", document: DocumentSnapshot(before: "see the"))
        try await Task.sleep(for: .milliseconds(400))
        #expect(checker.prefixesAsked == ["the"])
        #expect(engine.strip.candidates.contains { $0.text == "theatre" })
    }

    @Test func aFingerOnTheKeysPutsOffLoadingTheChecker() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        checker.isLoaded = false
        let engine = TypingEngine(
            checker: checker, learned: LearnedWordStore(containerURL: nil), wordList: .empty,
            availableLanguages: { ["en_US"] }
        )
        engine.hasMemoryHeadroom = { true }
        engine.checkerLoadPeriod = .milliseconds(50)
        var isTouched = true
        engine.isTouched = { isTouched }
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        try await Task.sleep(for: .milliseconds(600))
        #expect(checker.loads == 0)
        isTouched = false
        try await Task.sleep(for: .milliseconds(400))
        #expect(checker.loads == 1)
    }

    /// The tap after a swiped word starts the next one.
    @Test func aSwipedWordMovesTheExpectedLetterOn() {
        let engine = TypingEngine(
            checker: RecordingSpellChecker(),
            learned: LearnedWordStore(containerURL: nil),
            wordList: TypingWordList(words: ["see", "you", "tomorrow"], bigrams: ["see": ["you"], "you": ["tomorrow"]])
        )
        var odds: [Character: Double] = [:]
        engine.onNextCharacters = { odds = $0 }
        engine.resetComposition(document: DocumentSnapshot(before: "see "))
        let likeliest = { odds.max { $0.value < $1.value }?.key }
        #expect(likeliest() == "y")
        for before in ["see ", "see you "] {
            engine.noteSwipeWord("you", alternates: [], documentBefore: before)
            #expect(likeliest() == "t", "\(before)")
        }
        // English says nothing about the next Spanish letter, and is asked
        // again when it comes back.
        let english = engine.layout
        engine.layout = TypingLayout(
            id: "es", shortName: "ES", displayName: "Español", flag: "🇪🇸", checkerLanguage: "es_ES",
            rows: ["qwertyuiop", "asdfghjklñ", "zxcvbnm"], alphabet: "abcdefghijklmnñopqrstuvwxyz"
        )
        #expect(odds.isEmpty)
        engine.layout = english
        #expect(likeliest() == "t")
    }

    @Test func swipingRetiresThePreviousTypedWordsCheck() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        engine.noteSwipeWord("world", alternates: ["world", "word"])
        let alternates = engine.strip
        try await Task.sleep(for: .milliseconds(350))
        #expect(checker.prefixesAsked.isEmpty)
        #expect(engine.strip == alternates)
    }
    /// The host reports every keystroke back. Working the strip out again for
    /// it cost a second pass and restarted the checker's pause.
    @Test func theHostsEchoOfAKeystrokeDoesNotRestartTheCheck() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty,
            availableLanguages: { ["en_US"] }
        )
        var published = 0
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        engine.onStrip = { _ in published += 1 }
        engine.reconcile(document: DocumentSnapshot(before: "hel"))
        #expect(published == 0)
        for _ in 0..<200 where checker.prefixesAsked.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(checker.prefixesAsked == ["hel"])
        // An answer has landed, and an echo after it changes nothing either.
        engine.reconcile(document: DocumentSnapshot(before: "hel"))
        try await Task.sleep(for: .milliseconds(350))
        #expect(checker.prefixesAsked == ["hel"])
    }

    /// Only an echo is skipped. A cursor moved to another word is news.
    @Test func aMovedCursorIsStillReconciled() {
        let engine = TypingEngine(
            checker: RecordingSpellChecker(),
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        defer { engine.suspend() }
        engine.insert("hel", document: DocumentSnapshot(before: "say hel"))
        engine.reconcile(document: DocumentSnapshot(before: "say "))
        #expect(engine.composer.text.isEmpty)
    }

    @Test func disablingSuggestionsRetiresThePendingChecker() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let checker = RecordingSpellChecker()
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        KeyboardPreferences.typingSuggestionsEnabled = false
        engine.reconcile(document: DocumentSnapshot(before: "hel"))
        try await Task.sleep(for: .milliseconds(350))
        #expect(checker.prefixesAsked.isEmpty)
        #expect(engine.strip.isEmpty)
    }
    /// Distinctive so a leaked publication cannot be mistaken for a word-list hit.
    private static let staleCompletion = "hellofromoldfield"

    @MainActor
    private final class RecordingSpellChecker: SpellChecking {
        private(set) var releaseCount = 0
        func releaseMemory() { releaseCount += 1 }
        var completionsByPrefix: [String: [String]] = [:]
        private(set) var prefixesAsked: [String] = []

        func completions(for prefix: String, language: String) -> [String] {
            prefixesAsked.append(prefix)
            return completionsByPrefix[prefix] ?? []
        }

        var known: Set<String> = []
        var isLoaded = true
        private(set) var loads = 0
        func load(language: String) {
            loads += 1
            isLoaded = true
        }
        private(set) var guessesAsked: [String] = []
        func guesses(for word: String, language: String) -> [String] {
            guessesAsked.append(word)
            return []
        }
        func isKnown(_ word: String, language: String) -> Bool { known.contains(word) }
    }

    /// The checker is asked only after the hand pauses. Switching fields in that
    /// window used to let the previous composition's completions arrive in the
    /// next field, because `documentChanged` reset the strip but left the
    /// deferred task and its generation standing.
    @Test func aFieldSwitchDropsAPendingCheck() async throws {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true

        let checker = RecordingSpellChecker()
        checker.completionsByPrefix = ["hel": [Self.staleCompletion]]
        let engine = TypingEngine(
            checker: checker,
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        var published: [TypingStrip] = []
        engine.onStrip = { published.append($0) }

        engine.insert("hel", document: DocumentSnapshot(before: "hel"))
        #expect(engine.composer.text == "hel")

        engine.documentChanged(policy: .allowed)
        #expect(engine.composer.isEmpty)
        #expect(engine.strip.isEmpty)
        #expect(engine.pendingSwipeWord == nil)
        let publishedThroughChange = published.count

        // Longer than `checkerQuietPeriod` (~250 ms), so a task that was not
        // cancelled would have asked the checker and published by now.
        try await Task.sleep(for: .milliseconds(350))

        #expect(checker.prefixesAsked.isEmpty)
        #expect(engine.strip.isEmpty)
        #expect(published.dropFirst(publishedThroughChange).isEmpty)
        #expect(!published.contains { strip in
            strip.candidates.contains { $0.text == Self.staleCompletion }
        })
    }

    @Test func lateLexiconDeliveryRefreshesTheWordAlreadyOnScreen() {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let engine = TypingEngine(
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        defer { engine.suspend() }

        engine.insert("omw", document: DocumentSnapshot(before: "omw"))
        #expect(engine.strip.autocorrection == nil)

        engine.installLexicon([
            TypingEngine.LexiconEntry(userInput: "omw", documentText: "On my way!"),
        ])

        #expect(engine.strip.autocorrection == "On my way!")
    }

    @Test func refreshedCustomVocabularyUpdatesTheWordAlreadyOnScreen() {
        let suggestions = KeyboardPreferences.typingSuggestionsEnabled
        defer { KeyboardPreferences.typingSuggestionsEnabled = suggestions }
        KeyboardPreferences.typingSuggestionsEnabled = true
        let engine = TypingEngine(
            learned: LearnedWordStore(containerURL: nil),
            wordList: .empty
        )
        defer { engine.suspend() }
        engine.installCustomVocabulary("")

        engine.insert("kani", document: DocumentSnapshot(before: "kani"))
        #expect(!engine.strip.candidates.contains { $0.text == "Kanishk" })

        engine.installCustomVocabulary("Kanishk")

        #expect(engine.strip.candidates.contains { $0.text == "Kanishk" })
    }
}
