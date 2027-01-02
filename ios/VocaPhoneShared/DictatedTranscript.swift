import Foundation

/// Everything that happens to a transcript between the model returning it and
/// the record that the keyboard inserts from.
///
/// One funnel rather than four call sites, because the *order* is load-bearing
/// and was previously only implicit:
///
/// 1. Sanitize. The later stages capitalize sentences and add terminators, and
///    doing that to `[BLANK_AUDIO]` only makes it look more like something the
///    user meant to say. Then the hallucination guard: a transcript that is
///    nothing but a stock phrase ("Thank you.") over a recording the voice
///    activity detector heard no speech in is dropped (`HallucinationGuard`).
///    `speech` is that detector's answer; `.unchecked`, the default, never
///    drops anything. Every style, `raw` included: like a marker, it is not
///    something the user said.
/// 2. Chinese script, when the user picked Traditional. Before every stage
///    that reads words, so repair, custom vocabulary and snippets all see the
///    characters the user writes — a custom 軟體 is never compared with the
///    model's 软件. Every route and every style, `raw` included: it is a
///    choice of writing system, not an edit. Serbian in Latin letters
///    (``SerbianLatin``), when that is on, is the same kind of choice and
///    happens here too.
/// 3. Repair — the one stage allowed to change the words, and only when the
///    user has left Clean up speech on. It runs before styling because it is
///    what puts the sentence boundaries *there*: styling capitalizes and
///    terminates around boundaries, and cannot find one that is missing.
///    Never for `raw`, which promises the model's own output. First, spoken
///    self-corrections of the same kind ("Tuesday, um, no, Wednesday" →
///    "Wednesday"; `SpokenCorrections`), in English: before repair, whose
///    filler removal takes the commas that set the cue off. In English it
///    also joins a sentence split at a thinking pause (``FalseStopRepair``,
///    step 3b), unless `pauseStopRepair` is off; the user's own words keep
///    their capital there.
/// 3a. Spoken punctuation, when on: "comma", "question mark", "new line" and
///    the rest written as the mark or break they name (`SpokenPunctuation`).
///    Before repair, so repair counts the sentences the speaker named and
///    does not end "is it ready question mark see you then" with a question
///    mark of its own, nor "is it ready new line" with "new line?". English
///    only, never for `raw`. A dictated break splits the text into lines, and
///    repair, grammar and style each finish every line on its own, since all
///    three read a dictation as one line of sentences.
/// 3c. Spoken lists and "scratch that", when "Format spoken lists and
///    commands" is on (`SpokenLists`): a "scratch that" removes the sentence
///    before it, and "first … second …", "number one …", "bullet point …"
///    split into one line per item, which repair, grammar and style then
///    finish line by line. After spoken punctuation, so a dictated mark can
///    set a command or a marker off; English only, never for `raw`. The
///    lines are numbered or bulleted last, just before snippets expand.
/// 4. Grammar — the optional "Fix grammar (English)" model, after repair
///    because it reads the sentences repair has finished and was trained on
///    punctuated text, and before style so the styler capitalizes and
///    terminates whatever words it settled on. Only for on-device transcripts
///    (a gateway has its own pipeline), never for `raw`, and only for English.
///    It may not touch a custom vocabulary word, a learned word or a snippet
///    trigger; `ProtectedSpans` are masked inside the stage.
/// 5. Style — but only for transcripts produced on this device. A gateway has
///    already applied the writing style the session asked for, and applying it
///    twice is how "Hello." becomes "Hello.." on one route and not the other.
///    Gateway text gets one thing from this step: the English pronoun "I"
///    (``PronounCasing``), which the gateway's styles do not write and the
///    on-device styler does. Not for `raw` or `veryCasual`, which keep "i".
///    On either route only in English: "i" is an article in Italian.
/// 6. Custom vocabulary. After styling, so the user's own capitalization of
///    a name is the last word on it rather than something sentence case
///    overrides; before spoken emoji and digits, which could otherwise turn
///    part of a term into a glyph. Every route, because only Whisper can be
///    prompted with the list. Never for `raw`. The user's replacements first
///    ("get hub" → "GitHub"), exact and in any language; then custom words,
///    which leave a replacement's text alone. One-letter slips and sound-alikes
///    are corrected only in English text; other languages get spacing and
///    case. `lowConfidenceWords` is what the engine was unsure of, or nil when
///    it does not say (`RecognitionConfidence`). Then the terms from the text
///    around the cursor (`ContextTerms.correct`): exact letter matches only,
///    after the user's own lists so their spelling wins.
/// 7. Spoken emoji. After styling, because the styler has to see "emoji" as
///    an ordinary word to capitalize and terminate around it; before digits,
///    because the table's keys are words — "hundred emoji" is 💯, and once
///    digit conversion has made it "100 emoji" there is no key left to find.
///    Applies whichever route produced the transcript: unlike styling, no
///    gateway has done it already.
/// 8. Digits. After styling, never before: the styler capitalizes the first
///    letter of a sentence, so a sentence already reduced to "20 people came"
///    would have it look past the digits and capitalize "People". With
///    `smallNumbersAsWords` (Spell out one to nine), newspaper style: one to
///    nine stay words unless a unit, a numbering word or a large partner makes
///    them a figure, and in English text a lone figure the engine wrote for
///    one of them becomes the word (`NumberWriting`); never for `raw`.
/// 9. Snippet expansion, last of all. A trigger's expansion is literal text
///    the user wrote themselves — an email address, a signature — and must
///    not be run back through capitalization or digit conversion. Trigger
///    matching is case-insensitive, so it still fires however styling left
///    the source text cased.
enum DictatedTranscript {
    static func finished(
        _ raw: String?,
        style: WritingStyle,
        language: String = "auto",
        styledUpstream: Bool = false,
        speech: HallucinationGuard.Speech = .unchecked,
        repairSpeech: Bool,
        spokenPunctuation: Bool = false,
        spokenLists: Bool = false,
        numbersAsDigits: Bool,
        smallNumbersAsWords: Bool = false,
        spokenEmoji: Bool,
        chineseScript: ChineseScript = .unchanged,
        serbianLatin: Bool = false,
        snippets: [Snippet] = SnippetStore.snippets,
        snippetExpander: SnippetExpanding = SnippetExpander(),
        vocabulary: [String] = CustomVocabulary.terms(LocalTranscriptionPreferences.customVocabulary),
        replacements: [WordReplacement] = LocalTranscriptionPreferences.replacements,
        lowConfidenceWords: Set<String>? = nil,
        isDictionaryWord: @escaping (String) -> Bool = EnglishWords.contains,
        grammar: (any GrammarStage)? = nil,
        learnedWords: [String] = [],
        contextTerms: [String] = [],
        pauseStopRepair: Bool = KeyboardPreferences.pauseStopRepair,
        hinglish: Bool = KeyboardPreferences.hinglish,
        tagger: @escaping () -> PosTagger? = { PosTagger.bundled() }
    ) -> String {
        var cleaned = TraditionalChinese.apply(
            HallucinationGuard.filter(TranscriptSanitizer.clean(raw), speech: speech, language: language),
            script: chineseScript, language: language
        )
        let latin = serbianLatin ? SerbianLatin.apply(cleaned, language: language) : cleaned
        if latin != cleaned {
            // What was converted is Serbian, whatever the model called it: in
            // Latin letters "To je to i to" would pass for English below. Words
            // the user saved in Cyrillic match it in Latin letters too.
            return finished(
                latin,
                style: style,
                language: "sr",
                styledUpstream: styledUpstream,
                repairSpeech: repairSpeech,
                spokenPunctuation: spokenPunctuation,
                spokenLists: spokenLists,
                numbersAsDigits: numbersAsDigits,
                smallNumbersAsWords: smallNumbersAsWords,
                spokenEmoji: spokenEmoji,
                snippets: snippets + snippets.compactMap { snippet in
                    let trigger = SerbianLatin.latin(snippet.trigger)
                    return trigger == snippet.trigger
                        ? nil : Snippet(id: snippet.id, trigger: trigger, expansion: snippet.expansion)
                },
                snippetExpander: snippetExpander,
                vocabulary: vocabulary + vocabulary.map(SerbianLatin.latin).filter { !vocabulary.contains($0) },
                replacements: replacements + replacements.compactMap { replacement in
                    let heard = SerbianLatin.latin(replacement.heard)
                    return heard == replacement.heard
                        ? nil : WordReplacement(id: replacement.id, heard: heard, written: replacement.written)
                },
                lowConfidenceWords: lowConfidenceWords,
                isDictionaryWord: isDictionaryWord,
                grammar: grammar,
                learnedWords: learnedWords,
                contextTerms: contextTerms,
                pauseStopRepair: pauseStopRepair,
                hinglish: hinglish,
                tagger: tagger
            )
        }
        // Before styling, so the style applies to the Latin words. Hindi in
        // Latin letters then takes Latin punctuation (``SentencePunctuation``).
        if hinglish, HinglishRomanizer.applies(to: language) {
            cleaned = HinglishRomanizer.romanize(cleaned)
        }
        let pauseStops: FalseStopRepair.Lexicon?
        if pauseStopRepair {
            // Repair runs once per dictated line; the tagger still loads once.
            var loaded: PosTagger??
            pauseStops = FalseStopRepair.Lexicon(
                isKnownWord: isDictionaryWord,
                userWords: userWords(vocabulary + WordReplacements.hintTargets(replacements) + learnedWords),
                tagger: {
                    if let loaded { return loaded }
                    let found = tagger()
                    loaded = .some(found)
                    return found
                }
            )
        } else {
            pauseStops = nil
        }
        let dictation = spokenPunctuation && style != .raw
            && TranscriptRepair.isEnglish(cleaned, language: language, isDictionaryWord: isDictionaryWord)
            ? SpokenPunctuation.dictate(cleaned)
            : (text: cleaned, marks: [])
        let shaped = spokenLists && style != .raw
            && TranscriptRepair.isEnglish(cleaned, language: language, isDictionaryWord: isDictionaryWord)
            ? SpokenLists.shape(dictation.text)
            : (text: dictation.text, layout: nil)
        let dictated = shaped.text
        let layout = shaped.layout
        // A full stop the speaker named on an item is theirs to keep.
        let namedStops = layout == nil ? [] : SpokenPunctuation.namedStopLines(dictation.marks, in: dictated)
        // A dictated break or a list item is a line of its own for repair,
        // grammar and style, which each read a dictation as one line.
        let byLine = spokenPunctuation || layout != nil
        func repair(_ line: String) -> String {
            TranscriptRepair.apply(
                SpokenCorrections.resolve(line, language: language, isDictionaryWord: isDictionaryWord),
                language: language,
                pauseStops: pauseStops
            )
        }
        let repaired = repairSpeech && style != .raw
            ? (byLine ? SpokenPunctuation.eachLine(dictated, repair) : repair(dictated))
            : dictated
        func correctAndStyle(_ line: String) -> String {
            let corrected = if let grammar, !styledUpstream, style != .raw,
                TranscriptRepair.isEnglish(line, language: language, isDictionaryWord: isDictionaryWord)
            {
                grammar.correct(
                    line, keeping: grammarKeeps(vocabulary: vocabulary + learnedWords, snippets: snippets)
                )
            } else {
                line
            }
            if !styledUpstream {
                return TranscriptStyler.apply(
                    corrected, style: style, language: language,
                    capitalizesPronoun: TranscriptRepair.isEnglish(
                        corrected, language: language, isDictionaryWord: isDictionaryWord
                    )
                )
            }
            // Gateway text gets one thing from this step: the pronoun "I".
            if style != .raw, style != .veryCasual,
               TranscriptRepair.isEnglish(corrected, language: language, isDictionaryWord: isDictionaryWord)
            {
                return PronounCasing.capitalizingPronoun(corrected)
            }
            return corrected
        }
        let finishedLines = byLine
            ? SpokenPunctuation.eachLine(repaired, correctAndStyle)
            : correctAndStyle(repaired)
        // Each item opens on a capital, as the gateway's styles do not know it
        // is a line of its own; before the vocabulary, so a saved "iPhone" wins.
        let lines = if let layout, style != .veryCasual {
            SpokenLists.capitalizingItems(finishedLines, layout: layout)
        } else {
            finishedLines
        }
        // A mark the speaker named is not a guess for repair or a style to
        // rewrite: each goes back on its word, as named.
        let styled = SpokenPunctuation.reassert(
            dictation.marks,
            in: lines,
            capitalizing: style != .veryCasual && lines.first(where: \.isLetter)?.isUppercase == true
        )
        // Never for `raw`, on the same grounds as repair: raw promises the
        // model's own output, and a glyph is not something the model said.
        let spelled = style != .raw
            ? spell(
                styled,
                language: language,
                snippets: snippets,
                vocabulary: vocabulary,
                replacements: replacements,
                lowConfidenceWords: lowConfidenceWords,
                isDictionaryWord: isDictionaryWord
            )
            : styled
        let contextSpelled = style != .raw && !contextTerms.isEmpty
            ? ContextTerms.correct(
                spelled,
                terms: contextTerms,
                // The user's own lists win: neither a custom word nor what a
                // replacement writes is respelled the field's way.
                vocabulary: vocabulary + WordReplacements.hintTargets(replacements),
                isDictionaryWord: isDictionaryWord,
                protectedRanges: SnippetExpander.triggerRanges(in: spelled, using: snippets)
            )
            : spelled
        let emojified = spokenEmoji && style != .raw
            ? SpokenEmoji.glyphs(in: contextSpelled, language: language)
            : contextSpelled
        // Read before styling: which words after a figure were lowercase.
        let lowercase = NumberWriting.lowercaseAfterFigures(in: cleaned)
        let digited = numbersAsDigits
            ? numbers(
                emojified,
                snippets: snippets,
                smallNumbersAsWords: smallNumbersAsWords,
                figuresAsWords: smallNumbersAsWords && style != .raw
                    && TranscriptRepair.isEnglish(emojified, language: language, isDictionaryWord: isDictionaryWord),
                capitalizingSentenceStarts: style != .veryCasual,
                wasLowercase: { word in
                    lowercase.contains(word) && !vocabulary.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
                }
            )
            : emojified
        // Last before the snippets expand, so no stage reads "1." as a
        // sentence or a figure, and a snippet's own lines are not items.
        let listed = layout.map { SpokenLists.mark(digited, layout: $0, keepingStops: namedStops) } ?? digited
        return snippetExpander.expand(in: listed, using: snippets)
    }

    /// Step 8, with every snippet trigger masked while the numbers are
    /// written, as Android's `SnippetExpander.protect` does: a trigger such as
    /// "2 ideas" or "two ideas" must reach the expander exactly as saved.
    private static func numbers(
        _ text: String,
        snippets: [Snippet],
        smallNumbersAsWords: Bool,
        figuresAsWords: Bool,
        capitalizingSentenceStarts: Bool,
        wasLowercase: (String) -> Bool
    ) -> String {
        let ranges = SnippetExpander.triggerRanges(in: text, using: snippets)
        var masked = text
        for (index, range) in ranges.enumerated().reversed() {
            masked.replaceSubrange(range, with: "\u{E100}\(index)\u{E101}")
        }
        var digited = SpokenNumbers.digits(in: masked, smallNumbersAsWords: smallNumbersAsWords)
        if figuresAsWords {
            digited = NumberWriting.wordsForFigures(
                in: digited, capitalizingSentenceStarts: capitalizingSentenceStarts, wasLowercase: wasLowercase
            )
        }
        guard !ranges.isEmpty, let placeholder = try? NSRegularExpression(pattern: "\u{E100}(\\d+)\u{E101}") else {
            return digited
        }
        let ns = digited as NSString
        var restored = ""
        var copied = 0
        for match in placeholder.matches(in: digited, range: NSRange(location: 0, length: ns.length)) {
            restored += ns.substring(with: NSRange(location: copied, length: match.range.location - copied))
            let index = Int(ns.substring(with: match.range(at: 1))) ?? -1
            restored += ranges.indices.contains(index)
                ? String(text[ranges[index]])
                : ns.substring(with: match.range)
            copied = match.range.upperBound
        }
        return restored + ns.substring(from: copied)
    }

    /// Step 6: the user's replacements, then their custom words.
    static func spell(
        _ text: String,
        language: String,
        snippets: [Snippet],
        vocabulary: [String],
        replacements: [WordReplacement],
        lowConfidenceWords: Set<String>?,
        isDictionaryWord: (String) -> Bool
    ) -> String {
        // A trigger replaced or corrected into a term would never expand.
        // Found by the expander's own pattern, so exactly what it will match.
        let triggers = SnippetExpander.triggerRanges(in: text, using: snippets)
        let replaced = WordReplacements.apply(text, replacements: replacements, protectedRanges: triggers)
        guard !vocabulary.isEmpty else { return replaced.text }
        let protected = replaced.written.isEmpty
            ? triggers
            : SnippetExpander.triggerRanges(in: replaced.text, using: snippets) + replaced.written
        // The word list that keeps a real word from being taken for a near
        // miss is English; in any other language nothing would.
        let english = TranscriptRepair.isEnglish(
            replaced.text, language: language, isDictionaryWord: isDictionaryWord
        )
        return VocabularyCorrection.apply(
            replaced.text,
            terms: vocabulary,
            isDictionaryWord: isDictionaryWord,
            protectedRanges: protected,
            nearMisses: english,
            lowConfidenceWords: lowConfidenceWords
        )
    }

    /// Every word of the user's vocabulary, learned words and snippet
    /// triggers, which grammar may not change, less the function words of a
    /// vocabulary phrase. A keep is a word no check may touch, so "Bank of
    /// America" in the vocabulary used to keep "of", and "I should of known"
    /// was never fixed again. A one-word term is kept whatever it is: the user
    /// asked for that word.
    ///
    /// A snippet trigger keeps every word: dictation's grammar runs before the
    /// snippets expand, and a trigger it changed ("we was" to "we were") would
    /// no longer match.
    static func grammarKeeps(vocabulary: [String], snippets: [Snippet]) -> Set<String> {
        var keeps = Set<String>()
        for phrase in vocabulary {
            let words = keepWords(phrase)
            if words.count == 1 {
                keeps.formUnion(words)
            } else {
                keeps.formUnion(words.filter { !phraseFunctionWords.contains($0.replacingOccurrences(of: "’", with: "'")) })
            }
        }
        for snippet in snippets { keeps.formUnion(keepWords(snippet.trigger)) }
        return keeps
    }

    /// Every word of the user's own lists, lowercased, for step 3b: a word
    /// the user wrote is never lowercased after a joined stop.
    static func userWords(_ phrases: [String]) -> Set<String> {
        var words = Set<String>()
        for phrase in phrases { words.formUnion(keepWords(phrase)) }
        return words
    }

    private static func keepWords(_ phrase: String) -> [String] {
        phrase
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" })
            .map { $0.lowercased() }
    }

    /// Words a phrase in the vocabulary does not make the user's own: the small closed classes (articles, prepositions, pronouns,
    /// auxiliaries, conjunctions) the rules and the model exist to correct.
    /// As `PHRASE_FUNCTION_WORDS` in android/.../core/DictatedTranscript.kt.
    static let phraseFunctionWords: Set<String> = [
        "a", "an", "the", "of", "to", "in", "on", "at", "by", "for", "with", "from", "into", "onto",
        "about", "over", "under", "up", "down", "out", "off", "than", "then", "as", "and", "or", "but",
        "nor", "so", "if", "that", "this", "these", "those", "there", "their", "they're", "its", "it's",
        "i", "me", "my", "you", "your", "you're", "he", "him", "his", "she", "her", "it", "we", "us",
        "our", "they", "them", "is", "are", "was", "were", "be", "been", "being", "am", "do", "does",
        "did", "have", "has", "had", "will", "would", "can", "could", "shall", "should", "may", "might",
        "must", "not", "no", "who", "whom", "whose", "which", "what", "when", "where", "how", "why",
    ]
}

// MARK: - Off the caller's actor

extension DictatedTranscript {
    /// Runs one pass of the funnel off the caller's actor, so the app keeps
    /// drawing meanwhile. Throws if the caller was cancelled while it ran. A
    /// caller about to deliver the text checks once more on its own actor: a
    /// cancel can still land before it resumes.
    static func offCaller(_ pass: @escaping @Sendable () -> String) async throws -> String {
        let text = await Task.detached(priority: .userInitiated, operation: pass).value
        try Task.checkCancellation()
        return text
    }

    /// The funnel with Fix grammar and without it, side by side. Both are in
    /// hand when this returns, so a record is written once, with both.
    static func offCaller(
        corrected: @escaping @Sendable () -> String,
        uncorrected: @escaping @Sendable () -> String
    ) async throws -> (corrected: String, uncorrected: String) {
        async let without = offCaller(uncorrected)
        let with = try await offCaller(corrected)
        return (with, try await without)
    }
}
