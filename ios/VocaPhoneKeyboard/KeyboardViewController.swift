import os
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

final class KeyboardViewController: UIInputViewController, UIInputViewAudioFeedback {
    private let store = SharedStore.shared
    /// Records and sends a gateway dictation without opening vocaphone. One
    /// per process: it outlives this controller when iOS recreates it.
    private var keyboardDictation: KeyboardDictation { .shared }
    private var activeSessionID: UUID?
    private var pollingTimer: Timer?
    private var pollingInterval: TimeInterval?
    private var quickDictationReadinessTimer: Timer?
    private var darwinObservations: [VocaPhoneDarwinObservation] = []
    private var appLaunchFallbackTask: Task<Void, Never>?
    private var lastInsertedText: String?
    /// The document after the cursor when `lastInsertedText` went in. Undo
    /// checks it is unchanged, because the text before the cursor is a bounded
    /// window that a long dictation does not fit in. See ``InsertionUndo``.
    private var lastInsertedFollowing: String?
    /// The field `lastInsertedText` went into. Undo deletes by length, so a
    /// window that shows only the insertion's tail is not enough on its own.
    private var lastInsertedDocumentID: String?
    /// The selection `lastInsertedText` replaced, which Undo puts back.
    private var lastInsertedReplaced: String?
    private var isPerformingInsertion = false
    private var lastSpaceInsertedAt: Date?
    /// The space a suggestion or a swipe left behind it, until the next key.
    private var automaticSpace: AutomaticSpace?
    /// The letters this field takes, which for an address or a link may not
    /// be the saved layout's. Set with the rest of the field's traits.
    private var fieldLayouts = FieldTypingLayouts(
        current: .fallback, choices: [.fallback], savesChoice: true
    )
    /// The pending correction, waiting for a pause to be read out.
    private var spokenCorrection: Task<Void, Never>?
    /// Observed by this keyboard instance rather than read from the record: the
    /// record's timestamps cover the whole session, including the hand-off to
    /// the app, which is not what the user is watching tick up.
    private var recordingStartedAt: Date?
    /// What the status bar says while no session owns it: news about one that
    /// ended without being asked to, or why the next one cannot start. Lives
    /// for this appearance; ended sessions are also acknowledged in the App
    /// Group, so the next instance does not repeat them.
    private var notice: DictationNotice?
    /// Whether the surface held the whole keyboard at the last layout pass.
    private var surfaceOwnedKeyboard = false
    /// `panelOwnsKeyboard` as of the last render, so a layout change can tell
    /// a panel opening or closing from a session handing the keys back.
    private var renderedPanelOwnsKeyboard = false
    /// A panel — the compact dashboard or a picker — owns the same full-height
    /// surface as a live session. Keeping this at the controller level lets
    /// UIKit hide the grid and hand its space to SwiftUI instead of clipping
    /// the panel into a 54-point typing strip.
    private var panelOwnsKeyboard = false

    /// How much of the recording's measured audio the meter has already drawn.
    /// The session the meter on screen belongs to.
    private var meteredSessionID: UUID?
    private var drawnMeterSequence = 0
    private var lastRenderedState: SessionState?
    private var hasRendered = false
    private var announcesStateChanges = false
    private var isKeyboardVisible = false
    private var lastPublishedAt: Date?
    /// Whether the last test's write reached the App Group container.
    private var lastReachedContainer: Bool?
    private static let statusRepublishInterval: TimeInterval = 10
    private static let statusRepublishGap: TimeInterval = 1
    private var isBarExpanded = false
    private var barLayout = DictationBarLayout.status
    private var lastDocumentID: String?
    /// The document the active session inserts into, as observed during this
    /// appearance of the keyboard. iOS issues a fresh `documentIdentifier` when
    /// the keyboard is torn down and recreated, and can reissue one across an
    /// app switch, so an identifier only means anything for as long as the
    /// keyboard has been continuously on screen. It is released in
    /// ``viewWillAppear(_:)`` and re-latched from the field the user has
    /// returned to.
    private var sessionTargetDocumentID: String?
    /// Whether this appearance has evidence that the field the cursor is in is
    /// the one the active session was dictated for: it started the session
    /// here, or the field matched the session's ``SessionRecord/targetFingerprint``.
    /// Released with the target on every appearance. Until it is set, a waiting
    /// transcript is not inserted automatically.
    private var sessionTargetConfirmed = false
    private var palette = KeyboardPalette(isDark: false)
    private lazy var typing = TypingEngine()
    /// Learns the spellings the user fixes in a dictation this keyboard just
    /// typed; only the pairs reach the app. See `followDictationForCorrections`.
    private let corrections = DictationCorrectionObserver()
    /// Writing check's rules, parsed off the main thread when the keyboard loads.
    private var writingChecker: WritingCheck?
    /// The word list the language gate reads, once it has loaded.
    private var gateWordList = TypingWordList.empty

    /// Writing check's language gate, from what has loaded so far: a value
    /// copy of the word list and the spelling dictionary, so the check can
    /// run it off the main thread.
    private func refreshWritingGate() {
        let words = gateWordList
        let spelling = writingChecker?.spelling
        writingCheck.isEnglish = { text in
            WritingCheck.applies(to: text, isDictionaryWord: { words.contains($0) }, spelling: spelling)
        }
    }
    /// Writing check. The rules run here; the grammar model lives in the app,
    /// which answers only while it is running; see ``WritingCheckClient``.
    private lazy var writingCheck = WritingCheckClient(
        isAppRunning: { [store] in (try? store.loadQuickDictationAvailability())?.isReady() == true },
        checker: { [weak self] in self?.writingChecker }
    )
    /// "Fixed: teh → the", and what Undo needs, until the next edit.
    private let autoFixer = WritingAutoFixer()
    /// Writing check suggestions being written into the field. Applying one
    /// changes the report, which can ask for another fix while the first is
    /// still being made; that one waits for the next report.
    private var isApplyingWriting = false
    /// "Whole message" walking the cursor through `documentID`. Stopped when
    /// the field changes, the cursor or text changes under it, the keys come
    /// back, or the keyboard goes away.
    private var wholeMessage: (task: Task<Void, Never>, walk: WholeMessageWalk, documentID: String)?
    /// Whether the field's traits allow the grammar check, decided with the
    /// rest of the field's traits rather than per keystroke.
    private var fieldAllowsGrammarCheck = false
    /// The same for the Writing check button, which a field that turned
    /// autocorrection off still gets.
    private var fieldAllowsWritingCheck = false
    /// The record the bar is currently drawn from, so a strip update can
    /// re-render without another read of the shared container. A file read per
    /// keystroke is exactly the cost typing intelligence must not add.
    private var lastRecord: SessionRecord?
    /// Whether vocaphone is still working on the session it owns.
    private var appSessionWatch = AppSessionWatch()
    private var appSessionVerdict = AppSessionWatch.Verdict.unknown

    private var currentDocumentID: String? {
        // On iOS 26 the proxy can temporarily return nil during viewDidLoad even
        // though UITextDocumentProxy declares this property as non-optional.
        // Read it through Objective-C so the extension can wait instead of
        // trapping in Swift's unconditional UUID bridge.
        guard let proxy = textDocumentProxy as? NSObject else { return nil }
        let selector = NSSelectorFromString("documentIdentifier")
        guard proxy.responds(to: selector),
              let identifier = proxy.value(forKey: "documentIdentifier") as? UUID
        else { return nil }
        return identifier.uuidString
    }

    /// Read once per appearance rather than on every layout pass: it can only
    /// change in the containing app, which means this extension has been torn
    /// down or at least sent off screen in between.
    private var heightPreference = KeyboardPreferences.keyboardHeight
    /// Read with the height, for the same reason.
    private var numberRowPreference = KeyboardPreferences.numberRowEnabled
    private var oneHandedPreference = KeyboardPreferences.oneHandedKeyboard
    /// What the shared defaults said last time they were read. Without Full
    /// Access a choice made from More may not persist there, so only a change
    /// in what is stored (Settings, in the app) replaces the choice in hand.
    private var storedOneHanded = KeyboardPreferences.oneHandedKeyboard
    /// The last thing this keyboard did to the document that the edit row's
    /// Undo can take back. See ``KeyboardEditUndo``.
    private var lastEdit: KeyboardEdit?

    private lazy var dictationBar = DictationBarView(
        metrics: DictationBarMetrics.resolved(
            for: traitCollection,
            preference: heightPreference
        ),
        palette: palette
    )
    private var isMemoryConstrained = false
    private var memoryRecovery = KeyboardMemoryRecovery()
    /// Over the keys while it is open, and gone otherwise.
    private var emojiPage: EmojiPageView?
    private lazy var keyGrid = KeyGridView(
        metrics: KeyboardMetrics.resolved(for: traitCollection, preference: heightPreference),
        palette: palette
    )
    private let dictationSurfaceState = DictationSurfaceState()
    private let recycling = KeyboardRecycling()
    private var dictationSurfaceHosting: UIHostingController<DictationSurfaceRoot>?
    private let topBarContainer = UIView()
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var barHeightConstraint: NSLayoutConstraint?
    private var gridHeightConstraint: NSLayoutConstraint?
    private var stackBottomConstraint: NSLayoutConstraint?
    /// How far the status card reaches below its strip, over the keys.
    private var cardOverhangConstraint: NSLayoutConstraint?
    private weak var keyboardStack: KeyboardStack?
    /// The session state the last render drew, to tell arriving at a state
    /// from staying in it.
    private var renderedSessionState: SessionState?

    var enableInputClicksWhenVisible: Bool { true }

    /// The keyboard's root view must itself adopt `UIInputViewAudioFeedback`:
    /// `playInputClick()` plays only for an input view that does, and the
    /// default `UIInputView` UIKit gives this controller does not — so with
    /// the protocol on the controller alone every key was silent.
    override func loadView() {
        let root = KeyboardInputView(frame: .zero, inputViewStyle: .keyboard)
        keyboardRoot = root
        view = root
    }

    /// `view`, for `deinit`, which may not ask UIKit for it.
    private var keyboardRoot: KeyboardInputView?

    /// iOS decides whether to add its Face ID dictation button before loading
    /// the keyboard's view, so this must be set during controller creation.
    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        hasDictationKey = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        hasDictationKey = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Reassert the value after UIKit has completed controller creation.
        hasDictationKey = true
        inputView?.allowsSelfSizing = true
        configureUI()
        registerForTraitChanges([
            UITraitUserInterfaceStyle.self,
            UITraitVerticalSizeClass.self,
            UITraitHorizontalSizeClass.self,
        ]) { (controller: KeyboardViewController, _) in
            controller.applyTheme()
            controller.applyLayoutMetrics()
        }
        publishKeyboardStatus()
        typing.onStrip = { [weak self] strip in
            guard let self else { return }
            renderStrip(strip)
            speakPendingCorrection(strip)
            noteAvailableMemory(.firstCandidates)
        }
        writingCheck.onChange = { [weak self] in
            guard let self else { return }
            writingChanged()
        }
        // The English layout is not proof of English: someone may type another
        // language on it. The same test dictation's grammar stage uses, past
        // the odd borrowed word like "café". As the Writing check screen: short
        // text is always checked, and typed text's typos do not vote it foreign.
        refreshWritingGate()
        configureWritingPanel()
        // Weak from the start: a keyboard put away meanwhile must not end here,
        // off the main thread.
        Task.detached(priority: .utility) { [weak self] in
            let rules = WritingRules.bundled()
            let spelling = WritingSpelling.bundled()
            let tagger = PosTagger.bundled()
            await MainActor.run { [weak self] in
                self?.writingChecker = rules.map { WritingCheck(rules: $0, spelling: spelling, tagger: tagger) }
                // The same dictionary answers for a word as it is typed.
                self?.typing.localSpelling = spelling
                self?.refreshWritingGate()
                self?.writingCheck.rulesLoaded()
            }
        }
        typing.onWordListLoaded = { [weak self] list in
            self?.keyGrid.swipeWordList = list
            self?.gateWordList = list
            self?.refreshWritingGate()
        }
        typing.onMemoryPressure = { [weak self] in self?.reduceMemoryUsage() }
        // The language half of the touch model. Straight through to the grid,
        // which hands it to the hit map — nothing here interprets it.
        typing.isTouched = { [weak self] in
            guard let self else { return false }
            // Emoji may be scrolling, and nothing asks for words meanwhile.
            return keyGrid.isTouched || emojiPage != nil
        }
        typing.onNextCharacters = { [weak self] weights in
            self?.nextCharacterLikelihood = weights
        }
        // The user's own text replacements and contact names. Requested once per
        // instance; if Full Access is off it simply comes back empty.
        typing.loadLexicon(from: self)
        KeyboardHaptics.shared.attach(to: view, hasFullAccess: hasFullAccess)
        render(nil)
        noteAvailableMemory(.launched)
    }

    /// How much room the extension has left, sampled at the two moments that
    /// decide whether it survives.
    ///
    /// A keyboard extension is killed somewhere around 45–60 MB, and a jetsam
    /// looks to its owner like a keyboard that will not open — there is no
    /// crash report, no alert, just the previous keyboard coming back. So the
    /// budget is measured rather than assumed. A count of bytes and nothing
    /// else: no text, ever.
    enum MemorySample {
        case launched
        case firstCandidates
    }

    private var sampledMoments: Set<String> = []

    /// How much room the extension has left, sampled at the two moments that
    /// decide whether it survives.
    private func noteAvailableMemory(_ moment: MemorySample) {
        let key = "\(moment)"
        guard sampledMoments.insert(key).inserted else { return }
        guard let availableMB = KeyboardMemoryBudget.availableMegabytes else { return }
        DiagnosticLog.record(
            .keyboardShown,
            metadata: .megabytesAvailable(availableMB)
        )
        reportIfLowOnMemory()
    }

    /// Reclaim extension resources before asking the app to release idle
    /// speech engines as well. The app may be suspended or busy transcribing,
    /// so its response cannot be the keyboard's only line of defense.
    private func reportIfLowOnMemory() {
        if !KeyboardMemoryBudget.hasHeadroom { reduceMemoryUsage() }
    }

    /// Only the one-second timer advances recovery, never keystrokes. Require
    /// sustained extra headroom so releasing a cache cannot immediately reload it.
    private func sampleMemoryRecovery() {
        reportIfLowOnMemory()
        guard isMemoryConstrained else { return }
        guard memoryRecovery.recovers(available: KeyboardMemoryBudget.availableMegabytes) else { return }
        isMemoryConstrained = false
        typing.resumeAfterMemoryPressure()
    }

    private func reduceMemoryUsage() {
        guard isViewLoaded else { return }
        memoryRecovery = KeyboardMemoryRecovery()
        typing.reduceMemoryUsage()
        keyGrid.discardHiddenPlanes()
        emojiPage?.discardImages()
        keyboardDictation.releaseIdleResources()
        guard !isMemoryConstrained else { return }
        isMemoryConstrained = true
        VocaPhoneDarwinCenter.post(.keyboardLowOnMemory)
    }

    /// iOS may terminate an extension without this callback. The headroom
    /// checks use the same cleanup path proactively.
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        reduceMemoryUsage()
    }

#if DEBUG
    /// The window-level witness, installed once there is a window to put it on.
    ///
    /// See `TouchWitness`: this is the half that tells a touch routed away from
    /// the keys apart from a touch that never arrived at all.
    private var windowWitness: TouchWitness?

    private func installTouchWitnessOnWindow() {
        guard windowWitness == nil, let window = view.window else { return }
        let witness = TouchWitness(label: "window")
        window.addGestureRecognizer(witness)
        windowWitness = witness
        TouchTrace.note(
            "window \(type(of: window)) bounds=\(window.bounds) keyboard=\(view.frame)"
        )
    }
#endif

    override func viewWillAppear(_ animated: Bool) {
        // The instance on screen is the one a dictation's progress refreshes.
        keyboardDictation.onChange = { [weak self] in self?.refresh() }
        // Whether Apple has a model for the dictation language, asked now so
        // a tap on Dictate can know at once. The app may have downloaded one
        // while the keyboard was away.
        keyboardDictation.refreshAppleSpeech(
            language: KeyboardPreferences.effectiveTranscriptionLanguage.rawValue
        )
        // The preference behind this lives in the shared defaults and is
        // changed in the app, which the user reaches by leaving the keyboard.
        // Coming back is the moment it can have changed under us.
        cachedSmartPunctuation = nil
#if DEBUG
        // Diagnostics have measurable cost: the frame monitor ticks for every
        // display refresh and the trace formats several lines per keystroke.
        // Keep normal device QA representative and arm them only from the lab.
        TouchTrace.isEnabled = KeyboardPreferences.touchTraceEnabled
        TouchTrace.beginSession("keyboard appeared")
#endif
        super.viewWillAppear(animated)
        isKeyboardVisible = true
        awaitsFirstReport = true
        hasNotedFieldEarly = false
        lastSpaceInsertedAt = nil
        // Extension controllers can be reused across host fields and apps.
        hasDictationKey = true
        // A recreated extension instance can inherit a session the previous one
        // started, so scan once on appear and let `render` decide about polling.
        typing.installCustomVocabulary(LocalTranscriptionPreferences.customVocabulary)
        // Edited in the app, like the vocabulary: once per appearance, never
        // per keystroke. A few hundred bytes of JSON from the shared defaults.
        typing.installSnippets(SnippetStore.snippets)
        // Settings may have reset learned or blocked words meanwhile. Read
        // off the main thread; nothing waits for it.
        typing.reloadLearnedWords()
        applyDocumentTraits()
        // Shift was last set for wherever the keyboard was before, and iOS
        // sends no `textDidChange` for a field it is merely shown over.
        updateAutomaticShift(isArrival: true)
        // The app's settings screen writes the same two keys, and it may have
        // done so while another keyboard was on screen.
        dictationSurfaceState.refreshPreferences()
        // A panel belongs to the field it was opened in. A reused extension
        // instance otherwise comes up in the next field with stats or a picker
        // where the keys should be.
        dictationSurfaceState.present(nil)
        // Empty field: Start in the centre. Field already has text: corner,
        // so Start does not sit on top of regenerated candidates. A reused
        // instance may be in another app's field, so an unanswered read starts
        // over rather than keeping the last field's latch.
        let appearing = readDocument()
        dictationSurfaceState.noteDocument(appearing, isNewField: true)
        // The button for text already in the field, without a keystroke first.
        updateWritingButton(appearing, eligible: isWritingCheckAvailable, isNewField: true)
        startQuickDictationReadinessPolling()
        // A new appearance is a new field as far as this keyboard can tell.
        //
        // The insertion target was previously kept for the life of the
        // extension instance, which made automatic insertion depend on
        // something the user cannot see: whether iOS killed the keyboard during
        // the hand-off. A killed extension came back, adopted the session and
        // targeted whatever field the cursor was now in, so insertion always
        // worked. A surviving one still held the identifier captured before the
        // hand-off, and iOS reissues those across an app switch — so the same
        // dictation, in the same field, silently parked itself behind an Insert
        // button instead. Same action, two outcomes, decided by memory
        // pressure.
        //
        // Releasing the target here makes both paths agree on the permissive
        // one, which is what shipped for every killed extension already. The
        // guard keeps the case it can actually observe: a cursor that moves to
        // another field *while the keyboard is on screen* still parks the
        // transcript rather than following the cursor.
        //
        // What the identifier cannot say across the switch — whether this is
        // the same field at all — the session's target fingerprint does, so a
        // waiting transcript stays put until the field is confirmed.
        sessionTargetDocumentID = nil
        sessionTargetConfirmed = false
        // Undo deletes by length at the cursor. Off screen, this keyboard saw
        // nothing of where the cursor went, and the identifier it would check
        // is reissued across an app switch, so the offer ends with the
        // appearance it was made in.
        lastInsertedText = nil
        lastEdit = nil
        // A notice belongs to the appearance it was shown in. One about a
        // missing voice model in particular has usually just been acted on:
        // the button opens vocaphone, and coming back is this.
        notice = nil
        installDarwinObservers()
        publishKeyboardStatus()
        // An "Open app" hand-off the app never took is past its use by now.
        store.removeExpiredWritingDraft()
        // Expired clips leave the file, not only the panel; with the history
        // switched off the file goes. The file only — the clipboard is not
        // read here. Without Full Access the container is out of reach and
        // this does nothing; the app deletes the file when it hears so.
        ClipboardHistoryStore.shared.enforce(
            isEnabled: KeyboardPreferences.clipboardHistoryEnabled,
            retention: KeyboardPreferences.clipboardRetention.interval
        )
        // Full Access can be granted or revoked in Settings while this instance
        // stays alive, and a warm engine is what makes the first key of the
        // session land as a tap rather than as nothing.
        KeyboardHaptics.shared.attach(to: view, hasFullAccess: hasFullAccess)
        applyHeightPreferenceIfChanged()
        refresh()
    }

    /// Picks up a height chosen in the containing app. iOS keeps extension
    /// instances alive between appearances, so without this the new height would
    /// wait for the keyboard process to be recycled.
    private func applyHeightPreferenceIfChanged() {
        let preference = KeyboardPreferences.keyboardHeight
        let numberRow = KeyboardPreferences.numberRowEnabled
        let stored = KeyboardPreferences.oneHandedKeyboard
        let oneHanded = OneHandedPreferenceSync.resolve(
            stored: stored,
            lastStored: storedOneHanded,
            current: oneHandedPreference
        )
        storedOneHanded = stored
        guard preference != heightPreference
            || numberRow != numberRowPreference
            || oneHanded != oneHandedPreference
        else { return }
        heightPreference = preference
        numberRowPreference = numberRow
        oneHandedPreference = oneHanded
        applyLayoutMetrics()
    }

    /// Whether the one-handed keyboard applies: an iPhone held upright.
    private var allowsOneHanded: Bool {
        traitCollection.userInterfaceIdiom == .phone
            && traitCollection.horizontalSizeClass == .compact
            && traitCollection.verticalSizeClass == .regular
    }

    /// Moves the keys toward one thumb, or back, and remembers it.
    private func setOneHanded(_ side: OneHandedKeyboard) {
        KeyboardPreferences.oneHandedKeyboard = side
        // Whatever landed: the side itself with Full Access, possibly the old
        // value without. Either way the next appearance keeps `side`.
        storedOneHanded = KeyboardPreferences.oneHandedKeyboard
        oneHandedPreference = side
        keyGrid.oneHandedSide = allowsOneHanded ? side : .off
        refreshEditAvailability()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        noteFieldIfUnreported()
        // The host often has not answered by `viewWillAppear`. It has by now,
        // and no key can have been pressed in between.
        updateAutomaticShift(isArrival: true)
        reportIfLowOnMemory()
        typing.prepareResources()
        // UIKit can finalize a changed Full Access setting after the earlier
        // appearance callbacks. This is the last lifecycle point before guided
        // setup expects the extension to prove its state.
        publishKeyboardStatus()
        KeyboardHaptics.shared.attach(to: view, hasFullAccess: hasFullAccess)
        releaseEdgeTouchDelay()
        // For the same reason as Shift above: a transcript that was ready
        // before this appearance could not be matched to a field that had not
        // answered, and waited for the next poll, up to a second and a half.
        // One that did go in then has no active session left to insert again.
        // Before the line below, so restoring it is not felt as news.
        if activeSessionID != nil { refresh() }
#if DEBUG
        installTouchWitnessOnWindow()
        FrameMonitor.start()
#endif
        // A session found before the keyboard is on screen is work already in
        // flight being restored, not something that just happened to the user,
        // and it must not arrive as a buzz in their hand.
        announcesStateChanges = true
#if DEBUG
        // Layout diagnostics for development builds. A release keyboard has no
        // business writing to the system log on every appearance.
        NSLog("""
        DIAG ourView=\(view.bounds.size) \
        super=\(String(describing: view.superview?.bounds.size)) \
        superSuper=\(String(describing: view.superview?.superview?.bounds.size)) \
        inputView=\(String(describing: inputView?.bounds.size)) \
        needsSwitchKey=\(needsInputModeSwitchKey) \
        window=\(String(describing: view.window?.bounds.size))
        """)
#endif
    }

    /// What is left behind must be empty (``letGo(ofKeyboardIn:)``): whole, it
    /// was 1.5 to 2.6 MB each time a keyboard opened, until the process was
    /// out of memory. Here and not as the keyboard leaves the screen: iOS may
    /// bring this controller back, and does not say it left when the app it
    /// was in is ended.
    deinit {
        let host = dictationSurfaceHosting
        let root = keyboardRoot
        if Thread.isMainThread {
            MainActor.assumeIsolated { host?.letGo(ofKeyboardIn: root) }
        } else {
            DispatchQueue.main.async { host?.letGo(ofKeyboardIn: root) }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        memoryRecovery = KeyboardMemoryRecovery()
        keyGrid.isHidden = surfaceOwnedKeyboard || panelOwnsKeyboard
        isKeyboardVisible = false
        closeEmojiPage()
        announcesStateChanges = false
        typing.suspend()
        // Dismissed or switched away mid "Whole message": the field is still
        // this one for now, so the cursor goes back to where the user left it,
        // as closing the panel does. Otherwise their next words would land
        // wherever the walk had got to.
        stopReadingWholeMessage(restoringCursor: true)
        writingCheck.reset()
        autoFixer.clear()
        corrections.finish()
        // Leaving from a password field: a copy made while it had the
        // keyboard is never kept.
        if fieldIsSecret { ClipboardCapture.noteSecretField(UIPasteboard.general) }
        super.viewWillDisappear(animated)
        pollingTimer?.invalidate()
        pollingTimer = nil
        pollingInterval = nil
        appSessionWatch.stopWatching()
        quickDictationReadinessTimer?.invalidate()
        quickDictationReadinessTimer = nil
        darwinObservations.forEach { $0.invalidate() }
        darwinObservations.removeAll()
        appLaunchFallbackTask?.cancel()
        // Recording in the keyboard ends with it: what was said is sent while
        // the process is still alive, and Retry covers it if iOS ends it first.
        // A microphone still starting is stopped before it records anything.
        keyboardDictation.keyboardWillHide()
        // Words a delete slide removed here are never typed into another field.
        slideDeletedWords.removeAll()
        // A held key or an open accent popover must not survive the keyboard
        // being dismissed; iOS does not reliably cancel those touches for us.
        keyGrid.endActiveInteractions()
        // The instance is about to be suspended, and a suspended extension is
        // killed on its footprint like anything else — after which the next
        // field gets a cold start. Hidden planes are the part of that footprint
        // this keyboard can give back for free.
        keyGrid.discardHiddenPlanes()
#if DEBUG
        FrameMonitor.stop()
#endif
        TouchTrace.flush()
        // A prepared generator keeps the Taptic Engine powered for a second or
        // two, which a dismissed keyboard has no business spending.
        KeyboardHaptics.shared.release()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Learned words are written behind the keystroke. Off screen is the
        // moment to make sure the last of them is on disk before iOS suspends
        // this instance or a new one reads the file; bounded, and the keyboard
        // has already gone.
        let learnedWordsLanded = typing.flushPendingWrites()
        // The capture page stays loaded between dictations only while the
        // keyboard is on screen; one still sending lets go when it ends.
        keyboardDictation.releaseIdleResources()
        recycleIfBloated(learnedWordsLanded: learnedWordsLanded)
    }

    /// Ends this process while it is off screen if it has grown past its share
    /// of the memory limit. See ``KeyboardMemoryBudget/shouldRecycle``.
    ///
    /// Everything a new instance needs survives it: the session and its
    /// insertion target are in the App Group, and a recreated keyboard already
    /// adopts them — that is the path every jetsam kill of this extension took.
    private func recycleIfBloated(learnedWordsLanded: Bool) {
        // A dictation the keyboard is still sending ends with the process.
        guard !keyboardDictation.isBusy else { return }
        guard let available = recycling.headroomIfRecycling(
            isVisible: isKeyboardVisible,
            isInserting: isPerformingInsertion
        ) else { return }
        // A word still on its way to disk gets longer to land, the same as the
        // log line below; past that the process ends regardless.
        if !learnedWordsLanded { typing.flushPendingWrites(timeout: .milliseconds(500)) }
        DiagnosticLog.record(.keyboardRecycled, metadata: .megabytesAvailable(available))
        // Longer than a dismissal ever waits elsewhere, because the keyboard is
        // already off screen and the line explains the next cold start. But
        // staying alive past the threshold is what ends in a kill mid-word, so
        // the process ends whether or not the line made it.
        DiagnosticLog.flush(timeout: .milliseconds(500))
        exit(0)
    }

    /// The containing app has no API for whether this keyboard is installed or
    /// holds Full Access, so this write is the only evidence of either — and
    /// guided setup sits waiting for it. iOS reuses extension instances, so
    /// `viewDidLoad` alone can leave the app watching a status from an earlier
    /// launch; republishing on every appearance closes that gap, throttled so
    /// that returning to the keyboard repeatedly is not a stream of file writes.
    ///
    /// `force` answers ``VocaPhoneDarwinNotification/keyboardStatusRequested``:
    /// the throttle exists to stop repeated *appearances* writing repeatedly,
    /// and a page that asked for the write is not that.
    private func publishKeyboardStatus(force: Bool = false) {
        let now = Date()
        guard KeyboardStatusPublication.shouldPublish(
            lastPublishedAt: lastPublishedAt,
            lastReachedContainer: lastReachedContainer,
            forced: force,
            now: now,
            minimumInterval: Self.statusRepublishInterval,
            minimumGap: Self.statusRepublishGap
        ) else {
            return
        }
        lastPublishedAt = now
        // The write is the test, not `hasFullAccess`.
        //
        // `hasFullAccess` is read through the connection to the host app, and
        // this is called from `viewDidLoad` and `viewWillAppear`, where UIKit
        // says that connection is not up and such reads "will produce an
        // inaccurate result". On the first launch after Allow Full Access was
        // turned on it answered off here and on in `viewDidAppear`, so the app
        // was told the switch was off by the very launch that proved it on.
        //
        // The App Group container needs no host: it is reachable or not from
        // the moment the process starts, and reaching it is what Full Access
        // grants. A write that lands is the proof; one that fails is the only
        // honest "off" — said out of band, since the file it would have
        // written is the thing it cannot reach.
        let reachedContainer: Bool
        do {
            try store.saveKeyboardStatus(KeyboardStatus(lastSeenAt: now, hasFullAccess: true))
            reachedContainer = true
        } catch {
            reachedContainer = false
            VocaPhoneDarwinCenter.post(.keyboardLacksFullAccess)
        }
        lastReachedContainer = reachedContainer
        DiagnosticLog.record(
            .keyboardShown,
            metadata: .fullAccess(reachedContainer)
        )
    }

    /// The app's readiness lease expires when its heartbeat stops. An idle
    /// keyboard has no session poll running, so without this lightweight check
    /// force-quitting VocaPhone left the old ready badge on screen forever.
    private func startQuickDictationReadinessPolling() {
        quickDictationReadinessTimer?.invalidate()
        quickDictationReadinessTimer = nil
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isKeyboardVisible else { return }
                self.sampleMemoryRecovery()
                if self.dictationSurfaceState.usesCompactControls {
                    self.dictationSurfaceState.refreshQuickDictationReadiness()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        quickDictationReadinessTimer = timer
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        textChangeFollowUp.reported()
        // Noted before iOS spoke, perhaps before the app could answer for its
        // layout and rules. Nothing is typed yet, so it is taken in again.
        if awaitsFirstReport, hasNotedFieldEarly { lastDocumentID = nil }
        awaitsFirstReport = false
        guard isKeyboardVisible else { return }
        documentEvent { handleTextChange() }
    }

    /// Does what ``textDidChange(_:)`` does when iOS does not call it for
    /// something this keyboard typed.
    private lazy var textChangeFollowUp = TextChangeFollowUp { [weak self] in
        guard let self, isKeyboardVisible else { return }
        documentEvent { handleTextChange() }
    }

    /// The only two ways this keyboard changes the text, so that iOS 27, which
    /// says nothing about them (``TextChangeFollowUp``), cannot leave one
    /// unnoticed. Moving the cursor or pressing Shift is not an edit.
    private func insertIntoDocument(_ text: String) {
        willEdit()
        textDocumentProxy.insertText(text)
    }

    private func deleteFromDocument() {
        willEdit()
        textDocumentProxy.deleteBackward()
    }

    private func willEdit() {
        documentIsStale = true
        // Without a report since the keyboard appeared, this is the first word
        // of the field. Taken in now: noticed after the edit, the new field
        // would take the edit's Undo and its corrections with it.
        noteFieldIfUnreported()
        awaitsFirstReport = false
        hasEditedInEvent = true
        writingCheck.willEdit()
        textChangeFollowUp.expect()
    }

    private func noteFieldIfUnreported() {
        guard awaitsFirstReport else { return }
        let documentID = currentDocumentID
        guard documentID != lastDocumentID else { return }
        forgetLastField(for: documentID)
        applyDocumentTraits()
        hasNotedFieldEarly = true
    }

    /// Set as the keyboard appears, until iOS or an edit says which field it is.
    private var awaitsFirstReport = false
    private var hasNotedFieldEarly = false
    private var hasEditedInEvent = false
    /// The text was changed after ``currentDocument`` was read.
    private var documentIsStale = false

    /// Shift for where the cursor is now, where iOS will not ask for it. At
    /// once and not after ``TextChangeFollowUp/patience``: the next letter of
    /// a fast typist is already on its way. iOS 27 answers with the edit
    /// included; iOS 26 might not yet, and reports it itself.
    ///
    /// Runs on every key, so it asks the app for nothing the key has not
    /// already read.
    private func settleShiftIfUnreported() {
        guard #available(iOS 27, *) else { return }
        if currentDocument == nil || documentIsStale { refreshDocument() }
        updateAutomaticShift()
        // A dimmed Return lights with the first letter, and a lit one dims as
        // the last is deleted: after the pause, Send would send nothing.
        let isEmpty = (document.before ?? "").isEmpty && (document.after ?? "").isEmpty
        if isEmpty || !keyGrid.returnKeyIsEnabled { updateReturnKeyEnablement(for: document) }
        // A correction of a dictation can be sent, and the field emptied,
        // before the pause is over. Free unless one is being followed.
        corrections.fieldRead(before: document.before, after: document.after)
    }

    /// The last key is still waiting for its follow-up, and here is the next.
    /// The part that decides what this key types is done now, with the text
    /// just read for it: the app may have changed what was typed. Free when it
    /// has not.
    private func catchUpWithDocument() {
        guard #available(iOS 27, *), textChangeFollowUp.isWaiting, !awaitsFirstReport else { return }
        reconcileTyping(with: document)
    }

    /// Same field, but something moved the cursor or edited the text without
    /// going through this keyboard. The document wins.
    private func reconcileTyping(with snapshot: DocumentSnapshot) {
        if let space = automaticSpace, snapshot.before != nil, !space.stands(in: snapshot) {
            automaticSpace = nil
            lastSpaceInsertedAt = nil
        }
        typing.reconcile(document: snapshot, isFieldEmpty: isEmptyField(snapshot))
    }

    private func forgetLastField(for documentID: String?) {
        lastDocumentID = documentID
        lastSpaceInsertedAt = nil
        // The edit row's Undo and a Shift case cycle belong to the field
        // they were made in.
        lastEdit = nil
        caseCycle = nil
        corrections.finish()
        stopReadingWholeMessage()
        writingCheck.reset()
        autoFixer.clear()
    }

    /// Runs after every insertion this keyboard makes, which makes it the single
    /// hottest place in the extension for a redundant hop into the host process.
    /// One snapshot, shared by everything below.
    private func handleTextChange() {
        measured("handleTextChange") { handleTextChangeBody() }
    }

    private func handleTextChangeBody() {
        let snapshot = document
        // Moving to a different field brings different traits with it, and the
        // plane should reset so a number pad never leaves the user on letters.
        let documentID = currentDocumentID
        let isNewField = documentID != lastDocumentID
        // Start follows the field: a dictation or emoji with no keystroke moves
        // it aside, and a field cleared by the host brings it back.
        dictationSurfaceState.noteDocument(snapshot, isNewField: documentID != lastDocumentID)
        if documentID != lastDocumentID {
            forgetLastField(for: documentID)
            applyDocumentTraits()
            // A waiting transcript parks itself when the cursor leaves its field
            // and re-arms when it comes back. Both were left to the next poll,
            // so the bar could still offer Insert for a field the user had
            // already left, and stayed on "Waiting for its own field" for over a
            // second after they returned to it.
            if activeSessionID != nil { refresh() }
        } else {
            reconcileTyping(with: snapshot)
            // Queued off the main thread, and only after a dictation.
            corrections.fieldRead(before: snapshot.before, after: snapshot.after)
        }
        // A tap elsewhere in the field, or in another field, moves the cursor
        // without a keystroke. Undo is retired there rather than kept for a
        // place it no longer describes. Free while nothing is waiting to undo.
        releaseUndoIfDetached()
        updateReturnKeyEnablement(for: snapshot)
        updateAutomaticShift(for: snapshot, isArrival: isNewField)
        // An edit after an automatic fix ends its Undo: the fixed words can
        // no longer be found for certain.
        if let fix = autoFixer.offer, !fix.isCurrent(before: snapshot.before) { autoFixer.clear() }
        // Restarts a timer and nothing else: the check waits for a pause.
        // A selection is not a sentence being written, and a fix applied over
        // one would delete it; the selection is only read when checking is on.
        let eligible = isWritingCheckAvailable
        writingCheck.textChanged(
            before: snapshot.before,
            after: snapshot.after,
            enabled: eligible && textDocumentProxy.selectedText?.isEmpty != false,
            autoCheck: isWritingCheckEnabled,
            options: { [weak self] in self?.writingOptions() ?? WritingCheckClient.Options() }
        )
        updateWritingButton(snapshot, eligible: eligible, isNewField: isNewField)
    }

    /// Whether Writing check may read this field at all, on a tap of its
    /// button: English, and prose. Not a password, a number, a link or an
    /// address.
    private var isWritingCheckAvailable: Bool {
        typing.policy.allowsTypingIntelligence
            && fieldAllowsWritingCheck
            && typing.layout.id == "en"
    }

    /// Whether it also checks on its own at each pause ("Check while typing").
    private var isWritingCheckEnabled: Bool {
        KeyboardPreferences.typingGrammar
            && KeyboardPreferences.typingSuggestionsEnabled
            && isWritingCheckAvailable
            && fieldAllowsGrammarCheck
    }

    /// The button shows once the field has words in it, and does not blink
    /// when iOS is slow to answer; see ``WritingButtonVisibility``.
    private func updateWritingButton(_ snapshot: DocumentSnapshot, eligible: Bool, isNewField: Bool) {
        let decision = WritingButtonVisibility.decide(
            snapshot, eligible: eligible, isNewField: isNewField,
            showing: dictationSurfaceState.showsWritingButton
        )
        if decision != .hideAfterPause && decision != .keep {
            writingButtonHide?.cancel()
            writingButtonHide = nil
        }
        switch decision {
        case .show: dictationSurfaceState.showsWritingButton = true
        case .hide: dictationSurfaceState.showsWritingButton = false
        case .keep: break
        case .hideAfterPause:
            guard writingButtonHide == nil else { return }
            writingButtonHide = Task { @MainActor [weak self] in
                try? await Task.sleep(for: WritingButtonVisibility.pause)
                guard let self, !Task.isCancelled else { return }
                writingButtonHide = nil
                if WritingButtonVisibility.hasWords(readDocument()) == false {
                    dictationSurfaceState.showsWritingButton = false
                }
            }
        }
    }

    /// A hide waiting to see whether the field really is empty.
    private var writingButtonHide: Task<Void, Never>?

    private func writingOptions() -> WritingCheckClient.Options {
        var categories: Set<WritingCategory> = [.correctness]
        if KeyboardPreferences.writingClarity { categories.insert(.clarity) }
        if KeyboardPreferences.writingEngagement { categories.insert(.engagement) }
        if KeyboardPreferences.writingDelivery { categories.insert(.delivery) }
        return WritingCheckClient.Options(
            categories: categories, keep: grammarKeeps(), tone: KeyboardPreferences.writingTone,
            optIn: KeyboardPreferences.writingOptIn
        )
    }

    /// Words the grammar model may not change: the user's own, as for dictation.
    private func grammarKeeps() -> [String] {
        Array(DictatedTranscript.grammarKeeps(
            vocabulary: CustomVocabulary.terms(LocalTranscriptionPreferences.customVocabulary)
                + typing.learnedWords
                + typing.lexiconWords,
            snippets: SnippetStore.snippets
        ))
    }

    /// The chips the strip shows: Writing check's count and its nearest fixes
    /// between words, the typing candidates otherwise. The fixes wait while a
    /// word is being typed.
    private func stripCandidates(_ strip: TypingStrip) -> [TypingCandidate] {
        // Before the first word a paste or a code is worth more than a guess
        // at how the message will start.
        let isGuess = strip.candidates.allSatisfy { $0.kind == .prediction }
        let offers = isGuess ? fieldOfferCandidates() : []
        let candidates = offers.isEmpty ? strip.candidates : offers
        guard isWritingCheckAvailable else { return candidates }
        return writingCandidates() + candidates
    }

    /// The empty field's chip: Apple's keyboard, for a one-time code or a
    /// saved login (`FieldOffer`).
    private func fieldOfferCandidates() -> [TypingCandidate] {
        let snapshot = document
        let fieldIsEmpty = (snapshot.before ?? "").isEmpty && (snapshot.after ?? "").isEmpty
        return FieldOffer.decide(fieldIsEmpty: fieldIsEmpty, contentType: textDocumentProxy.textContentType)
            .map { [TypingCandidate(text: $0.title, kind: .nextKeyboard)] } ?? []
    }

    /// Text handed over by the paste button.
    private func paste(_ text: String) {
        let changeCount = UIPasteboard.general.changeCount
        insertOwnText(text)
        // Handed over by the user's own tap on Paste, so keeping it reads
        // nothing more. The types are metadata; the text is already in hand.
        ClipboardCapture.keep(
            text,
            types: UIPasteboard.general.firstItemTypes,
            changeCount: changeCount,
            isEnabled: clipboardHistoryIsOn,
            fieldAllows: fieldAllowsClipboardHistory
        )
        if dictationSurfaceState.presentedPanel != nil { dictationSurfaceState.present(nil) }
        render(lastRecord)
    }

    /// Text the keyboard puts in on the user's behalf — a paste or a clip —
    /// remembered so the edit row's Undo can take it back.
    private func insertOwnText(_ text: String) {
        let following = textDocumentProxy.documentContextAfterInput
        // A paste over a selection replaces it, and Undo has to put it back.
        // A selection too long to trust the proxy with is not restorable, so
        // that paste gets no Undo rather than one that loses text.
        let replaced = textDocumentProxy.selectedText ?? ""
        insertIntoDocument(text)
        if replaced.isEmpty {
            lastEdit = .inserted(text: text, following: following, documentID: currentDocumentID)
        } else if SelectionEditGuard.allows(replaced) {
            lastEdit = .inserted(
                text: text,
                following: following,
                documentID: currentDocumentID,
                replaced: replaced
            )
        } else {
            lastEdit = nil
        }
        typing.resetComposition(origin: .suggestion, document: refreshDocument())
    }

    private func writingCandidates() -> [TypingCandidate] {
        let report = writingCheck.report
        var chips: [TypingCandidate] = []
        // The surface leads with the Writing check button; the older bar has
        // no room for it, so the count is a chip there.
        if let report, report.count > 0, dictationSurfaceHosting?.view.isHidden != false {
            chips.append(TypingCandidate(text: "\(report.count)", kind: .writingReview))
        }
        // Undo stays even when the fix it takes back was the last suggestion.
        if let fix = autoFixer.offer {
            chips.append(TypingCandidate(text: "Undo \(fix.label)", kind: .writingFix, payload: Self.undoPayload))
        }
        // The nearest fix, then the words. The report already leaves out the
        // word under the cursor, so a fix can show while a word is typed.
        // `identity`, not `key`: the same change can be offered at two places,
        // and the chip must make the one it was shown for.
        if let fix = report?.chips.first {
            let replacement = fix.shownReplacement ?? ""
            let text = replacement.isEmpty ? "Remove" : replacement
            chips.append(TypingCandidate(
                text: text, kind: .writingFix, payload: fix.identity,
                caption: fix.title, struck: fix.shownOriginal.isEmpty ? nil : fix.shownOriginal
            ))
        }
        return chips
    }

    // MARK: - Writing check

    private static let undoPayload = "undo-auto-fix"

    private func configureWritingPanel() {
        let panel = dictationSurfaceState.writing
        panel.onCheck = { [weak self] in self?.runWritingCheck() }
        panel.onApply = { [weak self] s in self?.documentEvent { self?.applyWriting([s]) } }
        panel.onDismiss = { [weak self] s in self?.writingCheck.dismiss(s) }
        panel.onAddWord = { [weak self] s in
            guard let self else { return }
            typing.learn(s.shownOriginal)
            writingCheck.dismiss(s)
        }
        panel.onAcceptAll = { [weak self] in
            guard let self, let report = writingCheck.report else { return }
            documentEvent { self.applyWriting(report.suggestions.filter { report.canApply($0) && $0.mechanical }) }
        }
        panel.onCheckWholeMessage = { [weak self] in self?.checkWholeMessage() }
        panel.onOpenApp = { [weak self] in self?.openWritingInApp() }
    }

    /// The report changed: the strip, the panel, and an automatic typo fix.
    private func writingChanged() {
        let panel = dictationSurfaceState.writing
        panel.report = writingCheck.report
        panel.isChecking = writingCheck.isChecking
        maybeAutoFix()
        renderStrip(typing.strip)
    }

    /// Applies `suggestions` where their words are now: the document is read
    /// again and each one moved; any whose words no longer say what was
    /// checked is skipped. From the last back, so each edit leaves the earlier
    /// offsets alone, and the cursor goes back where the user left it.
    @discardableResult
    private func applyWriting(_ suggestions: [WritingSuggestion]) -> [WritingSuggestion] {
        // With a selection, the first deleteBackward() removes the selection
        // rather than a character, and every count after it is off by that much.
        guard !isApplyingWriting, textDocumentProxy.selectedText?.isEmpty != false, wholeMessage == nil,
              !suggestions.isEmpty, let report = writingCheck.report
        else { return [] }
        // Each fix below is reported to the check as it is made, and the
        // report it changes asks for an automatic fix; edits made from in
        // here would land at offsets this loop has already worked out.
        isApplyingWriting = true
        defer { isApplyingWriting = false }
        let document = readDocument()
        guard let before = document.before else { return [] }
        let text = before + (document.after ?? "")
        // A whole message reaches past the window the keyboard can edit; only
        // what lies within it is compared with the document, from where it starts.
        let field = report.field
        let reach = field.reach ?? 0..<field.text.utf16Length
        let checked = field.text.utf16Slice(reach.lowerBound, reach.upperBound)
        let moved: [(original: WritingSuggestion, now: WritingSuggestion)] = suggestions.filter(report.canApply).compactMap { s in
            var local = s
            local.start -= reach.lowerBound
            local.end -= reach.lowerBound
            local.markStart -= reach.lowerBound
            local.markEnd -= reach.lowerBound
            guard let now = WritingCheck.rebase([local], old: checked, new: text).first,
                  now.end <= text.utf16Length, text.utf16Slice(now.start, now.end) == now.original
            else { return nil }
            return (s, now)
        }
        var cursor = before.utf16Length
        for (original, s) in moved.sorted(by: { $0.now.start > $1.now.start }) {
            guard let replacement = s.replacement else { continue }
            // To the end of the words, take them back, write the replacement.
            textDocumentProxy.adjustTextPosition(byCharacterOffset: s.end - cursor)
            for _ in 0..<s.original.count { deleteFromDocument() }
            insertIntoDocument(replacement)
            let written = s.start + replacement.utf16Length
            let target: Int = if cursor >= s.end {
                cursor + replacement.utf16Length - (s.end - s.start)
            } else if cursor > s.start {
                written
            } else {
                cursor
            }
            if target != written { textDocumentProxy.adjustTextPosition(byCharacterOffset: target - written) }
            cursor = target
            writingCheck.applied(original)
        }
        typing.reconcile(document: refreshDocument())
        if !moved.isEmpty {
            UIAccessibility.post(notification: .announcement, argument: moved.count == 1 ? "Fixed" : "Fixed \(moved.count)")
        }
        return moved.map(\.original)
    }

    /// "Fix obvious typos as I type": a known misspelling or missing
    /// apostrophe the user has finished typing is corrected without a tap,
    /// with Undo in the strip until the next edit. Nothing else is ever
    /// applied on its own.
    private func maybeAutoFix() {
        guard KeyboardPreferences.typoAutoFix, isWritingCheckEnabled, autoFixer.offer == nil, !isApplyingWriting,
              wholeMessage == nil, let report = writingCheck.report, report.autoFix != nil
        else { return }
        // One fix per Undo: the fixer turns away the fix this one's own
        // report change asks for, until this one's Undo is saved.
        let fix = { [self] in
            autoFixer.fix(in: report, apply: { !applyWriting([$0]).isEmpty }, before: { document.before })
        }
        // Reached from a check finishing, outside any event, or from an edit
        // already inside one; only the first takes its own snapshot.
        if currentDocument == nil { documentEvent(fix) } else { fix() }
    }

    private func undoAutoFix() {
        guard let fix = autoFixer.clear() else { return }
        // The fixed words are where the fix left them, right before what was
        // typed after them, or Undo does nothing: a search could find the
        // same word somewhere it was correct.
        guard textDocumentProxy.selectedText?.isEmpty != false, fix.isCurrent(before: readDocument().before) else {
            renderStrip(typing.strip)
            return
        }
        let back = fix.distance
        if back > 0 { textDocumentProxy.adjustTextPosition(byCharacterOffset: -back) }
        for _ in 0..<fix.wrote.count { deleteFromDocument() }
        insertIntoDocument(fix.typed)
        if back > 0 { textDocumentProxy.adjustTextPosition(byCharacterOffset: back) }
        // Undone means "I meant that": the same fix is not made again here.
        // By its saved key, since applying it already took it out of the report.
        writingCheck.dismiss(key: fix.key)
        typing.reconcile(document: refreshDocument())
    }

    /// The Writing check button: opens the panel and checks the field now,
    /// whether or not "Check while typing" is on. The pulse shows for a beat
    /// even when the rules answer at once, so the result reads as an answer.
    private func runWritingCheck() {
        // Not while "Whole message" is walking the cursor through the field.
        guard wholeMessage == nil else { return }
        guard isWritingCheckAvailable, textDocumentProxy.selectedText?.isEmpty != false else {
            flash(textDocumentProxy.selectedText?.isEmpty == false
                ? "Deselect the text to check it."
                : "Writing check reads English in a text field.")
            return
        }
        KeyboardHaptics.shared.action()
        guard readDocument().before != nil else { return }
        dictationSurfaceState.writing.isRunning = true
        dictationSurfaceState.present(.writing)
        let documentID = currentDocumentID
        // The field is read after the pause, so an edit in it is checked as it
        // now reads. A closed panel, a field change or a hidden keyboard in
        // between drops the check rather than publishing for text that is gone.
        writingCheck.checkAfterPause(
            .milliseconds(450),
            read: { [weak self] in
                guard let self, isKeyboardVisible, currentDocumentID == documentID,
                      dictationSurfaceState.presentedPanel == .writing,
                      textDocumentProxy.selectedText?.isEmpty != false
                else { return nil }
                let document = readDocument()
                guard let before = document.before else { return nil }
                return WritingCheckClient.Field(text: before + (document.after ?? ""), cursor: before.utf16Length)
            },
            options: { [weak self] in self?.writingOptions() ?? WritingCheckClient.Options() },
            finished: { [weak self] in
                guard let self else { return }
                dictationSurfaceState.writing.isRunning = false
                writingChanged()
            }
        )
    }

    /// "Whole message": reads past the window iOS hands the keyboard by
    /// walking the cursor to each end and back (``WholeMessageWalk``), and
    /// checks everything it read. Only on a tap, never while the user types.
    private func checkWholeMessage() {
        let panel = dictationSurfaceState.writing
        guard wholeMessage == nil, !panel.isReadingMessage, textDocumentProxy.selectedText?.isEmpty != false,
              let documentID = currentDocumentID
        else { return }
        panel.isReadingMessage = true
        let walk = WholeMessageWalk(
            window: { [weak self] in
                guard let proxy = self?.textDocumentProxy else { return .init(hasSelection: true) }
                return .init(
                    before: proxy.documentContextBeforeInput,
                    after: proxy.documentContextAfterInput,
                    hasSelection: proxy.selectedText?.isEmpty == false
                )
            },
            move: { [weak self] in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: $0) },
            wait: { [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                return self?.isReading(documentID) == true
            }
        )
        let task = Task { @MainActor [weak self] in
            let field = await walk.read()
            // Cancelled: the field changed, the keys came back or the keyboard
            // went away, and whatever stopped it has already tidied up.
            guard let self, !Task.isCancelled else { return }
            wholeMessage = nil
            dictationSurfaceState.writing.isReadingMessage = false
            guard let field, isReading(documentID) else { return }
            writingCheck.checkNow(field, options: writingOptions())
        }
        wholeMessage = (task, walk, documentID)
    }

    /// Stops a "Whole message" walk. With `restoringCursor`, the cursor goes
    /// back to where the walk found it, as long as the field is the one it was
    /// walking and nothing else has moved it; otherwise it stays where it is.
    private func stopReadingWholeMessage(restoringCursor: Bool = false) {
        if let message = wholeMessage {
            if restoringCursor, currentDocumentID == message.documentID { message.walk.restore() } else { message.walk.stop() }
            message.task.cancel()
        }
        wholeMessage = nil
        dictationSurfaceState.writing.isReadingMessage = false
    }

    /// Whether the walk may go on: not cancelled, and still in its document.
    private func isReading(_ documentID: String) -> Bool {
        !Task.isCancelled && currentDocumentID == documentID
    }

    /// "Open app": the text goes to VocaPhone's Writing check screen through
    /// the App Group, and VocaPhone opens on it.
    private func openWritingInApp() {
        guard let text = writingCheck.report?.field.text ?? readDocument().before else { return }
        guard (try? store.saveWritingDraft(text)) != nil else {
            flash("Allow Full Access to open text in vocaphone.")
            return
        }
        dictationSurfaceState.dismissPanel()
        // Nothing will take the text if vocaphone did not open, so it does not
        // wait on disk for a hand-off that is not coming. Only while the
        // keyboard is still up: an app that did open has it to read.
        openContainingAppAction("writing") { [weak self] in
            guard let self, isKeyboardVisible else { return }
            store.removeWritingDraft()
        }
    }

    // MARK: - Dictation actions

    /// Each action arrives already decided by the rendered model, so a button
    /// can only ever do what its own label promised.
    private func perform(_ action: DictationAction) {
        KeyboardHaptics.shared.action()
        switch action {
        case .start: startSession()
        case .finish: finishRecording()
        case .insert: insertTranscript(force: false)
        case .insertHere: insertTranscript(force: true)
        case .openApp: resumeHandoff()
        case .openFullAccessSettings: openFullAccessSettings()
        case .retry: retryTranscription()
        case .cancel: cancelSession()
        case .undo: undoInsertion()
        case .dismiss: dismissMessage()
        case .openVoiceModelSetup: openContainingAppAction("home")
        }
    }

    /// The push-to-talk session whose finger lifted before it was recording:
    /// it finishes the moment it is.
    private var finishWhenRecording: UUID?

    /// A still hold on Dictate. It dictates at once, but only where that does
    /// not leave the field (the keyboard records itself, or Quick Dictation is
    /// ready); a hold that would open vocaphone is just the tap it ends as.
    private func beginPushToTalk() -> Bool {
        guard activeSessionID == nil, keyboardDictation.startingRecord == nil,
              hasFullAccess, fieldAllowsDictation
        else { return false }
        let quickReady = (try? store.loadQuickDictationAvailability())?.isReady() == true
        guard quickReady
            || keyboardDictation.engine(
                quickDictationReady: false,
                language: KeyboardPreferences.effectiveTranscriptionLanguage.rawValue
            ) != nil
        else { return false }
        KeyboardHaptics.shared.action()
        startSession()
        pushToTalkPending = true
        return true
    }

    /// Set from the hold until the session it started has an ID to follow.
    private var pushToTalkPending = false

    private func endPushToTalk() {
        guard pushToTalkPending else { return }
        pushToTalkPending = false
        if let id = activeSessionID, let record = try? store.load(id), record.state == .recording {
            finishRecording()
        } else {
            // Still starting: finish the moment it records.
            finishWhenRecording = activeSessionID ?? keyboardDictation.currentSessionID
        }
    }

    /// Finishes a push-to-talk dictation whose finger lifted before it began
    /// recording.
    private func finishIfPushToTalkLifted(_ record: SessionRecord) {
        guard finishWhenRecording == record.sessionID else { return }
        if record.state == .recording {
            finishWhenRecording = nil
            finishRecording()
        } else if record.state.isTerminal {
            finishWhenRecording = nil
        }
    }

    private func finishRecording() {
        guard let id = activeSessionID,
              var record = try? store.load(id),
              record.state == .recording
        else { return }
        DiagnosticLog.record(.finishRequested)
        if record.capturedInKeyboard == true, keyboardDictation.owns(id) {
            keyboardDictation.finish()
            return
        }
        transition(&record, to: .finalizing)
    }

    private func insertTranscript(force: Bool) {
        guard let id = activeSessionID, var record = try? store.load(id) else { return }
        // Tapping "Insert here" is an explicit request for the transcript in
        // whatever field the cursor is in now, so the target guard is bypassed
        // rather than leaving the transcript unreachable.
        if force, record.state == .targetContextChanged {
            transition(&record, to: .readyToInsert)
        }
        insert(&record, force: force)
    }

    private func resumeHandoff() {
        guard let id = activeSessionID, let record = try? store.load(id) else {
            startSession()
            return
        }
        openContainingApp(for: record)
    }

    private func cancelSession() {
        if keyboardDictation.cancelStart() {
            finishWhenRecording = nil
            // The failure that was on screen when Dictate was tapped had been
            // seen. Left active, the next refresh would draw it again.
            forgetEndedSession()
            render(nil)
            return
        }
        guard let id = activeSessionID, var record = try? store.load(id) else { return }
        // A waiting transcript is put away, not thrown away: cancelling stops
        // every field offering it, and the words stay in Transcripts with every
        // other finished dictation. Saying so is the difference between a ×
        // and a delete key.
        let keepsTranscript = [.readyToInsert, .targetContextChanged].contains(record.state)
            && record.transcript?.isEmpty == false
        transition(&record, to: .canceled)
        if record.capturedInKeyboard == true, record.state == .canceled {
            if keyboardDictation.owns(id) {
                keyboardDictation.cancel(id)
            } else {
                KeyboardDictation.discardAudio(of: record)
            }
        }
        if keepsTranscript, record.state == .canceled {
            flash("Dismissed. It's saved in Transcripts in vocaphone.")
        }
    }

    /// Puts away a notice, or a failure that already ended its session.
    /// Nothing is cancelled or deleted: there is nothing left to cancel.
    private func dismissMessage() {
        notice = nil
        forgetEndedSession()
        render(activeSessionID == nil ? nil : lastRecord)
    }

    private func forgetEndedSession() {
        guard let id = activeSessionID, let record = try? store.load(id), record.state.isTerminal else { return }
        forgetActiveSession()
    }

    private func forgetActiveSession() {
        activeSessionID = nil
        sessionTargetDocumentID = nil
        sessionTargetConfirmed = false
    }

    private func retryTranscription() {
        guard let id = activeSessionID,
              var record = try? store.load(id),
              record.canRetry
        else { return }
        if record.capturedInKeyboard == true {
            retryKeyboardRecording(record)
            return
        }
        record.error = nil
        record.retryRequestedAt = Date()
        transition(&record, to: .uploading)
        // Counted from the tap, on behalf of the app being opened: if it never
        // takes the session, Retry comes back instead of a wait with no end.
        if lastRecord?.state == .uploading { store.startHeartbeat(for: record.sessionID) }
        guard let url = URL(
            string: "\(AppConfiguration.urlScheme)://retry?session=\(record.sessionID.uuidString)"
        ) else { return }
        let sessionID = record.sessionID
        openURLFromKeyboard(url) { [weak self] opened in
            DispatchQueue.main.async {
                guard let self, !opened,
                      self.activeSessionID == sessionID,
                      self.lastRecord?.state == .uploading
                else { return }
                self.dictationSurfaceState.showRecoveryMessage(
                    "Open vocaphone to retry the preserved recording."
                )
            }
        }
    }

    /// A keyboard recording is retried from the keyboard: the file is in the
    /// App Group and the gateway, or Apple's model, is reachable from here, so
    /// there is no reason to leave the app the user is in.
    private func retryKeyboardRecording(_ record: SessionRecord) {
        guard !keyboardDictation.isBusy else {
            flash("Still sending the last dictation.")
            return
        }
        let engine: KeyboardDictation.Engine
        if record.processingLocation == .onDevice {
            // Transcribed here before: again here, by the same model.
            guard let apple = keyboardDictation.appleSpeech(quickDictationReady: false, language: record.language) else {
                flash("Open vocaphone to transcribe this recording.")
                return
            }
            engine = .appleSpeech(apple)
        } else {
            // Resending a saved file needs only the gateway: not the
            // microphone, and not the setting that governs recording here.
            guard let gateway = KeyboardDictation.credentials() else {
                flash("Open vocaphone and check the gateway, then retry.")
                return
            }
            engine = .gateway(gateway)
        }
        switch keyboardDictation.retry(record, engine: engine) {
        case .started:
            break
        case .recordingMissing:
            var gone = record
            transition(&gone, to: .canceled)
            flash("The recording is no longer on this iPhone.")
        case .recordingUnreadable:
            // Still there, and still a Retry.
            flash("The recording could not be opened. Try again.")
        }
    }

    private func undoInsertion() {
        guard let inserted = lastInsertedText,
              !hasSelection,
              InsertionUndo.isAtCursor(
                  inserted,
                  following: lastInsertedFollowing,
                  documentID: lastInsertedDocumentID,
                  before: textDocumentProxy.documentContextBeforeInput,
                  after: textDocumentProxy.documentContextAfterInput,
                  currentDocumentID: currentDocumentID
              )
        else {
            flash("The cursor moved, so undo is no longer available.")
            lastInsertedText = nil
            refresh()
            return
        }
        // By the stored length, not by what the window shows: the window may
        // hold only the last sentence of it.
        inserted.forEach { _ in deleteFromDocument() }
        if let replaced = lastInsertedReplaced { insertIntoDocument(replaced) }
        lastInsertedText = nil
        lastInsertedReplaced = nil
        // The edit row's Undo described the same insertion.
        lastEdit = nil
        refresh()
        flash("The last insertion was removed.")
    }

    // MARK: - Typing

    func keyGrid(_ grid: KeyGridView, didProduce output: KeyboardOutput) {
        if typeIntoEmojiSearch(output) { return }
        documentEvent {
            catchUpWithDocument()
            handle(output)
        }
    }

    private func handle(_ output: KeyboardOutput) {
        // The cost of a keystroke, measured where it is paid. Everything below
        // runs on the main thread between one finger landing and the next, and
        // a hop into the host process for the document is the expensive part.
        let startedAt = CACurrentMediaTime()
        documentReads = 0
        defer {
            TouchTrace.note(
                String(
                    format: "handled %@ in %.1fms, %d document reads",
                    String(describing: output).prefix(24).description,
                    (CACurrentMediaTime() - startedAt) * 1000,
                    documentReads
                )
            )
        }
        // Anything typed ends a Shift case cycle: the text before the cursor
        // is no longer the spelling it inserted.
        caseCycle = nil
        // Only the very next key may take an automatic space back.
        let standingSpace = automaticSpace
        automaticSpace = nil
        // The compact row moves its action button aside as soon as somebody
        // types, and "as soon as" is the keystroke — not the suggestions it
        // eventually produces.
        switch output {
        case .text, .space, .newline, .swipeWord, .emoji:
            dictationSurfaceState.hasTypedThisSession = true
        case .deleteBackward, .deleteWord:
            // Delete in an empty field changes nothing, and nothing would
            // bring Start back from the corner. An unanswered read is left to
            // `noteDocument`, which hears about any text that did go.
            if document.before?.isEmpty == false {
                dictationSurfaceState.hasTypedThisSession = true
            }
        default:
            break
        }
        switch output {
        case let .text(text):
            if let standingSpace, standingSpace.isReplaced(
                by: text, in: document, layoutID: keyGrid.layout.id, hasSelection: hasSelection
            ) {
                let spaced = document
                deleteFromDocument()
                // What the field says now, without another hop to ask it.
                currentDocument = DocumentSnapshot(
                    before: spaced.before.map { String($0.dropLast()) }, after: spaced.after
                )
            }
            let before = document.before ?? ""
            var substitution = SmartPunctuation.substitution(
                for: text,
                before: before,
                traits: smartPunctuation
            )
            // One that takes characters back would take the selection instead.
            if substitution?.deletions ?? 0 > 0, hasSelection { substitution = nil }
            // A substitution that takes characters back (an ellipsis) is not
            // a mark following the word. A curled quote is.
            if WordBoundary.endsWord(text, composition: typing.composer.text, before: before),
               substitution?.deletions ?? 0 == 0
            {
                commitComposition(followedBy: substitution?.insertion ?? text)
            } else if let substitution {
                for _ in 0..<substitution.deletions { deleteFromDocument() }
                insertIntoDocument(substitution.insertion)
                typing.insert(substitution.insertion, document: refreshDocument())
            } else {
                measured("insertText") { insertIntoDocument(text) }
                let document = refreshDocument()
                let tap = keyGrid.takeLastLetterTap()
                measured("typing.insert") { typing.insert(text, tap: tap, document: document) }
            }
            lastSpaceInsertedAt = nil
            releaseUndoIfDetached()
        case .space:
            insertSpace()
        case .newline:
            commitComposition(followedBy: "\n")
            lastSpaceInsertedAt = nil
            releaseUndoIfDetached()
        case .deleteBackward:
            deleteBackward()
            lastSpaceInsertedAt = nil
            releaseUndoIfDetached()
        case .deleteWord:
            deleteWordBackward()
            typing.resetComposition(document: refreshDocument())
            releaseUndoIfDetached()
        case let .deleteSlideStep(step):
            if step > 0 {
                refreshDocument()
                if let deleted = deleteWordBackward() { slideDeletedWords.append(deleted) }
            } else if let restored = slideDeletedWords.popLast() {
                insertIntoDocument(restored)
            }
            typing.resetComposition(document: refreshDocument())
            releaseUndoIfDetached()
        case .deleteSlideBegan:
            slideDeletedWords.removeAll()
        case .deleteSlideEnded:
            slideDeletedWords.removeAll()
            updateAutomaticShift()
        case let .swipeWord(swiped, swipedAlternates):
            // A swiped word arrives whole. It is never autocorrected — the
            // recogniser already chose from the dictionary — and the losers go
            // in the strip so one tap can replace it. Never a word the keyboard
            // does not offer: the next reading stands in for it.
            guard let (word, alternates) = typing.screenedSwipe(swiped, alternates: swipedAlternates)
            else { break }
            var isCapital = keyGrid.shiftState.isUppercase
            // A swipe straight after a typed word starts the next one, so the
            // typed word ends here as it would at a space, correction and all.
            if typing.policy.appliesCorrections,
               AutomaticSpace.isNeededBeforeSwipe(in: document),
               !hasSelection
            {
                commitComposition(followedBy: " ")
                // "Done." is only a finished sentence once the space is in.
                updateAutomaticShift(for: document)
                isCapital = isCapital || keyGrid.shiftState.isUppercase
            } else if !typing.composer.text.isEmpty {
                typing.forgetWordInProgress()
            }
            let cased = isCapital
                ? word.prefix(1).uppercased() + word.dropFirst()
                : word
            let previous = document
            insertIntoDocument(cased + " ")
            refreshDocument()
            typing.noteSwipeWord(cased, alternates: alternates, documentBefore: document.before)
            noteAutomaticSpace(after: cased, previous: previous)
            releaseUndoIfDetached()
            updateAutomaticShift()
        case .beginCursorDrag:
            let snapshot = refreshDocument()
            cursorDrag = CursorDrag(document: snapshot)
        case .endCursorDrag:
            cursorDrag = nil
            settleCursor()
            settleShiftIfUnreported()
        case let .moveCursor(offset):
            moveCursor(by: offset)
        case let .moveCursorLines(lines):
            moveCursor(lines: lines)
        case let .nextLayout(forward):
            guard let next = TypingLayout.next(
                after: keyGrid.layout,
                in: fieldLayouts.choices,
                forward: forward
            ) else { break }
            if fieldLayouts.savesChoice { KeyboardPreferences.typingLayout = next }
            applyTypingLayout(next, announce: true)
            // The composition belonged to the alphabet that has just left.
            typing.reconcile(document: refreshDocument())
        case .emojiPage:
            openEmojiPage()
        case let .emoji(emoji):
            // As a pick from the strip: over a selection it replaces it, after
            // a word it ends the word, and it teaches no vocabulary.
            insertIntoDocument(emoji)
            typing.noteEmoji(emoji)
            typing.resetComposition(origin: .suggestion, document: refreshDocument())
            lastSpaceInsertedAt = nil
            releaseUndoIfDetached()
            updateAutomaticShift()
        case let .nextInputMode(anchor, event):
            // `handleInputModeList` also drives the long-press keyboard picker,
            // which `advanceToNextInputMode` alone cannot offer.
            if let event {
                handleInputModeList(from: anchor, with: event)
            } else {
                advanceToNextInputMode()
            }
        }
    }

    /// Times one phase of a keystroke into the trace.
    ///
    /// The first guess at where a letter's nine milliseconds went was the round
    /// trips into the host process. Removing them moved the median by 0.2 ms,
    /// which is what a guess is worth here: the phases get measured instead.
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

    /// The text either side of the cursor, read once and reused for the rest of
    /// the event.
    ///
    /// Every read of `documentContextBeforeInput` is a synchronous hop into the
    /// host application. A single keystroke used to make six or seven of them:
    /// smart punctuation, the composer, the undo check, then `textDidChange`
    /// coming back for the document identifier, the composer again, and
    /// autocapitalization. On a slow host that is most of a frame spent asking
    /// the same question.
    private func readDocument() -> DocumentSnapshot {
        documentReads += 1
        return DocumentSnapshot(
            before: textDocumentProxy.documentContextBeforeInput,
            after: textDocumentProxy.documentContextAfterInput
        )
    }

    /// How many times the host process has been asked for the document since
    /// the current keystroke began. Two proxy properties each, and the trace
    /// prints it beside the milliseconds so the cost stays attributed.
    private var documentReads = 0


    /// The snapshot taken at the start of the event currently being handled.
    ///
    /// Held for the duration of one call into this controller and cleared after
    /// it, so nothing can accidentally read a snapshot from the *previous*
    /// keystroke: stale context here is a wrong autocorrect, not a slow one.
    private var currentDocument: DocumentSnapshot?

    /// The event's snapshot if one has been established, and a fresh read
    /// otherwise.
    ///
    /// Deliberately does *not* cache. It used to, which meant any caller
    /// anywhere could quietly establish an event snapshot — and
    /// `applyDocumentTraits`, reached from `viewWillAppear`, is not inside an
    /// event and has no `defer` to clear one. The snapshot it left behind was
    /// then reused by the next keystroke as though it described the document
    /// now. Only the entry points below may set it, and each of them clears it
    /// on the way out.
    private var document: DocumentSnapshot {
        currentDocument ?? readDocument()
    }

    /// Runs `body` as one document event: one snapshot taken at the start,
    /// released at the end.
    ///
    /// A helper rather than a `defer` written out at each entry point, because
    /// writing it out is exactly what gets forgotten. `applyDocumentTraits` did,
    /// and left a snapshot from `viewWillAppear` for the next keystroke to read
    /// as though it described the document now. The mistake is not possible
    /// through here.
    @discardableResult
    private func documentEvent<T>(_ body: () -> T) -> T {
        refreshDocument()
        hasEditedInEvent = false
        defer {
            if hasEditedInEvent { settleShiftIfUnreported() }
            currentDocument = nil
        }
        return body()
    }

    /// Whether a document the host said nothing about is an empty field, as a
    /// chat box is once its message is sent. One more hop into the host, so
    /// only when it said nothing.
    private func isEmptyField(_ snapshot: DocumentSnapshot) -> Bool {
        snapshot == .unknown && !textDocumentProxy.hasText
    }

    /// Re-reads the document after this keyboard has changed it. The insertion
    /// has already happened, so the cached snapshot no longer describes what the
    /// composer is looking at.
    @discardableResult
    private func refreshDocument() -> DocumentSnapshot {
        let snapshot = readDocument()
        currentDocument = snapshot
        documentIsStale = false
        return snapshot
    }

    /// The field's smart-punctuation traits, held for as long as the field is.
    ///
    /// This used to be re-read per keystroke, on the grounds that the cost was
    /// two property reads. It is three, each one a hop into the host process,
    /// and on device they were part of the 9.4 ms a single letter spent on the
    /// main thread against a frame budget of 8.3. Traits belong to the field,
    /// and ``applyDocumentTraits`` — which the keyboard already trusts to know
    /// when the field has changed — is what drops this.
    private var cachedSmartPunctuation: SmartPunctuation.Traits?

    private var smartPunctuation: SmartPunctuation.Traits {
        if let cachedSmartPunctuation { return cachedSmartPunctuation }
        let resolved = SmartPunctuation.Traits.resolve(
            for: textDocumentProxy,
            enabled: KeyboardPreferences.smartPunctuationEnabled && typing.policy.appliesCorrections
        )
        cachedSmartPunctuation = resolved
        return resolved
    }

    /// The field's own answer on capitals, held as long and for the same
    /// reason: Shift is settled after every key.
    private var cachedAutocapitalization: UITextAutocapitalizationType?

    private var fieldAutocapitalization: UITextAutocapitalizationType {
        if let cachedAutocapitalization { return cachedAutocapitalization }
        // No answer yet is not one to keep.
        cachedAutocapitalization = textDocumentProxy.autocapitalizationType
        return cachedAutocapitalization ?? .sentences
    }

    /// The keyboard has just typed `inserted` and a space of its own. The
    /// next key may take that space back, and a second space straight after
    /// it closes the sentence as it does after a typed one.
    /// Called once `document` shows it, with what it read before. Not in a
    /// field taken as typed.
    private func noteAutomaticSpace(after inserted: String, previous: DocumentSnapshot) {
        guard typing.policy.appliesCorrections else { return }
        automaticSpace = AutomaticSpace(after: inserted, previous: previous, document: document)
        lastSpaceInsertedAt = automaticSpace == nil ? nil : Date()
    }

    /// Whether text is selected. `deleteBackward()` then removes all of it at
    /// once, so nothing may count characters back from the cursor.
    private var hasSelection: Bool { textDocumentProxy.selectedText?.isEmpty == false }

    /// Puts a chosen word where `typed` stands before the cursor, and a space.
    /// Over a selection only that is replaced, `typed` stays, and the answer
    /// is false: there is nothing to learn from it.
    @discardableResult
    private func replace(_ typed: String, with picked: String, deletions: Int? = nil) -> Bool {
        guard !hasSelection else {
            insertIntoDocument(TypingCandidates.insertionOverSelection(of: picked, after: typed) + " ")
            return false
        }
        for _ in 0..<(deletions ?? typed.count) { deleteFromDocument() }
        insertIntoDocument(picked + " ")
        return true
    }

    /// Tells VoiceOver what the next space will change, once the typing has
    /// paused. Every keystroke cancels the last one, so it never talks over
    /// the letters being typed.
    private func speakPendingCorrection(_ strip: TypingStrip) {
        spokenCorrection?.cancel()
        spokenCorrection = nil
        guard UIAccessibility.isVoiceOverRunning, let spoken = strip.spokenAutocorrection else { return }
        spokenCorrection = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled, isKeyboardVisible, !keyGrid.isHidden,
                  typing.strip == strip,
                  strip.autocorrectionTarget?.lowercased() == typing.composer.text.lowercased(),
                  // Space replaces a selection and corrects nothing.
                  !hasSelection
            else { return }
            UIAccessibility.post(
                notification: .announcement,
                argument: NSAttributedString(
                    string: spoken,
                    attributes: [.accessibilitySpeechQueueAnnouncement: true]
                )
            )
        }
    }

    /// Ends the current word, applying a pending autocorrect if there is one.
    ///
    /// The rewrite is *n* deletions and one insertion, because iOS gives a
    /// keyboard extension no composing region and no atomic replace. They all
    /// happen here, in one turn, so the host never renders a half-deleted word —
    /// and never while a dictation insertion is in flight, which is what
    /// `isPerformingInsertion` guards.
    private func commitComposition(followedBy boundary: String) {
        let typed = typing.composer.text
        let isOverSelection = !typed.isEmpty && hasSelection
        if !isOverSelection, !isPerformingInsertion { typing.settleCorrection() }
        if !typed.isEmpty,
           !isPerformingInsertion,
           typing.composer.isAutocorrectable,
           let correction = typing.strip.autocorrection,
           // The offer has to be about the word in hand. The strip is not
           // cleared while the checker is being consulted, so a space arriving
           // before its answer finds the correction worked out for the word as
           // it stood a keystroke ago — and applying that rewrites "howit" with
           // a correction meant for "howi". No answer yet is not an emergency:
           // the word stands, which is what it would have done anyway.
           typing.strip.autocorrectionTarget?.lowercased() == typed.lowercased(),
           // Over a selection the key replaces that, and the word before it
           // stands: the deletions below would start with the selection.
           !isOverSelection
        {
            let replacement = typing.strip.replacement(for: typed, applying: correction)
            let rewrite = typing.composer.rewrite(to: replacement)
            for _ in 0..<rewrite.deletions { deleteFromDocument() }
            insertIntoDocument(rewrite.insertion + boundary)
            // Order matters and used to be the other way round. Feeding the
            // boundary through the engine clears any pending revert, so noting
            // the correction first meant it was wiped by the very space that
            // applied it — Delete had nothing to restore, and undo-autocorrect,
            // the behaviour people rely on without knowing its name, silently
            // did nothing at all.
            typing.wordCommitted(replacement)
            typing.insert(boundary, document: refreshDocument())
            typing.noteCorrection(typed: typed, replacement: replacement, boundary: boundary)
            // The correction is the one keyboard action a user may not have
            // noticed, so it announces itself — and only it.
            UIAccessibility.post(
                notification: .announcement,
                argument: "Corrected to \(replacement)"
            )
            return
        }
        if !boundary.isEmpty { insertIntoDocument(boundary) }
        if isOverSelection {
            typing.forgetWordInProgress()
        } else if !typed.isEmpty {
            typing.noteCompletedWord(typed)
            typing.wordCommitted(typed)
        }
        typing.insert(boundary.isEmpty ? " " : boundary, document: refreshDocument())
    }

    /// Delete, which is also how an autocorrect is undone.
    ///
    /// Pressing Delete as the very next action after a correction restores what
    /// was typed, exactly, and marks the word as the user's for the rest of the
    /// document. This is the behaviour people rely on without knowing its name,
    /// and getting it wrong is how a keyboard becomes something to fight.
    private func deleteBackward() {
        guard !revertPendingCorrection() else { return }
        if !typing.composer.text.isEmpty, hasSelection {
            // Only the selection goes. The word before it is untouched, and
            // must not be taken for one the user is erasing to fix.
            deleteFromDocument()
            typing.reconcile(document: refreshDocument())
            return
        }
        deleteFromDocument()
        typing.deleteBackward(document: refreshDocument())
    }

    /// Puts back exactly what the user typed, if an autocorrect is still
    /// standing. Reports whether it did.
    ///
    /// Reached two ways, which is the point of it being one function: pressing
    /// Delete as the very next action, and tapping the chip the strip offers
    /// right afterwards. The system keyboard draws that offer as a bubble under
    /// the word itself; an extension is never told where the word is on screen,
    /// so the strip is the surface this keyboard can honestly put it on.
    @discardableResult
    private func revertPendingCorrection() -> Bool {
        guard let revert = typing.takeRevert(
            documentBefore: document.before, hasSelection: hasSelection
        ) else { return false }
        let removals = revert.replacement.count + revert.boundary.count
        for _ in 0..<removals { deleteFromDocument() }
        insertIntoDocument(revert.typed + revert.boundary)
        typing.reconcile(document: refreshDocument())
        UIAccessibility.post(
            notification: .announcement,
            argument: "Restored \(revert.typed)"
        )
        return true
    }

    func keyGridDidChangeShift(_ grid: KeyGridView) {
        guard !isSearchingEmoji else { return }
        typing.capsLockChanged(to: grid.shiftState == .locked)
    }

    func keyGridDidReleaseHeldShift(_ grid: KeyGridView) {
        guard !isSearchingEmoji else { return }
        documentEvent {
            if grid.shiftState == .on {
                // Kept for the letter still down, so nothing automatic may
                // turn it off before that letter is typed.
                noteManualShift(at: document)
            } else {
                // Where Shift was pressed is behind the capitals it typed.
                manualShiftAnchor = nil
                updateAutomaticShift()
            }
        }
    }

    func keyGridDidToggleShift(_ grid: KeyGridView) {
        guard !isSearchingEmoji else { return }
        // One read of the document for the whole tap: the event's snapshot is
        // the anchor too. `selectedText` is asked for only when the setting
        // that uses it is on.
        let anchor: DocumentSnapshot? = documentEvent {
            // Over a selection, Shift changes the selection's case instead —
            // only when asked for in Settings, since Apple's keyboard never does.
            if shiftChangesSelectionCase, cycleSelectionCase() { return nil }
            return document
        }
        guard let anchor else { return }
        noteManualShift(at: anchor)
        typing.shiftChosen(grid.shiftState, at: anchor)
    }

    func keyGridDidToggleCapsLock(_ grid: KeyGridView) {
        guard !isSearchingEmoji else { return }
        caseCycle = nil
        let anchor = documentEvent { document }
        noteManualShift(at: anchor)
        typing.shiftChosen(grid.shiftState, at: anchor)
    }

    private func noteManualShift(at anchor: DocumentSnapshot) {
        // Remembered with the place it was made, so that it lasts exactly as
        // long as the cursor stays there. See ``updateAutomaticShift``.
        manualShiftAnchor = anchor
        shiftLockIsAutomatic = false
    }

    /// Shift tapped over selected text: Sentence case, then ALL CAPS, then
    /// lower, then the spelling it started with (``CaseCycle``), as on the
    /// Android keyboard. Reports whether it did anything.
    ///
    /// Replacing the selection is one `insertText`, and the host puts the
    /// cursor after it — a keyboard cannot select text, so the highlight does
    /// not survive. The next tap carries on regardless, from the spelling
    /// still in front of the cursor (``CaseCycleSession``), until anything
    /// else is typed or the cursor moves.
    ///
    /// Not in a field that refuses typing intelligence: `selectedText` is the
    /// one read here that hands over text the user did not just type, and a
    /// password field's selection is none of the keyboard's business.
    private func cycleSelectionCase() -> Bool {
        guard typing.policy.allowsTypingIntelligence, fieldAllowsSelectionCase, !isPerformingInsertion else {
            caseCycle = nil
            return false
        }
        let proxy = textDocumentProxy
        let next: String
        let original: String
        let selected = proxy.selectedText
        if let selected, !selected.isEmpty {
            // Long, multi-line or letterless: Shift is just Shift. See
            // ``SelectionCaseGuard``.
            guard SelectionCaseGuard.allows(selected) else {
                caseCycle = nil
                return false
            }
            // A selection that is still what the last tap made continues that
            // cycle; any other selection starts a new one.
            original = caseCycle?.emitted == selected ? caseCycle?.original ?? selected : selected
            next = CaseCycle.next(selected, original: original)
            guard next != selected else { return false }
            insertIntoDocument(next)
        } else if let session = caseCycle,
                  session.continues(before: document.before, after: document.after)
        {
            original = session.original
            next = CaseCycle.next(session.emitted, original: original)
            for _ in 0..<session.emitted.count { deleteFromDocument() }
            insertIntoDocument(next)
        } else {
            caseCycle = nil
            return false
        }
        let snapshot = refreshDocument()
        caseCycle = CaseCycleSession(original: original, emitted: next, after: snapshot.after)
        typing.reconcile(document: snapshot)
        // The tap was a case change, not a capital for the next letter.
        manualShiftAnchor = nil
        keyGrid.shiftState = .off
        KeyboardHaptics.shared.action()
        UIAccessibility.post(notification: .announcement, argument: next)
        return true
    }

    private func insertSpace() {
        let before = document.before ?? ""
        // A second space closes the sentence instead of doubling the gap, which
        // is the iOS behaviour people type by reflex. It can never coincide with
        // a pending correction: the previous space already ended that word.
        if let previous = lastSpaceInsertedAt,
           Date().timeIntervalSince(previous) < 1.2,
           before.hasSuffix(" "),
           !before.hasSuffix("  "),
           let preceding = before.dropLast().last,
           preceding.isLetter || preceding.isNumber,
           !hasSelection
        {
            deleteFromDocument()
            insertIntoDocument(". ")
            lastSpaceInsertedAt = nil
            typing.insert(". ", document: refreshDocument())
        } else {
            commitComposition(followedBy: " ")
            lastSpaceInsertedAt = typing.policy.appliesCorrections ? Date() : nil
        }
        releaseUndoIfDetached()
    }

    /// What the trackpad knows about the document while a finger is on it.
    ///
    /// A cursor step used to cost what a keystroke costs: `adjustTextPosition`,
    /// then two properties read across into the host process, then a pass over
    /// the dictionary — per step, at up to 120 steps a second, against a frame
    /// budget of 8.3ms that a single one of those reads has already been
    /// measured eating (see ``cachedSmartPunctuation``). Nothing else is moving
    /// this cursor, so the document is read once when the finger arrives and
    /// the drag counts for itself until it leaves.
    private struct CursorDrag {
        /// Characters either side of the cursor, in the UTF-16 units that
        /// `adjustTextPosition(byCharacterOffset:)` actually steps in.
        ///
        /// A floor rather than a ceiling. iOS hands a keyboard a window onto
        /// the document, not the document — often the rest of the current
        /// paragraph. `0` means that side of the window was empty, which is a
        /// real end, so the cursor stops. `nil` means the finger has walked
        /// off the window we were given, so the window is no longer a limit:
        /// keep going, because the rest of the document is past it.
        var behind: Int?
        var ahead: Int?
        /// The text the field shared when the drag began, and where in it
        /// (UTF-16) the cursor is now — what up and down are laid out against.
        let text: String
        var position: Int

        init(document: DocumentSnapshot) {
            behind = (document.before ?? "").utf16.count
            ahead = (document.after ?? "").utf16.count
            text = (document.before ?? "") + (document.after ?? "")
            position = (document.before ?? "").utf16.count
        }
    }

    private var cursorDrag: CursorDrag?

    /// Characters in a row of a full-width field, for the trackpad's up and
    /// down: the keyboard's width less the field's insets, over an average
    /// character of the body font.
    private var estimatedCharactersPerRow: Int {
        max(10, Int((view.bounds.width - 40) / 8.6))
    }

    private func moveCursor(lines: Int) {
        guard let drag = cursorDrag else { return }
        let offset = CursorLineMove.offset(
            text: drag.text,
            position: drag.position,
            lines: lines,
            charactersPerRow: estimatedCharactersPerRow
        )
        guard offset != 0 else { return }
        moveCursor(by: offset)
    }

    /// Moves the cursor, stopping only at a known empty side of the document.
    ///
    /// Without any clamp a finger that runs past the end of the field banks
    /// every point of that overshoot, and the same travel has to be unwound
    /// before the cursor moves back at all — which is what "the cursor sticks
    /// at the end of the box" is. The window iOS hands us is not the document,
    /// though, so treating its length as a hard stop parks the cursor at a
    /// paragraph boundary with text still ahead. Empty is the only case the
    /// window is not lying about.
    private func moveCursor(by offset: Int) {
        var applied = offset
        if var drag = cursorDrag {
            if offset > 0 {
                if drag.ahead == 0 {
                    applied = 0
                } else if let ahead = drag.ahead {
                    let remaining = ahead - offset
                    drag.ahead = remaining > 0 ? remaining : nil
                    drag.behind = (drag.behind ?? 0) + offset
                } else {
                    drag.behind = (drag.behind ?? 0) + offset
                }
            } else {
                if drag.behind == 0 {
                    applied = 0
                } else if let behind = drag.behind {
                    let remaining = behind + offset
                    drag.behind = remaining > 0 ? remaining : nil
                    drag.ahead = (drag.ahead ?? 0) - offset
                } else {
                    drag.ahead = (drag.ahead ?? 0) - offset
                }
            }
            if applied != 0 { drag.position = max(0, drag.position + applied) }
            cursorDrag = drag
        }
        guard applied != 0 else { return }
        textDocumentProxy.adjustTextPosition(byCharacterOffset: applied)
        lastSpaceInsertedAt = nil
        // Mid-drag the document is deliberately not re-read; the finger lifting
        // is what settles it. See ``CursorDrag``.
        guard cursorDrag == nil else { return }
        settleCursor()
    }

    /// The cursor is somewhere else now, so whatever was being composed belongs
    /// to a different part of the document.
    private func settleCursor() {
        lastSpaceInsertedAt = nil
        typing.reconcile(document: refreshDocument())
        releaseUndoIfDetached()
    }

    /// Deletes the word before the cursor and the spaces after it, and
    /// returns what it deleted (nil when the document could not be read).
    @discardableResult
    private func deleteWordBackward() -> String? {
        guard let before = document.before, !before.isEmpty, !hasSelection else {
            deleteFromDocument()
            return nil
        }
        var count = 0
        var reachedWord = false
        for character in before.reversed() {
            if character.isWhitespace, reachedWord { break }
            if !character.isWhitespace { reachedWord = true }
            count += 1
            if count >= 40 { break }
        }
        for _ in 0..<max(count, 1) { deleteFromDocument() }
        return String(before.suffix(max(count, 1)))
    }

    /// The words a delete slide has taken, latest last, so sliding back can
    /// type them back.
    private var slideDeletedWords: [String] = []

    /// Undo only makes sense while the transcript is still the tail of the
    /// document. Typing over it retires the offer rather than leaving a button
    /// that would delete the wrong characters.
    private func releaseUndoIfDetached() {
        guard let inserted = lastInsertedText else { return }
        let snapshot = document
        guard !InsertionUndo.isAtCursor(
            inserted,
            following: lastInsertedFollowing,
            documentID: lastInsertedDocumentID,
            before: snapshot.before,
            after: snapshot.after,
            currentDocumentID: currentDocumentID
        ) else { return }
        lastInsertedText = nil
        refresh()
    }

    /// Starting a fresh dictation abandons a transcript the user chose not to
    /// insert. Retiring that record keeps `mostRecent` from re-adopting it once
    /// the new session finishes.
    private func discardParkedSession() {
        guard let id = activeSessionID,
              var parked = try? store.load(id),
              !parked.state.isTerminal
        else { return }
        do {
            try parked.transition(to: .canceled)
            try store.save(parked)
            KeyboardDictation.discardAudio(of: parked)
            activeSessionID = nil
            sessionTargetDocumentID = nil
            sessionTargetConfirmed = false
        } catch {
            // A session still moving through the pipeline resolves on its own.
        }
    }

    private func startSession() {
        // A second tap while the microphone opens. Checked before anything
        // below, which would hand the same dictation to the app as well.
        guard keyboardDictation.startingRecord == nil else { return }
        // The button is already off in a password field; this is the rule
        // for every other way of getting here.
        guard fieldAllowsDictation else {
            flash(DictationBarModel.noDictationHere)
            return
        }
        guard hasFullAccess else {
            openFullAccessSettings()
            return
        }
        // Checked before anything is created or discarded. Without a model the
        // app can only fail this dictation, and the trip there and back used
        // to end on "Transcription failed" with a button that made it again.
        guard !LocalTranscriptionPreferences.dictationNeedsVoiceModel else {
            showVoiceModelNeeded()
            return
        }
        notice = nil
        discardParkedSession()
        // The next dictation is the moment VocaMac compares too: the fixes to
        // the last one are done by now.
        corrections.finish()
        var record = SessionRecord(
            state: .idle,
            sourceDocumentID: currentDocumentID,
            language: KeyboardPreferences.effectiveTranscriptionLanguage.rawValue,
            // A chat, search or address field may have a style of its own.
            style: KeyboardPreferences.writingStyle(for: DictationFieldKind.resolve(for: textDocumentProxy)).rawValue
        )
        // Dictating into vocaphone's own field means there is nowhere to swipe
        // back to; the app needs to know so it does not cover that field with
        // hand-off instructions.
        let inApp = KeyboardPreferences.containingAppIsVerifiablyForeground()
        if !inApp, KeyboardPreferences.containingAppIsForeground {
            DiagnosticLog.record(.handoffForegroundFlagStale)
        }
        record.startedInContainingApp = inApp
        // A hash of the text around the cursor, so a keyboard that later adopts
        // this session in another app can tell it is somewhere else. The text
        // itself never leaves this process.
        let snapshot = document
        record.targetFingerprint = InsertionTargetFingerprint.make(
            sessionID: record.sessionID,
            before: snapshot.before,
            after: snapshot.after
        )
        // Dictating over a selection replaces it: remembered so the words
        // replace this selection and never one made later.
        record.selectionFingerprint = InsertionTargetFingerprint.selection(
            sessionID: record.sessionID,
            selected: textDocumentProxy.selectedText,
            before: snapshot.before,
            after: snapshot.after
        )
        let availability = try? store.loadQuickDictationAvailability()
        if let engine = keyboardDictation.engine(
            quickDictationReady: availability?.isReady() == true,
            language: record.language
        ) {
            startInKeyboard(record, engine: engine, snapshot: snapshot, availability: availability)
            return
        }
        // On the Apple route, say why the keyboard is not dictating by itself.
        if let reason = keyboardDictation.appleSpeechRefusal(
            quickDictationReady: availability?.isReady() == true, language: record.language
        ), !reason.isEmpty {
            flash(reason)
        }
        launchThroughApp(record, snapshot: snapshot, availability: availability)
    }

    /// Records here and transcribes on the gateway or with Apple's model,
    /// without opening vocaphone. A microphone that does not start falls back
    /// to the app.
    private func startInKeyboard(
        _ record: SessionRecord,
        engine: KeyboardDictation.Engine,
        snapshot: DocumentSnapshot,
        availability: QuickDictationAvailability?
    ) {
        keyboardDictation.start(
            record,
            engine: engine,
            contextTerms: cursorContextTerms(from: snapshot),
            host: view,
            started: { [weak self] started in
                guard let self else { return }
                self.activeSessionID = started.sessionID
                self.sessionTargetDocumentID = started.sourceDocumentID
                self.sessionTargetConfirmed = true
                self.render(started)
                self.finishIfPushToTalkLifted(started)
            },
            fallback: { [weak self] in
                self?.launchThroughApp(record, snapshot: snapshot, availability: availability)
            }
        )
        if let starting = keyboardDictation.startingRecord { render(starting) }
        // After the render, which clears the last state's message.
        if record.selectionFingerprint != nil { flash("Your words will replace the selected text.") }
    }

    private func launchThroughApp(
        _ incoming: SessionRecord,
        snapshot: DocumentSnapshot,
        availability: QuickDictationAvailability?
    ) {
        var record = incoming
        saveCursorContextTerms(for: record.sessionID, from: snapshot)
        record.prefersQuickDictation = availability?.isReady() == true
        do {
            try record.transition(to: .launchingApp)
            try store.save(record)
            activeSessionID = record.sessionID
            sessionTargetDocumentID = record.sourceDocumentID
            sessionTargetConfirmed = true
            render(record)
            if record.prefersQuickDictation == true {
                flash("Starting with Quick Dictation…")
                scheduleContainingAppFallback(for: record)
            } else {
                if availability != nil {
                    DiagnosticLog.record(.quickDictationStale)
                }
                openContainingApp(for: record)
            }
        } catch {
            flash("Could not create a shared session.")
        }
    }

    /// Names and identifiers from the text around the cursor, for the app to
    /// listen for and spell this dictation with (`ContextTerms`). Extracted
    /// here, from the snapshot this tap already read; only the terms are
    /// written to the App Group, beside the session, and the app deletes them
    /// as it reads them. Never in a field that has turned typing intelligence
    /// off — passwords, one-time codes, card numbers, number pads — and never
    /// with "Use nearby text" off.
    private func saveCursorContextTerms(for sessionID: UUID, from snapshot: DocumentSnapshot) {
        let terms = cursorContextTerms(from: snapshot)
        guard !terms.isEmpty else { return }
        try? store.saveCursorContextTerms(terms, for: sessionID)
    }

    /// A keyboard recording spells with these in this process; they are never
    /// written anywhere or sent to the gateway.
    private func cursorContextTerms(from snapshot: DocumentSnapshot) -> [String] {
        guard LocalTranscriptionPreferences.usesNearbyText,
              TypingFieldPolicy.resolve(for: textDocumentProxy).allowsTypingIntelligence
        else { return [] }
        // Until the word list has loaded, every capitalized word would look
        // like a name; treating them all as ordinary keeps only the shapes.
        let hasWordList = typing.hasWordList
        return ContextTerms.extract(before: snapshot.before, after: snapshot.after) { word in
            !hasWordList || self.typing.isListedWord(word)
        }
    }

    /// Says why Dictate cannot start, with the button that fixes it. A failure
    /// that already ended its session gives way to it; a transcript still
    /// waiting does not, and gets the same words as a passing line instead.
    private func showVoiceModelNeeded() {
        if let id = activeSessionID {
            if let record = try? store.load(id), !record.state.isTerminal {
                flash("Download a voice model in vocaphone to dictate.")
                return
            }
            forgetActiveSession()
        }
        notice = .voiceModelNeeded
        render(nil)
    }

    /// Starts following a dictation just typed, to learn the spellings the
    /// user fixes in it (`DictationCorrectionObserver`). Only with "Learn from
    /// my corrections" on, where typing intelligence may run at all — never a
    /// secure, one-time-code, card-number or number-pad field — and once the
    /// word list has loaded, since it tells a respelled name from a reworded
    /// sentence. The baseline is what the insertion was given, so nothing is
    /// read here; a transcript put after the word the cursor sat in is not
    /// followed, as the text around it is not known exactly.
    private func followDictationForCorrections(_ prepared: PreparedInsertion, before: String?, after: String?) {
        corrections.finish()
        guard CorrectionLearningPreferences.enabled,
              prepared.cursorAdvance == 0,
              let before, let after,
              let wordList = typing.loadedWordList,
              TypingFieldPolicy.resolve(for: textDocumentProxy).allowsTypingIntelligence
        else { return }
        corrections.dictationInserted(prepared.text, before: before, after: after, wordList: wordList)
    }

    /// A transcript belongs to the field it was dictated for. The comparison
    /// uses the target this instance captured, never the identifier stored in
    /// the record: identifiers are regenerated across keyboard relaunches, so
    /// a stored one from a previous instance would block every insertion. iOS
    /// may also withhold the identifier, so only a confirmed mismatch between
    /// two known identifiers blocks insertion; an unknown identifier must not
    /// strand a transcript the user is waiting for.
    private func documentMatchesSessionTarget() -> Bool {
        InsertionTarget.allowsInsertion(
            target: sessionTargetDocumentID,
            current: currentDocumentID
        )
    }

    private func insert(_ record: inout SessionRecord, force: Bool = false, automatic: Bool = false) {
        guard !isPerformingInsertion else {
            DiagnosticLog.record(.insertionSkipped, metadata: .reason(.insertionInFlight))
            return
        }
        guard let transcript = record.transcript, !transcript.isEmpty else {
            DiagnosticLog.record(.insertionSkipped, metadata: .reason(.transcriptEmpty))
            return
        }
        guard force || documentMatchesSessionTarget() else {
            // Parked rather than inserted. Which of the two identifiers changed
            // is not knowable from here — iOS reissues them across a keyboard
            // relaunch — so the log records that it happened at all, and the
            // state change that follows records where the transcript went.
            DiagnosticLog.record(.insertionSkipped, metadata: .reason(.targetFieldChanged))
            if record.state == .readyToInsert {
                transition(&record, to: .targetContextChanged)
            }
            return
        }
        // Inserting replaces whatever is selected. Only the selection this
        // dictation was started over may go by itself; another one waits for
        // the user's tap on Insert.
        if automatic {
            let current = InsertionTargetFingerprint.selection(
                sessionID: record.sessionID,
                selected: textDocumentProxy.selectedText,
                before: textDocumentProxy.documentContextBeforeInput,
                after: textDocumentProxy.documentContextAfterInput
            )
            guard InsertionTargetFingerprint.mayReplaceSelection(
                recorded: record.selectionFingerprint,
                current: current
            ) else {
                // Not parked: the field is the right one, only the selection
                // differs, and parking would bounce against the re-arm on every
                // refresh. The bar offers Insert, which is the explicit tap.
                render(record)
                return
            }
        }
        isPerformingInsertion = true
        defer { isPerformingInsertion = false }
        let contextBefore = textDocumentProxy.documentContextBeforeInput
        let contextAfter = textDocumentProxy.documentContextAfterInput
        let selectedBefore = textDocumentProxy.selectedText ?? ""
        // Fitted to the sentence it lands in, from the window iOS already
        // handed the keyboard; nothing more is read. Undo takes back exactly
        // what went in, fitted or not.
        let prepared = TextInsertion.prepare(
            transcript,
            before: contextBefore,
            after: contextAfter,
            hasSelection: !selectedBefore.isEmpty,
            field: InsertionFit.Field(
                keyboardType: textDocumentProxy.keyboardType,
                returnKeyType: textDocumentProxy.returnKeyType
            ),
            fit: insertionFit(for: record, transcript: transcript),
            keepsEdgeBreaks: KeyboardPreferences.spokenPunctuation
        )
        do {
            DiagnosticLog.record(.insertionStarted)
            try record.transition(to: .inserting)
            try store.save(record)
            // Out of the middle of a word first, so "hel|lo" gets the
            // transcript after "hello" rather than through it.
            // Nothing left to write (a dictated "new paragraph" in a one-line
            // field): inserting "" would replace a selection with nothing, so
            // the field is not touched at all.
            let writes = !prepared.text.isEmpty
            if writes, prepared.cursorAdvance > 0 {
                textDocumentProxy.adjustTextPosition(byCharacterOffset: prepared.cursorAdvance)
            }
            if writes {
                insertIntoDocument(prepared.text)
                followDictationForCorrections(prepared, before: contextBefore, after: contextAfter)
            }
            // The transcript replaced the selection. Undo puts it back, and a
            // selection too long to trust the proxy with gets no Undo rather
            // than one that loses text.
            let replaced = prepared.cursorAdvance == 0 ? selectedBefore : ""
            if !writes {
                lastInsertedText = nil
                lastInsertedReplaced = nil
                lastEdit = nil
            } else if replaced.isEmpty || SelectionEditGuard.allows(replaced) {
                lastInsertedText = prepared.text
                lastInsertedFollowing = prepared.following
                lastInsertedDocumentID = currentDocumentID
                lastInsertedReplaced = replaced.isEmpty ? nil : replaced
                lastEdit = .inserted(
                    text: prepared.text,
                    following: prepared.following,
                    documentID: currentDocumentID,
                    replaced: lastInsertedReplaced
                )
            } else {
                lastInsertedText = nil
                lastInsertedReplaced = nil
                lastEdit = nil
            }
            // The session ID makes this append idempotent if the extension is
            // interrupted after insertion. Recording here means an insertion
            // that happened cannot be lost merely because saving the terminal
            // session state is the next operation to be interrupted.
            _ = try? UsageStatsStore.shared.record(
                transcript: transcript,
                seconds: record.recordedSeconds,
                id: record.sessionID
            )
            // A transcript arrives as finished text. It never becomes a
            // composition and is never autocorrected: the model that produced it
            // already had its say.
            typing.resetComposition(origin: .dictated, document: .unknown)
            try record.transition(to: .inserted)
            try store.save(record)
            try record.transition(to: .completed)
            try store.save(record)

            if record.startedInContainingApp == true, record.sourceDocumentID != "in-app-test",
               !record.isFromShortcut
            {
                KeyboardPreferences.hasCompletedKeyboardPractice = true
            }
            DiagnosticLog.record(.insertionCompleted)
            activeSessionID = nil
            sessionTargetDocumentID = nil
            sessionTargetConfirmed = false
            render(record)
        } catch {
            flash("Insertion was interrupted; text will not be inserted twice.")
        }
    }

    /// How a transcript may be fitted to the sentence it lands in: by its own
    /// style and language, never touching the user's snippets, vocabulary or
    /// replacements. Nil for Raw.
    private func insertionFit(for record: SessionRecord, transcript: String) -> InsertionFit.Style? {
        guard let style = WritingStyle(rawValue: record.style) else { return nil }
        let protected = SnippetStore.snippets.map(\.expansion)
            + CustomVocabulary.terms(LocalTranscriptionPreferences.customVocabulary)
            + LocalTranscriptionPreferences.replacements.map(\.written)
        return InsertionFit.Style.dictation(
            style: style,
            // The language the text is written in: a translation's target,
            // not the language that was spoken.
            language: record.transcriptLanguage ?? record.language,
            text: transcript,
            protected: protected,
            isDictionaryWord: { [gateWordList] in gateWordList.contains($0) }
        )
    }

    private func openContainingApp(for incoming: SessionRecord) {
        appLaunchFallbackTask?.cancel()
        appLaunchFallbackTask = nil
        var record = incoming
        // A healthy standby path starts in the host app. Once this fallback runs,
        // persist the real route before opening vocaphone so the keyboard never
        // continues to promise a no-switch start after it has begun foregrounding
        // the containing app.
        if record.prefersQuickDictation == true {
            record.prefersQuickDictation = false
            _ = try? store.save(record)
            render(record)
        }
        let sessionID = record.sessionID
        guard let url = URL(
            string: "\(AppConfiguration.urlScheme)://dictate?session=\(sessionID.uuidString)"
        ) else { return }
        openURLFromKeyboard(url) { [weak self] opened in
            DispatchQueue.main.async {
                guard let self, self.isKeyboardVisible else { return }
                guard !opened, self.activeSessionID == sessionID,
                      let current = try? self.store.load(sessionID),
                      current.state == .launchingApp || current.state == .awaitingReturn
                else { return }
                if var waiting = try? self.store.load(sessionID),
                   waiting.state == .launchingApp
                {
                    self.transition(&waiting, to: .awaitingReturn)
                }
                self.dictationSurfaceState.showRecoveryMessage(
                    "Open vocaphone manually; the recording request is waiting."
                )
            }
        }
    }

    /// Quick Dictation records without leaving the host app, so opening
    /// vocaphone is the failure path, not the plan. It fires only once the
    /// request looks genuinely unanswered: unclaimed after the short window, or
    /// claimed but still not recording by the deadline. Warming the microphone
    /// graph regularly outruns the short window on its own — a first on-device
    /// model load, or another app still letting go of the input — and switching
    /// apps there aborted dictations that were about to start.
    private func scheduleContainingAppFallback(for record: SessionRecord) {
        appLaunchFallbackTask?.cancel()
        appLaunchFallbackTask = Task { [weak self] in
            let milliseconds = Int(
                AppConfiguration.quickDictationLaunchFallbackSeconds * 1_000
            )
            let deadline = Date().addingTimeInterval(
                AppConfiguration.quickDictationClaimedLaunchDeadlineSeconds
            )
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(milliseconds))
                guard !Task.isCancelled,
                      let self,
                      let current = try? self.store.load(record.sessionID),
                      [.launchingApp, .awaitingReturn].contains(current.state)
                else { return }
                guard current.claimedAt == nil || Date() >= deadline else { continue }
                self.openContainingApp(for: current)
                return
            }
        }
    }

    /// Opens vocaphone, which immediately opens iOS Settings. The keyboard
    /// cannot deep-link to Allow Full Access; Settings › vocaphone › Keyboards
    /// is the pane that has the switch.
    private func openFullAccessSettings() {
        openURLFromKeyboard(AppConfiguration.fullAccessDeepLink) { [weak self] opened in
            DispatchQueue.main.async {
                guard let self, !opened else { return }
                self.flash("Full Access is needed. \(DictationBarModel.fullAccessPath)")
            }
        }
    }

    private func openURLFromKeyboard(
        _ url: URL,
        completion: @escaping @Sendable (Bool) -> Void
    ) {
        // Custom keyboards don't support opening their containing app through
        // NSExtensionContext on current iOS releases. The responder chain still
        // carries the user-initiated URL request to the owning app or scene.
        //
        // It answers asynchronously, and on some hosts never answers at all.
        // Reporting success the moment a responder accepted the request is why
        // a Locked button that opened nothing also said nothing: the caller's
        // fallback message was suppressed by a launcher that always claimed to
        // have worked. Silence is treated as failure instead.
        let reply = SingleShotReply(completion)
        if VocaPhoneOpenURLFromResponderChain(self, url, { reply.fire($0) }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { reply.fire(false) }
            return
        }
        guard let extensionContext else {
            reply.fire(false)
            return
        }
        extensionContext.open(url) { reply.fire($0) }
    }

    private func transition(_ record: inout SessionRecord, to state: SessionState) {
        do {
            try record.transition(to: state)
            try store.save(record)
            render(record)
        } catch {
            flash("The session changed. Please try again.")
        }
    }

    private func installDarwinObservers() {
        guard darwinObservations.isEmpty else { return }
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.sessionChanged) { [weak self] in
                Task { @MainActor [weak self] in self?.refresh() }
            }
        )
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.quickDictationChanged) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.dictationSurfaceState.refreshPreferences()
                    self.refresh()
                }
            }
        )
        // Only an extension that is actually on screen receives this, so the
        // reply is proof of exactly what Enable keyboard is waiting to see.
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.keyboardStatusRequested) { [weak self] in
                Task { @MainActor [weak self] in self?.publishKeyboardStatus(force: true) }
            }
        )
    }

    /// The keyboard is the only writer that opens a session, so an idle keyboard
    /// has nothing to wait for. Polling runs only while a session is in flight,
    /// which keeps ordinary typing free of a four-times-a-second directory scan
    /// inside a memory-constrained extension.
    private func updatePolling(for record: SessionRecord?) {
        let needsUpdates = isKeyboardVisible && (record.map { !$0.state.isTerminal } ?? false)
        guard needsUpdates else {
            pollingTimer?.invalidate()
            pollingTimer = nil
            pollingInterval = nil
            return
        }
        guard let desiredInterval = SessionPollingPolicy.interval(for: record?.state) else {
            pollingTimer?.invalidate()
            pollingTimer = nil
            pollingInterval = nil
            return
        }
        if pollingInterval != desiredInterval {
            pollingTimer?.invalidate()
            pollingTimer = nil
        }
        guard pollingTimer == nil else { return }
        let timer = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Common mode keeps session updates flowing while a touch is being
        // tracked on the key grid.
        RunLoop.main.add(timer, forMode: .common)
        pollingTimer = timer
        pollingInterval = desiredInterval
    }

    private func refresh() {
        // Removing observers cannot recall callbacks already queued on the main
        // actor. They must not insert text or restart polling after dismissal.
        guard isKeyboardVisible else { return }
        // Not in the store yet, and nothing there is what the user is waiting
        // for.
        if let starting = keyboardDictation.startingRecord {
            render(starting)
            return
        }
        if let id = activeSessionID, let loaded = try? store.load(id) {
            if ![.launchingApp, .awaitingReturn].contains(loaded.state) {
                appLaunchFallbackTask?.cancel()
                appLaunchFallbackTask = nil
            }
            let record = recoverAbandonedAppSession(
                recoverOrphanedKeyboardRecording(recoverInterruptedInsertion(loaded))
            )
            keyboardDictation.observe(record)
            guard !expireIfStale(record) else { return }
            guard !reportEndedSession(record) else { return }
            latchSessionTarget()
            handle(record)
            return
        }
        guard let mostRecent = try? AbandonedSession.sessionToAdopt(in: store) else {
            render(nil)
            return
        }
        guard !mostRecent.state.isTerminal,
              mostRecent.sourceDocumentID != SessionOrigin.microphoneTest
        else {
            // A session this instance never saw can still have ended in a way
            // the user has to hear about — a fresh extension is exactly what
            // comes up after vocaphone failed to start the microphone.
            if !reportEndedSession(mostRecent), !adoptUnseenFailure(mostRecent) {
                render(nil)
            }
            return
        }
        // Before expiry: an insertion interrupted a minute ago is still a
        // transcript the user wants offered, and `inserting` has the shortest
        // window of all.
        let recent = recoverAbandonedAppSession(
            recoverOrphanedKeyboardRecording(recoverInterruptedInsertion(mostRecent))
        )
        // Adoption is how a session survives the keyboard being torn down for
        // the hand-off, so it must not also resurrect one nobody is waiting for.
        guard !expireIfStale(recent) else { return }
        // Taken over just now with no recording to retry: over, not adopted.
        guard !recent.state.isTerminal else {
            if !reportEndedSession(recent) { render(nil) }
            return
        }
        activeSessionID = recent.sessionID
        // A recreated instance cannot compare its identifiers with ones the
        // previous instance stored, so the field the user has returned to
        // becomes the session's insertion target — once its fingerprint says
        // it is the same field. See ``confirmSessionTarget(for:)``.
        sessionTargetDocumentID = currentDocumentID
        sessionTargetConfirmed = false
        handle(recent)
    }

    /// A keyboard recording no live keyboard is working on: iOS ended the
    /// extension mid-recording or mid-upload. The audio written so far is in
    /// the App Group, so the session becomes a Retry instead of waiting for an
    /// expiry that would throw it away.
    private func recoverOrphanedKeyboardRecording(_ record: SessionRecord) -> SessionRecord {
        guard record.capturedInKeyboard == true,
              [.recording, .finalizing, .uploading, .transcribing].contains(record.state),
              !keyboardDictation.owns(record.sessionID),
              // A keyboard in another app may still be sending it.
              !KeyboardDictation.isAlive(record.sessionID)
        else { return record }
        KeyboardDictation.forgetHeartbeat(record.sessionID)
        var recovered = record
        do {
            if recovered.state == .recording { try recovered.transition(to: .finalizing) }
            let next = KeyboardDictation.failureState(.uploadFailedRecoverable, from: recovered.state)
            recovered.error = SessionFailure(
                code: "keyboard_capture_interrupted",
                message: "This dictation was interrupted. Retry to send what was recorded.",
                recoverable: true
            )
            try recovered.transition(to: next)
            // Only over the copy this decision was made from. An owner that
            // resumed in the meantime and saved its transcript wins: a blind
            // write here turned a finished `readyToInsert` into a failure, and
            // the owner, having saved, then deleted the recording behind it.
            return try store.save(recovered, expectingRevision: record.revision)
        } catch SharedStoreError.revisionConflict {
            return (try? store.load(record.sessionID)) ?? record
        } catch {
            return record
        }
    }

    /// The same for a session vocaphone was working on when iOS ended it. See
    /// ``AbandonedSession``.
    private func recoverAbandonedAppSession(_ record: SessionRecord) -> SessionRecord {
        let heartbeat = AbandonedSession.isAppWork(record) ? store.lastHeartbeat(for: record.sessionID) : nil
        appSessionVerdict = appSessionWatch.verdict(for: record, heartbeat: heartbeat)
        guard appSessionVerdict == .abandoned else { return record }
        return AbandonedSession.recover(record, in: store)
    }

    /// An `inserting` record this keyboard is not inserting belongs to an
    /// extension that ended mid-insertion. It goes back to waiting for a tap,
    /// flagged so nothing inserts it automatically. See ``InterruptedInsertion``.
    private func recoverInterruptedInsertion(_ record: SessionRecord) -> SessionRecord {
        InterruptedInsertion.recoverIfInterrupted(
            record,
            in: store,
            insertingHere: isPerformingInsertion
        ) ?? record
    }

    /// Whether the field the cursor is in is the one the session was dictated
    /// for, as far as this appearance can tell.
    ///
    /// A session this appearance started, or one already confirmed, is answered
    /// by the document identifier as before. Anything else — a session adopted
    /// after an app switch or a relaunch — is compared by fingerprint, and only
    /// while there is a transcript to place: reading the document is a hop into
    /// the host, and recording does not need the answer.
    private func confirmSessionTarget(for record: SessionRecord) -> InsertionTargetFingerprint.Match {
        guard !sessionTargetConfirmed else { return .same }
        let snapshot = document
        let match = InsertionTargetFingerprint.compare(
            recorded: record.targetFingerprint,
            current: InsertionTargetFingerprint.make(
                sessionID: record.sessionID,
                before: snapshot.before,
                after: snapshot.after
            )
        )
        if match == .same {
            sessionTargetConfirmed = true
            sessionTargetDocumentID = currentDocumentID
        }
        return match
    }

    /// Retires a session that is waiting for something no longer coming, and
    /// hands the bar back to the user. Reports whether it did, so callers stop
    /// rendering a record they have just made terminal.
    private func expireIfStale(_ record: SessionRecord) -> Bool {
        // vocaphone is working on it, or it is seconds from becoming a Retry.
        guard appSessionVerdict.leavesExpiryInCharge,
              let expired = SessionExpiryPolicy.expireIfStale(record, in: store)
        else { return false }
        KeyboardDictation.discardAudio(of: expired)
        if activeSessionID == record.sessionID {
            forgetActiveSession()
        }
        appLaunchFallbackTask?.cancel()
        appLaunchFallbackTask = nil
        // Expiry was silent: a hand-off vocaphone never answered went back to
        // an idle keyboard as if Dictate had never been tapped. Said once, and
        // only when the wait was recent enough to be the one the user is in.
        if let ended = DictationNotice.forExpiry(of: record),
           KeyboardPreferences.acknowledgedEndedSessionID != expired.sessionID
        {
            KeyboardPreferences.acknowledgedEndedSessionID = expired.sessionID
            notice = ended
        }
        render(nil)
        return true
    }

    /// Tells the user, once, about a session that ended without them asking:
    /// the app could not start the microphone, or another process retired it.
    /// Reports whether it did, so the caller stops rendering that record.
    private func reportEndedSession(_ record: SessionRecord) -> Bool {
        guard record.sessionID != KeyboardPreferences.acknowledgedEndedSessionID,
              let ended = DictationNotice.forEndedSession(record)
        else { return false }
        KeyboardPreferences.acknowledgedEndedSessionID = record.sessionID
        if activeSessionID == record.sessionID { forgetActiveSession() }
        notice = ended
        render(nil)
        return true
    }

    /// A failure that ended its session — no speech, no voice model, no
    /// microphone access — while a different keyboard instance was the one
    /// watching, or none was. It is shown once, as the session it is, so its
    /// own words and its own button come with it.
    private func adoptUnseenFailure(_ record: SessionRecord) -> Bool {
        guard record.sessionID != KeyboardPreferences.acknowledgedEndedSessionID,
              DictationNotice.showsEndedFailure(record)
        else { return false }
        KeyboardPreferences.acknowledgedEndedSessionID = record.sessionID
        activeSessionID = record.sessionID
        sessionTargetDocumentID = currentDocumentID
        sessionTargetConfirmed = false
        render(record)
        return true
    }

    /// iOS can withhold the document identifier while the keyboard is loading,
    /// and a session adopted in that window kept a nil target for its whole
    /// life — which silently disabled the wrong-field guard rather than
    /// tightening it. Latch the first identifier that becomes known instead,
    /// and never a later one, so the target still names one field.
    private func latchSessionTarget() {
        guard sessionTargetDocumentID == nil, let current = currentDocumentID else { return }
        sessionTargetDocumentID = current
    }

    private func handle(_ incoming: SessionRecord) {
        finishIfPushToTalkLifted(incoming)
        var record = incoming
        guard [.readyToInsert, .targetContextChanged].contains(record.state) else {
            render(record)
            return
        }
        let action = PendingTranscriptPolicy.action(
            for: record.state,
            target: confirmSessionTarget(for: record),
            sameDocument: documentMatchesSessionTarget(),
            interrupted: record.insertionInterrupted == true,
            autoInsert: PendingTranscriptPolicy.autoInserts(
                record,
                preference: KeyboardPreferences.autoInsertTranscripts
            )
        )
        switch action {
        case .rearm:
            // Returning to the field the transcript was dictated for re-arms an
            // insertion that was parked when the cursor moved elsewhere.
            transition(&record, to: .readyToInsert)
            if record.state == .readyToInsert { handle(record) }
        case .park:
            // Which of the two changed — the app or the field — is not knowable
            // from here, so the log records that it happened at all.
            DiagnosticLog.record(.insertionSkipped, metadata: .reason(.targetFieldChanged))
            transition(&record, to: .targetContextChanged)
        case .insert:
            insert(&record, automatic: true)
        case .offer:
            render(record)
        }
    }

    /// A strip update, and only a strip update.
    ///
    /// This runs on every keystroke, and it used to go through the full
    /// ``render(_:)`` — rebuilding the entire dictation bar model from the
    /// session record, the preference state and the transcript, re-deriving the
    /// bar's layout and height, and re-running the preference controls — to
    /// change three words in a row of chips. The bar's own `apply` bails on an
    /// unchanged model, but everything upstream of that comparison had already
    /// been paid for.
    ///
    /// The fast path is only taken when the bar is genuinely showing the strip.
    /// A recording or a waiting transcript owns the bar, and its candidates are
    /// empty by construction — those go through the full render, where they
    /// belong.
    private func renderStrip(_ strip: TypingStrip) {
        measured("renderStrip") { renderStripBody(strip) }
    }

    private func renderStripBody(_ strip: TypingStrip) {
        // An empty strip means the bar goes back to its controls, which is a
        // change of body rather than a change of chips — that belongs to the
        // full render, which owns the crossfade between the two.
        guard barLayout == .strip, lastRecord == nil || lastRecord?.state == .idle else {
            render(lastRecord)
            return
        }
        let candidates = stripCandidates(strip)
        guard !candidates.isEmpty else {
            render(lastRecord)
            return
        }
        // Whichever of the two is on screen gets the chips; the other is not
        // laid out for a row nobody is looking at.
        if dictationSurfaceHosting?.view.isHidden == false {
            dictationSurfaceState.candidates = candidates
#if DEBUG
            FrameMonitor.noteStateChange("surface.candidates")
#endif
            return
        }
        // The bar may still be showing its controls, in which case arriving at
        // the strip is a change of body and the full render owns the crossfade.
        if !dictationBar.updateCandidates(candidates) { render(lastRecord) }
    }

    private func render(_ record: SessionRecord?) {
        lastRecord = record
        updatePolling(for: record)
        let state = record?.state ?? .idle
        // A dictation that just went in says so in the strip, with its Undo,
        // where it used to stand a card over the keys. Shown by `enter` below,
        // after the state change that would otherwise clear it.
        let justInserted = state == .completed && renderedSessionState != .completed
            && lastInsertedText != nil
        renderedSessionState = state
        if dictationSurfaceState.needsFullAccess != !hasFullAccess {
            dictationSurfaceState.needsFullAccess = !hasFullAccess
        }
        // Recording *and* the wait that follows it. The check does not hand the
        // session to another layout: it stays where it was tapped, the line
        // under the bars becomes "Transcribing", and the check itself turns
        // into the spinner. Cancel keeps working throughout.
        let sessionOwnsKeyboard = Self.surfaceOwnsKeyboard(state, hasFullAccess: hasFullAccess)
        // Nobody can see the suggestions while a dictation has the keyboard,
        // and this runs several times a second while it does. The render that
        // hands the keys back works them out afresh.
        let candidates = sessionOwnsKeyboard ? [] : stripCandidates(typing.strip)
        let model = DictationBarModel.make(
            DictationContext(
                state: state,
                hasFullAccess: hasFullAccess,
                transcript: record?.transcript,
                errorMessage: record?.error?.message,
                errorCode: record?.error?.code,
                autoInsertsTranscripts: KeyboardPreferences.autoInsertTranscripts,
                canRetry: record?.canRetry == true,
                // Undo is offered only while the transcript is still the tail of
                // the document, and only once the session it came from is over.
                canUndo: lastInsertedText != nil,
                candidates: candidates,
                prefersQuickDictation: record?.prefersQuickDictation == true,
                startsInKeyboard: record?.state == .launchingApp && record?.capturedInKeyboard == true,
                processingLocation: record?.processingLocation,
                insertionWasInterrupted: record?.insertionInterrupted == true
                    && [.readyToInsert, .targetContextChanged].contains(record?.state),
                notice: notice,
                allowsDictation: fieldAllowsDictation
            )
        )
        // A failure this instance is showing counts as told: another instance
        // coming up for the next field must not adopt it and say it again.
        if let record, DictationNotice.showsEndedFailure(record, now: record.updatedAt),
           KeyboardPreferences.acknowledgedEndedSessionID != record.sessionID
        {
            KeyboardPreferences.acknowledgedEndedSessionID = record.sessionID
        }

        // An idle keyboard needs no meter and no subtitle, and the height they
        // would occupy is better spent on the keys — the idle bar is a one-row
        // typing strip, shorter than the collapsed status bar it replaces.
        updateElapsedTime(for: state)
        if state == .recording, let sessionID = record?.sessionID {
            pushMeter(for: sessionID)
        } else {
            drawnMeterSequence = 0
            dictationSurfaceState.holdMeterLevels()
        }

        dictationSurfaceState.sessionID = record?.sessionID
        if justInserted {
            dictationSurfaceState.enter(
                state,
                endingWith: "Text inserted",
                action: .init(title: "Undo") { [weak self] in self?.perform(.undo) }
            )
        } else {
            dictationSurfaceState.state = state
        }
        dictationSurfaceState.liveTranscript = state == .recording && KeyboardPreferences.liveWords
            ? record.flatMap { store.liveTranscript(for: $0.sessionID) }
            : nil
        dictationSurfaceState.isDark = prefersDarkAppearance
        dictationSurfaceState.typing.isDark = prefersDarkAppearance
        dictationSurfaceState.showsGlobeKey = needsInputModeSwitchKey
        // Assigned only when they actually differ. This runs on every poll —
        // several times a second — and each assignment publishes a change to
        // the whole surface whether or not anything moved. It is also the one
        // place that can put a stale value back over a fresh choice.
        let language = KeyboardPreferences.effectiveTranscriptionLanguage
        if dictationSurfaceState.language != language {
            dictationSurfaceState.language = language
        }
        // The style the next dictation here will use, which a chat, search or
        // address field may set for itself.
        let styleKind = KeyboardPreferences.overridingKind(DictationFieldKind.resolve(for: textDocumentProxy))
        if dictationSurfaceState.styleKind != styleKind {
            dictationSurfaceState.styleKind = styleKind
        }
        dictationBar.fieldKind = styleKind
        let style = KeyboardPreferences.writingStyle(for: styleKind)
        if dictationSurfaceState.style != style {
            dictationSurfaceState.style = style
        }
        // The same candidates the strip was drawing. Typing intelligence is not
        // a feature of the old bar; it is a feature of the keyboard, and the
        // surface replaced the bar, not the engine behind it.
        if !sessionOwnsKeyboard { dictationSurfaceState.candidates = candidates }
        // The state's own copy and its own action, taken from the model the old
        // bar was already built from. Two wordings for one failure is how a
        // product ends up telling a person two different things about it.
        dictationSurfaceState.centerMessage = model.surfaceMessage(for: state)
        dictationSurfaceState.primarySymbol = model.primary.symbol
        dictationSurfaceState.primaryLabel = model.primary.title
        dictationSurfaceState.primaryIsEnabled = model.primary.isEnabled
        let primaryAction = model.primary.action
        dictationSurfaceState.onPrimary = { [weak self] in self?.perform(primaryAction) }

        let surfaceFillsKeyboard = sessionOwnsKeyboard || panelOwnsKeyboard
        // The surface, or a status card over the first row, needs the room.
        if surfaceFillsKeyboard || model.layout != .strip || model.isExpanded { closeEmojiPage() }
        if surfaceFillsKeyboard {
            keyGrid.endActiveInteractions()
            keyGrid.isHidden = true
            dictationBar.isHidden = true
            dictationSurfaceHosting?.view.isHidden = false
        } else {
            keyGrid.isHidden = false
            // One surface owns the keyboard, typing included, so there is no
            // seam between a strip and a session.
            //
            // Typing was moved back to the old UIKit bar for one build, to find
            // out whether hosting SwiftUI on the keystroke path was what made
            // the keyboard feel slow. It was not: with the surface off that path
            // entirely — zero commits recorded — frames still dropped 48 to
            // 195 ms. That answered the question, and the answer let the surface
            // come back.
            if model.layout == .strip {
                dictationSurfaceHosting?.view.isHidden = false
                dictationBar.isHidden = true
            } else {
                dictationSurfaceHosting?.view.isHidden = true
                dictationBar.isHidden = false
            }
        }

        // Ownership is part of the geometry: the bar is the whole keyboard
        // while the surface holds it and a strip afterwards. Two states can
        // share a bar model and differ in ownership — `.inserting` and
        // `.completed` do — and without this the constraints keep the sizes of
        // the state before, which is a stack taller than the keyboard.
        if model.isExpanded != isBarExpanded
            || model.layout != barLayout
            || surfaceFillsKeyboard != surfaceOwnedKeyboard
        {
            // A panel opening or closing over the keys is not a resize. A
            // spring on the container revealed the panel a strip at a time as
            // the frame grew — title, then number, then caption — so the room
            // changes hands in one frame and the surface fades its own content.
            // The panel itself has to be what changed: a dictation leaving
            // `.inserting` for `.completed` hands the keys back with the same
            // bar model and would otherwise pass for a panel closing.
            let panelOnly = panelOwnsKeyboard != renderedPanelOwnsKeyboard
                && !sessionOwnsKeyboard
                && surfaceFillsKeyboard != surfaceOwnedKeyboard
                && model.isExpanded == isBarExpanded
                && model.layout == barLayout
            isBarExpanded = model.isExpanded
            barLayout = model.layout
            surfaceOwnedKeyboard = surfaceFillsKeyboard
            applyLayoutMetrics(animated: hasRendered, panelToggled: panelOnly)
            // The keys come back the same way: faded in, not cut in.
            if panelOnly, !surfaceFillsKeyboard, hasRendered, !keyGrid.isHidden,
               !UIAccessibility.isReduceMotionEnabled
            {
                keyGrid.alpha = 0
                UIView.animate(
                    withDuration: 0.18,
                    delay: 0,
                    options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.keyGrid.alpha = 1
                }
            }
        }
        renderedPanelOwnsKeyboard = panelOwnsKeyboard
        dictationBar.apply(model, animated: hasRendered)
        announceStateChange(to: state, saying: model.announcement)
        hasRendered = true
    }

    /// Hands the bar the levels it has not drawn yet.
    ///
    /// This runs on the session refresh, which is a poll with a notification in
    /// front of it — it can fire twice on the same file or miss a write. The
    /// sequence number is what makes that harmless: it says how much audio the
    /// app has measured in total, so the tail past what was already drawn is
    /// exactly the new audio, counted once.
    private func pushMeter(for sessionID: UUID) {
        guard let sample = store.meterSample(for: sessionID) else { return }
        // A recording that has just begun starts from an empty meter. The bars
        // hold their shape when one *ends* — which is the point of `hold()` —
        // and without this the next session opened on the last one's waveform,
        // drawing somebody else's voice for the first three quarters of a
        // second.
        if sessionID != meteredSessionID {
            meteredSessionID = sessionID
            drawnMeterSequence = 0
            dictationSurfaceState.clearMeterLevels()
            dictationBar.push(meterLevels: [])
        }
        // A file written by an older build, or read while it was being
        // replaced, comes back with a sequence of zero. Treated as "nothing
        // new" that stops the meter for the rest of the session, so a count
        // that went backwards restarts the reckoning instead.
        if sample.sequence < drawnMeterSequence { drawnMeterSequence = 0 }
        let unseen = sample.sequence - drawnMeterSequence
        guard unseen > 0 else { return }
        drawnMeterSequence = sample.sequence
        let fresh = Array(sample.levels.suffix(unseen))
        dictationBar.push(meterLevels: fresh)
        // Appended, not assigned. One write carries the three to five levels of
        // a single tick, and the meter draws fifteen bars: replacing the list
        // left two thirds of them with nothing to show and turned a moving
        // waveform back into five twitching bars.
        dictationSurfaceState.appendMeterLevels(fresh)
    }

    private func updateElapsedTime(for state: SessionState) {
        guard state == .recording else {
            recordingStartedAt = nil
            dictationBar.setElapsed(nil)
            dictationSurfaceState.recordingStartedAt = nil
            return
        }
        let start = recordingStartedAt ?? Date()
        recordingStartedAt = start
        dictationBar.setElapsed(Date().timeIntervalSince(start))
        // The surface owns the keyboard while recording and hides the bar, so
        // it carries the time too.
        dictationSurfaceState.recordingStartedAt = start
    }

    /// The keyboard is often not the view the user is looking at while a
    /// transcript is being produced, so the milestones announce themselves.
    ///
    /// Only genuine transitions, and only the ones the model marked worth
    /// interrupting for. Polling re-renders the same state up to four times a
    /// second, and announcing the timer or the meter alongside it would make
    /// VoiceOver unusable during a dictation.
    private func announceStateChange(to state: SessionState, saying announcement: String?) {
        guard state != lastRenderedState else { return }
        lastRenderedState = state
        guard announcesStateChanges, hasFullAccess else { return }
        if let announcement {
            UIAccessibility.post(notification: .announcement, argument: announcement)
        }
        switch state {
        case .recording:
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .readyToInsert:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .permissionDenied, .serverUnavailable, .uploadFailedRecoverable,
             .transcriptionFailedRecoverable, .transcriptionFailedPermanent:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        default:
            break
        }
    }

    private func configureDictationSurface() {
        dictationSurfaceState.settleHeldKeys = { [weak self] in self?.keyGrid.rollOverHeldKeys() }
        dictationSurfaceState.onStart = { [weak self] in self?.perform(.start) }
        dictationSurfaceState.onFinish = { [weak self] in self?.perform(.finish) }
        dictationSurfaceState.onCancel = { [weak self] in self?.perform(.cancel) }
        dictationSurfaceState.onGlobe = { [weak self] in self?.advanceToNextInputMode() }
        dictationSurfaceState.onOpenSettings = { [weak self] in
            self?.openContainingAppAction("settings")
        }
        dictationSurfaceState.onFavouriteLanguage = { [weak self] in
            self?.switchFavouriteLanguage()
        }
        dictationSurfaceState.onPanelVisibilityChanged = { [weak self] presented in
            guard let self else { return }
            // The keys are coming back. A "Whole message" walk still moving
            // the cursor puts it back first, so the next key lands where the
            // user left it rather than wherever the walk had got to.
            if !presented {
                stopReadingWholeMessage(restoringCursor: true)
                // A button check still waiting is for a panel no longer open.
                writingCheck.cancelButtonCheck()
            }
            panelOwnsKeyboard = presented
            if presented { refreshEditAvailability() }
            render(lastRecord)
        }
        dictationSurfaceState.onVocaPhoneRunningChanged = { [weak self] running in
            if running {
                KeyboardPreferences.quickDictationPausedUntilRelaunch = false
                self?.openContainingAppAction("ready")
            } else {
                // Off is the app switcher's swipe, not the Live Activity's
                // pause: no preference is written. The marker goes first so
                // this keyboard stops routing to a window that is ending even
                // if VocaPhone has already died and nothing is listening.
                try? self?.store.clearQuickDictationAvailability()
                VocaPhoneDarwinCenter.post(.closeVocaPhoneRequested)
            }
        }
        dictationSurfaceState.onCandidate = { [weak self] candidate in
            guard let self, !isPerformingInsertion else { return }
            documentEvent { self.apply(candidate) }
        }
        dictationSurfaceState.typing.onBlock = { [weak self] candidate in
            guard let self, !isPerformingInsertion else { return }
            documentEvent { self.block(candidate) }
        }
        dictationSurfaceState.onHoldBegan = { [weak self] in self?.beginPushToTalk() ?? false }
        dictationSurfaceState.onHoldEnded = { [weak self] in self?.endPushToTalk() }
        dictationSurfaceState.onSlideMenu = { [weak self] in
            guard let self, self.activeSessionID == nil else { return }
            KeyboardHaptics.shared.action()
            self.dictationSurfaceState.present(.style)
        }
        dictationSurfaceState.onPasteUnavailable = { [weak self] in
            guard let self else { return }
            dictationSurfaceState.present(nil)
            render(lastRecord)
            flash("Hold the text field to paste. No clipboard here yet.")
        }
        dictationSurfaceState.onPaste = { [weak self] text in
            guard let self, !isPerformingInsertion else { return }
            documentEvent { self.paste(text) }
        }
        dictationSurfaceState.onEditAction = { [weak self] action in
            guard let self, !isPerformingInsertion else { return }
            documentEvent { self.performEdit(action) }
        }
        configureClipboardPanel()
        dictationSurfaceState.onLanguageChanged = { [weak self] lang in
            KeyboardPreferences.transcriptionLanguage = lang
            self?.refresh()
        }
        dictationSurfaceState.onStyleChanged = { [weak self] _ in
            // The surface has already stored it. Writing the same value again
            // here only created a second writer for one setting, and a second
            // writer is a second chance to write the wrong thing.
            self?.refresh()
        }

        // Seeded before the first frame. A fresh extension instance — which is
        // what a keyboard switch produces — otherwise draws one frame from the
        // defaults: the style icon reverts to Raw and the icons are black on a
        // dark keyboard, and only the first refresh puts them right.
        dictationSurfaceState.refreshPreferences()
        dictationSurfaceState.isDark = prefersDarkAppearance
        dictationSurfaceState.typing.isDark = prefersDarkAppearance
        let host = UIHostingController(rootView: DictationSurfaceRoot(state: dictationSurfaceState))
        dictationSurfaceHosting = host
        addChild(host)
        let hostView = host.view!
        hostView.backgroundColor = .clear
        // Push to talk ends when the finger lifts, and the button that saw it
        // go down is replaced as the session starts. The hosting view stays,
        // so it watches for the lift; it never claims a touch itself.
        let lift = TouchLiftObserver()
        lift.onAllLifted = { [weak self] in
            guard let self else { return }
            self.endPushToTalk()
            DispatchQueue.main.async { self.dictationSurfaceState.endPressTracking() }
        }
        hostView.addGestureRecognizer(lift)
        hostView.translatesAutoresizingMaskIntoConstraints = false
        topBarContainer.addSubview(hostView)
        NSLayoutConstraint.activate([
            hostView.leadingAnchor.constraint(equalTo: topBarContainer.leadingAnchor),
            hostView.trailingAnchor.constraint(equalTo: topBarContainer.trailingAnchor),
            hostView.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            hostView.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
        ])
        host.didMove(toParent: self)
        // Laid out now, not at the first appearance.
        //
        // The surface draws the right style in its very first frame — measured
        // — but that frame arrives about a tenth of a second after the keyboard
        // is asked for, and until it does the screen shows the system's own
        // picture of this keyboard from last time. Forcing the layout pass here
        // moves SwiftUI's first render off the appearance path, which is the
        // only part of that delay this code owns.
        hostView.setNeedsLayout()
        hostView.layoutIfNeeded()
    }

    /// The language switch beside the microphone: the next favourite language
    /// and its model, written to the App Group for the app to read when it
    /// next records. No model runs here. A favourite whose model is not on
    /// this iPhone opens Voice model, where that download is offered, rather
    /// than switching to a model the app cannot load.
    private func switchFavouriteLanguage() {
        guard activeSessionID == nil else { return }
        // Without Full Access the App Group is read-only to the keyboard, so
        // the switch would look like it worked and change nothing.
        guard hasFullAccess else {
            flash("Allow Full Access to switch languages from the keyboard.")
            return
        }
        guard let step = FavouriteLanguages.next(
            FavouriteLanguages.stored,
            language: KeyboardPreferences.effectiveTranscriptionLanguage.rawValue,
            modelID: LocalTranscriptionPreferences.modelIdentifier,
            downloaded: FavouriteLanguages.downloadedModelIDs
        ) else { return }
        KeyboardHaptics.shared.action()
        switch step {
        case let .use(favourite):
            FavouriteLanguages.use(favourite)
            if let language = TranscriptionLanguage(rawValue: favourite.language) {
                KeyboardPreferences.noteTranscriptionLanguageUse(language)
            }
            dictationSurfaceState.refreshPreferences()
            refresh()
        case .download:
            openContainingAppAction("voice-model")
        }
    }

    /// Opens a user-requested destination in the containing app. These actions
    /// carry no transcript or token; they only foreground VocaPhone so it can
    /// arm its own microphone session or show its own Settings screen.
    private func openContainingAppAction(_ action: String, failed: (@MainActor @Sendable () -> Void)? = nil) {
        guard let url = URL(string: "\(AppConfiguration.urlScheme)://\(action)") else { return }
        openURLFromKeyboard(url) { [weak self] opened in
            DispatchQueue.main.async {
                guard let self, !opened else { return }
                failed?()
                self.flash("Open vocaphone to continue.")
            }
        }
    }

    /// A passing message, on whichever of the two surfaces is on screen.
    ///
    /// Every message used to go to the old bar, and the old bar is hidden
    /// whenever the surface is up — which is idle, recording and processing,
    /// most of a session. "The last insertion was removed", "Starting with
    /// Quick Dictation…" and the Full Access fallback were all being written to
    /// a view nobody could see.
    ///
    /// `undo`, when given, is offered with it: an Undo button beside the
    /// notice on the surface, and the message itself on the older bar.
    private func flash(_ message: String, undo: (() -> Void)? = nil) {
        if dictationBar.isHidden {
            dictationSurfaceState.showNotice(
                message,
                action: undo.map { DictationSurfaceState.NoticeAction(title: "Undo", perform: $0) }
            )
        } else {
            dictationBar.flash(undo == nil ? message : "\(message). Tap to undo.", onTap: undo)
        }
        guard isKeyboardVisible else { return }
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private func configureUI() {
        configureDictationSurface()
        dictationBar.delegate = self
        keyGrid.delegate = self
        // A card over the first row is sized to it, and 123 under a number row
        // stretches that row.
        keyGrid.onRowCountChanged = { [weak self] in self?.applyCardOverhang() }
        keyGrid.onRestoreFullWidth = { [weak self] in
            KeyboardHaptics.shared.action()
            self?.setOneHanded(.off)
        }

        topBarContainer.translatesAutoresizingMaskIntoConstraints = false
        topBarContainer.clipsToBounds = false
        topBarContainer.addSubview(dictationBar)
        dictationBar.translatesAutoresizingMaskIntoConstraints = false
        // A status card is taller than the strip, and it no longer makes the
        // keyboard taller: it hangs below the strip, over the first row of
        // keys, and the keyboard keeps Apple's height in every state.
        let cardOverhang = dictationBar.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor)
        cardOverhangConstraint = cardOverhang
        NSLayoutConstraint.activate([
            dictationBar.leadingAnchor.constraint(equalTo: topBarContainer.leadingAnchor),
            dictationBar.trailingAnchor.constraint(equalTo: topBarContainer.trailingAnchor),
            dictationBar.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
            cardOverhang,
        ])

        let stack = KeyboardStack(arrangedSubviews: [topBarContainer, keyGrid])
        stack.backgroundColor = KeyboardStack.touchableClear
        stack.keyGrid = keyGrid
        stack.topBarContainer = topBarContainer
        stack.stripButtons = dictationSurfaceState.stripButtons
        stack.statusCard = dictationBar
        keyboardStack = stack
        stack.isMultipleTouchEnabled = true
        view.isMultipleTouchEnabled = true
#if DEBUG
        // Sees the touches before the hit test does, and answers the one
        // question the rest of the trace cannot: whether a letter that never
        // appeared was a touch this keyboard lost or a touch it was never
        // given. See `TouchWitness`.
        view.addGestureRecognizer(TouchWitness(label: "view"))
#endif
        stack.axis = .vertical
        stack.spacing = KeyboardChrome.gapAboveKeys
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Key previews for the top row draw above the grid's own bounds.
        stack.clipsToBounds = false
        view.clipsToBounds = false
        view.addSubview(stack)

        let barMetrics = DictationBarMetrics.resolved(
            for: traitCollection,
            preference: heightPreference
        )
        let barHeight = topBarContainer.heightAnchor.constraint(
            equalToConstant: barMetrics.height(for: .strip, expanded: false)
        )
        let gridHeight = keyGrid.heightAnchor.constraint(equalToConstant: 202)
        let keyboardHeight = view.heightAnchor.constraint(equalToConstant: 326)
        keyboardHeight.priority = UILayoutPriority(999)
        barHeightConstraint = barHeight
        gridHeightConstraint = gridHeight
        keyboardHeightConstraint = keyboardHeight

        let stackBottom = stack.bottomAnchor.constraint(
            equalTo: view.bottomAnchor,
            constant: -KeyboardChrome.bottomInset(for: traitCollection)
        )
        stackBottomConstraint = stackBottom

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.chromeInset),
            stack.trailingAnchor.constraint(
                equalTo: view.trailingAnchor,
                constant: -Self.chromeInset
            ),
            stack.topAnchor.constraint(
                greaterThanOrEqualTo: view.topAnchor,
                constant: KeyboardChrome.topInset
            ),
            stackBottom,
            barHeight,
            gridHeight,
            keyboardHeight,
        ])
        // The height above is a request — `allowsSelfSizing` lets iOS hand the
        // extension a taller input view — and with the stack hung from the
        // bottom every spare point opened as an empty band above the controls.
        // Pinning the top as well makes the stack fill whatever it is given;
        // the grid keeps its exact height, so the surplus goes to the bar,
        // which is the one part built to be any height.
        let stackTop = stack.topAnchor.constraint(
            equalTo: view.topAnchor,
            constant: KeyboardChrome.topInset
        )
        stackTop.priority = UILayoutPriority(999)
        stackTop.isActive = true
        barHeight.priority = .defaultHigh
        applyTheme()
        applyLayoutMetrics()
        applyDocumentTraits()
        updateAutomaticShift(isArrival: true)
    }

    /// The gap between the dictation surface and the top row of keys.
    ///
    /// The surface fills its strip exactly — 10 pt of air above a 44 pt control
    /// is the 54 pt the strip is — so this gap is the only space between the
    /// buttons and the keys, and seven points of it read as the two rows
    /// touching.

    /// See ``DictationBarModel/surfaceOwnsKeyboard(_:hasFullAccess:)``.
    private static func surfaceOwnsKeyboard(
        _ state: SessionState,
        hasFullAccess: Bool
    ) -> Bool {
        DictationBarModel.surfaceOwnsKeyboard(state, hasFullAccess: hasFullAccess)
    }

    /// The margin between the keys and the left and right edges of the screen.
    ///
    /// Three points, which is the system keyboard's, and it has to be the
    /// system keyboard's because every key's position is measured from it. At
    /// six, this keyboard's ten columns were laid out across 381 points where
    /// iOS lays them across 387 — every key about 1.5% narrower, and every
    /// boundary between two keys a little further left than the one a thumb has
    /// spent years learning.
    ///
    /// Measured on device: touches meaning the spacebar landed between x=269
    /// and x=291, and the ones past 287 typed a line break instead, because 287
    /// is where the spacebar's target ended. On the system's geometry it ends at
    /// 293. Three of them in one sentence, and none of them a slip of the thumb.
    ///
    /// The keys themselves now sit further in, on iOS 26's own geometry (see
    /// `KeyboardMetrics.nativeSideInset`); the grid's hit map still runs the
    /// edge keys' targets out to this margin, so the outermost columns keep
    /// every point of touch target they had.
    private static let chromeInset = KeyboardChrome.edgeInset

    /// Hangs a status card over the first row of keys, or takes it back to
    /// the strip. The keyboard keeps the strip's height either way; the card
    /// covers the whole first row of the plane on screen, which is taller
    /// than ``KeyboardMetrics/keyHeight`` when 123 stretches four rows into a
    /// number row's five, so no sliver of a key shows under it.
    private func applyCardOverhang(
        barMetrics: DictationBarMetrics? = nil,
        surfaceFillsKeyboard: Bool? = nil
    ) {
        let barMetrics = barMetrics ?? dictationBar.metrics
        let fills = surfaceFillsKeyboard
            ?? (Self.surfaceOwnsKeyboard(dictationSurfaceState.state, hasFullAccess: hasFullAccess)
                || panelOwnsKeyboard)
        let showsCard = !fills && barLayout == .status
        let cardOverhang: CGFloat
        if showsCard {
            let card = barMetrics.overlayHeight(
                expanded: isBarExpanded,
                gap: KeyboardChrome.gapAboveKeys(for: traitCollection),
                firstRow: keyGrid.firstRowHeight,
                rowGap: keyGrid.metrics.rowGap
            )
            cardOverhang = card - barMetrics.height(for: .strip, expanded: false)
        } else {
            cardOverhang = 0
        }
        guard cardOverhangConstraint?.constant != cardOverhang else { return }
        cardOverhangConstraint?.constant = cardOverhang
        dictationBar.overlaysKeys = showsCard
        keyboardStack?.cardCoversKeys = showsCard
        if showsCard {
            // Over the keys, and nothing under it is half pressed.
            keyGrid.endActiveInteractions()
            keyboardStack?.bringSubviewToFront(topBarContainer)
        } else {
            // Behind the grid again, so a top-row key's preview, which
            // rises into the strip, is drawn over the suggestions.
            keyboardStack?.sendSubviewToBack(topBarContainer)
        }
    }

    /// Apple's emoji keyboard is taller than its letters. On its side a phone
    /// has no height to spare, and only the search, which keeps the keys, asks.
    private func emojiExtraHeight(roomAboveKeys: CGFloat) -> CGFloat {
        guard let emojiPage else { return 0 }
        let isCompact = traitCollection.verticalSizeClass == .compact
        guard isCompact else { return EmojiPageMetrics.extraHeight }
        return emojiPage.isSearching ? max(90 - roomAboveKeys, 0) : 0
    }

    /// Sizes everything from the current traits instead of a single portrait
    /// iPhone constant, and gives the dictation bar only as much room as the
    /// current state actually needs.
    private func applyLayoutMetrics(animated: Bool = false, panelToggled: Bool = false) {
        let metrics = KeyboardMetrics.resolved(
            for: traitCollection,
            preference: heightPreference
        ).withNumberRow(numberRowPreference)
        keyGrid.showsNumberRow = numberRowPreference
        keyGrid.oneHandedSide = allowsOneHanded ? oneHandedPreference : .off
        let barMetrics = DictationBarMetrics.resolved(
            for: traitCollection,
            preference: heightPreference
        )
        keyGrid.metrics = metrics
        dictationBar.metrics = barMetrics

        let surfaceFillsKeyboard = Self.surfaceOwnsKeyboard(
            dictationSurfaceState.state,
            hasFullAccess: hasFullAccess
        ) || panelOwnsKeyboard
        // The strip's height, in every state. Recording's surface stands in
        // the strip and takes the keys' room from the inside; a status card
        // hangs over the first row of keys (below). Asking the card for its
        // height here is what made the keyboard grow by 30 to 40 points
        // whenever one was up, pushing the app's field up with it.
        let barHeight = barMetrics.height(for: .strip, expanded: false)
        let gap = KeyboardChrome.gapAboveKeys(for: traitCollection)
        keyboardStack?.spacing = gap
        let bottomInset = KeyboardChrome.bottomInset(for: traitCollection)
        stackBottomConstraint?.constant = -bottomInset
        applyCardOverhang(barMetrics: barMetrics, surfaceFillsKeyboard: surfaceFillsKeyboard)

        // One height, and recording does not get a say in it: whatever the
        // typing layout needs is what the keyboard is, in every state. The
        // surface takes the keys' room from the inside — the grid is hidden and
        // the stack, pinned top and bottom, hands the bar what the grid had.
        //
        // Deriving a second height for recording is what made the controls
        // jump: two sums over the same three numbers, and any drift between
        // them moves the keyboard, which the host app sits on the bottom of the
        // screen. There is one sum now.
        let keyboardHeight = KeyboardChrome.phoneHeight(
            gridHeight: metrics.gridHeight,
            stripHeight: barHeight,
            gap: gap,
            bottomInset: bottomInset
        ) + emojiExtraHeight(roomAboveKeys: KeyboardChrome.topInset + barHeight + gap)
        emojiPage?.keysHeight = metrics.gridHeight

        let wantedBarHeight = surfaceFillsKeyboard
            ? keyboardHeight - KeyboardChrome.topInset - bottomInset
            : barHeight
        // Nothing moved, so nothing is animated.
        //
        // This is called on every change of bar layout, and the surface changes
        // layout at moments where the keyboard's own geometry does not — going
        // from recording to transcribing is the same three numbers. Running a
        // third-of-a-second spring over a layout that resolves to exactly where
        // it already was is not a no-op on screen: the hosting view is asked to
        // re-lay its SwiftUI content mid-flight, against the surface's own
        // animation, and the pair of them is the twitch.
        let unchanged = barHeightConstraint?.constant == wantedBarHeight
            && gridHeightConstraint?.constant == metrics.gridHeight
            && keyboardHeightConstraint?.constant == keyboardHeight
        guard !unchanged else { return }

        // Whether the keyboard itself changes size, or only what is inside it.
        // A panel opening over the keys is the second kind: the bar grows into
        // the grid's room and the keyboard stays exactly as tall as it was.
        let keyboardResizes = keyboardHeightConstraint?.constant != keyboardHeight

        barHeightConstraint?.constant = wantedBarHeight
        gridHeightConstraint?.constant = metrics.gridHeight
        keyboardHeightConstraint?.constant = keyboardHeight

        // A panel over the keys hands over their room in one frame. Only when
        // the keyboard itself changes height does it still get the spring: the
        // host app resizes around it, and a jump there moves the document.
        guard animated,
              !UIAccessibility.isReduceMotionEnabled,
              !(panelToggled && !keyboardResizes)
        else {
            view.setNeedsLayout()
            return
        }
        // Two animations run over the same pixels when a panel opens: this one
        // on the container, and the surface's own spring on the content inside
        // it. They were 340 ms at 0.9 damping against 150 ms at 1, so the panel
        // arrived and then kept settling for another fifth of a second, with
        // SwiftUI re-laying its content against a frame that was still moving.
        // That is the lag: not slow to start, slow to stop.
        //
        // The settle is still right when the *keyboard* resizes, because the
        // host app resizes around it and a jump there moves the whole document.
        let duration = keyboardResizes
            ? 0.34
            : KeyboardPreferences.surfaceAnimationResponse
        let damping = keyboardResizes
            ? 0.9
            : KeyboardPreferences.surfaceAnimationDamping
        UIView.animate(
            withDuration: duration,
            delay: 0,
            usingSpringWithDamping: damping,
            initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.view.layoutIfNeeded()
        }
    }

    /// Mirrors the traits of the field being typed into. Without this the
    /// keyboard capitalizes usernames, labels every action "return", and renders
    /// a light theme inside a dark-appearance field.
    private func applyDocumentTraits() {
        // A new field starts on its keys.
        closeEmojiPage()
        cachedSmartPunctuation = nil
        cachedAutocapitalization = nil
        automaticSpace = nil
        let proxy = textDocumentProxy
        // Passwords, one-time codes and PINs switch the whole subsystem off —
        // not just the strip. A hidden strip over a live spell checker would
        // still be running the user's password through a dictionary.
        let policy = TypingFieldPolicy.resolve(for: proxy)
        typing.documentChanged(policy: policy, autocapitalization: proxy.autocapitalizationType ?? .sentences)
        // Into or out of a password, one-time-code or card field: whatever
        // the clipboard holds is marked seen, so clipboard history never
        // keeps a copy that was on the clipboard while one had the keyboard.
        // Only `changeCount` is read. See ``ClipboardCapture/noteSecretField``.
        let isSecret = policy.isSecret
        if isSecret || fieldIsSecret { ClipboardCapture.noteSecretField(UIPasteboard.general) }
        fieldIsSecret = isSecret
        fieldAllowsGrammarCheck = TypingFieldPolicy.allowsGrammarCheck(for: proxy)
        fieldAllowsWritingCheck = TypingFieldPolicy.allowsWritingCheck(for: proxy)
        // Swipe reads words as surely as the strip does, and goes with it.
        keyGrid.allowsSwipeTyping = policy.allowsSwipeTyping
        caseCycle = nil
        shiftChangesSelectionCase = KeyboardPreferences.shiftChangesSelectionCase
        // Two more trait reads, only for someone who turned the switch on.
        fieldAllowsSelectionCase = shiftChangesSelectionCase && SelectionCaseGuard.fieldAllows(
            keyboardType: proxy.keyboardType,
            contentType: proxy.textContentType
        )
        // No microphone in a password field. Redrawn at once when that
        // changes, so Dictate never stays live over a field it may not use.
        // Which trait refused it, never what is typed: a greyed mic in some
        // app is otherwise a guess. Logged per refusing field, not per redraw.
        let refusal: DiagnosticReason?
        if policy.allowsDictation {
            refusal = nil
        } else {
            refusal = switch proxy.textContentType {
            case .password?: .fieldPassword
            case .newPassword?: .fieldNewPassword
            case .creditCardNumber?: .fieldCreditCardNumber
            default: .fieldSecureEntry
            }
        }
        if let refusal, refusal != dictationRefusal || currentDocumentID != dictationRefusalDocument {
            DiagnosticLog.record(.dictationOffInField, metadata: .reason(refusal))
        }
        dictationRefusal = refusal
        dictationRefusalDocument = currentDocumentID
        if fieldAllowsDictation != policy.allowsDictation {
            fieldAllowsDictation = policy.allowsDictation
            if hasRendered { render(lastRecord) }
        }
        keyGrid.showsGlobeKey = needsInputModeSwitchKey
        let keyboardType = proxy.keyboardType ?? .default
        fieldLayouts = FieldTypingLayouts.resolve(
            keyboardType: keyboardType,
            saved: KeyboardPreferences.typingLayout,
            enabled: KeyboardPreferences.enabledTypingLayouts
        )
        applyTypingLayout(fieldLayouts.current)
        applyFieldKeys()
        applyTheme()
        // A returning keyboard may already be at the end of "happy". Restore
        // its suggestions immediately instead of waiting for another key.
        if isKeyboardVisible { typing.reconcile(document: document, isFieldEmpty: isEmptyField(document)) }
    }

    /// The keys the field asks for, and nothing of what has been typed in it:
    /// an emoji search borrows the keys and hands them back through this.
    private func applyFieldKeys() {
        let proxy = textDocumentProxy
        let keyboardType = proxy.keyboardType ?? .default
        // The trace writes which key was pressed, and a character key's name is
        // the character. Not in a field that has asked for no intelligence.
        keyGrid.traceNamesKeys = typing.policy.allowsTypingIntelligence
        keyGrid.offersCursorTrackpad = KeyboardPreferences.spacebarCursorEnabled
        let returnKeyType = proxy.returnKeyType ?? .default
        keyGrid.returnKeyTitle = Self.returnKeyTitle(for: returnKeyType)
        keyGrid.returnKeyIsProminent = returnKeyType != .default
        keyGrid.decimalSeparator = KeyLayout.localeDecimalSeparator
        keyGrid.punctuation = KeyLayout.BottomRowPunctuation.resolved(
            for: keyboardType,
            isPad: traitCollection.userInterfaceIdiom == .pad
        )
        keyGrid.keyboardType = keyboardType
        // The one keyboard Apple leaves its own emoji key off: the field has
        // said it takes plain characters.
        keyGrid.showsEmojiKey = keyboardType != .asciiCapable
        // The plane belongs to the field, not to wherever the last one left it.
        // A phone-number field has to arrive on its keypad, and it has nowhere
        // else to go once it is there.
        keyGrid.homePlane = Self.initialPlane(for: keyboardType)
        keyGrid.plane = keyGrid.homePlane
        updateReturnKeyEnablement()
    }

    // MARK: Emoji

    private var isSearchingEmoji: Bool { emojiPage?.isSearching == true }

    /// The field's own layout and Shift, kept while a search has the keys.
    private var keysBeforeSearch: (layout: TypingLayout, shift: ShiftState)?
    /// What a slide on Delete cut from the search and what that left, to slide
    /// back to for as long as nothing else has changed it.
    private var slideDeletedQueries: [(whole: String, left: String)] = []
    /// Emoji are searched by their English names, so by Latin letters.
    private var searchLayouts: FieldTypingLayouts {
        .resolve(
            keyboardType: .asciiCapable,
            saved: keysBeforeSearch?.layout ?? keyGrid.layout,
            enabled: KeyboardPreferences.enabledTypingLayouts
        )
    }

    /// The letters the field's words ask for next, which are not the ones an
    /// emoji is searched by: the keys lean to them only while they type there.
    private var nextCharacterLikelihood: [Character: Double] = [:] {
        didSet { if !isSearchingEmoji { keyGrid.nextCharacterLikelihood = nextCharacterLikelihood } }
    }

    /// Puts the emoji page over the strip and the keys, and makes the keyboard
    /// taller for it by what Apple's grows. The strip and the keys keep their
    /// places in the stack, unseen.
    private func openEmojiPage() {
        // Not over a status card, whose buttons are waiting for an answer.
        guard emojiPage == nil, barLayout == .strip, !isBarExpanded else { return }
        // Now, and not with the first pick, which would close the page as a
        // new field does.
        noteFieldIfUnreported()
        keyGrid.endActiveInteractions()
        let page = EmojiPageView(palette: palette, recents: KeyboardPreferences.suggestedEmojiRecents)
        page.keysHeight = keyGrid.metrics.gridHeight
        page.onPick = { [weak self] emoji in
            guard let self, !isPerformingInsertion else { return }
            KeyboardHaptics.shared.keyPressed()
            documentEvent { self.handle(.emoji(emoji)) }
        }
        page.onDeleteBegan = { [weak self] in self?.keyGrid.beginDelete() }
        page.onDeleteEnded = { [weak self] in self?.keyGrid.endDelete() }
        page.onDeleteResumed = { [weak self] in self?.keyGrid.resumeDelete() }
        page.onClose = { [weak self] in
            guard let self else { return }
            KeyboardHaptics.shared.keyActionCommitted()
            closeEmojiPage()
            keyGrid.plane = keyGrid.homePlane
        }
        page.onSearch = { [weak self] in self?.searchEmoji() }
        page.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            page.topAnchor.constraint(equalTo: view.topAnchor),
            page.bottomAnchor.constraint(equalTo: keyGrid.bottomAnchor),
        ])
        emojiPage = page
        keyGrid.alpha = 0
        topBarContainer.alpha = 0
        applyLayoutMetrics(animated: hasRendered)
        UIAccessibility.post(notification: .screenChanged, argument: page)
    }

    /// Dropped rather than hidden: the page and its pictures are memory the
    /// keyboard has better uses for.
    private func closeEmojiPage() {
        guard let page = emojiPage else { return }
        let wasSearching = page.isSearching
        emojiPage = nil
        keyboardStack?.emojiSearch = nil
        keyGrid.endDelete()
        page.removeFromSuperview()
        keyGrid.alpha = 1
        topBarContainer.alpha = 1
        if wasSearching { giveKeysBackToTheField() }
        applyLayoutMetrics(animated: hasRendered)
    }

    /// The keys come up under the field and type into it, with Apple's ✓ for
    /// Return and no emoji key.
    private func searchEmoji() {
        guard let page = emojiPage, !page.isSearching else { return }
        KeyboardHaptics.shared.keyActionCommitted()
        keysBeforeSearch = (keyGrid.layout, keyGrid.shiftState)
        page.update(recents: KeyboardPreferences.suggestedEmojiRecents)
        page.beginSearch()
        keyGrid.nextCharacterLikelihood = [:]
        // What is searched for is kept nowhere, a debug trace included.
        keyGrid.traceNamesKeys = false
        // No cursor to move in the search.
        keyGrid.offersCursorTrackpad = false
        showLayout(searchLayouts.current, among: searchLayouts.choices)
        keyGrid.showsEmojiKey = false
        keyGrid.punctuation = nil
        keyGrid.keyboardType = .default
        keyGrid.returnKeyTitle = KeyLayout.checkmarkTitle
        keyGrid.returnKeyIsProminent = true
        keyGrid.returnKeyIsEnabled = true
        keyGrid.plane = .letters
        keyGrid.shiftState = .off
        if let keyboardStack {
            view.insertSubview(page, belowSubview: keyboardStack)
            keyboardStack.emojiSearch = page
        }
        keyGrid.alpha = 1
        applyLayoutMetrics(animated: hasRendered)
        UIAccessibility.post(notification: .layoutChanged, argument: page.field)
    }

    private func endEmojiSearch() {
        guard let page = emojiPage, page.isSearching else { return }
        keyGrid.endActiveInteractions()
        page.update(recents: KeyboardPreferences.suggestedEmojiRecents)
        page.endSearch()
        keyboardStack?.emojiSearch = nil
        view.bringSubviewToFront(page)
        keyGrid.alpha = 0
        giveKeysBackToTheField()
        applyLayoutMetrics(animated: hasRendered)
        UIAccessibility.post(notification: .screenChanged, argument: page)
    }

    private func giveKeysBackToTheField() {
        slideDeletedQueries = []
        keyGrid.nextCharacterLikelihood = nextCharacterLikelihood
        if let keys = keysBeforeSearch {
            keysBeforeSearch = nil
            // The search may have just named a language of its own on Space.
            keyGrid.endSpaceTitleFlash()
            showLayout(keys.layout, among: fieldLayouts.choices)
            keyGrid.shiftState = keys.shift
        }
        applyFieldKeys()
        // An emoji picked meanwhile may have ended what Shift was on for.
        updateAutomaticShift()
    }

    /// What the keys type while emoji are searched. Nothing of it reaches the
    /// field, the suggestions or what the keyboard learns. Returns `false` for
    /// what is not the search's.
    private func typeIntoEmojiSearch(_ output: KeyboardOutput) -> Bool {
        guard let page = emojiPage, page.isSearching else { return false }
        switch output {
        case let .text(text): page.search(for: page.query + text)
        case let .swipeWord(word, _): page.search(for: EmojiPageView.adding(swiped: word, to: page.query))
        case .space: page.search(for: page.query + " ")
        case .deleteBackward: page.search(for: String(page.query.dropLast()))
        case .deleteWord: page.search(for: EmojiPageView.droppingLastWord(of: page.query))
        case .newline, .emojiPage: endEmojiSearch()
        case let .nextLayout(forward):
            // For this search alone: neither saved nor the field's.
            let choices = searchLayouts.choices
            if let next = TypingLayout.next(after: keyGrid.layout, in: choices, forward: forward) {
                showLayout(next, among: choices, announce: true)
            }
        case .deleteSlideBegan, .deleteSlideEnded: slideDeletedQueries = []
        case let .deleteSlideStep(step):
            if step > 0 {
                let whole = page.query
                _ = typeIntoEmojiSearch(.deleteWord)
                slideDeletedQueries.append((whole, page.query))
            } else if let cut = slideDeletedQueries.popLast() {
                if cut.left == page.query { page.search(for: cut.whole) } else { slideDeletedQueries = [] }
            }
        case .nextInputMode, .emoji: return false
        case .moveCursor, .moveCursorLines, .beginCursorDrag, .endCursorDrag: break
        }
        if case .text = output, keyGrid.shiftState == .on, !keyGrid.isTypingUnderHeldShift {
            keyGrid.shiftState = .off
        }
        return true
    }

    /// Puts a layout under the fingers, and tells everything that cares.
    ///
    /// Three things care and they are easy to leave behind one another: the
    /// grid draws different letters, the spacebar carries the name that makes
    /// the swipe findable, and typing intelligence corrects against a different
    /// dictionary. A layout changed in only two of the three is a keyboard that
    /// autocorrects Russian into English.
    private func applyTypingLayout(_ layout: TypingLayout, announce: Bool = false) {
        typing.layout = layout
        showLayout(layout, among: fieldLayouts.choices, announce: announce)
    }

    /// The two of the three that can be seen. Alone only for an emoji search,
    /// where nothing is corrected.
    private func showLayout(_ layout: TypingLayout, among choices: [TypingLayout], announce: Bool = false) {
        let switchable = choices.count > 1
        keyGrid.layout = layout
        keyGrid.showsLayoutSwitchKey = switchable
        keyGrid.layoutTitle = switchable ? layout.shortName : nil
        // Only when the language actually just changed. This method also runs
        // every time the keyboard arrives in a new field, and a caption that
        // announced itself on every field would be an advertisement.
        if announce, switchable {
            keyGrid.flashSpaceTitle("‹ \(layout.displayName) ›")
            // The caption is visual only; VoiceOver hears the letters change
            // under its finger with no word of why.
            UIAccessibility.post(notification: .announcement, argument: layout.displayName)
        }
    }

    /// Dims Return in the fields that asked for it.
    ///
    /// `enablesReturnKeyAutomatically` is a field saying "there is nothing to
    /// send until something has been typed", and the system keyboard answers it
    /// by greying the key out. Ignoring it meant a Send button that looked live
    /// over an empty message and fired on an empty message.
    private func updateReturnKeyEnablement(for snapshot: DocumentSnapshot? = nil) {
        // The search's ✓ closes it, whatever the field holds.
        guard !isSearchingEmoji, textDocumentProxy.enablesReturnKeyAutomatically == true else {
            keyGrid.returnKeyIsEnabled = true
            return
        }
        // Read fresh when no event snapshot was handed in: this is reached from
        // `viewWillAppear`, which is not inside an event.
        let resolved = snapshot ?? readDocument()
        // The proxy answers with nothing while the keyboard is loading, which is
        // not the same as an empty field. Dimming Return on that would grey out
        // the Send button over a message the user has already written.
        // Once the field has been heard from, nothing is what iOS 27 says of an
        // empty one, whose Send would send nothing.
        guard resolved.before != nil || resolved.after != nil else {
            keyGrid.returnKeyIsEnabled = awaitsFirstReport || !isEmptyField(resolved)
            return
        }
        keyGrid.returnKeyIsEnabled = !(resolved.before ?? "").isEmpty
            || !(resolved.after ?? "").isEmpty
    }

    private static func returnKeyTitle(for type: UIReturnKeyType) -> String {
        switch type {
        case .go: "Go"
        case .google, .yahoo, .search: "Search"
        case .join: "Join"
        case .next: "Next"
        case .route: "Route"
        case .send: "Send"
        case .done: "Done"
        case .emergencyCall: "Emergency"
        case .continue: "Continue"
        default: "return"
        }
    }

    private static func initialPlane(for type: UIKeyboardType) -> KeyPlane {
        switch type {
        // A real keypad, not the symbols plane wearing a hat. A verification
        // code or a phone number typed against `-/:;()$&@"` is a keyboard that
        // has not noticed where it is.
        case .numberPad, .asciiCapableNumberPad: .numberPad
        case .phonePad: .phonePad
        case .decimalPad: .decimalPad
        // Punctuation is the point of this one, so it keeps the full plane.
        case .numbersAndPunctuation: .numbers
        default: .letters
        }
    }

    /// Stops iOS holding back touches that land beside the screen's edges.
    ///
    /// The window's own gesture recognizers (the system's edge swipes) delay
    /// a touch that begins near an edge until they have decided it is not
    /// theirs. On a keyboard that is `q`, `a`, `p`, `l`, Shift and Delete: the
    /// press draws and types a beat after the same press in the middle of a
    /// row. The recognizers still recognise; they only stop withholding the
    /// touch from the keys while they think.
    private func releaseEdgeTouchDelay() {
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    /// Fields can request a dark keyboard inside a light app, so the appearance
    /// comes from the document first and only falls back to the system trait.
    private var prefersDarkAppearance: Bool {
        switch textDocumentProxy.keyboardAppearance ?? .default {
        case .dark: true
        case .light: false
        default: traitCollection.userInterfaceStyle == .dark
        }
    }

    private func applyTheme() {
        palette = KeyboardPalette(isDark: prefersDarkAppearance)
        // All but clear, which lets the input view iOS handed this extension
        // draw the system keyboard surface itself and still takes a touch. See
        // ``KeyboardPalette/usesSystemKeyboardBackdrop``.
        let backdrop = KeyboardStack.backdrop(palette)
        view.backgroundColor = backdrop
        inputView?.backgroundColor = backdrop
        dictationBar.palette = palette
        keyGrid.palette = palette
        emojiPage?.palette = palette
        dictationSurfaceState.isDark = prefersDarkAppearance
        dictationSurfaceState.typing.isDark = prefersDarkAppearance
        // The glass and every system material inside the surface resolve
        // against the *trait* appearance, not against the flag above. Left
        // alone they follow the phone, while the keys follow the field — which
        // is a different answer whenever a dark field sits in a light app, and
        // is why the globe kept coming back a slightly different colour after a
        // keyboard switch.
        dictationSurfaceHosting?.overrideUserInterfaceStyle =
            prefersDarkAppearance ? .dark : .light
    }

    /// Autocapitalization follows the field's own request. A username or URL
    /// field asks for none, and forcing sentence case there produced input the
    /// user had to correct on every word.
    private func updateAutomaticShift(
        for snapshot: DocumentSnapshot? = nil,
        isArrival: Bool = false
    ) {
        // The keys are the emoji search's, whatever the field is doing.
        guard !isSearchingEmoji else { return }
        // Held down, Shift means capitals until it is let go.
        if !isArrival, keyGrid.isTypingUnderHeldShift { return }
        let resolved = snapshot ?? document
        if isArrival {
            manualShiftAnchor = nil
        } else if let anchor = manualShiftAnchor {
            // The user set Shift by hand and the cursor has not moved since.
            // Hosts send `textDidChange` for reasons of their own, and each one
            // used to put Shift back the way the keyboard preferred it. A read
            // the host declined to answer says nothing about having moved.
            if resolved == anchor || resolved == .unknown { return }
            manualShiftAnchor = nil
        }
        // Asked again on arrival, when the host may have answered since.
        if isArrival { cachedAutocapitalization = nil }
        let autocapitalization = fieldAutocapitalization
        // `nil` means leave the shift key alone, which is the answer whenever
        // the host declined to say what the document contains. See
        // ``AutomaticShift``.
        guard let state = AutomaticShift.state(
            documentBefore: resolved.before,
            autocapitalization: autocapitalization,
            current: keyGrid.shiftState,
            context: AutomaticShift.Context(
                isEnabled: KeyboardPreferences.autoCapitalizationEnabled,
                isArrival: isArrival,
                // One more hop into the host, so only where it is used.
                documentHasText: isArrival ? textDocumentProxy.hasText : true,
                documentAfter: resolved.after,
                lockIsAutomatic: shiftLockIsAutomatic
            )
        ) else { return }
        shiftLockIsAutomatic = state == .locked && autocapitalization == .allCharacters
        keyGrid.shiftState = state
    }

    /// The document as it stood when the user last tapped Shift, until the
    /// cursor leaves that spot.
    private var manualShiftAnchor: DocumentSnapshot?
    /// Settings' "Shift changes selected text's case", read per appearance.
    private var shiftChangesSelectionCase = KeyboardDefaults.shiftChangesSelectionCase
    /// Not a URL, web search or email field (``SelectionCaseGuard``), as of
    /// the last ``applyDocumentTraits``.
    private var fieldAllowsSelectionCase = false
    /// The field is a password, one-time-code or card number field
    /// (``TypingFieldPolicy/allowsDictation`` refused it), as of the last
    /// ``applyDocumentTraits``.
    private var fieldIsSecret = false
    /// Caps lock is on because a field asked for capitals, not by a double tap.
    private var shiftLockIsAutomatic = false
    /// The Shift case cycle the next tap continues, if nothing has moved.
    private var caseCycle: CaseCycleSession?
    /// Whether this field may offer dictation (``TypingFieldPolicy/allowsDictation``).
    private var fieldAllowsDictation = true
    /// The trait that last refused Dictate, and in which document, so each
    /// refusing field is logged once (``DiagnosticEvent/dictationOffInField``).
    private var dictationRefusal: DiagnosticReason?
    private var dictationRefusalDocument: String?
}

extension KeyboardViewController: KeyGridViewDelegate {
    /// A held Delete stops at the start of a line. Continuing past it takes a
    /// fresh press, which is what keeps one long hold from swallowing the
    /// paragraph above the one being edited.
    func keyGridShouldContinueDeleting(_ grid: KeyGridView) -> Bool {
        if let page = emojiPage, page.isSearching { return !page.query.isEmpty }
        guard let before = readDocument().before else { return true }
        return !before.isEmpty && !before.hasSuffix("\n")
    }
}

extension KeyboardViewController: DictationBarViewDelegate {
    func dictationBar(_ bar: DictationBarView, didTrigger action: DictationAction) {
        keyGrid.rollOverHeldKeys()
        perform(action)
    }

    func dictationBarDidChangePreferences(_ bar: DictationBarView) {
        refresh()
    }

    /// A tapped chip. Each kind means something different to the document, and
    /// the literal means nothing to it at all.
    func dictationBar(_ bar: DictationBarView, didChoose candidate: TypingCandidate) {
        guard !isPerformingInsertion else { return }
        documentEvent { apply(candidate) }
    }

    func dictationBar(_ bar: DictationBarView, didBlock candidate: TypingCandidate) {
        guard !isPerformingInsertion else { return }
        documentEvent { block(candidate) }
    }

    /// A long press (or the VoiceOver action) on a suggested word: it is
    /// never suggested again. Said out loud, because the only other sign is
    /// a chip disappearing.
    private func block(_ candidate: TypingCandidate) {
        guard candidate.isBlockable, let blocking = typing.block(candidate.text) else { return }
        KeyboardHaptics.shared.action()
        // A held thumb is an easy accident, so the block can be taken back
        // for as long as the notice is up.
        flash("Won\u{2019}t suggest \u{201C}\(candidate.text)\u{201D} again") { [weak self] in
            guard let self else { return }
            typing.undoBlock(blocking)
            KeyboardHaptics.shared.action()
            UIAccessibility.post(notification: .announcement, argument: "\(candidate.text) can be suggested again")
            render(lastRecord)
        }
        render(lastRecord)
    }

    private func apply(_ candidate: TypingCandidate) {
        caseCycle = nil
        lastSpaceInsertedAt = nil
        automaticSpace = nil
        let previous = document
        switch candidate.kind {
        case .literal:
            // The user's own spelling, asserted. Nothing is rewritten — the
            // point is that what they typed stays exactly as typed — but it
            // stops being corrected, and the keyboard learns it.
            typing.assert(candidate.text)
            render(lastRecord)
        case .revert:
            // The correction has already gone into the document. Taking it back
            // is the same operation Delete performs, and it asserts the word so
            // the keyboard does not simply do it again on the next sentence.
            revertPendingCorrection()
        case .completion, .correction:
            let typed = typing.composer.text
            if replace(typed, with: candidate.text) {
                typing.noteCompletedWord(candidate.text)
                typing.noteUse(candidate.text)
                // A correction picked for a typo, rather than a longer version
                // of it, is a fix the keyboard can learn.
                if typing.composer.origin == .typed {
                    typing.notePickedCorrection(typed: typed, picked: candidate.text)
                }
            }
            typing.resetComposition(origin: .suggestion, document: refreshDocument())
            noteAutomaticSpace(after: candidate.text, previous: previous)
        case .prediction:
            insertIntoDocument(candidate.text + " ")
            typing.noteUse(candidate.text)
            typing.resetComposition(origin: .suggestion, document: refreshDocument())
            noteAutomaticSpace(after: candidate.text, previous: previous)
        case .swipeAlternate:
            // The swiped word is already in the document with the space that
            // followed it, so the replacement covers both and puts a space
            // back. Deleting only the composition — which is empty by now,
            // because the cursor sits past that space — is what left the
            // rejected word in place with the alternate after it.
            // Checked against the document, not against remembered state: the
            // document wins here as it does everywhere else in this
            // subsystem, and a replacement that cannot see the word it is
            // replacing must not delete four characters on faith.
            guard let swiped = typing.pendingSwipeWord,
                  SwipeAlternates.isArmed(word: swiped, documentBefore: document.before)
            else { break }
            let alternates = SwipeAlternates.alternates(
                after: candidate.text,
                replacing: swiped,
                from: typing.pendingSwipeAlternates
            )
            // Nothing half-typed here for a pick over a selection to finish.
            let deletions = SwipeAlternates.deletionCount(replacing: swiped)
            // Worked out here: iOS may go on reporting the rejected word.
            let rest = String((document.before ?? "").dropLast(deletions))
            replace("", with: candidate.text, deletions: deletions)
            refreshDocument()
            // Re-armed on the new word, so a second thought is another tap
            // rather than a retype.
            typing.noteSwipeWord(candidate.text, alternates: alternates, documentBefore: rest)
            noteAutomaticSpace(after: candidate.text, previous: previous)
        case .emoji:
            guard let edit = EmojiSuggestions.insertion(
                of: candidate.text,
                composition: typing.composer.text,
                keepingWord: candidate.payload == TypingCandidate.keepsWordsPayload,
                hasSelection: hasSelection,
                before: document.before,
                after: document.after
            ) else {
                // The row is out of date; draw it again for where the cursor is.
                typing.reconcile(document: refreshDocument())
                break
            }
            for _ in 0..<edit.deletions { deleteFromDocument() }
            insertIntoDocument(edit.text)
            typing.noteEmoji(candidate.text)
            // Deliberately not learned. `noteCompletedWord` teaches the
            // keyboard vocabulary, and an emoji is not a word it should start
            // completing letters into.
            typing.resetComposition(origin: .suggestion, document: refreshDocument())
            noteAutomaticSpace(after: candidate.text, previous: previous)
        case .writingFix:
            // Checked against the document as it is now, not as it was when
            // the check ran: a suggestion whose words have changed applies to
            // nothing.
            if candidate.payload == Self.undoPayload {
                undoAutoFix()
            } else if let suggestion = writingCheck.report?.suggestions.first(where: { $0.identity == candidate.payload }) {
                applyWriting([suggestion])
            }
        case .nextKeyboard:
            // Codes from Messages and saved logins go only to Apple's
            // keyboard, so this hands the field to it.
            advanceToNextInputMode()
        case .writingReview:
            dictationSurfaceState.present(.writing)
        case .calculation:
            // Straight after the "=", no space: "12*4=48".
            insertIntoDocument(candidate.text)
            typing.resetComposition(origin: .suggestion, document: refreshDocument())
        }
        releaseUndoIfDetached()
        updateAutomaticShift()
    }
}

/// Calls back exactly once.
///
/// The responder chain and a timeout race to answer whether a URL opened, and
/// the loser must not reopen a decision the winner already made. Both arms run
/// on the main queue, which is what makes the unchecked conformance safe.
private final class SingleShotReply: @unchecked Sendable {
    private var completion: (@Sendable (Bool) -> Void)?

    init(_ completion: @escaping @Sendable (Bool) -> Void) {
        self.completion = completion
    }

    func fire(_ opened: Bool) {
        guard let completion else { return }
        self.completion = nil
        completion(opened)
    }
}

/// The keyboard's root view, which is what makes the system key click play.
final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

/// Reports when the last finger on a view lifts, and does nothing else: it
/// never recognizes, cancels or delays a touch, and recognizes alongside
/// every other gesture. Push to talk uses it to finish even when the view the
/// finger went down on has been swapped out under it.
final class TouchLiftObserver: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onAllLifted: (() -> Void)?
    private var touchesDown = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        touchesDown += touches.count
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        lifted(touches.count)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        lifted(touches.count)
    }

    private func lifted(_ count: Int) {
        touchesDown = max(0, touchesDown - count)
        guard touchesDown == 0 else { return }
        onAllLifted?()
        state = .failed
    }

    override func reset() {
        touchesDown = 0
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
}

// MARK: - Edit row and clipboard history

extension KeyboardViewController {
    /// Clipboard history on, and able to work: it needs Full Access.
    fileprivate var clipboardHistoryIsOn: Bool {
        hasFullAccess && KeyboardPreferences.clipboardHistoryEnabled
    }

    /// Not in a password, one-time code or card number field: nothing is read
    /// from the clipboard there, and nothing typed there is kept.
    fileprivate var fieldAllowsClipboardHistory: Bool {
        switch TypingFieldPolicy.resolve(for: textDocumentProxy).reason {
        case .secureEntry?, .sensitiveContentType?: false
        case .numericKeyboard?, nil: true
        }
    }

    fileprivate func configureClipboardPanel() {
        let model = dictationSurfaceState.clipboard
        model.onInsert = { [weak self] clip in
            guard let self, !isPerformingInsertion else { return }
            documentEvent {
                self.insertOwnText(clip.text)
                // Used again, so it is recent again.
                self.updateClipboardHistory { $0.add(clip.text, at: Date()) }
                self.dictationSurfaceState.present(nil)
                self.render(self.lastRecord)
            }
        }
        model.onTogglePin = { [weak self] id in
            self?.updateClipboardHistory { $0.togglePin(id) }
        }
        model.onDelete = { [weak self] id in
            self?.updateClipboardHistory { $0.remove(id) }
        }
        model.onClearUnpinned = { [weak self] in
            self?.updateClipboardHistory { $0.removeUnpinned() }
        }
    }

    fileprivate func updateClipboardHistory(_ change: (inout ClipboardHistory) -> Void) {
        let history = ClipboardHistoryStore.shared.update(
            retention: KeyboardPreferences.clipboardRetention.interval,
            change
        )
        dictationSurfaceState.clipboard.show(history)
    }

    /// Opening the panel is asking for the clipboard, so this is one of the
    /// two moments it is read — once per copy, by change count. iOS may ask
    /// first, exactly as it does for a Paste.
    fileprivate func openClipboardHistory() {
        guard clipboardHistoryIsOn, fieldAllowsClipboardHistory else { return }
        ClipboardCapture.captureIfChanged(UIPasteboard.general, isEnabled: true, fieldAllows: true)
        dictationSurfaceState.clipboard.show(
            ClipboardHistoryStore.shared.current(retention: KeyboardPreferences.clipboardRetention.interval)
        )
        dictationSurfaceState.present(.clipboard)
    }

    /// What the edit row behind More can do, read as it opens.
    fileprivate func refreshEditAvailability() {
        let snapshot = document
        let canUndo = lastEdit.map {
            KeyboardEditUndo.step(
                for: $0,
                before: snapshot.before,
                after: snapshot.after,
                currentDocumentID: currentDocumentID
            ) != .unavailable
        } ?? false
        dictationSurfaceState.editAvailability = KeyboardEditAvailability(
            hasSelection: textDocumentProxy.selectedText?.isEmpty == false,
            canUndo: canUndo,
            hasFullAccess: hasFullAccess,
            showsClipboard: clipboardHistoryIsOn && fieldAllowsClipboardHistory,
            offersOneHanded: allowsOneHanded,
            oneHanded: oneHandedPreference
        )
    }

    fileprivate func performEdit(_ action: KeyboardEditAction) {
        KeyboardHaptics.shared.action()
        switch action {
        case .clipboard:
            openClipboardHistory()
            return
        case let .oneHanded(side):
            setOneHanded(side)
            dictationSurfaceState.present(nil)
            return
        case .undo:
            undoLastEdit()
        case .copy, .cut:
            copySelection(cutting: action == .cut)
        }
        dictationSurfaceState.present(nil)
        render(lastRecord)
    }

    /// Copies the selection — the one piece of text a keyboard can see is
    /// selected — and, for Cut, deletes it. Needs Full Access to write.
    private func copySelection(cutting: Bool) {
        guard hasFullAccess, let selected = textDocumentProxy.selectedText, !selected.isEmpty else {
            flash("Select some text first.")
            return
        }
        // Cut deletes the whole selection in the host, whatever part of it
        // the keyboard was handed; a long one is left to the app's own Cut.
        guard SelectionEditGuard.allows(selected) else {
            flash(cutting
                ? "Too much is selected to cut from the keyboard. Use the app\u{2019}s Cut."
                : "Too much is selected to copy from the keyboard. Use the app\u{2019}s Copy.")
            return
        }
        UIPasteboard.general.string = selected
        let changeCount = UIPasteboard.general.changeCount
        ClipboardCapture.keep(
            selected,
            changeCount: changeCount,
            isEnabled: clipboardHistoryIsOn,
            fieldAllows: fieldAllowsClipboardHistory
        )
        guard cutting else {
            flash("Copied.")
            return
        }
        // Deleting with a selection deletes the selection.
        deleteFromDocument()
        let snapshot = refreshDocument()
        lastEdit = .removed(
            text: selected,
            before: snapshot.before,
            after: snapshot.after,
            documentID: currentDocumentID
        )
        typing.resetComposition(origin: .suggestion, document: snapshot)
    }

    /// Takes back what this keyboard last did, if the document still shows it.
    private func undoLastEdit() {
        guard let edit = lastEdit else { return }
        let snapshot = document
        let step: KeyboardEditUndo.Step = hasSelection ? .unavailable : KeyboardEditUndo.step(
            for: edit,
            before: snapshot.before,
            after: snapshot.after,
            currentDocumentID: currentDocumentID
        )
        lastEdit = nil
        switch step {
        case let .deleteBackward(count):
            for _ in 0..<count { deleteFromDocument() }
        case let .replaceBackward(count, restoring):
            for _ in 0..<count { deleteFromDocument() }
            insertIntoDocument(restoring)
        case let .insert(text):
            insertIntoDocument(text)
        case .unavailable:
            flash("The cursor moved, so undo is no longer available.")
            return
        }
        // A dictation's own Undo button is for the same insertion.
        lastInsertedText = nil
        typing.resetComposition(origin: .suggestion, document: refreshDocument())
        flash("Undone.")
    }
}
