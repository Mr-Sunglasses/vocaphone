import Foundation

/// The checks that need to know which word is a verb's subject: "The kids
/// plays", "My sister live", "Each of the boys have", "Where is my keys",
/// "I go to the gym yesterday"; also the comma after an opening clause and the
/// base form after a modal or "to". A port of `WritingAgreement.kt`, which
/// says how; both are tested against `assets/grammar/writing_fixtures.json`.
struct WritingAgreement: Sendable {
    let rules: WritingRules
    let tagger: PosTagger
    let spelling: WritingSpelling?

    private enum Number { case singular, plural, first }

    /// The subject's head word, its number, and how a message names it ("mom and dad").
    private struct Subject {
        let head: Int
        let number: Number
        let label: String
    }

    /// The tokens of one sentence with their tags.
    private struct Tagged {
        let tokens: [WritingToken]
        let sentence: WritingSentence
        let tags: [String]

        func tag(_ i: Int) -> String { tags[i - sentence.first] }
        func key(_ i: Int) -> String { tokens[i].key }
        func inside(_ i: Int) -> Bool { i >= sentence.first && i <= sentence.last }
    }

    func suggestions(
        _ text: String, _ tokens: [WritingToken], _ sentence: WritingSentence, _ protected: [NSRange],
        _ keep: Set<String>, _ fixed: [WritingSuggestion], casual: Bool = false
    ) -> [WritingSuggestion] {
        let s = Tagged(
            tokens: tokens, sentence: sentence,
            tags: tagger.tag((sentence.first...sentence.last).map { tokens[$0].text })
        )
        func free(_ i: Int) -> Bool {
            let t = tokens[i]
            return !keep.contains(t.key)
                && !protected.contains(where: { t.start < $0.location + $0.length && $0.location < t.end })
                && !fixed.contains(where: { $0.start < t.end && t.start < $0.end })
        }
        var out: [WritingSuggestion] = []
        // Two sentences run together: a verb after the join has its subject after it too.
        let runOn = casual ? nil : self.runOn(text, s, free)
        if let runOn { out.append(runOn.suggestion) }
        for v in sentence.first...sentence.last {
            guard tokens[v].isWord, free(v), let verb = verbNumber(s, v) else { continue }
            let there = inverted(s, v)
            guard let subject = there ?? self.subject(s, v), free(subject.head) else { continue }
            if let runOn, subject.head < runOn.start, v >= runOn.start { continue }
            let replacement: String?
            if subject.number == verb {
                replacement = nil
            } else if subject.number == .first {
                replacement = toFirst(s, v)
            } else if subject.number == .singular {
                replacement = verb == .plural && !hypothetical(s, v) ? toSingular(s, v) : nil
            } else {
                replacement = verb == .singular ? toPlural(s, v) : nil
            }
            guard let replacement else { continue }
            out.append(suggestion(
                text, s, v, replacement, kind: "agreement",
                message: rules.messages["agreement.subject"] ?? rules.kind("agreement").message,
                values: ["subject": subject.label],
                rule: there != nil ? "agreement-there" : "agreement-subject"
            ))
        }
        if let past = pastTime(text, s, free) { out.append(past) }
        out += afterModal(text, s, free)
        if !casual, let comma = clauseComma(text, s, free) { out.append(comma) }
        if let question = questionMark(text, s, free) { out.append(question) }
        out += spaceBeforeComma(text, s, free)
        return out
    }

    // MARK: - The end of a question

    /// "Can you help me." and "Where are you.": a sentence that opens like a
    /// question but ends in one full stop. See `WritingAgreement.kt`.
    private func questionMark(_ text: String, _ s: Tagged, _ free: (Int) -> Bool) -> WritingSuggestion? {
        let first = s.sentence.first
        let last = s.sentence.last
        guard last - first >= 2, s.tokens[last].text == ".", s.tokens[last - 1].isWord else { return nil }
        if (first...last).contains(where: { Self.clausePunctuation.contains(s.tokens[$0].text) }) { return nil }
        let opener = s.key(first)
        let subject = s.key(first + 1)
        let question: Bool
        if Self.doHelpers.contains(opener) {
            question = Self.questionPronouns.contains(subject) && (first + 2..<last).contains { s.tag($0) == "VB" }
        } else if Self.beHelpers.contains(opener) {
            question = (Self.questionPronouns.contains(subject) || Self.questionDeterminers.contains(subject) || subject == "there")
                && !(opener == "were" && s.key(first + 2) == "not")
        } else if Self.questionHelpers.contains(opener) {
            // "Should you need anything let me know": an "if" clause, then an order.
            // "May you be happy": a wish; "May I ask…" is the question.
            question = Self.questionPronouns.contains(subject)
                && (opener != "may" || subject == "i" || subject == "we")
                && (opener != "should" || (first + 2..<last).filter { s.tag($0).hasPrefix("VB") }.count <= 1)
        } else if Self.questionWords.contains(opener) {
            var h = first + 1
            // "What time is", not "What matters is": the word skipped is no verb.
            if !Self.allHelpers.contains(s.key(h)), Self.wideQuestionWords.contains(opener), !s.tag(h).hasPrefix("VB") { h += 1 }
            // "What is left belongs to you": a verb of its own after the helper, or an
            // adjective or participle with more words after it, makes a statement.
            question = h < last && Self.allHelpers.contains(s.key(h))
                && !(h + 1..<last).contains { Self.allHelpers.contains(s.key($0)) || Self.finiteTags.contains(s.tag($0)) }
                && !(h + 2 < last && Self.predicateTags.contains(s.tag(h + 1)))
        } else {
            question = false
        }
        guard question, free(last) else { return nil }
        return rangeSuggestion(
            text, s, from: last, to: last + 1, inserted: "?", kind: "punctuation",
            message: rules.messages["punctuation.add_question"] ?? rules.kind("punctuation").message, rule: "question-mark"
        )
    }

    // MARK: - Two sentences run together

    /// "It was late, we went home" (a comma splice) and "The test was easy I
    /// passed" (a run-on) become two sentences. See `WritingAgreement.kt` for
    /// what is left alone. Returns the suggestion and the token where the
    /// second sentence starts.
    private func runOn(_ text: String, _ s: Tagged, _ free: (Int) -> Bool) -> (suggestion: WritingSuggestion, start: Int)? {
        let first = s.sentence.first
        let last = s.sentence.last
        let opener = s.key(first)
        guard Self.clauseOpeners.contains(opener) || Self.rightSubjects.contains(opener) else { return nil }
        let commas = (first...last).filter { Self.clausePunctuation.contains(s.tokens[$0].text) }
        let boundary: Int
        if !commas.isEmpty {
            guard commas.count == 1, let c = commas.first, s.tokens[c].text == ",", c - first >= 2, c + 1 <= last,
                  secondClause(s, c + 1) else { return nil }
            // "I know, I know"; "I mean, it's fine"; "He said, it's fine".
            let left = (first..<c).map { s.key($0) }
            let right = (c + 1...min(last, c + left.count)).map { s.key($0) }
            if left == right { return nil }
            if left.count == 2, Self.leadInVerbs.contains(left[1]) { return nil }
            if let end = left.last, Self.reportingVerbs.contains(end) { return nil }
            // "You're right, I was wrong", "That's fine, I'll go": a reply that opens the sentence.
            if left.count <= 3, let end = left.last, Self.replyWords.contains(end) { return nil }
            boundary = c
        } else {
            guard first + 2 < last, let p = (first + 2..<last).first(where: { p in
                let before = s.key(p - 1)
                let adjective = s.tag(p - 1) == "JJ" && !Self.clauseAdjectives.contains(before)
                    && !Self.degreeWords.contains(s.key(p - 2))
                return (adjective || Self.timeAdverbs.contains(before)) && secondClause(s, p)
            }) else { return nil }
            // "I've realized now she's working": a verb that takes the next clause as its object.
            if (first..<(p - 1)).contains(where: { clauseVerb(s.key($0)) }) { return nil }
            boundary = p - 1
        }
        let start = boundary + 1
        // The first clause: a verb of its own, and nothing that makes it part of the second.
        guard (first..<boundary).contains(where: { Self.finiteTags.contains(s.tag($0)) || Self.contractedClauses.contains(s.key($0)) })
        else { return nil }
        if (first..<boundary).contains(where: { Self.joiningWords.contains(s.key($0)) }) { return nil }
        guard free(boundary), free(start) else { return nil }
        let pronoun = s.tokens[start].text
        let key = s.key(start)
        let rest = String(pronoun.dropFirst())
        let capital: String = pronoun.hasPrefix("i") && (key == "i" || key.hasPrefix("i'"))
            ? "I" + rest
            : pronoun.prefix(1).uppercased() + rest
        let suggestion: WritingSuggestion
        if s.tokens[boundary].text == "," {
            suggestion = rangeSuggestion(
                text, s, from: boundary, to: start + 1, inserted: ". \(capital)", kind: "punctuation",
                message: rules.messages["punctuation.comma_splice"] ?? "Two sentences are joined by a comma here.", rule: "comma-splice"
            )
        } else {
            suggestion = rangeSuggestion(
                text, s, from: boundary, to: start + 1, inserted: "\(s.tokens[boundary].text). \(capital)", kind: "punctuation",
                message: rules.messages["punctuation.run_on"] ?? "Two sentences run together here.", rule: "run-on"
            )
        }
        return (suggestion, start)
    }

    /// Whether a clause of its own starts at `i`: a subject pronoun and then its verb.
    private func clauseVerb(_ key: String) -> Bool {
        Self.clauseVerbs.contains(key) || rules.verbs.lemma(key).map { Self.clauseVerbs.contains($0) } == true
    }

    private func secondClause(_ s: Tagged, _ i: Int) -> Bool {
        let key = s.key(i)
        if Self.contractedClauses.contains(key) {
            return s.inside(i + 1) && s.tokens[i + 1].isWord && !Self.asideVerbs.contains(s.key(i + 1))
        }
        guard Self.rightSubjects.contains(key), s.inside(i + 1) else { return false }
        return Self.finiteTags.contains(s.tag(i + 1)) && !Self.asideVerbs.contains(s.key(i + 1))
    }

    // MARK: - A space before a comma

    /// "Thanks , see you": a space typed before a comma, and one after it.
    private func spaceBeforeComma(_ text: String, _ s: Tagged, _ free: (Int) -> Bool) -> [WritingSuggestion] {
        guard s.sentence.first < s.sentence.last else { return [] }
        var out: [WritingSuggestion] = []
        let length = text.utf16.count
        for i in (s.sentence.first + 1)...s.sentence.last {
            let comma = s.tokens[i]
            let before = s.tokens[i - 1]
            guard comma.text == ",", before.hasLetter, before.end < comma.start else { continue }
            guard text.utf16Slice(before.end, comma.start).allSatisfy({ $0 == " " }) else { continue }
            // Only a comma with a space or the end after it: "Hello ,world" may be a stray comma.
            if comma.end < length, !text.utf16Slice(comma.end, comma.end + 1).unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) {
                continue
            }
            guard free(i - 1) else { continue }
            out.append(rangeSuggestion(
                text, s, from: i - 1, to: i + 1, inserted: before.text + ",", kind: "punctuation",
                message: rules.messages["punctuation.space_before"] ?? "Remove the space before the comma.", rule: "space-before-comma"
            ))
        }
        return out
    }

    /// Tokens `[from, to)` replaced by `inserted`.
    private func rangeSuggestion(
        _ text: String, _ s: Tagged, from: Int, to: Int, inserted: String, kind: String, message: String, rule: String
    ) -> WritingSuggestion {
        let k = rules.kind(kind)
        let edit = WritingEdits.build(s.tokens, floor: s.sentence.first, from: from, to: to, inserted: inserted)
        let original = text.utf16Slice(edit.start, edit.end)
        let values = [
            "original": original.trimmingCharacters(in: .whitespaces),
            "replacement": edit.replacement.trimmingCharacters(in: .whitespaces),
        ]
        return WritingSuggestion(
            start: edit.start, end: edit.end, original: original,
            replacement: edit.replacement, markStart: edit.markStart, markEnd: edit.markEnd,
            kind: k.id, category: k.category, title: k.title,
            message: WritingEdits.format(message, values), mechanical: k.mechanical, source: .rule, rule: rule
        )
    }

    // MARK: - The base form after a modal or "to"

    private func afterModal(_ text: String, _ s: Tagged, _ free: (Int) -> Bool) -> [WritingSuggestion] {
        var out: [WritingSuggestion] = []
        guard s.sentence.first + 1 <= s.sentence.last else { return out }
        for v in (s.sentence.first + 1)...s.sentence.last {
            let tag = s.tag(v)
            guard tag == "VBZ" || tag == "VBD" else { continue }
            // Past "really" or "not": "can really sings", "should not went".
            var m = v - 1
            if Self.adverbTags.contains(s.tag(m)), s.key(m) != "not", s.inside(m - 1) { m -= 1 }
            if s.key(m) == "not", s.inside(m - 1) { m -= 1 }
            guard s.tag(m) == "MD" || (s.key(m) == "to" && s.tag(m) == "TO"), free(v) else { continue }
            let key = s.key(v)
            let base: String?
            if tag == "VBZ" {
                base = baseOf(key)
            } else if let lemma = rules.verbs.lemma(key), lemma != key {
                base = lemma
            } else {
                base = pastBase(key)
            }
            guard let base, base != key else { continue }
            // "to" is also a preposition ("allergic to peanuts"): after it, only a verb the tables know.
            if s.tag(m) == "TO", !rules.verbs.isBase(base) { continue }
            out.append(suggestion(
                text, s, v, base, kind: "verb_form",
                message: rules.messages["verb_form.after"] ?? rules.kind("verb_form").message,
                values: ["previous": s.tokens[v - 1].text],
                rule: "base-after-modal"
            ))
        }
        return out
    }

    private func pastBase(_ past: String) -> String? {
        guard let spelling, past.hasSuffix("ed") else { return nil }
        let candidates = [
            String(past.dropLast(2)), String(past.dropLast(1)), String(past.dropLast(3)), String(past.dropLast(3)) + "y",
        ]
        return candidates.first { $0.utf16.count >= 2 && spelling.isKnown($0) && rules.verbs.past($0) == past }
    }

    // MARK: - A comma after an opening clause

    private func clauseComma(_ text: String, _ s: Tagged, _ free: (Int) -> Bool) -> WritingSuggestion? {
        let first = s.sentence.first
        guard Self.openingClauses.contains(s.key(first)) else { return nil }
        if (first...s.sentence.last).contains(where: { Self.clausePunctuation.contains(s.tokens[$0].text) }) { return nil }
        guard s.inside(first + 1), Self.subjectTags.contains(s.tag(first + 1)) || Self.subjectWords.contains(s.key(first + 1))
        else { return nil }
        guard first + 2 <= s.sentence.last else { return nil }
        var verbSeen = false
        for i in (first + 2)...s.sentence.last {
            let tag = s.tag(i)
            let ahead = (i + 1)...max(i + 1, min(s.sentence.last, i + 3))
            let verbAfter = tag.hasPrefix("VB")
                || (i + 1 <= s.sentence.last && ahead.contains { s.tag($0).hasPrefix("VB") || s.tag($0) == "MD" })
            // "If you can go then go": "then" opens the main clause, whatever comes before it,
            // unless it ends a phrase of its own ("by then", "until then").
            let then = s.key(i) == "then" && !thenEndsPhrase(s, i)
            if verbSeen, i - 1 > first + 1, then || (startsMainClause(s, i) && endsPhrase(s, i - 1) && verbAfter) {
                guard free(i - 1) else { return nil }
                let k = rules.kind("comma")
                let edit = WritingEdits.build(s.tokens, floor: first, from: i, to: i, inserted: ",")
                return WritingSuggestion(
                    start: edit.start, end: edit.end, original: text.utf16Slice(edit.start, edit.end),
                    replacement: edit.replacement, markStart: edit.markStart, markEnd: edit.markEnd,
                    kind: k.id, category: k.category, title: k.title,
                    message: WritingEdits.format(
                        "Add a comma after the opening “{opening} …” part, before “{next}”.",
                        ["opening": s.tokens[first].text, "next": s.tokens[i].text, "previous": s.tokens[i - 1].text]
                    ),
                    mechanical: false, source: .rule, rule: "comma-clause"
                )
            }
            if tag.hasPrefix("VB") || tag == "MD" { verbSeen = true }
        }
        return nil
    }

    private func startsMainClause(_ s: Tagged, _ i: Int) -> Bool {
        let key = s.key(i)
        return Self.mainClauseSubjects.contains(key) || (s.tag(i) == "VB" && Self.orders.contains(key))
            || key == "please" || Self.contractedSubjects.contains(key)
    }

    private func endsPhrase(_ s: Tagged, _ i: Int) -> Bool {
        (Self.phraseEndTags.contains(s.tag(i)) || Self.objectPronouns.contains(s.key(i)))
            && !Self.subjectWords.contains(s.key(i)) && (s.key(i) != "then" || thenEndsPhrase(s, i))
    }

    /// "by then", "until then": "then" after a preposition is a time, not the start of the main clause.
    private func thenEndsPhrase(_ s: Tagged, _ i: Int) -> Bool {
        s.inside(i - 1) && Self.beforeThen.contains(s.key(i - 1))
    }

    // MARK: - The verb

    /// "If she were here", "I wish he were": "were" with a singular subject, after a word that makes it hypothetical.
    private func hypothetical(_ s: Tagged, _ v: Int) -> Bool {
        Self.hypotheticalForms.contains(s.key(v))
            && (s.sentence.first..<v).contains(where: { Self.hypotheticalCues.contains(s.key($0)) })
    }

    private func verbNumber(_ s: Tagged, _ v: Int) -> Number? {
        let key = s.key(v)
        let tag = s.tag(v)
        guard tag.hasPrefix("VB"), tag != "VB", tag != "VBN", tag != "VBG" else { return nil }
        if key == "am" { return .first }
        if Self.singularForms.contains(key) { return .singular }
        if Self.pluralForms.contains(key) { return .plural }
        if tag == "VBZ", key.hasSuffix("s") { return .singular }
        if tag == "VBP" { return .plural }
        return nil
    }

    private func toSingular(_ s: Tagged, _ v: Int) -> String? {
        let key = s.key(v)
        if let form = Self.singularOf[key] { return form }
        // "She lay on the couch": also the past of "lie", so maybe no present at all.
        if rules.classes["past_too"]?.contains(key) == true { return nil }
        guard s.tag(v) == "VBP", isVerbBase(key) else { return nil }
        return rules.verbs.third(key)
    }

    private func toPlural(_ s: Tagged, _ v: Int) -> String? {
        let key = s.key(v)
        if let form = Self.pluralOf[key] { return form }
        guard s.tag(v) == "VBZ" else { return nil }
        return baseOf(key)
    }

    private func toFirst(_ s: Tagged, _ v: Int) -> String? {
        let key = s.key(v)
        if let form = Self.firstOf[key] { return form }
        guard s.tag(v) == "VBZ" else { return nil }
        return baseOf(key)
    }

    private func isVerbBase(_ word: String) -> Bool {
        if rules.verbs.isBase(word) { return true }
        guard let spelling else { return false }
        return spelling.isKnown(word) && spelling.isKnown(rules.verbs.third(word))
    }

    private func baseOf(_ third: String) -> String? {
        if let lemma = rules.verbs.lemma(third), lemma != third { return lemma }
        guard let spelling else { return nil }
        let candidates: [String]
        if third.hasSuffix("ies") {
            candidates = [String(third.dropLast(3)) + "y"]
        } else if third.hasSuffix("es") {
            candidates = [String(third.dropLast(2)), String(third.dropLast(1))]
        } else if third.hasSuffix("s"), !third.hasSuffix("ss") {
            candidates = [String(third.dropLast(1))]
        } else {
            candidates = []
        }
        return candidates.first { $0.utf16.count >= 2 && spelling.isKnown($0) && rules.verbs.third($0) == third }
    }

    // MARK: - The subject

    private func subject(_ s: Tagged, _ v: Int) -> Subject? {
        var j = v - 1
        var skipped = 0
        while s.inside(j), Self.adverbTags.contains(s.tag(j)), !Self.thereHere.contains(s.key(j)), skipped < 2 {
            j -= 1
            skipped += 1
        }
        guard s.inside(j), nounish(s, j) else { return nil }
        var head = j
        var label = s.tokens[j].text
        var number = headNumber(s, j)
        var start = phraseStart(s, j)
        var hops = 0
        while true {
            // "my mom and dad", "Sam and I". Not owners joined before the head:
            // in "my mom and dad's car is", the subject is the one car.
            if s.inside(start - 2), s.key(start - 1) == "and", s.tag(start - 1) == "CC", nounish(s, start - 2),
               !possessed(s, start, head) {
                let left = phraseStart(s, start - 2)
                if Self.eachEvery.contains(s.key(left)) { return nil }
                number = .plural
                label = s.tokens[start - 2].text + " and " + label
                start = left
            }
            let preposition = start - 1
            guard s.inside(preposition - 1), Self.ppPrepositions.contains(s.key(preposition)), hops < 3 else { break }
            let left = preposition - 1
            guard nounish(s, left) else { return nil }
            if !(s.key(preposition) == "of" && Self.fromObject.contains(s.key(left))) {
                number = headNumber(s, left)
                head = left
                label = s.tokens[left].text
            }
            start = phraseStart(s, left)
            hops += 1
        }
        guard let number, opensClause(s, start) else { return nil }
        return Subject(head: head, number: number, label: label)
    }

    private func inverted(_ s: Tagged, _ v: Int) -> Subject? {
        guard s.key(v) == "is" || s.key(v) == "was" else { return nil }
        let before = v - 1
        guard s.inside(before), Self.thereHereWhere.contains(s.key(before)) else { return nil }
        guard WritingText.isSentenceStart(s.tokens, s.sentence, before) || opensClause(s, before) else { return nil }
        var k = v + 1
        while s.inside(k), Self.nounModifierTags.contains(s.tag(k)) || Self.adverbTags.contains(s.tag(k)) {
            if Self.singularDeterminers.contains(s.key(k)) { return nil }
            k += 1
        }
        guard s.inside(k), Self.pluralNounTags.contains(s.tag(k)), !Self.singularS.contains(s.key(k)),
              !Self.unsureS.contains(s.key(k))
        else { return nil }
        return Subject(head: k, number: .plural, label: s.tokens[k].text)
    }

    private func nounish(_ s: Tagged, _ i: Int) -> Bool {
        let tag = s.tag(i)
        let key = s.key(i)
        return Self.nounTags.contains(tag) || Self.pronounNumber[key] != nil || Self.singularWords.contains(key)
            || Self.pluralWords.contains(key) || Self.fromObject.contains(key)
            || (tag == "CD" && key.contains(where: \.isLetter))
    }

    private func headNumber(_ s: Tagged, _ i: Int) -> Number? {
        let key = s.key(i)
        if key.contains("'"), !s.tag(i).hasSuffix("+POS") { return nil }
        if let number = Self.pronounNumber[key] { return number }
        if Self.objectPronouns.contains(key) { return nil }
        if Self.singularWords.contains(key) { return .singular }
        if Self.pluralWords.contains(key) { return .plural }
        if Self.fromObject.contains(key) || Self.unsure.contains(key) { return nil }
        switch s.tag(i) {
        case "CD":
            return key == "one" ? .singular : .plural
        case "NNS", "NNPS":
            if Self.singularS.contains(key) { return .singular }
            if Self.unsureS.contains(key) { return nil }
            if Self.units.contains(key), s.inside(i - 1), Self.amountTags.contains(s.tag(i - 1)) { return nil }
            return .plural
        case "NN":
            if key.hasSuffix("s"), !key.hasSuffix("ss"), !key.hasSuffix("us"), !key.hasSuffix("is") { return nil }
            return .singular
        case "NNP":
            return key.hasSuffix("s") ? nil : .singular
        default:
            return nil
        }
    }

    /// Whether a possessive ("dad's") comes in `start..<head`: the phrase from `start` owns the head.
    private func possessed(_ s: Tagged, _ start: Int, _ head: Int) -> Bool {
        guard start < head else { return false }
        return (start..<head).contains { i in
            let key = s.key(i)
            return s.tag(i).hasSuffix("+POS") || key.hasSuffix("'s") || key.hasSuffix("s'")
        }
    }

    private func phraseStart(_ s: Tagged, _ head: Int) -> Int {
        var i = head
        while s.inside(i - 1), Self.nounModifierTags.contains(s.tag(i - 1)), !Self.stopPhrase.contains(s.key(i - 1)) {
            i -= 1
        }
        return i
    }

    private func opensClause(_ s: Tagged, _ start: Int) -> Bool {
        if WritingText.isSentenceStart(s.tokens, s.sentence, start) { return true }
        let p = start - 1
        let key = s.key(p)
        if Self.clausePunctuation.contains(s.tokens[p].text) { return true }
        if s.tag(p) == "CC" { return true }
        if Self.subordinators.contains(key) || Self.clauseVerbs.contains(key) { return true }
        return WritingText.isSentenceStart(s.tokens, s.sentence, p) && Self.openingTags.contains(s.tag(p))
    }

    // MARK: - A time in the past, said in the present

    private func pastTime(_ text: String, _ s: Tagged, _ free: (Int) -> Bool) -> WritingSuggestion? {
        var last = s.sentence.last
        while s.inside(last), !s.tokens[last].isWord { last -= 1 }
        guard s.inside(last) else { return nil }
        let marker: Int
        if s.key(last) == "yesterday" || s.key(last) == "ago" {
            marker = 1
        } else if s.inside(last - 1), s.key(last - 1) == "last", Self.pastUnits.contains(s.key(last)) {
            marker = 2
        } else {
            return nil
        }
        let markerStart = last - marker + 1
        // "better than yesterday", "the same as yesterday": a comparison, not when it happened.
        // Past the amount of "two days ago" to what comes before it.
        var before = markerStart - 1
        if s.key(last) == "ago" {
            var k = 0
            while k < 2, s.inside(before), Self.agoAmountTags.contains(s.tag(before)) {
                before -= 1
                k += 1
            }
        }
        if s.inside(before), Self.beforeTimeCompared.contains(s.key(before)) { return nil }
        if (s.sentence.first..<markerStart).contains(where: { Self.notSimplePast.contains(s.key($0)) }) { return nil }
        let verbs = (s.sentence.first..<markerStart).filter { verbNumber(s, $0) != nil }
        guard verbs.count == 1, let v = verbs.first else { return nil }
        // Another verb may be the one the time is about: "I think she went yesterday".
        if (s.sentence.first..<markerStart).contains(where: { $0 != v && Self.finiteTags.contains(s.tag($0)) }) { return nil }
        guard free(v) else { return nil }
        let key = s.key(v)
        // "I lay on the couch yesterday": "lay" is also the past of "lie".
        if rules.classes["past_too"]?.contains(key) == true { return nil }
        if Self.perfectAuxiliaries.contains(key), s.inside(v + 1), s.tag(v + 1) == "VBN" || s.key(v + 1) == "been" {
            return nil
        }
        guard subject(s, v) != nil else { return nil }
        let past: String?
        if let form = Self.pastOf[key] {
            past = form
        } else if s.tag(v) == "VBP" {
            past = isVerbBase(key) ? rules.verbs.past(key) : nil
        } else if s.tag(v) == "VBZ" {
            past = baseOf(key).map { rules.verbs.past($0) }
        } else {
            past = nil
        }
        guard let past, past != key else { return nil }
        let phrase = (markerStart...last).map { s.tokens[$0].text }.joined(separator: " ")
        return suggestion(
            text, s, v, past, kind: "verb_form",
            message: "“{marker}” is in the past, so use “{replacement}”.",
            values: ["marker": phrase],
            rule: "tense-past-time"
        )
    }

    private func suggestion(
        _ text: String, _ s: Tagged, _ v: Int, _ replacement: String, kind: String, message: String,
        values: [String: String], rule: String
    ) -> WritingSuggestion {
        let k = rules.kind(kind)
        let typed = s.tokens[v].text
        let capital = typed.unicodeScalars.first.map { ("A"..."Z").contains($0) } ?? false
        let shown = capital ? replacement.prefix(1).uppercased() + replacement.dropFirst() : replacement
        let edit = WritingEdits.build(s.tokens, floor: s.sentence.first, from: v, to: v + 1, inserted: shown)
        var all = values
        all["original"] = typed
        all["replacement"] = shown
        return WritingSuggestion(
            start: edit.start, end: edit.end, original: text.utf16Slice(edit.start, edit.end),
            replacement: edit.replacement, markStart: edit.markStart, markEnd: edit.markEnd,
            kind: k.id, category: k.category, title: k.title,
            message: WritingEdits.format(message, all), mechanical: k.mechanical, source: .rule, rule: rule
        )
    }

    // MARK: - Tables (as in WritingAgreement.kt)

    private static let adverbTags: Set<String> = ["RB", "RBR", "RBS"]
    private static let nounTags: Set<String> = ["NN", "NNS", "NNP", "NNPS", "PRP"]
    private static let pluralNounTags: Set<String> = ["NNS", "NNPS"]
    private static let amountTags: Set<String> = ["CD", "$", "DT"]
    private static let units: Set<String> = [
        "dollars", "bucks", "cents", "euros", "pounds", "pence", "rupees", "yen", "miles", "kilometers",
        "kilometres", "km", "meters", "metres", "feet", "inches", "yards", "hours", "minutes", "seconds",
        "days", "weeks", "months", "years", "percent", "kilos", "kilograms", "grams", "liters", "litres", "gallons",
    ]
    private static let nounModifierTags: Set<String> = [
        "DT", "PDT", "PRP$", "JJ", "JJR", "JJS", "CD", "NN", "NNP", "HYPH",
        "NN+POS", "NNP+POS", "NNS+POS", "NNPS+POS",
    ]
    private static let openingTags: Set<String> = ["RB", "NN", "NNP", "UH"]
    private static let clausePunctuation: Set<String> = [",", ";", ":", "—", "–"]
    private static let thereHere: Set<String> = ["there", "here"]
    private static let thereHereWhere: Set<String> = ["there", "here", "where"]
    private static let stopPhrase: Set<String> = ["and", "or", "but", "nor", "than"]
    private static let singularDeterminers: Set<String> = ["a", "an", "one", "each", "every", "this", "that", "another"]
    private static let singularForms: Set<String> = ["is", "was", "has", "does", "doesn't", "isn't", "wasn't", "hasn't"]
    private static let pluralForms: Set<String> = ["are", "were", "have", "do", "don't", "aren't", "weren't", "haven't"]
    private static let singularOf = [
        "are": "is", "were": "was", "have": "has", "do": "does",
        "don't": "doesn't", "aren't": "isn't", "weren't": "wasn't", "haven't": "hasn't",
    ]
    private static let pluralOf = [
        "is": "are", "was": "were", "has": "have", "does": "do",
        "doesn't": "don't", "isn't": "aren't", "wasn't": "weren't", "hasn't": "haven't",
    ]
    private static let firstOf: [String: String?] = [
        "is": "am", "has": "have", "does": "do", "doesn't": "don't", "hasn't": "haven't",
        "are": "am", "isn't": nil, "aren't": nil, "were": nil, "weren't": nil, "was": nil,
        "wasn't": nil, "have": nil, "do": nil, "don't": nil, "haven't": nil,
    ]
    private static let pastOf = [
        "am": "was", "is": "was", "are": "were", "has": "had", "have": "had", "do": "did", "does": "did",
        "don't": "didn't", "doesn't": "didn't", "isn't": "wasn't", "aren't": "weren't",
        "was": "was", "were": "were", "wasn't": "wasn't", "weren't": "weren't",
    ]
    private static let pronounNumber: [String: Number] = [
        "i": .first, "you": .plural, "we": .plural, "they": .plural, "he": .singular, "she": .singular, "it": .singular,
    ]
    private static let objectPronouns: Set<String> = ["me", "him", "her", "us", "them"]
    private static let singularWords: Set<String> = [
        "everyone", "everybody", "someone", "somebody", "anyone", "anybody", "nobody", "everything",
        "something", "anything", "nothing", "each", "one", "either", "neither", "another", "this", "that",
    ]
    private static let pluralWords: Set<String> = ["these", "those", "both", "few", "many", "several", "people", "police"]
    private static let fromObject: Set<String> = [
        "all", "some", "most", "none", "half", "any", "lot", "lots", "plenty", "rest", "majority", "part", "percent",
    ]
    private static let eachEvery: Set<String> = ["each", "every"]
    private static let unsure: Set<String> = [
        "team", "staff", "family", "group", "government", "company", "crew", "audience", "committee", "couple",
        "class", "band", "data", "media", "number", "total", "pair", "jury", "public",
        "management", "board", "faculty", "army", "personnel", "who", "which", "what", "that",
    ]
    private static let singularS: Set<String> = [
        "news", "physics", "mathematics", "maths", "economics", "athletics", "ethics", "gymnastics",
        "linguistics", "measles", "diabetes", "electronics", "genetics", "aerobics",
    ]
    private static let unsureS: Set<String> = [
        "series", "species", "means", "headquarters", "politics", "statistics", "crossroads", "whereabouts",
        "thanks", "glasses", "pants", "scissors",
    ]
    private static let ppPrepositions: Set<String> = [
        "of", "in", "on", "at", "with", "for", "from", "near", "behind", "by", "about", "under", "over",
        "between", "among", "without", "inside", "outside", "around", "like", "across", "beside",
    ]
    private static let subordinators: Set<String> = [
        "because", "if", "when", "whenever", "although", "though", "while", "since", "unless", "until",
        "after", "before", "once", "that", "so", "whether", "cause", "cuz", "coz",
    ]
    private static let clauseVerbs: Set<String> = [
        "think", "thought", "know", "knew", "guess", "hope", "believe", "say", "said", "says", "feel", "felt",
        "mean", "heard", "hear", "see", "saw", "bet", "swear", "noticed", "notice", "realize", "realized",
        "realise", "realised", "figure", "suppose", "reckon", "wish",
    ]
    private static let pastUnits: Set<String> = [
        "night", "week", "month", "year", "weekend", "summer", "winter", "spring", "fall", "autumn", "time",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    ]
    private static let beforeTimeCompared: Set<String> = [
        "than", "as", "like", "unlike", "from", "of", "about", "versus", "vs", "to", "with", "over",
    ]
    private static let agoAmountTags: Set<String> = ["CD", "DT", "NN", "NNS"]
    private static let notSimplePast: Set<String> = [
        "since", "will", "won't", "every", "usually", "always", "often", "sometimes", "until", "if",
    ]
    private static let perfectAuxiliaries: Set<String> = ["have", "has"]
    private static let finiteTags: Set<String> = ["VBD", "VBP", "VBZ", "MD"]
    private static let predicateTags: Set<String> = ["VBN", "VBD", "JJ"]
    private static let hypotheticalForms: Set<String> = ["were", "weren't"]
    private static let hypotheticalCues: Set<String> = [
        "if", "wish", "wished", "wishes", "though", "suppose", "supposing", "imagine", "rather", "unless",
    ]
    private static let openingClauses: Set<String> = [
        "if", "when", "whenever", "although", "though", "while", "once", "after", "before", "unless", "until", "because",
    ]
    private static let subjectTags: Set<String> = ["PRP", "DT", "NN", "NNS", "NNP", "NNPS", "PRP$"]
    private static let subjectWords: Set<String> = ["i", "you", "he", "she", "we", "they", "it"]
    private static let mainClauseSubjects: Set<String> = ["i", "you", "he", "she", "we", "they"]
    private static let contractedSubjects: Set<String> = [
        "i'll", "i'm", "i've", "i'd", "you'll", "you're", "we'll", "we're", "they'll", "they're",
        "he'll", "she'll", "it'll", "let's", "lets",
    ]
    private static let orders: Set<String> = [
        "let", "call", "text", "send", "tell", "give", "feel", "make", "check", "come", "bring", "take",
        "remember", "ask", "try", "keep", "stop", "go", "wait", "email", "ping", "message",
    ]
    private static let phraseEndTags: Set<String> = ["NN", "NNS", "NNP", "NNPS", "RB", "RP", "CD", "JJ", "VBN"]
    private static let beforeThen: Set<String> = ["by", "until", "till", "since", "from", "before", "after", "around"]

    // A question's opening.
    private static let doHelpers: Set<String> = ["do", "does", "did"]
    private static let beHelpers: Set<String> = ["is", "are", "was", "were", "am"]
    private static let questionHelpers: Set<String> = doHelpers.union(beHelpers).union([
        "can", "could", "will", "would", "should", "shall", "may", "might", "must", "have", "has",
    ])
    private static let allHelpers: Set<String> = questionHelpers.union(["had"])
    private static let questionPronouns: Set<String> = ["i", "you", "he", "she", "we", "they", "it"]
    private static let questionDeterminers: Set<String> = [
        "the", "this", "that", "these", "those", "my", "your", "his", "her", "our", "their",
    ]
    private static let questionWords: Set<String> = ["what", "where", "when", "why", "who", "how", "which", "whose"]
    /// Question words that may take a word before the helper: "What time is", "How much is".
    private static let wideQuestionWords: Set<String> = ["what", "which", "whose", "how"]

    // Two sentences run together.
    private static let rightSubjects: Set<String> = ["i", "you", "he", "she", "we", "they", "it"]
    private static let contractedClauses: Set<String> = [
        "i'm", "i've", "i'll", "i'd", "you're", "you've", "you'll", "he's", "she's", "it's", "we're", "we've",
        "we'll", "they're", "they've", "they'll", "that's", "there's", "let's",
    ]
    private static let clauseOpeners: Set<String> = contractedClauses.union(questionDeterminers)
    /// "I think, …", "I mean, …": a clause that only leads into the next.
    private static let leadInVerbs: Set<String> = [
        "think", "guess", "know", "mean", "see", "bet", "suppose", "hope", "swear", "promise", "believe", "agree", "wish",
    ]
    private static let reportingVerbs: Set<String> = ["said", "says", "say", "asked", "replied", "told", "thought", "wrote", "added"]
    /// "… I think", "… I guess": an aside, not a sentence of its own.
    private static let asideVerbs: Set<String> = [
        "think", "guess", "mean", "suppose", "bet", "know", "believe", "hope", "promise", "swear",
    ]
    private static let joiningWords: Set<String> = [
        "because", "cause", "if", "when", "whenever", "while", "although", "though", "since", "unless", "until",
        "till", "as", "whereas", "after", "before", "once", "so", "that", "which", "who", "where", "and", "but", "or",
    ]
    /// Adjectives that take a clause: "I'm sure I can", "glad you came".
    private static let clauseAdjectives: Set<String> = [
        "sure", "glad", "afraid", "sorry", "happy", "aware", "certain", "confident", "worried", "sad", "proud",
        "surprised", "amazed", "shocked", "thankful", "grateful", "lucky", "first", "last", "next", "only", "same",
        "other", "whole", "own", "possible", "likely", "true", "clear", "obvious", "important", "good", "fine",
    ]
    /// "so tired I left": "so" or "such" before the adjective joins the two.
    private static let degreeWords: Set<String> = ["so", "such", "too", "as", "how", "more", "less", "most"]
    private static let timeAdverbs: Set<String> = ["now", "today", "tonight", "already", "anyway", "again"]
    private static let replyWords: Set<String> = ["right", "wrong", "true", "fine", "okay", "ok", "sure", "correct", "fair"]
}
