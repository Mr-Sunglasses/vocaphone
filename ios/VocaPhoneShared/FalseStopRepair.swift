import Foundation

/// Joins a sentence the speech engine split at a thinking pause.
///
/// Parakeet and Whisper write a pause in the middle of a clause as a full
/// stop: "We can meet this week. But not today." This repairs the stops the
/// words alone prove wrong, and leaves the rest:
///
/// - The sentence before ends on a word no sentence ends on ("the", "my",
///   "and"): "check the. Logs" → "check the logs".
/// - The sentence after is a dependent clause with nothing after it ("Because
///   the server was down."): joined, with a comma before "although" and
///   "whereas". Only when the tagger shows there is no main clause after it
///   ("Because of the rain we stayed inside." stays). Not "Which": "Which is
///   best depends on the task." is a full sentence.
/// - The sentence after opens with "and", "but", "or" or a preposition and
///   has no verb ("And eggs.", "But not today.", "On the table."), after a
///   sentence of three words or more: joined.
///
/// A full clause after "And" or "But" is ordinary spoken English and stays as
/// spoken: there is no cleanup model on the phone to judge it. A question or
/// an exclamation is never joined to, nor is a stop after an abbreviation or
/// a title ("etc.", "Dr.").
///
/// The verb, clause and name questions go to the bundled ``PosTagger``
/// (`assets/keyboard/en-pos.bin`), not `NLTagger`: it loads no system model,
/// so it is safe in the keyboard extension, and it answers exactly as the
/// Android port's does. Without it only the first rule runs.
///
/// English prose only; ``TranscriptRepair`` decides that (step 3b). Ported
/// from VocaMac's `FalseStopRepair`, and the same as `FalseStopRepair` in
/// android/.../core/FalseStopRepair.kt. Both are checked by
/// `assets/dictation/false_stops.json`.
enum FalseStopRepair {
    struct Result: Equatable {
        let text: String
        /// Stops removed or turned into commas.
        let joined: Int
    }

    /// What the rules need to know about words beyond the text itself.
    struct Lexicon {
        /// Whether a lowercase word is ordinary English vocabulary (the
        /// keyboard's `en.txt`). A word after a removed stop is lowercased
        /// only when it is one.
        var isKnownWord: (String) -> Bool
        /// The user's own words, lowercased: custom vocabulary, replacement
        /// targets, learned words. Never lowercased.
        var userWords: Set<String> = []
        /// The bundled tagger. Asked for at most once per repair, and only
        /// when a rule gets as far as needing it, so a dictation with no
        /// candidate stop never loads it.
        var tagger: () -> PosTagger? = { nil }
    }

    static func repair(_ text: String, lexicon: Lexicon) -> Result {
        let stops = candidateStops(in: text)
        guard !stops.isEmpty else { return Result(text: text, joined: 0) }
        var loaded: PosTagger??
        func tagger() -> PosTagger? {
            if let loaded { return loaded }
            let tagger = lexicon.tagger()
            loaded = .some(tagger)
            return tagger
        }
        let ns = text as NSString
        let result = NSMutableString(string: text)
        var joined = 0
        // From the end, so earlier offsets stay valid; each decision reads
        // the text as spoken.
        for stop in stops.reversed() {
            guard let join = decide(stop, in: ns, lexicon: lexicon, tagger: tagger) else { continue }
            result.replaceCharacters(in: stop.next, with: join.next)
            result.replaceCharacters(
                in: NSRange(location: stop.mark, length: stop.next.location - stop.mark),
                with: join.separator
            )
            joined += 1
        }
        return Result(text: result as String, joined: joined)
    }

    // MARK: - Finding stops

    private struct Stop {
        /// UTF-16 offset of the `.` itself.
        let mark: Int
        /// The word before it.
        let previous: String
        /// The capitalised word after it.
        let next: NSRange
    }

    /// A single full stop after a word, spaces, then a word with a capital
    /// first letter only ("The", not "THE" or "iOS"). The next word is read
    /// in a lookahead, not consumed, so it can be the word before the next
    /// stop: "the. Very. Old" is two candidates.
    private static let candidate = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}.'’-])([\p{L}\p{N}'’-]+)\.[ \t]+(?=(\p{Lu}[\p{Ll}'’]*)(?![\p{L}\p{N}]))"#
    )

    private static func candidateStops(in text: String) -> [Stop] {
        guard let candidate else { return [] }
        let ns = text as NSString
        var stops: [Stop] = []
        for match in candidate.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let previous = match.range(at: 1)
            let word = ns.substring(with: previous)
            // "Dr. Patel", "etc. And": the dot is the abbreviation's. The
            // titles ("mr", "dr", "st", "vs") are all in its list.
            if SentenceAbbreviations.isNonTerminal(Substring(word + ".")) { continue }
            stops.append(Stop(mark: NSMaxRange(previous), previous: word, next: match.range(at: 2)))
        }
        return stops
    }

    // MARK: - Deciding

    private static func decide(
        _ stop: Stop, in text: NSString, lexicon: Lexicon, tagger: () -> PosTagger?
    ) -> (separator: String, next: String)? {
        let nextWord = text.substring(with: stop.next)
        let opener = nextWord.lowercased()
        let after = sentence(after: stop, in: text)

        // The sentence before ends on a word no sentence ends on.
        if unendingWords.contains(stop.previous.lowercased()) {
            return (" ", lowercasedIfSafe(nextWord, in: after.body, lexicon: lexicon, tagger: tagger))
        }
        // Only a sentence that ends in a full stop (or the text's end): a "?"
        // or "!" says the speaker meant it on its own.
        guard after.terminator == "." || after.terminator == nil else { return nil }

        if let comma = subordinators[opener] {
            // "Because the server was down, we waited." is a full sentence:
            // its main clause follows the comma. Only a lone clause joins,
            // and only when the tagger can show it is one.
            guard !after.body.contains(","), let tagger = tagger(),
                  isLoneClause(tags(of: after.body, tagger: tagger))
            else { return nil }
            return (comma ? ", " : " ", opener)
        }
        // "That's it. And thanks." is two remarks; a phrase finishing a
        // sentence needs a sentence of some length before it to finish.
        guard coordinators.contains(opener) || prepositions.contains(opener),
              wordCount(sentence(before: stop, in: text)) >= 3,
              let tagger = tagger(),
              !hasVerb(tags(of: after.body, tagger: tagger))
        else { return nil }
        return (opener == "but" || opener == "yet" ? ", " : " ", opener)
    }

    private static let newlines: Set<unichar> = [0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029]
    private static let spaces: Set<unichar> = [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0xA0, 0x2028, 0x2029]

    /// The sentence that starts at the stop's next word: its text up to the
    /// next sentence end or line break, and that end's mark.
    private static func sentence(after stop: Stop, in text: NSString) -> (body: String, terminator: Character?) {
        let start = stop.next.location
        var index = start
        while index < text.length {
            let unit = text.character(at: index)
            let body = { text.substring(with: NSRange(location: start, length: index - start)) }
            if newlines.contains(unit) { return (body(), nil) }
            if unit == 0x21 { return (body(), "!") }
            if unit == 0x3F { return (body(), "?") }
            if unit == 0x2E {
                var wordStart = index
                while wordStart > 0, !spaces.contains(text.character(at: wordStart - 1)) { wordStart -= 1 }
                let word = text.substring(with: NSRange(location: wordStart, length: index + 1 - wordStart))
                if !SentenceAbbreviations.isNonTerminal(Substring(word)) { return (body(), ".") }
            }
            index += 1
        }
        return (text.substring(from: start), nil)
    }

    /// The sentence that ends at the stop, back to the previous sentence end
    /// or line break.
    private static func sentence(before stop: Stop, in text: NSString) -> String {
        var start = stop.mark
        while start > 0 {
            let unit = text.character(at: start - 1)
            if unit == 0x2E || unit == 0x21 || unit == 0x3F || unit == 0x0A || unit == 0x0D { break }
            start -= 1
        }
        return text.substring(with: NSRange(location: start, length: stop.mark - start))
    }

    private static let wordPattern = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}']+")

    private static func wordCount(_ text: String) -> Int {
        wordPattern?.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) ?? 0
    }

    /// The tags of `sentence`'s words, read with its first letter in
    /// lowercase: a capitalised opener reads as a name to the tagger
    /// ("Logs before lunch" is NNP), a lowercase one by what the word is
    /// ("logs" NNS, "paris" NNP).
    ///
    /// `limit` tags only the first tokens: the tagger reads two words ahead
    /// and none behind the first, so the first word's tag from its first three
    /// tokens is the one the whole sentence would give it.
    private static func tags(of sentence: String, tagger: PosTagger, limit: Int = .max) -> [String] {
        let lowered = sentence.prefix(1).lowercased() + sentence.dropFirst()
        var tokens = WritingText.tokenize(lowered)
        if tokens.count > limit { tokens.removeLast(tokens.count - limit) }
        var words: [String] = []
        for token in tokens { words.append(token.text) }
        let tagged = tagger.tag(words)
        var out: [String] = []
        for (index, token) in tokens.enumerated() where token.isWord { out.append(tagged[index]) }
        return out
    }

    /// Whether any word is a verb or a modal. A token the treebank splits
    /// carries its pieces' tags joined with "+" ("don't" is VBP+RB).
    private static func hasVerb(_ tags: [String]) -> Bool {
        for tag in tags {
            for piece in tag.split(separator: "+") where piece.hasPrefix("VB") || piece == "MD" { return true }
        }
        return false
    }

    private static let nominalTags: Set<Substring> = ["DT", "PRP", "PRP$", "NN", "NNS", "NNP", "NNPS", "EX", "CD", "WP", "PDT"]
    private static let finiteTags: Set<Substring> = ["VBD", "VBP", "VBZ", "MD"]

    /// Whether a sentence opened by a subordinator (`tags[0]`) is only that
    /// clause, with no main clause after it. Either it has no finite verb
    /// ("Because of the rain.", "Than the old one.") or exactly one finite
    /// verb group whose subject comes straight after the opener ("Because
    /// the server was down.", "Than I thought."). Not "Because of the rain
    /// we stayed inside." (the verb belongs to "we", after a phrase), nor
    /// "Although it rained we went out." (two verb groups). A verb group is
    /// verbs in a row, with "not" or another adverb inside ("was not
    /// working").
    private static func isLoneClause(_ tags: [String]) -> Bool {
        var groups = 0
        var inGroup = false
        var finite = false
        for tag in tags.dropFirst() {
            let pieces = tag.split(separator: "+")
            var verbal = false
            var hasFinite = false
            for piece in pieces {
                if piece.hasPrefix("VB") || piece == "MD" { verbal = true }
                if finiteTags.contains(piece) { hasFinite = true }
            }
            if verbal {
                if !inGroup {
                    inGroup = true
                    finite = false
                }
                if hasFinite, !finite {
                    finite = true
                    groups += 1
                }
            } else if !(inGroup && pieces.first == "RB") {
                inGroup = false
            }
        }
        if groups == 0 { return true }
        guard groups == 1, tags.count > 1, let subject = tags[1].split(separator: "+").first else { return false }
        return nominalTags.contains(subject)
    }

    /// `word` lowercased when it is an ordinary word and not a name; as spoken
    /// otherwise ("the. Priya" → "the Priya"). A name is a word that keeps
    /// its capital mid-sentence ("May", "Monday"), is not in the English word
    /// list, is one of the user's words, or that the tagger reads as a proper
    /// noun ("paris", "google").
    private static func lowercasedIfSafe(
        _ word: String, in sentence: String, lexicon: Lexicon, tagger: () -> PosTagger?
    ) -> String {
        let lowered = word.lowercased()
        let base = lowered.replacingOccurrences(of: "’", with: "'").split(separator: "'").first.map(String.init) ?? lowered
        guard base != "i", !keepsCapital.contains(base) else { return word }
        if coordinators.contains(base) || subordinators[base] != nil || prepositions.contains(base)
            || unendingWords.contains(base) { return lowered }
        guard lexicon.isKnownWord(lowered), !lexicon.userWords.contains(lowered) else { return word }
        if let tagger = tagger(), let first = tags(of: sentence, tagger: tagger, limit: 3).first,
           let piece = first.split(separator: "+").first, piece == "NNP" || piece == "NNPS" {
            return word
        }
        return lowered
    }

    // MARK: - Word lists

    /// Words a sentence never ends on. Not "to", "in", "on", "of" or "is":
    /// "log in.", "what it is." and "the one I was thinking of." are real
    /// endings. Not "her" ("call her.") or "though" ("thanks, though.").
    static let unendingWords: Set<String> = [
        "a", "an", "the", "my", "your", "our", "their", "its",
        "and", "but", "or", "nor", "because", "although", "unless", "whereas", "than", "very",
    ]

    /// Openers that join with no comma ("and eggs") or, for "but" and "yet",
    /// after one.
    static let coordinators: Set<String> = ["and", "but", "or", "nor", "yet"]

    /// Openers of a dependent clause, and whether a comma goes before them.
    /// Not "which": "Which is best depends on the task." is a sentence.
    static let subordinators: [String: Bool] = [
        "because": false, "unless": false, "than": false,
        "although": true, "whereas": true,
    ]

    /// Prepositions that open a phrase finishing the sentence before ("I
    /// left it. On the table.").
    static let prepositions: Set<String> = [
        "of", "to", "in", "on", "at", "for", "with", "from", "by", "into", "about", "until", "without",
    ]

    /// Words that are names often enough to keep their capital mid-sentence
    /// (VocaMac's `EditMerge.keepsCapital`).
    static let keepsCapital: Set<String> = [
        "may", "will", "mark", "bill", "pat", "sue", "rose", "june", "april", "august", "grace", "hope",
        "joy", "faith", "frank", "jack", "max", "art", "ray", "dawn", "summer", "victor", "chase",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "january", "february", "march", "september", "october", "november", "december",
    ]
}
