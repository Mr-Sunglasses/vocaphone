package com.vocahq.vocaphone.core

import com.vocahq.vocaphone.writing.PosTagger

/**
 * Everything that happens to a transcript between the model returning it and
 * the record the keyboard inserts from.
 *
 * One funnel rather than three call sites, because the *order* is load-bearing
 * and was previously only implicit:
 *
 * 1. Sanitize. The later stages capitalize sentences and add terminators, and
 *    doing that to `[BLANK_AUDIO]` only makes it look more like something the
 *    user meant to say. Then the hallucination guard: a transcript that is
 *    nothing but a stock phrase ("Thank you.") over a recording that held no
 *    speech is dropped ([HallucinationGuard]). `speech` is what the recording
 *    says; `UNCHECKED`, the default, never drops anything. Every style, `RAW`
 *    included: like a marker, it is not something the user said.
 * 2. Chinese script, when the user picked Traditional. Before every stage
 *    that reads words, so repair, custom vocabulary and snippets all see the
 *    characters the user writes — a custom 軟體 is never compared with the
 *    model's 软件. Every route and every style, `RAW` included: it is a choice
 *    of writing system, not an edit.
 * 3. Repair — the one stage allowed to change the words, and only when the user
 *    has left Clean up speech on. First, spoken self-corrections of the same
 *    kind ("Tuesday, um, no, Wednesday" → "Wednesday"; [SpokenCorrections]),
 *    in English: before repair, whose filler removal takes the commas that
 *    set the cue off. It runs before styling because it is what
 *    puts the sentence boundaries *there*: styling capitalizes and terminates
 *    around boundaries, and cannot find one that is missing. Never for `RAW`,
 *    which promises the model's own output. In English it also joins a
 *    sentence split at a thinking pause ([FalseStopRepair], step 3b), unless
 *    `pauseStopRepair` is off; the user's own words keep their capital there.
 *    `posTagger` is called at most once, and only if a rule needs the tagger.
 * 3a. Spoken punctuation, when on: "comma", "question mark", "new line" and
 *    the rest written as the mark or break they name ([SpokenPunctuation]).
 *    Before repair, so repair counts the sentences the speaker named and
 *    does not end "is it ready question mark see you then" with a question
 *    mark of its own, nor "is it ready new line" with "new line?". English
 *    only, never for `RAW`. A dictated break splits the text into lines, and
 *    repair, grammar and style each finish every line on its own, since all
 *    three read a dictation as one line of sentences.
 * 3c. Spoken lists and "scratch that", when "Format spoken lists and
 *    commands" is on ([SpokenLists]): a "scratch that" removes the sentence
 *    before it, and "first … second …", "number one …", "bullet point …"
 *    split into one line per item, which repair, grammar and style then
 *    finish line by line. After spoken punctuation, so a dictated mark can
 *    set a command or a marker off; English only, never for `RAW`. The
 *    lines are numbered or bulleted last, just before snippets expand.
 * 4. Grammar — the optional "Fix grammar (English)" model, after repair
 *    because it reads the sentences repair has finished and its model was
 *    trained on punctuated text, and before style so the styler capitalizes
 *    and terminates whatever words it settled on. Only for on-device
 *    transcripts (a gateway has its own pipeline), never for `RAW`, and only
 *    for English. It may not touch a custom vocabulary word or a snippet
 *    trigger; [ProtectedSpans] are masked inside the stage.
 * 5. Style — but only for transcripts produced on this device. A gateway has
 *    already applied the writing style the session asked for, and applying it
 *    twice is how "Hello." becomes "Hello.." on one route and not the other.
 *    Gateway text gets one thing from this step: the English pronoun "I"
 *    ([PronounCasing]), which the gateway's styles do not write and the
 *    on-device styler does. Not for `RAW` or `VERY_CASUAL`, which keep "i".
 *    On either route only in English: "i" is an article in Italian.
 * 6. Custom vocabulary — after styling, so the user's own capitalization of a
 *    name is the last word on it; before spoken emoji and digits. Every route,
 *    because only Whisper can be prompted with the list. Never for `RAW`. The
 *    user's replacements first ("get hub" → "GitHub"), exact and in any
 *    language; then custom words, which leave a replacement's text alone.
 *    One-letter slips and sound-alikes are corrected only in English text;
 *    other languages get spacing and case. `lowConfidenceWords` is what the
 *    engine was unsure of, or null when it does not say ([RecognitionConfidence]).
 *    Then the terms from the text around the cursor ([ContextTerms.correct]):
 *    exact letter matches only, after the user's own lists so their spelling
 *    wins.
 * 7. Spoken emoji — after styling, because the styler has to see "emoji" as an
 *    ordinary word to capitalize and terminate around it; before digits,
 *    because the table's keys are words — "hundred emoji" is 💯, and once
 *    digit conversion has made it "100 emoji" there is no key left to find.
 *    Applies whichever route produced the transcript: unlike styling, no
 *    gateway has done it already.
 * 8. Digits — after styling, so sentence capitalization can still see the
 *    first word. With `smallNumbersAsWords` (Spell out one to nine), newspaper
 *    style: one to nine stay words unless a unit, a numbering word or a large
 *    partner makes them a figure, and in English text a lone figure the engine
 *    wrote for one of them becomes the word ([NumberWriting]); never for `RAW`. Matching snippets are protected so a number-word trigger
 *    still expands literally after digit conversion finishes.
 * 9. Serbian in Latin letters ([SerbianLatin]), when that is on. Every route
 *    and style, `RAW` included. Last before the snippets expand, because
 *    every stage above tells languages apart by their letters: Serbian "i"
 *    ("and") would pass for the English pronoun. What the user saved in
 *    Cyrillic has matched by now; what they saved in Latin letters is looked
 *    for again in the converted part only.
 */
object DictatedTranscript {
    fun finished(
        raw: String?,
        style: WritingStyle,
        language: String = "auto",
        styledUpstream: Boolean = false,
        speech: HallucinationGuard.Speech = HallucinationGuard.Speech.UNCHECKED,
        repairSpeech: Boolean,
        spokenPunctuation: Boolean = false,
        spokenLists: Boolean = false,
        numbersAsDigits: Boolean = false,
        smallNumbersAsWords: Boolean = false,
        spokenEmoji: Boolean = false,
        chineseScript: ChineseScript = ChineseScript.UNCHANGED,
        serbianLatin: Boolean = false,
        snippets: List<Snippet> = emptyList(),
        vocabulary: List<String> = emptyList(),
        replacements: List<WordReplacement> = emptyList(),
        lowConfidenceWords: Set<String>? = null,
        isDictionaryWord: (String) -> Boolean = { false },
        grammar: GrammarStage? = null,
        contextTerms: List<String> = emptyList(),
        pauseStopRepair: Boolean = true,
        posTagger: () -> PosTagger? = { null },
    ): String {
        val cleaned = TraditionalChinese.apply(
            HallucinationGuard.filter(TranscriptSanitizer.clean(raw), speech, language),
            chineseScript,
            language,
        )
        val pauseStops = if (pauseStopRepair) {
            // Repair runs once per dictated line; the tagger still loads once.
            val tagger = lazy(LazyThreadSafetyMode.NONE) { posTagger() }
            FalseStopRepair.Lexicon(
                isKnownWord = isDictionaryWord,
                userWords = userWords(vocabulary + WordReplacements.hintTargets(replacements)),
                tagger = { tagger.value },
            )
        } else {
            null
        }
        val dictation = if (
            spokenPunctuation && style != WritingStyle.RAW &&
            TranscriptRepair.isEnglish(cleaned, language, isDictionaryWord)
        ) {
            SpokenPunctuation.dictate(cleaned)
        } else {
            SpokenPunctuation.Dictation(cleaned, emptyList())
        }
        val shaped = if (
            spokenLists && style != WritingStyle.RAW &&
            TranscriptRepair.isEnglish(cleaned, language, isDictionaryWord)
        ) {
            SpokenLists.shape(dictation.text)
        } else {
            SpokenLists.Shaped(dictation.text, null)
        }
        val dictated = shaped.text
        val layout = shaped.layout
        // A full stop the speaker named on an item is theirs to keep.
        val namedStops = if (layout == null) emptySet() else SpokenPunctuation.namedStopLines(dictation.marks, dictated)
        // A dictated break or a list item is a line of its own for repair,
        // grammar and style, which each read a dictation as one line.
        val byLine = spokenPunctuation || layout != null
        fun repair(line: String): String =
            TranscriptRepair.apply(SpokenCorrections.resolve(line, language, isDictionaryWord), language, pauseStops)
        val repaired = when {
            !repairSpeech || style == WritingStyle.RAW -> dictated
            byLine -> SpokenPunctuation.eachLine(dictated, ::repair)
            else -> repair(dictated)
        }
        fun correctAndStyle(line: String): String {
            val corrected = if (
                grammar != null && !styledUpstream && style != WritingStyle.RAW &&
                TranscriptRepair.isEnglish(line, language, isDictionaryWord)
            ) {
                grammar.correct(line, grammarKeeps(vocabulary, snippets))
            } else {
                line
            }
            return when {
                !styledUpstream -> TranscriptStyler.apply(
                    corrected, style, language,
                    capitalizesPronoun = TranscriptRepair.isEnglish(corrected, language, isDictionaryWord),
                )
                // Gateway text gets one thing from this step: the pronoun "I".
                style != WritingStyle.RAW && style != WritingStyle.VERY_CASUAL &&
                    TranscriptRepair.isEnglish(corrected, language, isDictionaryWord) ->
                    PronounCasing.capitalizingPronoun(corrected)
                else -> corrected
            }
        }
        val finishedLines = if (byLine) {
            SpokenPunctuation.eachLine(repaired, ::correctAndStyle)
        } else {
            correctAndStyle(repaired)
        }
        // Each item opens on a capital, as the gateway's styles do not know it
        // is a line of its own; before the vocabulary, so a saved "iPhone" wins.
        val lines = if (layout != null && style != WritingStyle.VERY_CASUAL) {
            SpokenLists.capitalizingItems(finishedLines, layout)
        } else {
            finishedLines
        }
        // A mark the speaker named is not a guess for repair or a style to
        // rewrite: each goes back on its word, as named.
        val styled = SpokenPunctuation.reassert(
            dictation.marks,
            lines,
            capitalizing = style != WritingStyle.VERY_CASUAL && lines.firstOrNull { it.isLetter() }?.isUpperCase() == true,
        )
        // Never for RAW, on the same grounds as repair: raw promises the
        // model's own output, and a glyph is not something the model said.
        val spelled = if (style != WritingStyle.RAW) {
            spell(styled, language, snippets, vocabulary, replacements, lowConfidenceWords, isDictionaryWord)
        } else {
            styled
        }
        val contextSpelled = if (style != WritingStyle.RAW && contextTerms.isNotEmpty()) {
            ContextTerms.correct(
                spelled,
                contextTerms,
                // The user's own lists win: neither a custom word nor what a
                // replacement writes is respelled the field's way.
                vocabulary + WordReplacements.hintTargets(replacements),
                isDictionaryWord,
                SnippetExpander.triggerRanges(spelled, snippets),
            )
        } else {
            spelled
        }
        val emojified = if (spokenEmoji && style != WritingStyle.RAW) {
            SpokenEmoji.glyphsIn(contextSpelled, language)
        } else {
            contextSpelled
        }
        // Last before the snippets expand, so no stage reads "1." as a
        // sentence or a figure, and a snippet's own lines are not items.
        fun listed(text: String): String =
            if (layout == null) text else SpokenLists.mark(text, layout, keepingStops = namedStops)
        fun inLatin(text: String): String = SerbianLatin.apply(
            text,
            SerbianLatin.detect(cleaned, language),
            kept = SnippetExpander.triggerRanges(text, snippets),
        ) { part ->
            if (style == WritingStyle.RAW) return@apply part
            val respelled =
                spell(part, "sr", snippets, vocabulary, replacements, lowConfidenceWords, isDictionaryWord)
            ContextTerms.correct(
                respelled,
                contextTerms,
                vocabulary + WordReplacements.hintTargets(replacements),
                isDictionaryWord,
                SnippetExpander.triggerRanges(respelled, snippets),
            )
        }
        if (!numbersAsDigits) {
            val text = listed(emojified)
            return SnippetExpander.expand(if (serbianLatin) inLatin(text) else text, snippets)
        }

        // With Serbian still to convert, each trigger is masked as itself, so the
        // conversion reads it and the snippets expand after it.
        val protected = SnippetExpander.protect(
            emojified,
            if (serbianLatin) {
                snippets.filter { it.expansion.isNotBlank() }.map { it.copy(expansion = it.trigger) }
            } else {
                snippets
            },
        )
        val digited = SpokenNumbers.digitsIn(protected.text, smallNumbersAsWords)
        val newspaper = smallNumbersAsWords && style != WritingStyle.RAW &&
            TranscriptRepair.isEnglish(digited, language, isDictionaryWord)
        val text = listed(
            if (newspaper) {
                // Read before styling: which words after a figure were lowercase.
                val lowercase = NumberWriting.lowercaseAfterFigures(cleaned)
                NumberWriting.wordsForFigures(digited, style != WritingStyle.VERY_CASUAL) { word ->
                    word in lowercase && vocabulary.none { it.equals(word, ignoreCase = true) }
                }
            } else {
                digited
            },
        )
        val restored = protected.restore(text)
        return if (serbianLatin) SnippetExpander.expand(inLatin(restored), snippets) else restored
    }

    /** Step 6: the user's replacements, then their custom words. */
    internal fun spell(
        text: String,
        language: String,
        snippets: List<Snippet>,
        vocabulary: List<String>,
        replacements: List<WordReplacement>,
        lowConfidenceWords: Set<String>?,
        isDictionaryWord: (String) -> Boolean,
    ): String {
        // A trigger replaced or corrected into a term would never expand.
        // Found by the expander's own pattern, so exactly what it will match.
        val triggers = SnippetExpander.triggerRanges(text, snippets)
        val replaced = WordReplacements.apply(text, replacements, triggers)
        if (vocabulary.isEmpty()) return replaced.text
        val protected = if (replaced.written.isEmpty()) {
            triggers
        } else {
            SnippetExpander.triggerRanges(replaced.text, snippets) + replaced.written
        }
        return VocabularyCorrection.apply(
            replaced.text,
            vocabulary,
            isDictionaryWord,
            protected,
            // The word list that keeps a real word from being taken for a near
            // miss is English; in any other language nothing would.
            nearMisses = TranscriptRepair.isEnglish(replaced.text, language, isDictionaryWord),
            lowConfidenceWords = lowConfidenceWords,
        )
    }

    /**
     * Every word of the user's vocabulary and snippet triggers, which grammar
     * may not change, less the function words of a vocabulary phrase. A keep
     * is a word no check may touch, so "Bank of America" in the vocabulary
     * used to keep "of", and "I should of known" was never fixed again. A
     * one-word term is kept whatever it is: the user asked for that word.
     *
     * A snippet trigger keeps every word: dictation's grammar runs before the
     * snippets expand, and a trigger it changed ("we was" to "we were") would
     * no longer match.
     */
    internal fun grammarKeeps(vocabulary: List<String>, snippets: List<Snippet>): Set<String> {
        val keeps = HashSet<String>()
        for (phrase in vocabulary) {
            val words = keepWords(phrase)
            keeps += if (words.size == 1) words else words.filterNot { it.replace('’', '\'') in PHRASE_FUNCTION_WORDS }
        }
        for (snippet in snippets) keeps += keepWords(snippet.trigger)
        return keeps
    }

    /**
     * Every word of the user's own lists, lowercased, for step 3b: a word the
     * user wrote is never lowercased after a joined stop.
     */
    internal fun userWords(phrases: List<String>): Set<String> = phrases.flatMapTo(HashSet()) { keepWords(it) }

    private fun keepWords(phrase: String): List<String> =
        phrase.split(KEEP_SEPARATOR).filter { it.isNotEmpty() }.map { it.lowercase() }

    private val KEEP_SEPARATOR = Regex("[^\\p{L}\\p{N}'’]+")

    /**
     * Words a phrase in the vocabulary does not make the user's own: the small closed classes (articles, prepositions,
     * pronouns, auxiliaries, conjunctions) the rules and the model exist to
     * correct. As `phraseFunctionWords` in ios/VocaPhoneShared/DictatedTranscript.swift.
     */
    internal val PHRASE_FUNCTION_WORDS = setOf(
        "a", "an", "the", "of", "to", "in", "on", "at", "by", "for", "with", "from", "into", "onto",
        "about", "over", "under", "up", "down", "out", "off", "than", "then", "as", "and", "or", "but",
        "nor", "so", "if", "that", "this", "these", "those", "there", "their", "they're", "its", "it's",
        "i", "me", "my", "you", "your", "you're", "he", "him", "his", "she", "her", "it", "we", "us",
        "our", "they", "them", "is", "are", "was", "were", "be", "been", "being", "am", "do", "does",
        "did", "have", "has", "had", "will", "would", "can", "could", "shall", "should", "may", "might",
        "must", "not", "no", "who", "whom", "whose", "which", "what", "when", "where", "how", "why",
    )
}
