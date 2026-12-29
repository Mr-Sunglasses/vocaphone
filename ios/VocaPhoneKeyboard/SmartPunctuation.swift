import UIKit

/// Curly quotes, em dashes and ellipses — and the field's right to refuse them.
///
/// `UITextInputTraits` exposes `smartQuotesType`, `smartDashesType` and
/// `smartInsertDeleteType` on the proxy, and fields set them deliberately: a
/// code editor turns smart quotes off precisely so that a keyboard does not curl
/// them into something that will not compile. Honouring the field is both the
/// native behaviour and the respectful one.
///
/// Pure, so every substitution can be checked against its preceding text without
/// a document.
enum SmartPunctuation {
    /// What a substitution does to the document: remove the characters already
    /// typed, then insert the replacement.
    struct Substitution: Equatable {
        let deletions: Int
        let insertion: String
    }

    /// What the field allows, resolved from its own traits.
    struct Traits: Equatable {
        var allowsQuotes = true
        var allowsDashes = true

        static let all = Traits()
        static let none = Traits(allowsQuotes: false, allowsDashes: false)

        @MainActor
        static func resolve(for proxy: UITextDocumentProxy, enabled: Bool) -> Traits {
            guard enabled else { return .none }
            // URL and email fields are typed into by machines as often as by
            // people, and a curled apostrophe in a query string is a broken link.
            switch proxy.keyboardType ?? .default {
            case .URL, .emailAddress, .webSearch, .asciiCapable:
                return .none
            default:
                break
            }
            return Traits(
                allowsQuotes: (proxy.smartQuotesType ?? .default) != .no,
                allowsDashes: (proxy.smartDashesType ?? .default) != .no
            )
        }
    }

    static let leftSingleQuote = "\u{2018}"
    static let rightSingleQuote = "\u{2019}"
    static let leftDoubleQuote = "\u{201C}"
    static let rightDoubleQuote = "\u{201D}"
    static let emDash = "\u{2014}"
    static let ellipsis = "\u{2026}"

    /// The substitution for one typed character, or `nil` to insert it as typed.
    static func substitution(
        for typed: String,
        before: String,
        traits: Traits
    ) -> Substitution? {
        // Anything that smells of a path, a handle, a URL or an identifier is
        // left exactly as typed. Getting this wrong turns working text into
        // text that looks right and no longer works.
        guard !looksLikeCode(before) else { return nil }

        switch typed {
        case "'":
            guard traits.allowsQuotes else { return nil }
            return Substitution(
                deletions: 0,
                insertion: opensQuote(after: before) ? leftSingleQuote : rightSingleQuote
            )
        case "\"":
            guard traits.allowsQuotes else { return nil }
            return Substitution(
                deletions: 0,
                insertion: opensQuote(after: before) ? leftDoubleQuote : rightDoubleQuote
            )
        case "-":
            guard traits.allowsDashes, before.hasSuffix("-"), !before.hasSuffix("--") else {
                return nil
            }
            return Substitution(deletions: 1, insertion: emDash)
        case ".":
            guard traits.allowsDashes, before.hasSuffix(".."), !before.hasSuffix("...") else {
                return nil
            }
            return Substitution(deletions: 2, insertion: ellipsis)
        default:
            return nil
        }
    }

    /// Whether a quote here opens or closes.
    ///
    /// Opening after nothing, after whitespace, or after an opening bracket;
    /// closing after a word or its punctuation — which is what makes "don't"
    /// come out with the right apostrophe without anyone thinking about it.
    static func opensQuote(after before: String) -> Bool {
        guard let last = before.last else { return true }
        if last.isWhitespace { return true }
        return "([{\u{201C}\u{2018}".contains(last)
    }

    /// Whether the token the cursor sits in looks like code rather than prose.
    static func looksLikeCode(_ before: String) -> Bool {
        let token = before.reversed().prefix { !$0.isWhitespace }
        guard !token.isEmpty else { return false }
        return token.contains { "/\\_@#$<>{}[]|~^=".contains($0) }
    }
}

/// The space the keyboard adds by itself after a suggestion or a swiped word.
///
/// It is there so the next word can start straight away. When punctuation
/// comes next instead, the space was a wrong guess and is taken back, as
/// Apple's keyboard does: "hello." and not "hello .".
struct AutomaticSpace: Equatable {
    /// The text around the cursor as the space went in. Any difference since
    /// means a move or an edit, and the space there now may be the user's.
    private let document: DocumentSnapshot

    /// `nil` unless the field shows all of `inserted` and its space, and did
    /// not read the same before: an app may turn the word away, and a space
    /// there is then the user's. Nor in front of a word, which it keeps
    /// apart. Without regard to case: a word picked over a selection keeps
    /// the case of the letters typed before it.
    init?(after inserted: String, previous: DocumentSnapshot, document: DocumentSnapshot) {
        guard let before = document.before, before != previous.before, !document.isMidWord,
              before.lowercased().hasSuffix(inserted.lowercased() + " ")
        else { return nil }
        self.document = document
    }

    /// Whether the cursor and the text are still as the space left them.
    func stands(in now: DocumentSnapshot) -> Bool {
        now.before == document.before && (now.after ?? "") == (document.after ?? "")
    }

    /// Whether typing `typed` takes the space back first. Never over a
    /// selection, which is what a deletion would remove instead.
    func isReplaced(
        by typed: String,
        in now: DocumentSnapshot,
        layoutID: String,
        hasSelection: @autoclosure () -> Bool
    ) -> Bool {
        guard stands(in: now), let before = now.before,
              typed.count == 1, let character = typed.first,
              Self.closes(character, before: before, layoutID: layoutID)
        else { return false }
        return !hasSelection()
    }

    private static func closes(_ character: Character, before: String, layoutID: String) -> Bool {
        // French sets a space before these four marks, so it stays.
        if layoutID == "fr", ";:!?\u{BB}".contains(character) { return false }
        return ".,!?;:)]}\u{2026}".contains(character) || closesQuotation(character, before: before)
    }

    /// Whether `mark` ends a quotation begun earlier on the line. The same
    /// marks open one in other languages, so anything unclear is a no.
    private static func closesQuotation(_ mark: Character, before: String) -> Bool {
        switch mark {
        case "\"", "\u{201D}": hasOpenQuote(before)
        case "'", "\u{2019}": hasOpenSingleQuote(before)
        case "\u{BB}": hasOpenGuillemet(before)
        default: false
        }
    }

    /// Whether the line has a \u{2018} still to be closed. A \u{2019} with a
    /// letter after it is an apostrophe and closes nothing. After a \u{201A}
    /// it is the \u{2018} that closes.
    private static func hasOpenSingleQuote(_ before: String) -> Bool {
        let line = currentLine(before)
        guard !line.contains("\u{201A}") else { return false }
        var next: Character?
        for character in line.reversed() {
            if character == "\u{2018}" { return true }
            if character == "\u{2019}", next?.isLetter != true { return false }
            next = character
        }
        return false
    }

    /// Whether the line has a \u{AB} still to be closed. A line whose first
    /// one is \u{BB} quotes the German way round, and says no.
    private static func hasOpenGuillemet(_ before: String) -> Bool {
        let marks = currentLine(before).filter { "\u{AB}\u{BB}".contains($0) }
        return marks.first == "\u{AB}" && marks.count(where: { $0 == "\u{AB}" }) * 2 > marks.count
    }

    /// Whether a straight quote typed after `before` ends a quotation. Only
    /// the current line counts. A line with „ closes with the mark that opens
    /// one in English, so there it says no.
    private static func hasOpenQuote(_ before: String) -> Bool {
        let line = currentLine(before)
        guard !line.contains("\u{201E}") else { return false }
        let curly = line.reduce(0) { $0 + ($1 == "\u{201C}" ? 1 : $1 == "\u{201D}" ? -1 : 0) }
        return curly > 0 || !line.count(where: { $0 == "\"" }).isMultiple(of: 2)
    }

    private static func currentLine(_ before: String) -> Substring {
        before[(before.lastIndex(where: \.isNewline).map(before.index(after:)) ?? before.startIndex)...]
    }

    /// Whether a swiped word needs a space of its own in front of it: the
    /// cursor is straight after a typed word or its punctuation, and not
    /// inside a word. "I" and a swiped "am" are two words.
    ///
    /// Not after an opening bracket, a hyphen, a slash, "@" or "#", which join
    /// what follows, nor after a stop inside something like "example.com/a.".
    /// An unanswered read adds nothing.
    static func isNeededBeforeSwipe(in document: DocumentSnapshot) -> Bool {
        guard !document.isMidWord, let before = document.before, let last = before.last else { return false }
        if last.isLetter || last.isNumber { return true }
        let beforeLast = String(before.dropLast())
        if closesQuotation(last, before: beforeLast) { return true }
        // Straight after a word these two close, whatever line the quotation
        // began on. Not \u{2019}, which may be an apostrophe. After a dash
        // they may open one.
        if "\u{201D}\u{BB}".contains(last) {
            let followsDash = beforeLast.last.map { "-\u{2013}\u{2014}".contains($0) } ?? false
            return !followsDash && !SmartPunctuation.opensQuote(after: beforeLast)
        }
        if ".:".contains(last) { return !SmartPunctuation.looksLikeCode(before) }
        if ",!?;)]}%\u{2026}".contains(last) { return true }
        return last.unicodeScalars.contains { $0.properties.isEmojiPresentation }
    }
}

/// The keys that end a word, and so are the moment an autocorrect may fire.
enum WordBoundary {
    /// Whether `typed` ends the word being composed.
    ///
    /// Sentence punctuation always does. A closing bracket or quote and a
    /// slash do only after a word that follows a space, or one bracket or
    /// quote that does. Anything else may be code or a path and is left as
    /// typed: `f(teh)`, `[(teh)`, "src/teh/". One letter is never enough:
    /// "(i)" numbers a list and "w/" is written that way on purpose.
    static func endsWord(_ typed: String, composition: String, before: String) -> Bool {
        guard typed.count == 1, let character = typed.first else { return false }
        if ".,!?;:".contains(character) { return true }
        guard ")\"\u{201D}\u{BB}/".contains(character),
              composition.count >= 2,
              before.hasSuffix(composition)
        else { return false }
        if character == ")", !isInAside(before) { return false }
        let token = String(before.reversed().prefix { !$0.isWhitespace }.reversed())
        let lead = token.dropLast(composition.count)
        return lead.isEmpty || ["(", "\"", "\u{201C}", "\u{2018}", "\u{AB}"].contains(lead)
    }

    /// Whether the bracket still open on this line stands after a space, as
    /// in "it is (see teh". One joined to a word is a call: `f(x, teh`.
    private static func isInAside(_ before: String) -> Bool {
        var closed = 0
        var line = before[...]
        while let last = line.popLast(), !last.isNewline {
            if last == ")" { closed += 1 }
            if last == "(" {
                if closed == 0 { return line.last?.isWhitespace != false }
                closed -= 1
            }
        }
        return false
    }
}

/// Notices when iOS says nothing about the keyboard's own typing.
///
/// `textDidChange` used to follow every insertion, and Shift, Undo, Writing
/// check and the return key are all settled there. On iOS 27.3 it is not called
/// for the keyboard's own edits: after "so. " the next letter stayed lowercase
/// (iPhone 14 Pro). So each edit expects the call, and stands in for it when it
/// has not come. Where it does come, nothing is done twice.
@MainActor
final class TextChangeFollowUp {
    /// How long after the last edit. Longer than the call takes where iOS makes
    /// it, and longer than the time between two keys: the work asks the app for
    /// its text several times over, and done between two letters it is what the
    /// next finger waits for. What the next key needs is settled with the key
    /// itself (`settleShiftIfUnreported`, `catchUpWithDocument`).
    static let patience: TimeInterval = 0.2
    /// ...but no longer than this after the first edit, so a held Delete or a
    /// long burst still has it done now and then.
    static let limit: TimeInterval = 1

    typealias Schedule = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void

    /// Whether an edit is still waiting to be followed up.
    private(set) var isWaiting = false
    private var isScheduled = false
    private var firstEdit: TimeInterval = 0
    private var lastEdit: TimeInterval = 0
    private let schedule: Schedule
    private let clock: () -> TimeInterval
    private let settle: () -> Void

    init(
        schedule: @escaping Schedule = TextChangeFollowUp.onMain,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        settle: @escaping () -> Void
    ) {
        self.schedule = schedule
        self.clock = clock
        self.settle = settle
    }

    /// The keyboard is changing the text. Each edit puts the work off again,
    /// up to ``limit``. One timer however fast the keys come: it looks at the
    /// time when it fires, and waits out what is left.
    func expect() {
        let now = clock()
        if !isWaiting { firstEdit = now }
        isWaiting = true
        lastEdit = now
        wait(Self.patience)
    }

    private func wait(_ delay: TimeInterval) {
        guard !isScheduled else { return }
        isScheduled = true
        schedule(delay) { [weak self] in
            guard let self else { return }
            isScheduled = false
            guard isWaiting else { return }
            let left = min(lastEdit + Self.patience, firstEdit + Self.limit) - clock()
            guard left < 0.001 else { return wait(left) }
            isWaiting = false
            settle()
        }
    }

    /// iOS made the call itself.
    func reported() { isWaiting = false }

    static func onMain(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
    }
}

/// Whether the shift key should turn itself on, given what the document says.
///
/// Pure, and separated from the controller for one reason: the decision has a
/// third answer. As well as "on" and "off" there is **"do not touch it"**, and
/// collapsing that into one of the other two is what produced capital letters in
/// the middle of words.
///
/// `UITextDocumentProxy` returns `nil` for its context whenever the host has not
/// answered — while the keyboard is loading, and transiently while the host is
/// mid-update. This code used to read that as `""`, and an empty document is the
/// start of a sentence, so Shift came on. The host answers on most keystrokes
/// and not on others, so the capital landed on whichever letter happened to
/// follow a read the host skipped: "how Are you", "I am The good". Nothing about
/// it looked like a rule, which is exactly why it read as random.
///
/// The rest of this file already knew better — ``WordComposer/reconcile(documentBefore:)``
/// guards on the same `nil` and says so in its own comment. This is the one
/// place that did not.
enum AutomaticShift {
    /// What the keyboard knows about the moment it is deciding in.
    struct Context {
        /// The user's Auto-capitalization switch. Off means Shift only ever
        /// comes on by hand.
        var isEnabled = true
        /// The keyboard has just arrived in this field and nothing has been
        /// typed yet, so "leave it as it is" has nothing worth keeping: the
        /// state on screen belongs to the previous field, or to no field.
        var isArrival = false
        /// `UIKeyInput.hasText`. Read only on arrival, to tell a field that is
        /// empty from a host that has not answered: both hand back `nil`.
        var documentHasText = true
        /// Text after the cursor, when the host gave any.
        var documentAfter: String?
        /// The lock in force was set for a field that asked for capitals, not
        /// by a double tap, so it does not outlive that field.
        var lockIsAutomatic = false
    }

    /// The state to move to, or `nil` to leave the shift key exactly as it is.
    static func state(
        documentBefore: String?,
        autocapitalization: UITextAutocapitalizationType,
        current: ShiftState,
        context: Context = Context()
    ) -> ShiftState? {
        // The field wants everything capitalised, which it can say without the
        // keyboard knowing a thing about the document. This is the field's
        // requirement rather than a typing aid, so the switch does not apply.
        if autocapitalization == .allCharacters { return .locked }
        // A user-engaged caps lock outranks any automatic decision. One the
        // last field asked for does not: it would follow the user into every
        // field after it.
        let userLocked = current == .locked && !context.lockIsAutomatic
        guard !userLocked else { return nil }
        guard context.isEnabled else { return .off }

        guard let before = resolvedBefore(documentBefore, context: context) else {
            // The host did not answer. Mid-typing that is no information at
            // all, so the last decision — made from a context the host *did*
            // answer — stands. On arrival there is no last decision, and a
            // capital nobody asked for is worse than a lowercase letter at
            // what may have been the start of a sentence.
            if context.isArrival || current == .locked { return .off }
            return nil
        }

        switch autocapitalization {
        case .none:
            return .off
        case .words:
            return before.isEmpty || before.last?.isWhitespace == true
                ? .on
                : .off
        default:
            // "e.g. ", "Mr. " and "3. " all end in a full stop and none of them
            // ends a sentence. See `SentenceBoundary`.
            return SentenceBoundary.endsSentence(before) ? .on : .off
        }
    }

    /// The text before the cursor, with the two cases where `nil` can be read
    /// as "nothing there" filled in.
    private static func resolvedBefore(_ before: String?, context: Context) -> String? {
        if let before { return before }
        guard context.isArrival else { return nil }
        // Text after the cursor and none before it: the start of the document.
        if context.documentAfter != nil { return "" }
        // No text anywhere is an empty field. This is only trusted on arrival:
        // mid-typing, a proxy that has stopped answering reports no text too,
        // and believing it is what once capitalised the middle of sentences.
        return context.documentHasText ? nil : ""
    }
}

/// Sentence capitalization that knows an abbreviation from a full stop.
///
/// `updateAutomaticShift` treats ". " as the end of a sentence. So does "e.g. ",
/// "Mr. ", "vs. " and "3. " at the start of a numbered list — and capitalizing
/// after each of them is a small annoyance that arrives several times a day.
enum SentenceBoundary {
    /// Abbreviations that end in a full stop without ending a sentence.
    static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st",
        "e.g", "i.e", "etc", "vs", "approx", "dept", "est",
        "fig", "vol", "p", "pp", "al", "inc", "ltd", "co",
    ]
    // Not "no": "I said no. We" is far commoner than "No. 5", and a sentence
    // that does not get its capital is the worse mistake.
    //
    // Dictation has its own, shorter list (`SentenceAbbreviations`): it leaves
    // out "inc", "co", "p" and the others that often do end a sentence,
    // because a typist presses Shift for a missed capital and nobody is there
    // to correct a dictation as it is written.

    /// Whether the text before the cursor genuinely ends a sentence.
    static func endsSentence(_ before: String) -> Bool {
        if before.isEmpty { return true }
        if before.hasSuffix("\n") { return true }
        guard before.hasSuffix(". ") || before.hasSuffix("! ") || before.hasSuffix("? ")
        else {
            return before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        // "!" and "?" are never abbreviations.
        guard before.hasSuffix(". ") else { return true }

        let beforeStop = before.dropLast(2)
        let token = String(beforeStop.reversed().prefix { !$0.isWhitespace }.reversed())
        guard !token.isEmpty else { return true }

        // A numbered list item: "3. " at the start of its line starts an item,
        // not a sentence — though the item itself is usually capitalized
        // anyway, so this only avoids forcing it. Anywhere else a number is
        // the end of a sentence like any word: "I'm 25. My".
        if token.allSatisfy({ $0.isNumber }) {
            let line = beforeStop.dropLast(token.count).reversed().prefix { !$0.isNewline }
            return !line.allSatisfy(\.isWhitespace)
        }
        return !abbreviations.contains(token.lowercased())
    }
}
