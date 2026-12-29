import os
import UIKit

enum KeyboardMemoryBudget {
    static var availableMegabytes: Int? {
#if targetEnvironment(simulator)
        // The simulator does not expose the device extension's memory limit.
        nil
#else
        Int(os_proc_available_memory() / (1024 * 1024))
#endif
    }

    static var hasHeadroom: Bool {
        guard let availableMegabytes else { return true }
        return availableMegabytes >= 25
    }

    /// What jetsam measures this process by, in whole megabytes.
    static var footprintMegabytes: Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Int(info.phys_footprint / (1024 * 1024))
    }

    /// The share of its limit past which a keyboard leaving the screen ends its
    /// own process instead of waiting to be reused.
    static let recycleShare = 60

    /// Whether an off-screen keyboard should end its process rather than be
    /// suspended and reused.
    ///
    /// Some of what this extension allocates is never given back while the
    /// process lives: every emoji drawn at panel size with the system's font
    /// (`EmojiRenderer` uses its own) leaves about 50 KB in Core Text's glyph
    /// cache, and no public API empties it. iOS reuses a suspended extension for the next
    /// field, so that cache carried over from one session to the next until a
    /// keyboard in use went past its limit and was
    /// killed under the user's fingers — measured on an iPhone 14 Pro at 77 MB,
    /// after suspended snapshots at 52 to 64 MB. Ending the process while it is
    /// off screen turns that into a cold start the next time it opens, which is
    /// what a jetsam kill of a suspended keyboard already produces, minus the
    /// kill in the middle of a word.
    ///
    /// The limit is the footprint plus what is left, so this follows whatever
    /// the device allows rather than a number measured on one phone.
    static func shouldRecycle(footprint: Int, available: Int) -> Bool {
        let limit = footprint + available
        guard limit > 0 else { return false }
        return footprint * 100 >= limit * recycleShare
    }
}

/// When a keyboard that ran short of memory may use the system checker again.
/// Asked once a second.
///
/// Ample room for five seconds, or modest room for thirty: a process that had
/// settled between the two lines used to stay without its checker for as long
/// as the keyboard was up.
struct KeyboardMemoryRecovery {
    static let ample = 35
    static let modest = 28

    private var ampleSamples = 0
    private var modestSamples = 0

    /// Whether this reading completes the recovery. No reading is no limit.
    mutating func recovers(available: Int?) -> Bool {
        let available = available ?? .max
        ampleSamples = available >= Self.ample ? ampleSamples + 1 : 0
        modestSamples = available >= Self.modest ? modestSamples + 1 : 0
        guard ampleSamples >= 5 || modestSamples >= 30 else { return false }
        self = KeyboardMemoryRecovery()
        return true
    }
}

/// The decision a keyboard leaving the screen makes about its own process,
/// with the readings passed in so every branch can be tested — the simulator
/// has no memory limit to read.
struct KeyboardRecycling {
    var footprint: () -> Int? = { KeyboardMemoryBudget.footprintMegabytes }
    var available: () -> Int? = { KeyboardMemoryBudget.availableMegabytes }

    /// The headroom left when the process should end, or `nil` to keep it.
    ///
    /// Never while the keyboard is on screen or mid-insertion, and never on a
    /// reading it could not take: an unknown limit is not a reason to exit.
    func headroomIfRecycling(isVisible: Bool, isInserting: Bool) -> Int? {
        guard !isVisible, !isInserting,
              let footprint = footprint(),
              let available = available(),
              KeyboardMemoryBudget.shouldRecycle(footprint: footprint, available: available)
        else { return nil }
        return available
    }
}

/// Turns keystrokes into a strip, without ever making a keystroke wait.
///
/// The obvious design puts the checker on a serial background queue. It cannot
/// go there: `UITextChecker` is annotated `NS_SWIFT_UI_ACTOR` in the SDK, a
/// per-class decision of Apple's, and using it off the main actor is
/// unsupported. So the same guarantee — *a keystroke never waits for a
/// candidate* — is met three other ways:
///
/// 1. **Ordering.** Text goes into the document synchronously on touch-up. The
///    computation is enqueued as a separate main-actor task, so it runs after
///    the keystroke has been handled and the frame committed.
/// 2. **Generations.** Every enqueued task carries the generation it was born
///    with. A fast typist enqueues one per key and all but the last bail on
///    their first line, so the checker runs once for the burst rather than once
///    per letter.
/// 3. **Caching.** Prefixes already seen never reach the checker at all, which
///    covers backspacing and re-typing — most of what fast typing actually is.
///
/// If device measurement still finds this too expensive, the fallback is
/// already built: ``TypingWordList`` completes and corrects on its own, in pure
/// Swift that *can* run off the main actor.
@MainActor
final class TypingEngine {
    /// Called with a strip whose generation is still current. Never called with
    /// a stale result.
    var onStrip: ((TypingStrip) -> Void)?
    /// Handed the word list once it has parsed, so the swipe recogniser has
    /// something to rank against.
    var onWordListLoaded: ((TypingWordList) -> Void)?
    /// How likely each letter is to be typed next, for the key grid's hit map.
    /// Published on every composition change, including the empty one that
    /// clears it.
    var onNextCharacters: (([Character: Double]) -> Void)?
    /// Whether a finger is on the keys.
    var isTouched: () -> Bool = { false }

    private(set) var composer = WordComposer()
    private(set) var policy = TypingFieldPolicy.allowed
    /// How the field capitalizes, for the words offered before anything is
    /// typed. Set with the policy.
    private var autocapitalization = UITextAutocapitalizationType.sentences
    private(set) var strip = TypingStrip.none

    /// Words the user restored after an autocorrect. Kept for the life of the
    /// document, because a word asserted once in a message is nearly always
    /// meant again three sentences later.
    private(set) var assertedWords: Set<String> = []

    /// What the last boundary key replaced, so the next Delete can put it back.
    private(set) var pendingRevert: AppliedCorrection?

    struct AppliedCorrection: Equatable {
        let typed: String
        let replacement: String
        /// The space or punctuation that went in with it. A revert has to put
        /// that back too, or the sentence loses its spacing along with its
        /// correction.
        let boundary: String

        /// Whether the correction is still the text immediately before the
        /// cursor.
        ///
        /// A revert deletes a fixed number of characters and types the original
        /// in their place, which is only meaningful where the replacement
        /// actually is. Once the cursor has moved, those characters belong to
        /// something else — and reverting there would delete four characters of
        /// unrelated text and insert a word the user typed a paragraph ago.
        ///
        /// Checked against the document rather than remembered, for the same
        /// reason ``SwipeAlternates/isArmed(word:documentBefore:)`` is: the
        /// document is the thing that can be trusted, and a keyboard that
        /// deletes on faith deletes the wrong thing.
        func isArmed(documentBefore: String?) -> Bool {
            guard let documentBefore else { return false }
            return documentBefore.hasSuffix(replacement + boundary)
        }
    }

    private let checker: any SpellChecking
    private(set) var isMemoryConstrained = false
    var onMemoryPressure: (() -> Void)?
    var hasMemoryHeadroom: () -> Bool = {
        KeyboardMemoryBudget.hasHeadroom
    }
    /// How long the hand has to be still before the checker is asked anything.
    ///
    /// `UITextChecker` is the most expensive thing this keyboard does — 50 to
    /// 135 ms for a prefix it has not seen — and it is main-actor isolated, so
    /// there is nowhere else to do it. What there is instead is *when*: a
    /// keystroke is 120 ms from the next one at a brisk pace, and asking after
    /// every one of them put that block in every gap between two letters, which
    /// is exactly where the next finger lands.
    ///
    /// The pause has to be longer than the roughly 120 ms between brisk
    /// keystrokes. At 90 ms the checker began its 50-135 ms main-actor block
    /// just before the next finger landed, turning the debounce into a source of
    /// dropped frames. The shipped word list keeps the strip responsive during
    /// this pause; the system checker joins only after the hand has really
    /// stopped.
    private static let checkerQuietPeriod: Duration = .milliseconds(250)
    /// How long before its first question, which loads the system's
    /// dictionaries: 136 and 323 ms in one piece on an iPhone 14 Pro. A pause
    /// to think of a word is no place for that, so it waits for a rest, in a
    /// word or after one, once for as long as iOS keeps the keyboard's
    /// process. Our own dictionaries answer until then.
    var checkerLoadPeriod: Duration = .seconds(3)
    private var pendingCheck: Task<Void, Never>?
    private let learned: LearnedWordStore
    private var cache = SuggestionCache()
    /// Writing check's dictionary, handed over once it has loaded. With the
    /// word list it answers for a word on the keystroke, off the main thread
    /// (``LocalSpellingAnswer``); the system checker still has the last word
    /// when the hand pauses.
    var localSpelling: WritingSpelling? {
        didSet {
            guard localSpelling != nil, oldValue == nil else { return }
            learnNames()
            refreshCurrentCandidates()
        }
    }
    /// The local answers for the words typed lately, so deleting back through
    /// one does not ask again. Emptied rather than trimmed: a few dozen small
    /// values, rebuilt in milliseconds.
    private var localAnswers: [SuggestionCache.Key: LocalSpellingAnswer] = [:]
    private static let localAnswerLimit = 64
    private var pendingLocal: Task<Void, Never>?
    private var generation = 0
    private var wordList = TypingWordList.empty
    /// How the list's words are written: "I'm", "Monday".
    private var forms = SuggestionForms.basic
    /// Which keys touch which on ``layout``, for reading a slip. Built on the
    /// first word typed on it.
    private var keys: KeyMap?
    /// Whether the next word starts a sentence or follows a comma. Noted
    /// whatever the field and the layout, since the word list may still be
    /// loading: ``offersOpenings`` is asked when the strip is worked out.
    private var opening: SentenceOpening?
    /// Whether Shift comes on by itself where the sentence opens. It does not
    /// after a second space or an indent, and the words follow the keys.
    private var shiftOpensSentence = true
    /// Shift as the user set it by hand, on or off, until the cursor moves on
    /// from there. `nil` while the keyboard decides.
    private var chosenShift: ShiftState?
    /// Where they did.
    private var chosenShiftAnchor = DocumentSnapshot.unknown
    private var isCapsLocked = false
    /// What the last finished word added to the counts, so undoing the
    /// correction that finished it takes the same thing back.
    private var countedCommit: String?
    /// Words never offered (`OffensiveWords`), loaded with the word list.
    /// Not private, so a test can block a phrase of its own.
    var offensive = OffensiveWords.empty
    /// Where each letter of the composition was tapped, one per character
    /// (`TapSpatialScore`). Realigned after every composer change, so an edit
    /// the keyboard did not see leaves unknowns rather than misattributed taps.
    private(set) var tapOffsets: [TapOffset?] = []
    /// The word as it stood before the user started deleting into it, for
    /// learning the fix they type in its place (`wordCommitted`).
    private var erasedWord: String?
    private var lexiconEntries: [LexiconEntry] = []
    /// The user's vocaphone snippets whose trigger is one word, in the same
    /// shape as a text replacement — which is what they are while typing.
    private var snippetEntries: [LexiconEntry] = []
    /// Words the user long-pressed off the strip, lowercased. Held as a set
    /// for the keystroke path and refreshed only when this keyboard blocks or
    /// learns a word: the store is read once, when the engine is made.
    private var blockedWords: Set<String> = []
    /// The answer to a sum ending in "=" before the cursor
    /// (``InlineArithmetic``), as of the last refresh.
    private var calculation: String?

    /// One of the user's own text replacements. A named type rather than a
    /// tuple so it can cross an isolation boundary as `Sendable`.
    struct LexiconEntry: Sendable, Equatable {
        let userInput: String
        let documentText: String
        /// `userInput` folded once, when the entry arrives.
        ///
        /// This list is not the handful of replacements someone typed into
        /// Settings — `UILexicon` also carries every name in their address
        /// book. Lowercasing each of them to compare against the word being
        /// typed allocated a string per entry per keystroke, twice over, and
        /// measured on device that was most of the 4.2 ms a keystroke spent
        /// assembling its context.
        let lowered: String
        /// The entry only restores capitals: a contact's name or one of the
        /// system's proper nouns, "appleseed" to "Appleseed", rather than a
        /// shortcut somebody wrote. Folded once, like ``lowered``.
        let isCaseOnly: Bool

        init(userInput: String, documentText: String) {
            self.userInput = userInput
            self.documentText = documentText
            lowered = userInput.lowercased()
            isCaseOnly = lowered == documentText.lowercased()
        }
    }

    /// Carries a main-actor-isolated object from a background callback back to
    /// the main actor without touching it on the way.
    ///
    /// The `@unchecked` is doing real work and is safe for exactly one reason:
    /// the value is never read outside the main actor. Reading it in the
    /// callback is what trapped.
    private struct UncheckedBox<Value>: @unchecked Sendable {
        let value: Value

        init(_ value: Value) { self.value = value }
    }
    private var language = TypingLanguage.fallback
    private var hasResolvedLanguage = false
    private let availableLanguages: @MainActor () -> [String]
    private var emojiTable = EmojiStripTable.empty
    /// The text the strip is being worked out for, for a phrase's emoji.
    private var textBefore: String?
    private var textAfter: String?
    private lazy var emojiRecents = KeyboardPreferences.suggestedEmojiRecents
    private var precedingWord: String?
    /// The same and the word before that, as the next-word table is asked.
    private var precedingContext: [String] = []
    /// Whether the document was last seen ending in the word being typed. A
    /// host that then says nothing, over a field it calls empty, has cleared
    /// it: the message was sent.
    private var hostHasWord = false
    private var hasDocumentContext = false

    /// The layout under the fingers, which is what decides the dictionary.
    ///
    /// ``TypingLanguage`` was written expecting this: "the layout decides the
    /// language, and the layout is English". It is no longer only English, so
    /// the layout's own language now goes to the head of the preferred list and
    /// the user's locales remain behind it as the fallback they always were.
    var layout: TypingLayout = .fallback {
        didSet {
            guard layout != oldValue else { return }
            // Resolving the system checker language can wake dictionaries, so
            // leave it to the same quiet-period task that handles first use.
            // The old layout's cached checks must not cross the switch.
            keys = nil
            hasResolvedLanguage = false
            cache.removeAll()
            localAnswers.removeAll()
            lastRefresh = nil
            // The next letter was worked out from words of another language,
            // and a swiped word still standing keeps `reconcile` from asking.
            if pendingSwipe != nil {
                publishNextCharacters(after: swipeContext, prefix: "")
            } else if !wordList.serves(layout) {
                publishNextCharacters(after: [])
            }
        }
    }

    private func resolvedLanguage() -> String {
        TypingLanguage.resolve(
            preferred: [layout.checkerLanguage] + Locale.preferredLanguages,
            available: availableLanguages()
        )
    }
    private var customWords: [String] = []
    /// `customWords` folded once. See ``LexiconEntry/lowered``.
    private var loweredCustomWords: [String] = []

    init(
        checker: any SpellChecking = SystemSpellChecker(),
        // Read by the first `reloadLearnedWords`, as the keyboard appears,
        // and off the main thread: up to two thousand entries of JSON were
        // decoded here before the first frame.
        learned: LearnedWordStore = LearnedWordStore(readsNow: false),
        wordList: TypingWordList? = nil,
        availableLanguages: @escaping @MainActor () -> [String] = SystemSpellChecker.availableLanguages
    ) {
        self.checker = checker
        self.learned = learned
        self.availableLanguages = availableLanguages
        // Bundled resources wait until the view appears; system dictionaries
        // wait until a typing pause. Neither belongs in view construction.
        if let wordList {
            self.wordList = wordList
            forms = SuggestionForms(names: [], table: wordList.capitalized)
            hasLoaded = true
        }
        customWords = CustomVocabulary.terms(LocalTranscriptionPreferences.customVocabulary)
        loweredCustomWords = customWords.map { $0.lowercased() }
        blockedWords = learned.snapshot().blockedWords
    }

    private var hasLoaded = false

    /// Starts only the bundled resources off-thread after the keyboard appears.
    /// System dictionaries stay deferred until the checker quiet period.
    func prepareResources() {
        guard !hasLoaded else { return }
        hasLoaded = true
        // Pure Swift, so unlike the checker this may leave the main actor.
        Task.detached(priority: .userInitiated) {
            let loaded = TypingWordList.load(from: Bundle(for: TypingEngine.self))
            let offensive = OffensiveWords.load(from: Bundle(for: TypingEngine.self))
            // Parse the suggestion table off the main actor too. It is small,
            // but the first keystroke is the wrong moment to notice — and the
            // strip is no longer its only reader, so this warms what dictation
            // needs from it as well.
            EmojiTable.warmUp()
            let emojiTable = EmojiStripTable.shared
            await MainActor.run { [weak self] in
                self?.offensive = offensive
                self?.installResources(wordList: loaded, emojiTable: emojiTable)
            }
        }
    }

    /// Resource delivery is another reason to update the row, even if the user
    /// has stopped typing. Rebuild from the current field, never from the word
    /// that happened to start the background load.
    func installResources(wordList: TypingWordList, emojiTable: EmojiStripTable) {
        self.wordList = wordList
        self.emojiTable = emojiTable
        forms = SuggestionForms(names: [], table: wordList.capitalized)
        learnNames()
        onWordListLoaded?(wordList)
        publishNextCharacters(after: precedingContext)
        refreshCurrentCandidates()
    }

    /// Reads which of the list's words are names once both dictionaries are
    /// here, off the main thread.
    private func learnNames() {
        guard let localSpelling, !wordList.isEmpty else { return }
        let list = wordList
        Task.detached(priority: .utility) { [weak self] in
            let forms = SuggestionForms(words: list, spelling: localSpelling)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.forms = forms
                refreshCurrentCandidates()
            }
        }
    }

    /// The shipped word list once it has loaded, nil before: a value, so work
    /// off the main thread can ask it whether a word is ordinary.
    var loadedWordList: TypingWordList? {
        wordList.isEmpty ? nil : wordList
    }

    /// Installs the user's replacements and contacts when UIKit delivers them.
    /// Delivery is asynchronous and often arrives after a word has already been
    /// typed, so it is itself a reason to rebuild the visible candidates.
    func installLexicon(_ entries: [LexiconEntry]) {
        guard entries != lexiconEntries else { return }
        lexiconEntries = entries
        refreshCurrentCandidates()
    }

    /// Picks up vocabulary edited in the containing app while this extension
    /// instance was suspended. iOS commonly reuses the instance on return.
    func installCustomVocabulary(_ rawValue: String) {
        let words = CustomVocabulary.terms(rawValue)
        guard words != customWords else { return }
        customWords = words
        loweredCustomWords = words.map { $0.lowercased() }
        refreshCurrentCandidates()
    }

    /// Installs the user's snippets (Settings › Snippets) as
    /// typing shortcuts.
    ///
    /// They behave exactly as an iOS text replacement does on this keyboard:
    /// the expansion is offered as the strip's first chip while the trigger is
    /// being typed, and a trigger typed in full expands on space, with the
    /// typed word one tap or one Delete away. Only one-word triggers: a
    /// composition is one word, and "my address" can never be typed as one.
    func installSnippets(_ snippets: [Snippet]) {
        let entries = snippets.compactMap { snippet -> LexiconEntry? in
            let trigger = snippet.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trigger.isEmpty, !snippet.expansion.isEmpty,
                  trigger.allSatisfy(WordComposer.isWordCharacter)
            else { return nil }
            return LexiconEntry(userInput: trigger, documentText: snippet.expansion)
        }
        guard entries != snippetEntries else { return }
        snippetEntries = entries
        refreshCurrentCandidates()
    }

    private func refreshCurrentCandidates() {
        guard hasDocumentContext,
              policy.allowsSuggestions,
              KeyboardPreferences.typingSuggestionsEnabled,
              pendingSwipe == nil, pendingRevert == nil
        else { return }
        let key = SuggestionCache.Key(prefix: composer.text.lowercased(), language: language)
        publishStrip(for: context(
            composition: composer.text,
            origin: composer.origin,
            preceding: precedingWord,
            checked: cache.value(for: key),
            local: localAnswers[key]
        ))
        // The dictionaries may have loaded after this word was begun; a
        // redraw is then the first chance to ask them about it.
        askLocalSpellingIfNeeded(about: composer.text, key: key)
    }

    // MARK: - Shift

    /// The user set Shift by hand. The next word's chips follow it; a word
    /// already begun has its own case.
    ///
    /// Never called for the changes the keyboard makes itself, so typing
    /// redraws nothing here.
    func shiftChosen(_ state: ShiftState, at document: DocumentSnapshot) {
        chosenShiftAnchor = document
        let chosen = state == .locked ? nil : state
        guard chosen != chosenShift else { return }
        chosenShift = chosen
        if composer.isEmpty { refreshCurrentCandidates() }
    }

    /// Caps Lock went on or off, whoever did it.
    func capsLockChanged(to isLocked: Bool) {
        guard isLocked != isCapsLocked else { return }
        isCapsLocked = isLocked
        if composer.isEmpty || TypingCandidates.isAllCaps(composer.text) { refreshCurrentCandidates() }
    }

    /// How the words offered next are capitalized: as Shift has the keys.
    private var nextWordCapitals: UITextAutocapitalizationType {
        if isCapsLocked || autocapitalization == .allCharacters { return .allCharacters }
        if let chosenShift { return chosenShift == .on ? .words : .none }
        return KeyboardPreferences.autoCapitalizationEnabled ? autocapitalization : .none
    }

    private static func capitalized(_ words: [String], as capitals: UITextAutocapitalizationType) -> [String] {
        switch capitals {
        case .allCharacters: words.map { $0.uppercased() }
        case .words: words.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        default: words
        }
    }

    var isPersistentLearningAvailable: Bool { learned.isPersistent }

    var learnedWordCount: Int { learned.snapshot().count }

    /// The words this keyboard has learned, which the grammar check must
    /// leave alone. Read after a pause, never per keystroke.
    var learnedWords: [String] { learned.snapshot().words }

    /// What the grammar check must leave alone from the system lexicon: each
    /// text replacement's shortcut, and the contact names the word list does
    /// not already know.
    ///
    /// Not a replacement's expansion. Every iPhone ships "omw" → "On my way!",
    /// and keeping the expansion made "on", "my" and "way" words no check
    /// could touch, for every user: "interested on" was never fixed. Nor a
    /// contact name that is an ordinary word: a contact called Will must not
    /// stop "will" being checked, and the checker never flags a listed word
    /// as a misspelling anyway.
    var lexiconWords: [String] {
        lexiconEntries.compactMap { entry in
            if entry.userInput.caseInsensitiveCompare(entry.documentText) != .orderedSame { return entry.userInput }
            return isListedWord(entry.documentText) ? nil : entry.documentText
        }
    }

    /// Whether `word` is in the shipped list, for telling English text apart.
    func isListedWord(_ word: String) -> Bool { wordList.rank(of: word) != nil }

    /// Whether the shipped list has loaded; it loads off the main thread.
    var hasWordList: Bool { !wordList.isEmpty }

    /// Picks up resets made in Settings while this instance was off screen.
    /// iOS keeps a keyboard alive between appearances, and one holding its
    /// old copy would write it back on the next learned word — undoing an
    /// Unblock, or bringing back words the user reset. The file is read off
    /// the main thread; only the small blocked set comes back to it.
    func reloadLearnedWords() {
        let handler: @Sendable (LearnedWords, Bool) -> Void = { [weak self] words, changed in
            let blocked = words.blockedWords
            Task { @MainActor [weak self] in self?.adoptLearnedWords(blocked: blocked, changed: changed) }
        }
        learned.reload(handler)
    }

    /// The strip may already be up for a word the field opened on, worked out
    /// without the words that have just arrived.
    private func adoptLearnedWords(blocked: Set<String>, changed: Bool) {
        let blockedChanged = blocked != blockedWords
        guard changed || blockedChanged else { return }
        blockedWords = blocked
        if blockedChanged {
            cache.removeAll()
            lastRefresh = nil
        }
        refreshCurrentCandidates()
    }

    /// For a process about to end: learned words are written behind the
    /// keystroke, and a queued write would not survive `exit`.
    @discardableResult
    func flushPendingWrites(timeout: DispatchTimeInterval = .milliseconds(150)) -> Bool {
        learned.flush(timeout: timeout)
    }

    // MARK: - Document

    /// Adopts the current field. Resets everything document-scoped: a new field
    /// is a new document, and carrying an assertion or a half-typed word across
    /// is how a keyboard corrects a password field's contents into a message.
    ///
    /// Also retires any deferred checker task. The quiet-period wait is 90 ms,
    /// and without a cancel plus a generation bump a task born in the previous
    /// field wakes, sees a matching generation, and publishes that field's
    /// completions into this one.
    func documentChanged(
        policy newPolicy: TypingFieldPolicy,
        autocapitalization newAutocapitalization: UITextAutocapitalizationType = .sentences
    ) {
        pendingCheck?.cancel()
        pendingCheck = nil
        pendingLocal?.cancel()
        pendingLocal = nil
        generation += 1
        pendingSwipe = nil
        policy = newPolicy
        autocapitalization = newAutocapitalization
        chosenShift = nil
        emojiRecents = KeyboardPreferences.suggestedEmojiRecents
        composer.reset()
        // A word erased in one field and a word typed in the next are not a
        // fix, and taps belong to the word they were made in.
        erasedWord = nil
        tapOffsets = []
        precedingWord = nil
        precedingContext = []
        hostHasWord = false
        opening = nil
        countedCommit = nil
        hasDocumentContext = false
        assertedWords.removeAll()
        pendingRevert = nil
        calculation = nil
        cache.removeAll()
        lastRefresh = nil
        publish(.none)
        hasJustDeleted = false
        publishNextCharacters(after: [])
    }

    /// Retire field work before UIKit starts switching apps or keyboards.
    func suspend() {
        documentChanged(policy: policy, autocapitalization: autocapitalization)
    }

    /// Keep the current word and undo state intact. Do not reload the system
    /// dictionary on the next key: reclaimed memory is needed by the keyboard.
    /// The controller restores dictionary support after sustained recovery.
    func reduceMemoryUsage() {
        guard !isMemoryConstrained else { return }
        isMemoryConstrained = true
        pendingCheck?.cancel()
        pendingCheck = nil
        pendingLocal?.cancel()
        pendingLocal = nil
        generation += 1
        checker.releaseMemory()
        cache = SuggestionCache()
        localAnswers.removeAll()
        refreshCurrentCandidates()
        onMemoryPressure?()
    }

    func resumeAfterMemoryPressure() {
        guard isMemoryConstrained else { return }
        isMemoryConstrained = false
        // Resolve and load lazily on a future typing pause, not during recovery.
        hasResolvedLanguage = false
        lastRefresh = nil
    }

    /// Reconciles the composition against what the document says, then
    /// recomputes. Called after a cursor move, a dictation insertion, or any
    /// edit this keyboard did not make itself.
    ///
    /// `isFieldEmpty` is what the field says when the document says nothing
    /// (`DocumentSnapshot/unknown`). A host that never answered says the same
    /// while a word is being typed, and that word must not be dropped over
    /// it, so it is dropped only once the host has shown it.
    func reconcile(document: DocumentSnapshot, isFieldEmpty: Bool = false) {
        isMidWord = document.isMidWord
        let composed = composer.text
        composer.reconcile(documentBefore: document.before)
        // Another word now, so where the fingers landed for the last one says
        // nothing about it.
        if composer.text != composed {
            tapOffsets = []
            alignTapOffsets()
        }
        // The swipe's own insertion is what triggers the first of these. The
        // word is still the tail of the document, so its alternates stand —
        // reconciling the composer to an empty composition must not take them
        // down with it.
        if let pendingSwipe,
           SwipeAlternates.isArmed(word: pendingSwipe.word, documentBefore: document.before)
        {
            publishSwipeAlternates()
            return
        }
        pendingSwipe = nil
        // The host reporting back the keystroke this engine has just worked
        // the strip out for, which happens after every one of them. Nothing
        // has changed, and doing it again also restarted the pause the system
        // checker waits for.
        if isFieldEmpty, hostHasWord, !composer.isEmpty {
            composer.reset()
            forgetWordInProgress()
            hostHasWord = false
            pendingRevert = nil
            opening = nil
        }
        let startsSentence = isFieldEmpty && composer.isEmpty
            && (opening != .sentence || !shiftOpensSentence)
        guard startsSentence || lastRefresh != refreshInputs(document) else { return }
        if startsSentence {
            opening = .sentence
            shiftOpensSentence = true
        }
        refresh(document: document)
    }

    /// Everything a strip is worked out from that can change without somebody
    /// telling the engine. Words, dictionaries and vocabulary arriving late
    /// each redraw the strip themselves.
    private struct RefreshInputs: Equatable {
        let document: DocumentSnapshot
        let composer: WordComposer
        let suggestionsEnabled: Bool
    }

    /// What the strip on screen was worked out from, or `nil` once something
    /// other than a refresh has touched it.
    private var lastRefresh: RefreshInputs?

    private func refreshInputs(_ document: DocumentSnapshot) -> RefreshInputs {
        RefreshInputs(
            document: document,
            composer: composer,
            suggestionsEnabled: KeyboardPreferences.typingSuggestionsEnabled
        )
    }

    // MARK: - Typing

    func insert(
        _ text: String,
        origin: WordComposer.Origin = .typed,
        tap: TapOffset? = nil,
        document: DocumentSnapshot
    ) {
        pendingRevert = nil
        pendingSwipe = nil
        opening = nil
        chosenShift = nil
        hostHasWord = false
        isMidWord = document.isMidWord
        hasJustDeleted = false
        let before = composer.text
        measured("composer.insert") { composer.insert(text, origin: origin) }
        if composer.text == before + text, text.count == 1 {
            tapOffsets.append(tap)
        }
        alignTapOffsets()
        refresh(document: document)
    }

    func deleteBackward(document: DocumentSnapshot) {
        pendingRevert = nil
        pendingSwipe = nil
        isMidWord = document.isMidWord
        hasJustDeleted = true
        // The first delete into a typed word marks it as the one being fixed.
        if erasedWord == nil, composer.origin == .typed, composer.text.count >= 2 {
            erasedWord = composer.text
        }
        composer.deleteBackward()
        if !tapOffsets.isEmpty { tapOffsets.removeLast() }
        alignTapOffsets()
        refresh(document: document)
    }

    func resetComposition(origin: WordComposer.Origin = .typed, document: DocumentSnapshot) {
        pendingSwipe = nil
        isMidWord = document.isMidWord
        composer.reset(origin: origin)
        tapOffsets = []
        erasedWord = nil
        refresh(document: document)
    }

    /// Keeps one tap per composed character, dropping the oldest when the
    /// composer took text the keyboard did not type and padding with unknowns.
    private func alignTapOffsets() {
        let count = composer.text.count
        if tapOffsets.count > count {
            tapOffsets.removeFirst(tapOffsets.count - count)
        } else if tapOffsets.count < count {
            tapOffsets.insert(contentsOf: [TapOffset?](repeating: nil, count: count - tapOffsets.count), at: 0)
        }
    }

    /// A typed word was finished by a boundary key, as `final` (after any
    /// autocorrection). If the user had deleted into an earlier spelling and
    /// typed this one in its place, and the two are plausibly the same word
    /// mistyped, that is a fix to learn (`LearnedWords.noteFix`).
    func wordCommitted(_ final: String) {
        defer { forgetWordInProgress() }
        // A word that was already there, dictated perhaps, was not typed here.
        countedCommit = composer.origin == .typed ? noteUse(final) : nil
        guard let erased = erasedWord,
              KeyboardPreferences.learnAsITypeEnabled,
              policy.allowsSuggestions,
              Self.isSlip(erased, of: final, rows: layout.rows),
              !offensive.blocks(final, allowSwears: KeyboardPreferences.suggestSwearWords)
        else { return }
        learned.update { $0.noteFix(typo: erased, fix: final) }
    }

    /// The word being typed ended without being finished, as when a key
    /// replaced a selection after it. What was noted about it must not be
    /// read as being about the next one.
    func forgetWordInProgress() {
        erasedWord = nil
        tapOffsets = []
    }

    /// Counts an ordinary word the user typed or picked, so the words they
    /// use come first (``PersonalWords``).
    ///
    /// Only words the shipped list has. A word it does not have may be
    /// anything, a password typed in the wrong field included, and has its
    /// own rule: three times before it is kept (``noteCompletedWord(_:)``).
    /// Nothing in a field that is not for writing, such as a name or an
    /// address, and nothing the user asked never to be offered.
    ///
    /// Returns what was counted, if anything was.
    @discardableResult
    func noteUse(_ word: String) -> String? {
        guard KeyboardPreferences.learnAsITypeEnabled,
              policy.allowsSuggestions, policy.isProse,
              wordList.serves(layout),
              word.count > 1
        else { return nil }
        let key = String(decoding: TypingWordList.key(word), as: UTF8.self)
        guard wordList.contains(key), !blockedWords.contains(key),
              !blockedWords.contains(key.replacingOccurrences(of: "'", with: "\u{2019}")), !offensive.blocks(key, allowSwears: false)
        else { return nil }
        learned.updateLater { $0.noteUse(key) }
        return key
    }

    /// The user picked `picked` from the strip for the word they had typed.
    /// A correction (not a longer version of what was typed) is a fix.
    func notePickedCorrection(typed: String, picked: String) {
        guard KeyboardPreferences.learnAsITypeEnabled,
              policy.allowsSuggestions,
              typed.count >= 2,
              !picked.lowercased().hasPrefix(typed.lowercased()),
              Self.isSlip(typed, of: picked, rows: layout.rows)
        else { return }
        learned.update { $0.noteFix(typo: typed, fix: picked) }
    }

    /// Whether `typo` reads as `word` with a slip of the fingers rather than a
    /// different word: two letters or more, starting with the same or a
    /// neighbouring key, and within about one weighted edit per four letters
    /// (neighbouring keys count less). "Ciry" for "City" is; "Sunda" for
    /// "Saturday" is a change of mind, and teaches nothing.
    static func isSlip(_ typo: String, of word: String, rows: [String]) -> Bool {
        let a = typo.lowercased()
        let b = word.lowercased()
        guard a.count >= 2, b.count >= 2, a != b,
              b.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "\u{2019}" }),
              let first = a.first, let wordFirst = b.first
        else { return false }
        let sameStart = first == wordFirst
            || KeyProximity.areAdjacent(first, wordFirst, rows: rows)
            || a.dropFirst().first == wordFirst
            || b.dropFirst().first == first
        guard sameStart else { return false }
        let allowance = max(1.0, Double(b.count) / 4)
        return KeyProximity.weightedDistance(a, b, maximum: allowance + 1, rows: rows) <= allowance
    }

    /// The word the user asserted by tapping their own spelling. It stops being
    /// corrected, and — if learning is on — becomes a word the keyboard knows.
    func assert(_ word: String) {
        assertedWords.insert(word.lowercased())
        pendingRevert = nil
        // The correction on the strip was for this word. Left standing, the
        // next space made it anyway.
        defer { refreshCurrentCandidates() }
        guard KeyboardPreferences.learnAsITypeEnabled else { return }
        learned.update { $0.learn(word) }
        blockedWords.remove(word.lowercased())
    }

    /// Records that an autocorrect was applied, so the next Delete can undo it
    /// and the strip can offer the original back.
    ///
    /// Must be called *after* the boundary has been fed through ``insert(_:origin:document:)``,
    /// not before: every insertion clears the pending revert, so a correction
    /// noted first was wiped by the space that applied it — which left Delete
    /// with nothing to restore and the feature switched off in practice.
    func noteCorrection(typed: String, replacement: String, boundary: String) {
        pendingRevert = AppliedCorrection(
            typed: typed,
            replacement: replacement,
            boundary: boundary
        )
        guard policy.allowsSuggestions else { return }
        publish(revertStrip(typed: typed))
    }

    /// Consumes the pending revert. Asserting the restored word is the point:
    /// a user who put their word back once should not have to do it again.
    func takeRevert(
        documentBefore: String?,
        hasSelection: @autoclosure () -> Bool = false
    ) -> AppliedCorrection? {
        guard let pendingRevert,
              pendingRevert.isArmed(documentBefore: documentBefore)
        else {
            // Either there was nothing to revert, or the cursor has left the
            // correction behind. Both mean the offer is over.
            self.pendingRevert = nil
            return nil
        }
        // Not over a selection, which a deletion would remove instead. The
        // offer stands for when it is gone.
        guard !hasSelection() else { return nil }
        self.pendingRevert = nil
        lastRefresh = nil
        publish(.none)
        assertedWords.insert(pendingRevert.typed.lowercased())
        if KeyboardPreferences.learnAsITypeEnabled {
            // Only what this correction added.
            if let counted = countedCommit {
                learned.updateLater { $0.forgetUse(counted) }
                countedCommit = nil
            }
            let typed = pendingRevert.typed
            learned.update {
                $0.learn(typed)
                // A learned fix taken back is never applied again.
                $0.rejectFix(typo: typed)
            }
        }
        return pendingRevert
    }

    /// A word the swipe recogniser chose. It becomes the composition so the
    /// strip can offer the runners-up for one tap, but it is marked `.swipe` and
    /// is therefore never autocorrected: the recogniser already picked from the
    /// dictionary, and correcting its answer would be two guesses stacked.
    ///
    /// `documentBefore` is the text it was typed after or, where the app has
    /// answered already, up to and with the word and its space.
    func noteSwipeWord(_ word: String, alternates: [String], documentBefore: String? = nil) {
        pendingCheck?.cancel()
        pendingCheck = nil
        pendingLocal?.cancel()
        pendingLocal = nil
        generation += 1
        lastRefresh = nil
        composer.adopt(word, origin: .swipe)
        // Kept beside the composer rather than inside it. The document reads
        // "word " and the composer describes the word the cursor is inside, so
        // after a swipe the composition is empty and correct — see
        // ``SwipeAlternates``.
        pendingSwipe = PendingSwipe(word: word, alternates: alternates)
        pendingRevert = nil
        publishSwipeAlternates()
        // The next tap starts the word after this one.
        hasJustDeleted = false
        let typed = word + " "
        let before = documentBefore ?? ""
        swipeContext = PrecedingWord.context(in: before.hasSuffix(typed) ? before : before + typed)
        publishNextCharacters(after: swipeContext, prefix: "")
    }

    /// The words up to and with the last swiped one, which say what comes next
    /// for as long as it stands.
    private var swipeContext: [String] = []

    /// The swiped word still standing before the cursor, if there is one.
    /// A swiped word and its alternates without any the keyboard may not
    /// offer; the best remaining reading takes the blocked word's place. Nil
    /// when nothing is left.
    func screenedSwipe(_ word: String, alternates: [String]) -> (String, [String])? {
        let allowSwears = KeyboardPreferences.suggestSwearWords
        let readings = offensive.filter([word] + alternates, after: precedingWord, allowSwears: allowSwears)
            // A word the user blocked is no more a swipe's answer than a
            // suggestion: the next reading takes its place.
            .filter { blockedWords.isEmpty || !blockedWords.contains($0.lowercased()) }
        guard let first = readings.first else { return nil }
        return (first, Array(readings.dropFirst()))
    }

    var pendingSwipeWord: String? { pendingSwipe?.word }
    var pendingSwipeAlternates: [String] { pendingSwipe?.alternates ?? [] }

    private func publishSwipeAlternates() {
        guard let pendingSwipe else { return }
        // Alternates are suggestions, and a field that turned them off gets
        // none — the swiped word itself still goes in.
        guard policy.allowsSuggestions else {
            publish(.none)
            return
        }
        publish(
            TypingStrip(
                candidates: pendingSwipe.alternates
                    .prefix(TypingCandidates.slotCount)
                    .map {
                        // Shown in the case they would be inserted in, so a
                        // swipe made with shift on does not offer lowercase
                        // chips that arrive capitalised.
                        TypingCandidate(
                            text: TypingCandidates.matchingCase(
                                of: pendingSwipe.word,
                                applyingTo: $0
                            ),
                            kind: .swipeAlternate
                        )
                    },
                autocorrection: nil
            )
        )
    }

    private struct PendingSwipe {
        let word: String
        let alternates: [String]
    }

    /// Cleared the moment the document stops ending in the swiped word, which
    /// is any keystroke, any deletion, or a cursor that has moved on.
    private var pendingSwipe: PendingSwipe?

    /// Counts a completed word toward learning. A word typed three times and
    /// never reverted is a word the user means.
    func noteCompletedWord(_ word: String) {
        guard KeyboardPreferences.learnAsITypeEnabled,
              policy.allowsSuggestions,
              word.count >= 3,
              word.allSatisfy({ $0.isLetter || $0 == "'" }),
              !wordList.contains(word)
        else { return }
        let snapshot = learned.snapshot()
        // Already known: nothing to learn, and no reason to touch the file.
        guard !snapshot.contains(word) else { return }
        learned.update { $0.note(word) }
    }

    /// "Add to dictionary" from Writing check: the word is the user's from
    /// now on, completed and never corrected.
    func learn(_ word: String) {
        guard policy.allowsTypingIntelligence, !word.isEmpty else { return }
        learned.update { $0.learn(word) }
        blockedWords.remove(word.lowercased())
    }

    /// The user long-pressed `word` on the strip: it is never offered again,
    /// never corrected to, and never a swipe's answer. Persisted with the
    /// learned words, and undone only from Settings.
    ///
    /// Not gated on Learn as I type. That switch is about the keyboard
    /// drawing conclusions on its own; this is an instruction.
    @discardableResult
    func block(_ word: String) -> LearnedWords.Blocking? {
        let key = word.lowercased()
        guard !key.isEmpty else { return nil }
        let blocking = learned.snapshot().blocking(word)
        let now = Date()
        learned.update { $0.block(word, now: now) }
        blockedWords.insert(key)
        cache.removeAll()
        // A swipe's alternates own the strip until the next key, so the
        // blocked one leaves that row too rather than waiting for it to end.
        if let swipe = pendingSwipe {
            pendingSwipe = PendingSwipe(
                word: swipe.word,
                alternates: swipe.alternates.filter { $0.lowercased() != key }
            )
            publishSwipeAlternates()
        }
        refreshCurrentCandidates()
        return blocking
    }

    /// The Undo offered straight after a block.
    func undoBlock(_ blocking: LearnedWords.Blocking) {
        learned.update { $0.undo(blocking) }
        if !blocking.wasBlocked { blockedWords.remove(blocking.word.lowercased()) }
        cache.removeAll()
        refreshCurrentCandidates()
    }

    var blockedWordCount: Int { blockedWords.count }

    func resetLearnedWords() {
        learned.removeAll()
    }

    // MARK: - Lexicon

    /// The user's own text replacements and contact names, which Apple exposes
    /// to keyboard extensions specifically so that "omw" can mean "On my way!"
    /// for the person who set that up. Requested once per keyboard instance.
    /// The handler is explicitly `@Sendable`, and that is not decoration.
    ///
    /// A closure written inside a `@MainActor` type inherits that isolation, so
    /// Swift compiles a main-thread assertion into it. UIKit delivers this
    /// particular completion on a background queue — which turned the assertion
    /// into `BUG IN CLIENT OF LIBDISPATCH: Block was expected to execute on
    /// queue [com.apple.main-thread]`, a SIGTRAP about two seconds after the
    /// keyboard appeared. A keyboard extension that traps is not reported to
    /// the user as a crash: iOS just puts the previous keyboard back, so the
    /// symptom is "the vocaphone keyboard will not open".
    ///
    /// Marking the closure `@Sendable` opts it out of inheriting isolation, and
    /// the hop back to the main actor is then explicit.
    func loadLexicon(from controller: UIInputViewController) {
        let handler: @Sendable (UILexicon) -> Void = { [weak self] lexicon in
            // `UILexicon.entries` is itself main-actor isolated, so the read has
            // to happen *after* the hop, not before it. The lexicon travels
            // across in a box because it is not `Sendable` — which is true, and
            // safe here precisely because nothing touches it until it is back on
            // the main actor.
            let delivery = UncheckedBox(lexicon)
            Task { @MainActor [weak self] in
                let entries = delivery.value.entries.map {
                    LexiconEntry(userInput: $0.userInput, documentText: $0.documentText)
                }
                self?.installLexicon(entries)
            }
        }
        controller.requestSupplementaryLexicon(completion: handler)
    }

    // MARK: - Computation

    private func refresh(document: DocumentSnapshot) {
        // Retire the previous composition even when this refresh exits early.
        pendingCheck?.cancel()
        pendingCheck = nil
        pendingLocal?.cancel()
        pendingLocal = nil
        generation += 1
        lastRefresh = refreshInputs(document)
        // Before the word being typed, which the document already ends in:
        // asked about the whole of it, the word before was the half-typed
        // word itself, and nothing ever followed that.
        let isInDocument = document.before?.hasSuffix(composer.text) == true
        let lead = isInDocument
            ? document.before.map { String($0.dropLast(composer.text.count)) }
            : document.before
        let leadingWords = PrecedingWord.context(in: lead)
        measured("nextCharacters") { publishNextCharacters(after: leadingWords) }
        guard KeyboardPreferences.typingSuggestionsEnabled, policy.allowsSuggestions
        else {
            publish(.none)
            return
        }

        // A correction that can still be taken back owns the strip, the same way
        // a swiped word owns it while its alternates stand.
        //
        // This is also what retires the offer. `reconcile` runs on every
        // keystroke in this field, so clearing the revert there would clear it
        // on the very keystroke that applied the correction — the boundary key
        // — and undo would be dead again. Asking the document instead means the
        // offer survives exactly as long as the correction is still in front of
        // the cursor, and disarms itself the moment the cursor moves away.
        if let pendingRevert {
            guard pendingRevert.isArmed(documentBefore: document.before) else {
                self.pendingRevert = nil
                publish(.none)
                return
            }
            textBefore = document.before
            textAfter = document.after
            publish(revertStrip(typed: pendingRevert.typed))
            return
        }

        let generation = generation
        let composition = composer.text
        // Free unless the text before the cursor ends in "=".
        calculation = InlineArithmetic.result(before: document.before)
        if !composition.isEmpty { prepareResources() }
        let origin = composer.origin
        if document.before != nil { hostHasWord = isInDocument && !composition.isEmpty }
        let preceding = measured("precedingWord") { PrecedingWord.lastWord(in: lead) }
        precedingWord = preceding
        precedingContext = leadingWords
        // A host that did not answer leaves the last answer standing, for as
        // long as nothing has been typed.
        if document != .unknown {
            opening = preceding == nil
                ? SentenceOpening(after: lead ?? "")
                : nil
            shiftOpensSentence = SentenceBoundary.endsSentence(lead ?? "")
        }
        // As the controller has it: a host that did not answer moved nothing.
        if document != .unknown, document != chosenShiftAnchor { chosenShift = nil }
        textBefore = document.before
        textAfter = document.after
        hasDocumentContext = true

        // Nothing being composed: prediction needs no checker, so it renders on
        // this turn rather than costing a hop.
        guard !composition.isEmpty else {
            publishStrip(
                for: context(composition: "", origin: origin, preceding: preceding, checked: nil)
            )
            // A rest after a word serves to load the checker as well.
            if preceding != nil, !checker.isLoaded, !isMemoryConstrained {
                pendingCheck = Task { @MainActor [weak self] in _ = await self?.loadCheckerAtRest(generation) }
            }
            return
        }

        let key = SuggestionCache.Key(prefix: composition.lowercased(), language: language)
        if let cached = cache.value(for: key),
           !cached.leavesOutCompletions || wordListFillsStrip(for: composition)
        {
            publishStrip(
                for: context(
                    composition: composition,
                    origin: origin,
                    preceding: preceding,
                    checked: cached,
                    local: localAnswers[key]
                )
            )
            askLocalSpellingIfNeeded(about: composition, key: key)
            return
        }

        // Nothing is asked while the hand is moving.
        //
        // The strip still updates on this keystroke, from the shipped word list
        // — that is the `publishStrip` below, and it costs a quarter of a
        // millisecond. What waits is the checker, and every further keystroke
        // cancels the wait and starts it again, so a burst of typing asks it
        // nothing at all and a pause asks it once.
        let local = localAnswers[key]
        let asksLocal = local == nil && canAskLocalSpelling(about: composition)
        // With nothing to show yet and an answer a few milliseconds away,
        // the words already up stay until it lands: emptying the strip for
        // one frame and filling it the next is a flicker on every typo.
        publishStrip(
            for: context(
                composition: composition,
                origin: origin,
                preceding: preceding,
                checked: nil,
                local: local
            ),
            keepingCurrentIfEmpty: asksLocal
        )
        if asksLocal {
            askLocalSpelling(about: composition, key: key, generation: generation)
        }
        pendingCheck?.cancel()
        guard !isMemoryConstrained else { return }
        pendingCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.checkerQuietPeriod)
            guard !Task.isCancelled, let self, generation == self.generation else { return }
            // Our own dictionaries know the word, so it stands. All that is
            // left to ask for is words to go on with, if ours are too few.
            let isOurs = self.localAnswers[key]?.isKnown == true
            let isFull = self.wordListFillsStrip(for: composition)
            if isOurs, isFull { return }
            guard await self.loadCheckerAtRest(generation) else { return }
            // Up to three questions, two of them slow, with the main thread
            // given back between them: a finger that lands during one waits
            // for that one and not for all three, and the rest are not asked.
            //
            // The slow two only where the answer can show. Our own words come
            // first in the row, so a rowful of them leaves no room for the
            // checker's; and a word that is known is not a slip.
            guard await self.givesWay(generation) else { return }
            let completions = isFull ? [] : self.checker.completions(for: composition, language: self.language)
            guard await self.givesWay(generation) else { return }
            let isKnown = isOurs || self.checker.isKnown(composition, language: self.language)
            guard await self.givesWay(generation) else { return }
            let guesses = isKnown ? [] : self.checker.guesses(for: composition, language: self.language)
            let key = SuggestionCache.Key(prefix: composition.lowercased(), language: self.language)
            let value = SuggestionCache.Value(
                completions: completions,
                guesses: guesses,
                isKnown: isKnown,
                // Computed here rather than inside `context`, which the
                // cache-hit path also runs.
                // The dictionaries' own guesses when they have answered:
                // the checker adds to them, it does not take them away.
                similar: self.localAnswers[key]?.guesses
                    ?? self.wordList.similarWords(to: composition, limit: 2),
                leavesOutCompletions: isFull
            )
            guard self.hasMemoryHeadroom() else {
                self.reduceMemoryUsage()
                return
            }
            guard generation == self.generation else { return }
            self.cache.insert(value, for: key)
            self.publishStrip(
                for: self.context(
                    composition: composition,
                    origin: origin,
                    preceding: preceding,
                    checked: value,
                    local: self.localAnswers[key]
                )
            )
        }
    }

    /// Has the checker ready to be asked, or says not to. Its first load waits
    /// for ``checkerLoadPeriod`` without a key, and for no finger to be down:
    /// one that holds Space for the trackpad types nothing.
    private func loadCheckerAtRest(_ generation: Int) async -> Bool {
        if !checker.isLoaded {
            repeat {
                try? await Task.sleep(for: checkerLoadPeriod)
                guard !Task.isCancelled, generation == self.generation else { return false }
            } while isTouched()
        }
        guard hasMemoryHeadroom() else {
            reduceMemoryUsage()
            return false
        }
        if !hasResolvedLanguage {
            language = resolvedLanguage()
            hasResolvedLanguage = true
        }
        if !checker.isLoaded { checker.load(language: language) }
        return true
    }

    /// Whether the word list alone has enough words that go on from
    /// `composition`, and may be offered, to fill the row.
    private func wordListFillsStrip(for composition: String) -> Bool {
        guard wordList.serves(layout) else { return false }
        return offensive.filter(
            wordList.completions(for: composition, limit: 12),
            after: precedingWord,
            allowSwears: KeyboardPreferences.suggestSwearWords
        )
        .count { !blockedWords.contains($0.lowercased()) } >= TypingCandidates.slotCount
    }

    /// Lets waiting touches in, and says whether `generation` is still the
    /// word being typed. A sleep and not a yield: a yield goes on within the
    /// same turn of the run loop, where no touch is delivered.
    private func givesWay(_ generation: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(1))
        return !Task.isCancelled && generation == self.generation
    }

    /// Whether the shipped dictionaries have anything to say about
    /// `composition`. English only, as the dictionary is. A word of one or
    /// two letters has no guess worth making. A keyboard short of memory still
    /// asks: they are loaded already, and without the system checker they are
    /// what keeps autocorrect working.
    private func canAskLocalSpelling(about composition: String) -> Bool {
        localSpelling != nil
            && composition.count >= LocalSpellingAnswer.minimumLength
            && wordList.serves(layout)
    }

    private func askLocalSpellingIfNeeded(about composition: String, key: SuggestionCache.Key) {
        guard localAnswers[key] == nil, canAskLocalSpelling(about: composition) else { return }
        askLocalSpelling(about: composition, key: key, generation: generation)
    }

    /// Asks the shipped dictionaries about `composition` on another thread
    /// and redraws the strip with the answer, usually within the frame.
    private func askLocalSpelling(about composition: String, key: SuggestionCache.Key, generation: Int) {
        guard let spelling = localSpelling else { return }
        let list = wordList
        pendingLocal = Task.detached(priority: .userInitiated) { [weak self] in
            let answer = LocalSpellingAnswer.make(for: composition, spelling: spelling, wordList: list)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                self?.adopt(answer, for: key, generation: generation)
            }
        }
    }

    /// Asks the shipped dictionaries here and now, when a space or a mark ends
    /// a word before their answer about it is back.
    ///
    /// The boundary applies only what the strip had already worked out, so a
    /// space that came first left "recieve" standing, with "receive" in the
    /// row from the letter before. A few milliseconds in a Release build, and
    /// only for a word they do not know that has not been answered yet.
    func settleCorrection() {
        let composition = composer.text
        let key = SuggestionCache.Key(prefix: composition.lowercased(), language: language)
        guard KeyboardPreferences.autocorrectIsActive, policy.appliesCorrections, policy.allowsSuggestions,
              composer.isAutocorrectable, !isMidWord, canAskLocalSpelling(about: composition),
              localAnswers[key] == nil, cache.value(for: key) == nil,
              let spelling = localSpelling
        else { return }
        pendingLocal?.cancel()
        adopt(
            LocalSpellingAnswer.make(for: composition, spelling: spelling, wordList: wordList),
            for: key,
            generation: generation
        )
    }

    private func adopt(_ answer: LocalSpellingAnswer, for key: SuggestionCache.Key, generation: Int) {
        if localAnswers.count >= Self.localAnswerLimit { localAnswers.removeAll(keepingCapacity: true) }
        localAnswers[key] = answer
        // Only the word it was asked about, and only while nothing better
        // has arrived: the system checker's answer stands once it is in.
        guard generation == self.generation, key.prefix == composer.text.lowercased() else { return }
        refreshCurrentCandidates()
    }

    /// How much of a contact's name has to be typed before it is suggested.
    static let nameSuggestionLength = 3

    /// The same for a text replacement and a custom word. Every iPhone comes
    /// with "omw", and at one letter it had "On my way!" where "of" or "on"
    /// should be.
    static let shortcutSuggestionLength = 2

    private func context(
        composition: String,
        origin: WordComposer.Origin,
        preceding: String?,
        checked: SuggestionCache.Value?,
        local: LocalSpellingAnswer? = nil
    ) -> TypingCandidates.Context {
        measured("build context") {
            buildContext(
                composition: composition,
                origin: origin,
                preceding: preceding,
                checked: checked,
                local: local
            )
        }
    }

    private func buildContext(
        composition: String,
        origin: WordComposer.Origin,
        preceding: String?,
        checked: SuggestionCache.Value?,
        local: LocalSpellingAnswer?
    ) -> TypingCandidates.Context {
        let snapshot = learned.snapshot()
        var context = TypingCandidates.Context()
        context.composition = composition
        context.origin = origin
        context.precedingWord = preceding
        context.layoutRows = layout.rows
        let lowered = composition.lowercased()
        // One pass for both, over the folded copies: the prefix matches that
        // reach the strip, and the exact match that outranks it.
        var lexiconCompletions: [String] = []
        var lexiconExpansion: String?
        // A contact's name that starts this way. The lexicon carries the
        // whole address book, and offered like shortcuts those names took
        // every slot from the first letter: "a" suggested three people and
        // no word. One name, the nearest, and only from the third letter.
        var name: String?
        if !composition.isEmpty {
            // Snippets first: they were written in this app, for this
            // keyboard, and are the more deliberate of the two.
            for (index, entries) in [snippetEntries, lexiconEntries].enumerated() where !entries.isEmpty {
                for entry in entries where entry.lowered.hasPrefix(lowered) {
                    if index == 1, entry.isCaseOnly {
                        if entry.lowered != lowered, entry.documentText.count < (name?.count ?? .max) {
                            name = entry.documentText
                        }
                    } else if entry.lowered == lowered || lowered.count >= Self.shortcutSuggestionLength {
                        lexiconCompletions.append(entry.documentText)
                    }
                    if lexiconExpansion == nil,
                       entry.lowered == lowered,
                       !entry.documentText.isEmpty
                    {
                        lexiconExpansion = entry.documentText
                    }
                }
            }
        }
        if let name, lowered.count >= Self.nameSuggestionLength { lexiconCompletions.append(name) }
        context.lexiconEntries = lexiconCompletions
        // An *exact* match is an instruction rather than a suggestion: the user
        // told Settings that "omw" means something, and iOS hands keyboards the
        // lexicon precisely so it can be honoured. It used to reach the strip as
        // a chip and stop there, so the expansion only ever happened if the user
        // noticed it and tapped.
        context.lexiconExpansion = lexiconExpansion
        // Folded once with the vocabulary, for the same reason.
        context.customWords = composition.isEmpty
            ? []
            : zip(customWords, loweredCustomWords)
                .filter { $0.1 == lowered || (lowered.count >= Self.shortcutSuggestionLength && $0.1.hasPrefix(lowered)) }
                .map(\.0)
        // A word they taught the keyboard is never corrected away.
        context.learnedWords = snapshot.contains(composition) ? [composition] : []
        // Nothing the keyboard may not offer, from any source but the user's
        // own (lexicon, vocabulary, learned words), which stand as they are.
        let allowSwears = KeyboardPreferences.suggestSwearWords
        let blocked = offensive
        context.systemCompletions = blocked.filter(
            Array((checked?.completions ?? []).prefix(8)), after: preceding, allowSwears: allowSwears
        )
        // The checker's guesses first, the list's own near-matches behind them:
        // together they still answer when either one draws a blank.
        context.systemGuesses = blocked.filter(
            TypingCandidates.merged(
                Array((checked?.guesses ?? []).prefix(4)),
                checked?.similar ?? local?.guesses ?? []
            ),
            after: preceding,
            allowSwears: allowSwears
        )
        // A field known to be empty says nothing itself.
        let leading = precedingContext.isEmpty && composition.isEmpty && opening == .sentence
            ? [PrecedingWord.sentenceStart]
            : precedingContext
        let followers = wordList.serves(layout) || leading.last != PrecedingWord.sentenceStart
            ? wordList.followers(of: leading, limit: 12)
            : []
        let personal = personalWords(snapshot, startingWith: composition)
        let ranker = SuggestionRanker(list: wordList, keys: keyMap)
        let taps = tapOffsets.count == composition.count ? tapOffsets : []
        if composition.isEmpty {
            // Nothing to complete.
        } else if wordList.serves(layout) {
            // More than the strip shows: some are filtered out below.
            let matches = measured("rank") {
                ranker.matches(
                    for: composition, followers: followers, personal: personal, taps: taps, limit: 12
                )
            }
            // The learned ones are the user's own and are never filtered.
            let own = Set(personal.learned.map(\.word))
            let allowed = matches.filter {
                own.contains($0.word)
                    || !blocked.blocks($0.word, after: preceding, allowSwears: allowSwears)
            }
            // Theirs as they spell them, the list's as people write them.
            context.rankedCompletions = allowed.prefix(6).map {
                own.contains($0.word) ? $0.word : forms.written($0.word)
            }
            context.ownWords = own
            context.listCompletions = allowed.filter(\.isExact).prefix(3).map { forms.written($0.word) }
        } else {
            context.rankedCompletions = personal.learned.map(\.word)
            context.ownWords = Set(context.rankedCompletions)
            context.listCompletions = blocked.filter(
                wordList.completions(for: composition, limit: 3), after: preceding, allowSwears: allowSwears
            )
        }
        context.typedIsOffensive = !composition.isEmpty
            && blocked.blocks(composition, after: preceding, allowSwears: allowSwears)
        if KeyboardPreferences.learnAsITypeEnabled,
           let fix = snapshot.learnedFix(for: composition),
           !blocked.blocks(fix, after: preceding, allowSwears: allowSwears)
        {
            context.learnedFix = fix
        }
        context.tapOffsets = taps
        // One dictionary lookup per guess, half a dozen of them. What it buys is
        // the difference between "both" and "coth" — see `correctionCost`.
        var listRanks: [String: Int] = [:]
        for guess in context.systemGuesses {
            let guessed = guess.lowercased()
            if let rank = wordList.rank(of: guessed) { listRanks[guessed] = rank }
        }
        // And every way the word could be cut in two, for the split that puts a
        // missed space back. Dictionary lookups, one per cut, on a word.
        if lowered.count >= 4, lowered.allSatisfy({ $0.isLetter }) {
            let characters = Array(lowered)
            for cut in 2...(characters.count - 2) {
                for half in [String(characters[..<cut]), String(characters[cut...])]
                where listRanks[half] == nil {
                    if let rank = wordList.rank(of: half) { listRanks[half] = rank }
                }
            }
        }
        context.listRanks = listRanks
        if composition.isEmpty {
            let capitals = nextWordCapitals
            let opensWithCapital = capitals != .none && (capitals != .sentences || shiftOpensSentence)
            let openers = offersOpenings ? opening?.words(capitalized: opensWithCapital) ?? [] : []
            // After a word the table has no line for, what follows any word.
            let candidates = followers.isEmpty && preceding != nil && wordList.serves(layout)
                ? wordList.followers(of: TypingWordList.anyWord, limit: 12)
                : followers
            let following = blocked.filter(
                ranker.nextWords(candidates, personal: personal), after: preceding, allowSwears: allowSwears
            )
            var predictions = following.prefix(6).map { forms.written($0) }
            if preceding == nil {
                if !offersOpenings || opening != .sentence || predictions.isEmpty {
                    predictions = openers
                } else if opensWithCapital {
                    predictions = predictions.map { $0.prefix(1).uppercased() + $0.dropFirst() }
                }
            }
            context.predictions = Self.capitalized(predictions, as: capitals)
        }
        // The same bigrams, but as evidence about the word being typed rather
        // than a guess about the next one. A wider window than the strip shows,
        // because this only has to contain the right answer, not display it.
        context.contextualFollowers = followers.map(\.word)
        context.isMidWord = isMidWord
        context.isAllCaps = autocapitalization == .allCharacters
            || (isCapsLocked && TypingCandidates.isAllCaps(composition))
        context.blockedWords = blockedWords
        context.strength = KeyboardPreferences.autocorrectStrength
        context.calculation = composition.isEmpty ? calculation : nil
        context.hasCheckerAnswer = checked != nil
        // Before the checker answers, the shipped dictionaries stand in for
        // it, and so does the user's own lexicon: a contact's name typed in
        // full is a word. Their guess is acted on only when it is clearly
        // the word meant and nothing longer starts this way; a word that is
        // still the start of a common one is probably not finished.
        //
        // And a word they know stays known after the checker answers: their
        // list of names and chat words ("thx", "omg") is this keyboard's
        // own, and the system checker would correct those away.
        context.isKnownToChecker = (checked?.isKnown ?? false)
            || (local?.isKnown ?? false)
            || (checked == nil && local != nil && lexiconExpansion != nil)
        if checked == nil, let local {
            context.guessesAreTentative = !local.isSure || !context.listCompletions.isEmpty
        }
        context.isInWordList = wordList.contains(composition)
        context.assertedWords = assertedWords
        addEmoji(to: &context, composition: composition)
        if composition.isEmpty, wordList.serves(layout), wordList.language == TypingWordList.shippedLanguage {
            context.fallbackPredictions = Self.capitalized(TypingCandidates.commonFollowers, as: nextWordCapitals)
        }
        context.emojiEnabled = KeyboardPreferences.emojiSuggestionsEnabled
        context.suggestionsEnabled = KeyboardPreferences.typingSuggestionsEnabled
            && policy.offersSuggestions
        context.autocorrectEnabled = KeyboardPreferences.autocorrectIsActive && policy.appliesCorrections
        context.predictionEnabled = KeyboardPreferences.nextWordPredictionEnabled
        context.allowsTypingIntelligence = policy.allowsTypingIntelligence
        return context
    }

    /// Whether the words that open a sentence fit here: writing, in the
    /// list's own language.
    private var offersOpenings: Bool { policy.isProse && wordList.serves(layout) }

    private var keyMap: KeyMap {
        if let keys { return keys }
        let built = KeyMap(rows: layout.rows)
        keys = built
        return built
    }

    /// What the ranking may know about this person: nothing while Learn as I
    /// type is off, except the words they were already promised.
    private func personalWords(_ words: LearnedWords, startingWith prefix: String) -> PersonalWords {
        var personal = PersonalWords()
        personal.learned = words.mostUsed(startingWith: prefix, limit: 3).map { ($0.word, $0.count) }
        if KeyboardPreferences.learnAsITypeEnabled, let uses = words.uses {
            personal.uses = uses
            personal.totalUses = uses.values.reduce(0, +)
        }
        return personal
    }

    /// The emoji for the word or phrase that ends at the cursor. The table
    /// arrives from the background loader, and the names with it, so the
    /// keystroke never waits on a lazy static initializer.
    private func addEmoji(to context: inout TypingCandidates.Context, composition: String) {
        guard !emojiTable.entries.isEmpty else { return }
        context.typedIsEmojiName = EmojiTable.glyph(forKey: composition.lowercased()) != nil
        // The host's text can lag behind the word being typed.
        let before = textBefore.flatMap { $0.hasSuffix(composition) ? $0 : nil } ?? composition
        // Inside a word it is not that word: "fire" before "man".
        guard !EmojiSuggestions.isInsideWord(before: before, after: textAfter) else { return }
        guard let match = EmojiSuggestions.match(before: before, table: emojiTable, recents: emojiRecents)
        else { return }
        let tone = KeyboardPreferences.emojiSkinTone
        let glyphs = match.glyphs.map(tone.applied(to:))
        if composition.isEmpty {
            context.precedingEmoji = glyphs.first
        } else {
            context.emojiSuggestion = glyphs.first
            context.emojiFollowsPhrase = match.isPhrase
        }
        context.moreEmoji = Array(glyphs.dropFirst())
    }

    private func revertStrip(typed: String) -> TypingStrip {
        var context = TypingCandidates.Context()
        context.emojiEnabled = KeyboardPreferences.emojiSuggestionsEnabled && policy.allowsTypingIntelligence
        // The host's text can lag: "pizza " is not what the correction is about.
        if pendingRevert?.isArmed(documentBefore: textBefore) == true {
            addEmoji(to: &context, composition: "")
        }
        return TypingCandidates.revertStrip(typed: typed, context: context)
    }

    /// An emoji tapped on the strip leads the next time it fits.
    func noteEmoji(_ emoji: String) {
        guard policy.allowsTypingIntelligence, KeyboardPreferences.learnAsITypeEnabled else { return }
        // Read again: Settings may have cleared it since.
        emojiRecents = Array(([emoji] + KeyboardPreferences.suggestedEmojiRecents.filter { $0 != emoji }).prefix(30))
        KeyboardPreferences.suggestedEmojiRecents = emojiRecents
    }

    /// The touch model's language half, recomputed whenever the text before the
    /// cursor moves. `context` is the words before the one being typed.
    ///
    /// No opinion, and so no key that gives way to its neighbour:
    /// - in a password field, or one for an address, a link or a username, where
    ///   what is typed is not words;
    /// - on a layout the word list does not serve, or in the middle of a word;
    /// - straight after a delete. If the keyboard took a tap for the wrong
    ///   letter, the same tap again must not end the same way.
    private func publishNextCharacters(after context: [String], prefix: String? = nil) {
        guard let onNextCharacters else { return }
        let odds = nextLetterOdds(after: context, prefix: prefix ?? composer.text)
        guard odds != lastNextCharacters else { return }
        lastNextCharacters = odds
        onNextCharacters(odds)
    }

    private func nextLetterOdds(after context: [String], prefix: String) -> [Character: Double] {
        guard policy.allowsSuggestions, policy.appliesCorrections, hasLoaded,
              wordList.serves(layout), !isMidWord, !hasJustDeleted
        else { return [:] }
        return wordList.nextLetterOdds(
            after: prefix,
            // A name or an address says nothing about the word after it.
            followers: policy.isProse ? wordList.followers(of: context, limit: 12) : [],
            learned: prefix.isEmpty ? [] : learned.snapshot().mostUsed(startingWith: prefix, limit: 3).map(\.word)
        )
    }

    /// Whether the last edit here was a delete.
    private var hasJustDeleted = false
    private var lastNextCharacters: [Character: Double] = [:]

    /// Whether the cursor sits inside a word rather than at the end of one.
    ///
    /// Set from the document's *trailing* context, which is the piece this
    /// subsystem never read. Without it, tapping into the middle of
    /// "helloworld" after "hello" left a composition of "hello" that the next
    /// space would happily autocorrect — rewriting the first half of a word the
    /// keyboard could only see half of.
    private var isMidWord = false

    /// Times one phase of a keystroke into the trace. See the twin of this in
    /// the controller: the phases are measured because guessing at them cost a
    /// round of work that moved the median by 0.2 ms.
    private func measured<T>(_ name: String, _ body: () -> T) -> T {
        guard TouchTrace.isEnabled else { return body() }
        let startedAt = CACurrentMediaTime()
        defer {
            TouchTrace.note(
                String(format: "    %@ %.1fms", name, (CACurrentMediaTime() - startedAt) * 1000)
            )
        }
        return body()
    }

    /// Publishes the strip for `context`, and — while a touch trace is armed —
    /// records what the next boundary would do with the word, and why.
    ///
    /// The refusal is the part worth recording. A word that stands looks the
    /// same whether the rule found it already correct, found two equally good
    /// readings, or was switched off, and those are three different bugs.
    private func publishStrip(for context: TypingCandidates.Context, keepingCurrentIfEmpty: Bool = false) {
        TouchTrace.note(
            "compose \"\(context.composition)\" "
                + TypingCandidates.autocorrectDecision(context).outcomeDescription
        )
        let strip = measured("candidates.strip") { TypingCandidates.strip(context) }
        if keepingCurrentIfEmpty, strip.isEmpty {
            // Not the emoji: a tap would put it in place of a word it was
            // never about ("hbd" grown into "hbdx").
            var kept = self.strip
            kept.candidates.removeAll { $0.kind == .emoji }
            publish(kept)
            return
        }
        measured("publish") { publish(strip) }
    }

    private func publish(_ newStrip: TypingStrip) {
        guard newStrip != strip else { return }
        strip = newStrip
        onStrip?(newStrip)
    }
}
