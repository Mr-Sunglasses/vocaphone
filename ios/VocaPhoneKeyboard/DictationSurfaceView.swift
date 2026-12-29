import Combine
import SwiftUI
import UIKit

// MARK: - Actions

/// Whatever holds the surface's actions: what has to happen before any of them.
protocol StripActing: AnyObject {
    /// Types a letter still held on the keys. An action may hide the keys,
    /// leave the app or write in the field, and the letter was pressed first.
    var settleHeldKeys: (() -> Void)? { get }
}

/// One action of the strip or a panel. Reading it hands back the action with
/// ``StripActing/settleHeldKeys`` in front, so no button, present or future,
/// can forget the letter still held.
///
/// As the action runs, not as the finger lands: a letter typed at that moment
/// changes the strip, and Paste, Start or the suggestion under the finger
/// would be gone before it lifts.
@propertyWrapper
struct StripAction<Value, Result> {
    private var stored: ((Value) -> Result)?

    @available(*, unavailable, message: "Only on a property of a class that is StripActing")
    var wrappedValue: ((Value) -> Result)? {
        get { fatalError("unavailable") }
        set { fatalError("unavailable") }
    }

    static subscript<Owner: StripActing>(
        _enclosingInstance owner: Owner,
        wrapped _: ReferenceWritableKeyPath<Owner, ((Value) -> Result)?>,
        storage storage: ReferenceWritableKeyPath<Owner, Self>
    ) -> ((Value) -> Result)? {
        get {
            guard let action = owner[keyPath: storage].stored else { return nil }
            return { [weak owner] value in
                owner?.settleHeldKeys?()
                return action(value)
            }
        }
        set { owner[keyPath: storage].stored = newValue }
    }
}

/// ``StripAction`` for an action that is told nothing.
@propertyWrapper
struct StripTap<Result> {
    private var stored: (() -> Result)?

    @available(*, unavailable, message: "Only on a property of a class that is StripActing")
    var wrappedValue: (() -> Result)? {
        get { fatalError("unavailable") }
        set { fatalError("unavailable") }
    }

    static subscript<Owner: StripActing>(
        _enclosingInstance owner: Owner,
        wrapped _: ReferenceWritableKeyPath<Owner, (() -> Result)?>,
        storage storage: ReferenceWritableKeyPath<Owner, Self>
    ) -> (() -> Result)? {
        get {
            guard let action = owner[keyPath: storage].stored else { return nil }
            return { [weak owner] in
                owner?.settleHeldKeys?()
                return action()
            }
        }
        set { owner[keyPath: storage].stored = newValue }
    }
}

// MARK: - State Observable

final class DictationSurfaceState: ObservableObject, StripActing {
    var settleHeldKeys: (() -> Void)? {
        get { typing.settleHeldKeys }
        set { typing.settleHeldKeys = newValue }
    }
    /// Filled in by the surface as it lays out. Not published: nothing on
    /// screen follows from it.
    let stripButtons = StripButtons()

    private var storedState: SessionState = .idle
    var state: SessionState {
        get { storedState }
        set {
            if storedState != newValue {
                recoveryMessage = nil
                // A passing message is about the moment it was shown in.
                // "Starting with Quick Dictation…" must not still be up once
                // recording has begun. Except a session's last word, which
                // stays while the keyboard goes back to idle: the refresh after
                // an insertion does exactly that, a moment after it.
                if !(noticeEndsSession && newValue == .idle) { clearNotice() }
            }
            change(&storedState, to: newValue)
        }
    }
    /// The meter's own state. Levels arrive several times a second, and
    /// published here they invalidated the whole surface each time — glass,
    /// menus, centre text and all — in a process with fifty megabytes to its
    /// name. The row of bars is the only thing that has to redraw.
    let meter = MeterState()
    private var storedLanguage: TranscriptionLanguage = KeyboardPreferences.effectiveTranscriptionLanguage
    var language: TranscriptionLanguage {
        get { storedLanguage }
        set { change(&storedLanguage, to: newValue) }
    }
    private var storedStyle: WritingStyle = KeyboardPreferences.writingStyle
    var style: WritingStyle {
        get { storedStyle }
        set { change(&storedStyle, to: newValue) }
    }
    /// The field kind whose own writing style is in force here
    /// (``KeyboardPreferences/overridingKind(_:)``), or nil when the global
    /// style is. The picker names it, and a choice made there changes it.
    private var storedStyleKind: DictationFieldKind?
    var styleKind: DictationFieldKind? {
        get { storedStyleKind }
        set { change(&storedStyleKind, to: newValue) }
    }
    /// The language switch's code ("EN"), or nil while it is hidden: fewer
    /// than two favourite languages, or a gateway route. See
    /// ``FavouriteLanguages``.
    private var storedFavouriteLanguageLabel: String?
    var favouriteLanguageLabel: String? {
        get { storedFavouriteLanguageLabel }
        set { change(&storedFavouriteLanguageLabel, to: newValue) }
    }
    /// What VoiceOver says the next tap switches to.
    private(set) var favouriteLanguageNext: String = ""
    /// Whether anything has been typed since this keyboard instance came up.
    ///
    /// Only the compact row cares: it puts the action button in the middle
    /// until there is something to type beside it, and that has to be a latch
    /// rather than a question about the current candidates.
    private var storedHasTypedThisSession: Bool = false
    var hasTypedThisSession: Bool {
        get { storedHasTypedThisSession }
        set { change(&storedHasTypedThisSession, to: newValue) }
    }

    /// Lets the field's own contents move the latch.
    ///
    /// A known answer wins either way: text means the corner, an empty field
    /// (a new one, or one the host cleared after sending) means the centre. An
    /// unanswered read keeps the latch in the same field, but a new field has
    /// nothing typed in it yet, and empty fields often answer nil on both sides.
    func noteDocument(_ snapshot: DocumentSnapshot, isNewField: Bool) {
        if let hasContent = snapshot.hasContent {
            hasTypedThisSession = hasContent
        } else if isNewField {
            hasTypedThisSession = false
        }
    }
    /// The compact arrangement: a menu and the microphone, with writing
    /// style, language, stats and settings inside the menu. The default; the
    /// older row with language and style in separate leading buttons is what
    /// the keyboard lab switch turns back on.
    private var storedUsesCompactControls: Bool = KeyboardPreferences.compactControlsEnabled
    var usesCompactControls: Bool {
        get { storedUsesCompactControls }
        set { change(&storedUsesCompactControls, to: newValue) }
    }
    /// A fresh Quick Dictation heartbeat means the containing app is alive and
    /// can claim a microphone request without taking the user out of the app
    /// they are typing in. This is the real readiness signal, not a guess based
    /// on whether Quick Dictation is enabled in Settings.
    private var storedQuickDictationReady = false
    var quickDictationReady: Bool {
        get { storedQuickDictationReady }
        set { change(&storedQuickDictationReady, to: newValue) }
    }
    /// Private, on-device totals shared by the app and keyboard through their
    /// existing App Group. Loaded only when the dashboard is opened so ordinary
    /// typing never pays for a directory scan.
    private var storedUsageStats = UsageStats()
    var usageStats: UsageStats {
        get { storedUsageStats }
        set { change(&storedUsageStats, to: newValue) }
    }
    /// The full-height panel open over the keys, if any. The stats dashboard
    /// and the two pickers take the keyboard's room the same way a recording
    /// does, and never alongside one.
    private var storedPresentedPanel: SurfacePanel?
    private(set) var presentedPanel: SurfacePanel? {
        get { storedPresentedPanel }
        set { change(&storedPresentedPanel, to: newValue) }
    }
    /// Where closing a picker goes back to: the dashboard, when that is where
    /// it was opened from.
    private var panelToReturnTo: SurfacePanel?
    /// Recent languages as they were when the picker opened. Recording a
    /// pick into recents would move that chip from All into Recent while
    /// the finger is still on it.
    private var frozenLanguageShortcuts: [TranscriptionLanguage]?
    /// Recents as stored when the picker opened. Each pick is written at once,
    /// on top of this, so only the last pick of a visit counts and nothing is
    /// lost when a keyboard switch or iOS ends the instance before it closes.
    private var recentsBeforeLanguagePick: [TranscriptionLanguage]?
    private var storedShowsGlobeKey: Bool = false
    var showsGlobeKey: Bool {
        get { storedShowsGlobeKey }
        set { change(&storedShowsGlobeKey, to: newValue) }
    }
    /// What the typing engine is offering right now, kept in its own object.
    ///
    /// Every keystroke replaces this list. Published on *this* object, that
    /// invalidated the whole surface — glass buttons, waveform, menus — on each
    /// letter, on the main thread, inside an extension with about fifty
    /// megabytes to its name. Typing fast felt like typing through treacle for
    /// exactly that reason. In its own object, a keystroke redraws the row of
    /// words and nothing else.
    let typing = TypingRowState()
    /// What the Writing check panel shows; the controller keeps it current.
    let writing = WritingPanelModel()
    /// The clipboard history panel's clips; loaded when it opens.
    let clipboard = ClipboardPanelModel()
    /// What the edit row behind More can do, read as More opens.
    private var storedEditAvailability = KeyboardEditAvailability()
    var editAvailability: KeyboardEditAvailability {
        get { storedEditAvailability }
        set { change(&storedEditAvailability, to: newValue) }
    }
    @StripAction var onEditAction: ((KeyboardEditAction) -> Void)?
    /// Whether the Writing check button leads the row: an English layout, a
    /// field Writing check may read, and some words in it. Changes per field
    /// and per first or last letter, not per keystroke.
    private var storedShowsWritingButton = false
    var showsWritingButton: Bool {
        get { storedShowsWritingButton }
        set { change(&storedShowsWritingButton, to: newValue) }
    }

    /// Whether there is anything to suggest. Separate from the list because the
    /// surface's own layout only cares about empty or not, and that answer
    /// changes once a word rather than once a letter.
    private var storedHasCandidates = false
    private(set) var hasCandidates: Bool {
        get { storedHasCandidates }
        set { change(&storedHasCandidates, to: newValue) }
    }

    var candidates: [TypingCandidate] {
        get { typing.candidates }
        set {
            typing.candidates = newValue
            let has = !newValue.isEmpty
            if has != hasCandidates { hasCandidates = has }
        }
    }
    /// What the centre says instead of the language and style line: the state's
    /// own words, from the same place the old bar took them. "Gateway
    /// unavailable", "Nothing was recognised" and the rest are the product's
    /// copy, and the surface has no business inventing a second wording.
    private var storedCenterMessage: String? = nil
    var centerMessage: String? {
        get { recoveryMessage ?? storedCenterMessage }
        set { change(&storedCenterMessage, to: newValue) }
    }
    /// The words the app has decoded so far, while recording on this iPhone.
    /// A preview for the speaker, never the text that is inserted.
    private var storedLiveTranscript: String? = nil
    var liveTranscript: String? {
        get { storedLiveTranscript }
        set { change(&storedLiveTranscript, to: newValue) }
    }
    /// When this keyboard first saw the recording, for the elapsed-time line.
    /// Nil whenever nothing is recording.
    private var storedRecordingStartedAt: Date? = nil
    var recordingStartedAt: Date? {
        get { storedRecordingStartedAt }
        set { change(&storedRecordingStartedAt, to: newValue) }
    }
    /// Recovery guidance survives polling until the session makes progress.
    /// Keep it separate from the model message that render refreshes each time.
    @Published private(set) var recoveryMessage: String?
    var sessionID: UUID? {
        didSet {
            if sessionID != oldValue { recoveryMessage = nil }
        }
    }

    func showRecoveryMessage(_ message: String) {
        recoveryMessage = message
    }

    /// A passing message: in place of the suggestions on the idle row, or as
    /// the line under the bars while a session holds the keyboard. Unlike
    /// `centerMessage` it never opens the surface — the idle row stays a row.
    private var storedNotice: String?
    var notice: String? {
        get { storedNotice }
        set { change(&storedNotice, to: newValue) }
    }
    private var noticeExpiry: DispatchWorkItem?

    /// A button beside the notice, for as long as it is up: Undo after a
    /// word is blocked.
    struct NoticeAction {
        let title: String
        let perform: () -> Void
    }
    private(set) var noticeAction: NoticeAction?

    /// Long enough to read a sentence, and longer for a longer one, and
    /// longer again with a button to reach for.
    func showNotice(_ message: String, action: NoticeAction? = nil) {
        noticeExpiry?.cancel()
        noticeEndsSession = false
        if action != nil || noticeAction != nil { objectWillChange.send() }
        noticeAction = action
        notice = message
        let work = DispatchWorkItem { [weak self] in self?.clearNotice() }
        noticeExpiry = work
        let seconds = min(6, max(action == nil ? 2.6 : 4, Double(message.count) / 14))
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Runs the notice's button, and the notice has done its job.
    func performNoticeAction() {
        guard let action = noticeAction else { return }
        clearNotice()
        settleHeldKeys?()
        action.perform()
    }

    /// Moves to `newState` and then says how the session ended: "Text
    /// inserted", with its Undo. In that order, because entering a state clears
    /// the last one's notice; and this notice, unlike others, stays through the
    /// return to idle that follows, until it times out or something else
    /// happens.
    func enter(_ newState: SessionState, endingWith message: String, action: NoticeAction? = nil) {
        state = newState
        showNotice(message, action: action)
        noticeEndsSession = true
    }

    /// Whether the notice up is a session's last word (see ``enter(_:endingWith:action:)``).
    private var noticeEndsSession = false

    private func clearNotice() {
        noticeEndsSession = false
        noticeExpiry?.cancel()
        noticeExpiry = nil
        if noticeAction != nil {
            objectWillChange.send()
            noticeAction = nil
        }
        notice = nil
    }

    /// Full Access is off: the trailing button unlocks dictation instead of
    /// starting it, and says so.
    private var storedNeedsFullAccess = false
    var needsFullAccess: Bool {
        get { storedNeedsFullAccess }
        set { change(&storedNeedsFullAccess, to: newValue) }
    }

    /// The trailing button in this state: Finish, Insert, Retry, Start.
    private var storedPrimarySymbol: String = "mic.fill"
    var primarySymbol: String {
        get { storedPrimarySymbol }
        set { change(&storedPrimarySymbol, to: newValue) }
    }
    private var storedPrimaryIsEnabled: Bool = true
    var primaryIsEnabled: Bool {
        get { storedPrimaryIsEnabled }
        set { change(&storedPrimaryIsEnabled, to: newValue) }
    }
    /// What the trailing button does right now, in words: Finish, Insert,
    /// Retry, Dictate. VoiceOver reads this, and "Start dictation" spoken over
    /// a button that inserts a finished transcript is worse than silence — it
    /// tells somebody their words are gone.
    private var storedPrimaryLabel: String = "Start dictation"
    var primaryLabel: String {
        get { storedPrimaryLabel }
        set { change(&storedPrimaryLabel, to: newValue) }
    }
    /// The spring every phase change of this surface uses.
    ///
    /// Published so the keyboard lab can drive it from two sliders: how a
    /// transition feels is not a number anybody picks correctly by reasoning
    /// about it, and the loop of guess → build → install → press is a minute
    /// long.
    ///
    /// They persist to the App Group, so a pair settled on in the lab is the
    /// pair the keyboard extension uses the next time it appears — the point is
    /// to feel it on the real keyboard, not only in a preview. Nothing in a
    /// shipping build writes them: the lab is the only writer, and it is
    /// debug-only.
    @Published var animationResponse: Double = KeyboardPreferences.surfaceAnimationResponse {
        didSet { KeyboardPreferences.surfaceAnimationResponse = animationResponse }
    }
    @Published var animationDamping: Double = KeyboardPreferences.surfaceAnimationDamping {
        didSet { KeyboardPreferences.surfaceAnimationDamping = animationDamping }
    }
    private var storedIsDark: Bool = false
    var isDark: Bool {
        get { storedIsDark }
        set { change(&storedIsDark, to: newValue) }
    }

    /// One place for the buzz, and only for typing.
    ///
    /// The three round controls do not buzz: a tap that starts or ends a
    /// recording already answers with the whole surface changing, and a second
    /// confirmation in the hand is noise. Choosing a suggestion has no such
    /// answer — the word simply appears in somebody else's text field — so that
    /// one keeps its tap.
    ///
    /// It answers to the keyboard's own haptics setting, the one already in
    /// Settings, rather than a second switch of its own. Two switches for one
    /// sensation is how somebody turns haptics off and still feels the
    /// keyboard buzz.
    ///
    /// Through `KeyboardHaptics` rather than a generator built here. One made
    /// fresh for each tap is a generator the Taptic Engine has not been warned
    /// about, so the first buzz after it arrives late or not at all — and it
    /// bypasses the Full Access check, without which there is no engine to reach
    /// at all.
    @MainActor
    func tap() {
        KeyboardHaptics.shared.controlTapped()
    }

    /// Announces a change only when there is one.
    ///
    /// `@Published` announces on every assignment, changed or not — and `render`
    /// assigns nine of these in a row, on a path it takes twice a word: once
    /// when the suggestions go on a space, and once when they come back on the
    /// next letter. Each announcement rebuilds this whole surface, glass and
    /// menus and waveform included. Measured on device: 39 rebuilds of
    /// everything per 95 keystrokes, at 7.5 ms apiece against a 16.6 ms frame.
    ///
    /// Two of the nine — `language` and `style` — were already guarded at their
    /// call site. Guarding them here instead means the other seven cannot be
    /// forgotten, and nor can the next one somebody adds.
    private func change<T: Equatable>(_ storage: inout T, to value: T) {
        guard storage != value else { return }
        objectWillChange.send()
        storage = value
    }

    @StripTap var onStart: (() -> Void)?
    @StripTap var onFinish: (() -> Void)?
    @StripTap var onCancel: (() -> Void)?
    @StripAction var onLanguageChanged: ((TranscriptionLanguage) -> Void)?
    @StripAction var onStyleChanged: ((WritingStyle) -> Void)?
    @StripTap var onGlobe: (() -> Void)?
    @StripTap var onOpenSettings: (() -> Void)?
    @StripTap var onFavouriteLanguage: (() -> Void)?
    @StripAction var onPanelVisibilityChanged: ((Bool) -> Void)?
    @StripAction var onVocaPhoneRunningChanged: ((Bool) -> Void)?
    var onCandidate: ((TypingCandidate) -> Void)? {
        get { typing.onCandidate }
        set { typing.onCandidate = newValue }
    }
    var onPaste: ((String) -> Void)? {
        get { typing.onPaste }
        set { typing.onPaste = newValue }
    }
    var onPasteUnavailable: (() -> Void)? {
        get { typing.onPasteUnavailable }
        set { typing.onPasteUnavailable = newValue }
    }
    /// Whatever the trailing button means right now.
    @StripTap var onPrimary: (() -> Void)?
    /// Push to talk: the trailing button held still for
    /// `PushToTalk.holdDelay`, and released. Return whether the hold started a
    /// dictation; the lift after a hold never also counts as a tap.
    @StripTap var onHoldBegan: (() -> Bool)?
    @StripTap var onHoldEnded: (() -> Void)?
    /// The trailing button slid more than `PushToTalk.slideDistance` before
    /// the hold fired: the styles open instead.
    @StripTap var onSlideMenu: (() -> Void)?
    /// Set when a hold took over the press, so the tap that ends it is eaten.
    fileprivate var holdOwnsPress = false
    fileprivate var holdFired = false
    fileprivate var slideFired = false

    /// The finger lifted somewhere the button could not see it — the session
    /// starting swaps the row, and the button with its gestures, for another.
    /// Forgets the press so the next tap is a tap.
    func endPressTracking() {
        holdFired = false
        slideFired = false
        holdOwnsPress = false
    }

    init() {}

    func appendMeterLevels(_ levels: [Float]) { meter.append(levels) }

    /// Ends the reading without ending the picture. See ``MeterState/hold()``.
    func holdMeterLevels() { meter.hold() }

    func clearMeterLevels() { meter.clear() }

    /// Re-reads both preferences.
    ///
    /// They live in the App Group, and the app's own Settings screen writes the
    /// same two keys — so a language changed in the app while the keyboard was
    /// on screen has to land here, or the line under the waveform starts naming
    /// a setting that is no longer in force.

    func refreshPreferences() {
        language = KeyboardPreferences.effectiveTranscriptionLanguage
        style = KeyboardPreferences.writingStyle(for: styleKind)
        refreshFavouriteLanguage()
        usesCompactControls = KeyboardPreferences.compactControlsEnabled
        refreshQuickDictationReadiness()
    }

    /// Re-reads the language switch. Both the app's Settings and the switch
    /// itself write what it shows.
    func refreshFavouriteLanguage() {
        let favourites = FavouriteLanguages.stored
        guard FavouriteLanguages.isShown(favourites, onDevice: LocalTranscriptionPreferences.enabled) else {
            favouriteLanguageLabel = nil
            return
        }
        let current = KeyboardPreferences.effectiveTranscriptionLanguage
        let index = FavouriteLanguages.currentIndex(
            favourites,
            language: current.rawValue,
            modelID: LocalTranscriptionPreferences.modelIdentifier
        ).map { $0 + 1 } ?? 0
        let upcoming = favourites[index % favourites.count]
        favouriteLanguageNext = TranscriptionLanguage(rawValue: upcoming.language)?.displayName ?? upcoming.language
        favouriteLanguageLabel = FavouriteLanguages.label(current.rawValue)
    }

    func refreshQuickDictationReadiness(at now: Date = Date()) {
        let availability = try? SharedStore.shared.loadQuickDictationAvailability()
        quickDictationReady = availability?.isReady(at: now) == true
    }

    func refreshDashboard(at now: Date = Date()) {
        refreshQuickDictationReadiness(at: now)
        usageStats = UsageStatsStore.shared.current()
    }

    /// Opens a panel over the keys, or closes whichever is open with `nil`.
    ///
    /// The controller only hears when the keys are covered or uncovered, not
    /// when one panel replaces another: going from the dashboard to the
    /// language picker must not flash the keys in between.
    func present(_ panel: SurfacePanel?, returningTo previous: SurfacePanel? = nil) {
        panelToReturnTo = panel == nil ? nil : previous
        guard presentedPanel != panel else { return }
        let leaving = presentedPanel
        let wasCovering = presentedPanel != nil
        presentedPanel = panel
        if leaving == .language, panel != .language {
            frozenLanguageShortcuts = nil
            recentsBeforeLanguagePick = nil
        }
        if panel == .language, frozenLanguageShortcuts == nil {
            frozenLanguageShortcuts = liveLanguageShortcuts
            recentsBeforeLanguagePick = KeyboardPreferences.recentTranscriptionLanguages
        }
        if wasCovering != (panel != nil) {
            onPanelVisibilityChanged?(panel != nil)
        }
    }

    /// Leaves a picker: back to the panel it came from, or to the keys.
    func dismissPanel() {
        present(panelToReturnTo)
    }

    var panelReturnsToPrevious: Bool { panelToReturnTo != nil }

    /// The dashboard's VocaPhone switch: on opens VocaPhone, off closes it the
    /// way the app switcher does. It says whether VocaPhone is running, not
    /// whether Quick Dictation is enabled: off leaves that setting and its
    /// duration alone, so the next launch from Start arms the same window.
    @MainActor
    func setVocaPhoneRunning(_ running: Bool) {
        guard quickDictationReady != running else { return }
        quickDictationReady = running
        onVocaPhoneRunningChanged?(running)
        if !running {
            present(nil)
        }
    }

    /// Persists the choice, exactly as the dictation bar's own menu does.
    ///
    /// `effectiveTranscriptionLanguage` rather than the raw choice: a language
    /// the loaded model cannot be asked for resolves back to Automatic, and the
    /// line under the waveform must say what will actually happen.
    func select(language newLanguage: TranscriptionLanguage) {
        KeyboardPreferences.transcriptionLanguage = newLanguage
        language = KeyboardPreferences.effectiveTranscriptionLanguage
        if let recentsBeforeLanguagePick {
            KeyboardPreferences.recentTranscriptionLanguages = recentsBeforeLanguagePick
        }
        KeyboardPreferences.noteTranscriptionLanguageUse(language)
        onLanguageChanged?(newLanguage)
        if !usesCompactControls { dismissPanel() }
    }

    func select(style newStyle: WritingStyle) {
        KeyboardPreferences.pickWritingStyle(newStyle, for: styleKind)
        style = newStyle
        onStyleChanged?(newStyle)
        if !usesCompactControls { dismissPanel() }
    }

    /// Automatic, then the languages this person actually uses, then the rest.
    ///
    /// The shortcuts are filtered by what the loaded model can be asked for: a
    /// greyed-out row is worse than no row when only about five of them fit.
    var languageShortcuts: [TranscriptionLanguage] {
        frozenLanguageShortcuts ?? liveLanguageShortcuts
    }

    private var liveLanguageShortcuts: [TranscriptionLanguage] {
        let modelLanguages = KeyboardPreferences.activeModelLanguages
        let recents = KeyboardPreferences.recentTranscriptionLanguages.filter {
            $0 != .automatic
                && ModelLanguageSupport.isSelectable($0, modelLanguages: modelLanguages)
        }
        var shortcuts: [TranscriptionLanguage] = [.automatic] + recents
        // The current selection always deserves a row, even if it was never
        // recorded as recent: it is the one entry being looked for.
        if language != .automatic, !shortcuts.contains(language) {
            shortcuts.append(language)
        }
        return shortcuts
    }

    var remainingLanguages: [TranscriptionLanguage] {
        let shortcuts = Set(languageShortcuts)
        return TranscriptionLanguage.allCases.filter { !shortcuts.contains($0) }
    }

    func isSelectable(_ candidate: TranscriptionLanguage) -> Bool {
        ModelLanguageSupport.isSelectable(
            candidate,
            modelLanguages: KeyboardPreferences.activeModelLanguages
        )
    }
}

/// What can stand over the keys in place of a recording.
enum SurfacePanel: Equatable, Sendable {
    /// Local usage stats, from the compact row's menu.
    case dashboard
    /// Writing styles. In the keyboard rather than in a system menu: a menu
    /// inside a keyboard extension is squeezed into the keyboard's frame and
    /// animates on the host app's render server, and it felt like it.
    case style
    /// Dictation languages, for the same reason.
    case language
    /// Writing check: every suggestion, with its reason, in place of the keys.
    case writing
    /// Clipboard history: recent text clips, from More.
    case clipboard
}

/// How large a dashboard page is drawn. In landscape there is about 90 pt for
/// it, and at the portrait sizes its last line was cut off. An iPhone with a
/// Home button also has the globe row under it, which leaves about 26 pt: one
/// line, with the number beside what it counts.
struct DashboardFit: Equatable {
    /// The two lines of text, 13 pt and 15 pt.
    static let textHeight: CGFloat = 34
    let spacing: CGFloat
    let top: CGFloat
    let number: CGFloat
    let isOneLine: Bool

    /// What a page takes at these sizes.
    var height: CGFloat {
        let digits = number * 1.2
        return isOneLine ? digits : Self.textHeight + digits + spacing * 2 + top
    }

    init(height: CGFloat) {
        isOneLine = height < 72
        guard !isOneLine else {
            spacing = 0
            top = 0
            number = min(28, max(14, (height / 1.2).rounded(.down)))
            return
        }
        let isShort = height < 140
        spacing = isShort ? 3 : 10
        top = isShort ? 2 : 8
        let room = height - Self.textHeight - spacing * 2 - top
        number = min(62, max(24, (room / 1.2).rounded(.down)))
    }
}

/// The honest, local-only numbers the compact keyboard dashboard can show.
/// There is deliberately no percentile or made-up equivalent such as "cover
/// letters": the store knows words, sessions, speaking time and streaks, and
/// the keyboard says only what it knows.
enum CompactDashboardPage: Int, CaseIterable, Identifiable, Sendable {
    case words
    case sessions
    case streak
    case speed

    var id: Int { rawValue }

    func value(for stats: UsageStats, now: Date = Date()) -> String {
        switch self {
        case .words:
            return stats.totalWords.formatted(.number.grouping(.automatic))
        case .sessions:
            return stats.totalDictations.formatted(.number.grouping(.automatic))
        case .streak:
            return stats.currentStreak(at: now).formatted()
        case .speed:
            return Int(stats.averageWordsPerMinute.rounded()).formatted()
        }
    }

    func label(for stats: UsageStats, now: Date = Date()) -> String {
        switch self {
        case .words: return "Words dictated"
        case .sessions: return "Dictations"
        case .streak:
            let days = stats.currentStreak(at: now)
            return "\(days == 1 ? "Day" : "Days") in your current streak"
        case .speed: return "Average WPM"
        }
    }

    func detail(for stats: UsageStats) -> String {
        switch self {
        case .words:
            let count = stats.totalDictations
            return "Across \(count.formatted()) completed \(count == 1 ? "dictation" : "dictations")"
        case .sessions: return "Completed with vocaphone"
        case .streak:
            return "Best streak: \(stats.bestStreak) \(stats.bestStreak == 1 ? "day" : "days")"
        case .speed: return "Based on recorded speaking time"
        }
    }
}

/// The bars' own state, so a microphone level does not redraw a keyboard.
final class MeterState: ObservableObject {
    /// The last few seconds of measured levels, oldest first.
    @Published private(set) var levels: [Float] = []
    /// Every level appended since the last ``clear()``, trimmed or not. The
    /// bars play levels back one at a time, and this is how they tell the
    /// levels they have already played from the ones that just arrived.
    private(set) var appendedCount = 0
    /// Bumped by ``clear()``, so the bars start a new session from nothing
    /// rather than easing out of the last one.
    private(set) var epoch = 0

    /// Enough for the bars on screen and a little history: a keyboard that has
    /// been recording for a minute must not be carrying a minute of numbers.
    private static let capacity = 60

    func append(_ newLevels: [Float]) {
        guard !newLevels.isEmpty else { return }
        var next = levels + newLevels
        if next.count > Self.capacity { next.removeFirst(next.count - Self.capacity) }
        appendedCount += newLevels.count
        levels = next
    }

    /// Stops reading, and keeps what was read.
    ///
    /// Called the moment a recording ends, which is also the moment the bars are
    /// meant to hold the shape the voice left them in. Emptying the array made
    /// them collapse to a flat line instead — the opposite of holding a shape,
    /// and the thing anybody watching would notice first.
    func hold() {}

    /// Starts again from nothing. Only a new session does this.
    func clear() {
        guard !levels.isEmpty else { return }
        appendedCount = 0
        epoch += 1
        levels = []
    }
}

/// The suggestion row's own state, so a keystroke does not redraw a keyboard.
final class TypingRowState: ObservableObject, StripActing {
    var settleHeldKeys: (() -> Void)?
    private var storedCandidates: [TypingCandidate] = []
    var candidates: [TypingCandidate] {
        get { storedCandidates }
        set {
            guard storedCandidates != newValue else { return }
            // One set of words in equal cells for another, which is what a
            // letter does: the cells take it themselves (``CandidateCells``).
            if CandidateRowLayout.usesEqualCells(storedCandidates), CandidateRowLayout.usesEqualCells(newValue) {
                storedCandidates = newValue
                cellChanges.send(newValue)
            } else {
                change(&storedCandidates, to: newValue)
            }
        }
    }
    /// The words that replace others without a change of layout.
    let cellChanges = PassthroughSubject<[TypingCandidate], Never>()
    /// The theme, assigned on every render whether or not it moved.
    private var storedIsDark = false
    var isDark: Bool {
        get { storedIsDark }
        set { change(&storedIsDark, to: newValue) }
    }

    /// Announces a change only when there is one. See the same method on
    /// ``DictationSurfaceState`` for what this costs when it is missing.
    private func change<T: Equatable>(_ storage: inout T, to value: T) {
        guard storage != value else { return }
        objectWillChange.send()
        storage = value
    }
    @StripAction var onCandidate: ((TypingCandidate) -> Void)?
    /// A word chip was held, or VoiceOver's "Don't suggest" action was used:
    /// never suggest that word again.
    @StripAction var onBlock: ((TypingCandidate) -> Void)?
    /// The chip a hold just blocked, so the lift that ends the hold is not
    /// also taken as a tap that inserts the word. By identity rather than a
    /// flag: the blocked chip usually leaves the row before the finger does,
    /// and a flag nobody consumed would eat the next tap on another word.
    var blockedByHold: String?
    /// The text the system paste button handed over, after the user's tap.
    @StripAction var onPaste: ((String) -> Void)?
    /// Paste was tapped while iOS keeps the clipboard from this keyboard.
    @StripTap var onPasteUnavailable: (() -> Void)?
    var hapticsEnabled = true
    /// Choosing a suggestion is the one thing on this surface that buzzes: the
    /// word simply appears in somebody else's text field, with nothing else to
    /// confirm it. Through ``KeyboardHaptics`` so the engine is prepared and
    /// Full Access is honoured — see the note on the surface's own `tap()`.
    @MainActor
    func tap() {
        KeyboardHaptics.shared.controlTapped()
    }
}

// MARK: - DictationSurfaceView

/// The surface, or nothing once the keyboard it belongs to is gone.
struct DictationSurfaceRoot: View {
    let state: DictationSurfaceState?

    var body: some View {
        if let state { DictationSurfaceView(state: state) }
    }
}

extension UIHostingController<DictationSurfaceRoot> {
    /// Empties a keyboard that is going away. SwiftUI's hosting view holds
    /// itself through its own graph, and UIKit's backdrop for an input view
    /// holds the root: both outlive the controller, so neither may still have
    /// the keyboard in it.
    func letGo(ofKeyboardIn root: UIView?) {
        rootView = DictationSurfaceRoot(state: nil)
        view.removeFromSuperview()
        view.layoutIfNeeded()
        root?.subviews.forEach { $0.removeFromSuperview() }
    }
}

struct DictationSurfaceView: View {
    @ObservedObject var state: DictationSurfaceState
    @Namespace private var animationNamespace
    /// Layout springs stay off until the first real frame has landed. The
    /// keyboard restores a session in `viewDidLoad`; animating idle into
    /// recording is the blink after swiping back from vocaphone.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var layoutAnimationEnabled = false
    @State private var selectedDashboardPage = CompactDashboardPage.words
    /// How far the finger has pulled the dashboard strip. Springs back with
    /// the same curve the page change uses, so letting go is one motion.
    @GestureState(resetTransaction: Transaction(animation: DictationSurfaceView.dashboardPageAnimation))
    private var dashboardDrag: CGFloat = 0
    private static let dashboardPageAnimation = Animation.spring(response: 0.34, dampingFraction: 0.86)


    /// A landscape iPhone's strip is taller than a portrait one's, and its
    /// controls grow with it.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var isNarrow = false
    private var strip: SurfaceStripMetrics {
        SurfaceStripMetrics(isCompactHeight: verticalSizeClass == .compact, isNarrow: isNarrow)
    }
    /// What a round control on the strip is drawn at.
    private var buttonDiameter: CGFloat { strip.controlHeight }
    /// While a session holds the keyboard there are no keys under the row, so
    /// Cancel and Finish are the full 44 pt the rest of the product uses.
    private var sessionDiameter: CGFloat { max(buttonDiameter, SurfaceStripMetrics.minimumTouch) }
    /// The row's cells already hold 4 pt of air beside each circle, so this
    /// puts the circles where a 6 pt inset had them.
    private static let sideInset: CGFloat = 2
    /// Glyphs at the toolbar's own weight and size, for the same reason.
    private static let glyphSize: CGFloat = 18
    /// Wider than the 44pt circle so the idle control reads as the row's one
    /// action. Fixed, so swapping the glyph does not move it under the thumb.
    private static let compactActionWidth: CGFloat = 116
    init(state: DictationSurfaceState) {
        self.state = state
    }

    private var isRecording: Bool {
        state.state == .recording
    }

    /// Recording is over and the transcript is not back yet.
    ///
    /// This is a phase of the same surface, not a different screen. Handing the
    /// session back to another layout the instant the check is tapped throws
    /// away the one thing the person is watching — and they tapped it half a
    /// second ago.
    private var isWorking: Bool {
        switch state.state {
        case .launchingApp, .awaitingReturn: true
        case .finalizing, .uploading, .transcribing: true
        default: false
        }
    }

    /// The one line under the middle of the surface.
    private var centerText: String {
        if let notice = state.notice, !isRecording { return notice }
        if let message = state.centerMessage, !isRecording { return message }
        if isWorking { return workingTitle }
        return "\(state.language.displayName) • \(state.style.displayName)"
    }

    /// What the wait is called. Starting and finishing are both waits, and both
    /// are this surface holding still — but they are not the same wait, and a
    /// surface that said "Transcribing" before a word was spoken would be
    /// lying about which one it is.
    private var workingTitle: String {
        switch state.state {
        case .launchingApp, .awaitingReturn: "Starting"
        default: "Transcribing"
        }
    }

    /// A state the surface has to explain rather than just offer: a failure, a
    /// transcript waiting to go in, a field that went away.
    private var hasMessage: Bool { state.centerMessage != nil }

    /// Whether a dictation session owns the full keyboard surface.
    private var sessionIsOpen: Bool { isRecording || isWorking || hasMessage }

    /// A panel — the dashboard or a picker — is another deliberate expansion of
    /// the same surface, but never competes with a live session or a recovery
    /// message.
    private var isOpen: Bool { sessionIsOpen || state.presentedPanel != nil }

    /// Typing, with something to offer. The two menu buttons collapse into one
    /// so the row they were using becomes the suggestions — which is what the
    /// hand needs while typing, and the menus are one tap away in it.
    private var isSuggesting: Bool { !isOpen && state.hasCandidates }

    private var surfaceSpring: Animation {
        .spring(response: state.animationResponse, dampingFraction: state.animationDamping)
    }

    var body: some View {
        // Counts what SwiftUI actually rebuilt. A keystroke changes three
        // chips; if the whole surface re-evaluates with them, the cost is the
        // surface, not the row, and no amount of trimming the row will move it.
        let _ = TouchTrace.note("      body surface")
        VStack(spacing: 0) {
            // Top Controls Bar (Top row of both Idle and Recording)
            controlsRow
            // No fixed height. `GlassEffectContainer` lays out taller than its
            // content — it reserves room for the glass to spill and merge — and
            // pinning the row to 44 pt made that surplus appear as space above
            // and below the buttons, which is what pushed them off the top.
            // The row is the first thing in the stack; that is what puts it at
            // the top, not a height.

            Group {
            if let panel = state.presentedPanel, !sessionIsOpen {
                panelContent(panel)
                    .padding(.top, 8)
            } else if sessionIsOpen {
                Spacer(minLength: 0)

                // Center Waveform and Subtitle
                VStack(spacing: 16) {
                    if hasMessage, !isRecording, !isWorking {
                        // Nothing to meter: the bars would be decoration on top
                        // of a sentence the reader needs to actually read.
                        EmptyView()
                    } else {
                        // One waveform across both phases, not two swapped for
                        // one another. Two of them are two identities to
                        // SwiftUI: it removes one and inserts the other, and
                        // the row relaxes and re-expands around the gap. What
                        // changes on finishing is the *input* — the bars are
                        // held, because there is no audio any more and bars
                        // that kept moving would say the microphone is open.
                        // The wrapper is the same in both phases, so the
                        // waveform keeps its identity across them.
                        VStack(spacing: 4) {
                            LiveWaveformBars(
                                state: state.meter,
                                isHeld: isWorking,
                                tint: isWorking
                                    ? dashboardAccent.opacity(0.35)
                                    : dashboardAccent
                            )
                            .frame(height: 48)

                            if isRecording, let start = state.recordingStartedAt {
                                // The system ticks it, so the surface is not
                                // rebuilt once a second to move a clock.
                                Text(timerInterval: start...Date.distantFuture, countsDown: false)
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(dashboardAccent)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityLabel("Recording time")
                            }
                        }
                    }

                    if isRecording, let live = state.liveTranscript {
                        // The latest words, not the first: the line follows the
                        // speaker, so it is cut at the front.
                        Text(live)
                            .frame(maxWidth: .infinity)
                            .font(.system(size: 15, weight: .regular))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .truncationMode(.head)
                            .padding(.horizontal, 24)
                            .foregroundStyle(state.isDark ? Color(white: 0.8) : Color(white: 0.3))
                            .frame(minHeight: 20)
                            .accessibilityLabel("Heard so far: \(live)")
                    } else {
                        ScrollView {
                            Text(centerText)
                                .frame(maxWidth: .infinity)
                                .font(.system(size: 15, weight: .regular))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 24)
                                .foregroundStyle(state.isDark ? Color(white: 0.65) : Color(white: 0.45))
                                // A reserved line, so swapping one sentence for another
                                // does not resize the block the waveform is sitting on.
                                // "Automatic • Clean" and "Transcribing" are not the
                                // same width, and without this the row re-centres
                                // around the difference.
                                .frame(minHeight: 20)
                                .animation(nil, value: centerText)
                        }
                        .frame(maxHeight: hasMessage && !isWorking ? 140 : 40)
                    }
                }
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.88).combined(with: .opacity),
                    removal: .opacity
                ))

                Spacer()

                // Bottom row for system globe key if needed
                if state.showsGlobeKey {
                    HStack {
                        Button {
                            state.onGlobe?()
                        } label: {
                            Image(systemName: "globe")
                                .font(.system(size: 20))
                                .foregroundStyle(state.isDark ? Color.white : Color.primary)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Next keyboard")
                        Spacer()
                    }
                    .transition(.opacity)
                }
            } else {
                Spacer(minLength: 0)
            }
            }
            // Opening and closing fade the panel in over the keys' room, which
            // the controller now hands over in one frame. Panel-to-panel still
            // must not animate. `.id` plus a parent animation kept the outgoing
            // TabView and the incoming picker both alive for the transition,
            // which is how this extension walked into jetsam while flipping
            // language and style. The inner modifier wins only when visibility
            // itself changed.
            .animation(
                layoutAnimationEnabled ? .easeOut(duration: 0.2) : nil,
                value: state.presentedPanel != nil
            )
            .animation(nil, value: state.presentedPanel)
            .animation(layoutAnimationEnabled ? surfaceSpring : nil, value: sessionIsOpen)
        }
        // The air above and below the controls is inside their own cells
        // (``StripCell``), where it is part of the touch target.
        .padding(.horizontal, Self.sideInset)
        .onAppear {
            state.refreshPreferences()
            DispatchQueue.main.async { layoutAnimationEnabled = true }
        }
        // Hung from the top. The controls are in the same place in every phase,
        // which is the point of keeping one surface: the finger that just
        // tapped the check knows where Cancel is without looking for it.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Recording and suggestions still use the lab spring. Opening the
        // menu must not: that spring was interpolating the menu button into
        // the close control and stretching the toggle as it arrived.
        .animation(layoutAnimationEnabled ? surfaceSpring : nil, value: isWorking)
        // Suggestions arriving or leaving do not animate: they are there
        // with the letter that brought them.
        .animation(nil, value: isSuggesting)
        .onChange(of: sessionIsOpen) { _, open in
            if open { state.present(nil) }
        }
        .onGeometryChange(for: Bool.self) { SurfaceStripMetrics.isNarrow($0.size.width) } action: { isNarrow = $0 }
        .coordinateSpace(.named(StripButtons.space))
        .environment(\.stripButtons, state.stripButtons)
    }

    // MARK: - Controls Row

    /// Whether the action button stands in the middle of the row.
    ///
    /// Only with nothing typed and no session running. Once there are
    /// suggestions they take the middle; once a session is open the row has
    /// cancel on one end and finish on the other.
    ///
    /// Suggestions are checked as well as the latch: next-word predictions
    /// after a dictation or an emoji arrive without a keystroke, and a centred
    /// Start would sit on top of them.
    private var centresAction: Bool {
        state.usesCompactControls
            && state.presentedPanel == nil
            && !sessionIsOpen
            && !state.hasTypedThisSession
            && !state.hasCandidates
            && state.notice == nil
    }

    @ViewBuilder
    private var controlsRow: some View {
        if state.usesCompactControls, !sessionIsOpen {
            compactControlsRow
        } else if let panel = state.presentedPanel, !sessionIsOpen {
            switch panel {
            case .dashboard: compactControlsRow
            case .style: pickerControlsRow(title: state.styleKind?.displayName ?? "Writing style")
            case .language: pickerControlsRow(title: "Dictation language")
            case .writing: pickerControlsRow(title: "Writing check")
            case .clipboard: pickerControlsRow(title: "Clipboard")
            }
        } else {
            standardControlsRow
        }
    }

    private var standardControlsRow: some View {
        HStack(spacing: 0) {
            leadingGlassContainer
            if !isOpen, state.showsWritingButton {
                writingButton
            }
            // A passing message outranks the suggestions for its few seconds:
            // it is the answer to something just tapped, and the words come
            // back on the next keystroke anyway.
            if !isOpen, let notice = state.notice {
                noticeLine(notice)
            } else if isSuggesting {
                CandidateRow(state: state.typing, strip: strip)
            } else {
                Spacer()
            }
            if !isOpen {
                favouriteLanguageButton
            }
            trailingActionButton
        }
        // The words in the middle give way; the buttons at the ends do not.
        .frame(minHeight: strip.height)
    }

    /// One passing line where the suggestions would be. Two lines at most and
    /// a little smaller than a candidate, so it reads as a remark rather than
    /// as something to tap.
    private func noticeLine(_ notice: String) -> some View {
        HStack(spacing: 8) {
            Text(notice)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(controlForeground.opacity(0.75))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action = state.noticeAction {
                Button {
                    state.performNoticeAction()
                } label: {
                    Text(action.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(controlForeground)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 14)
                        .frame(height: strip.controlHeight)
                        .modifier(GlassCapsuleModifier())
                        .modifier(StripCell(strip: strip))
                        .stripButton("Notice action")
                }
                // The default style draws a pill of its own, larger than the
                // strip, when Button Shapes is on.
                .buttonStyle(.plain)
            }
        }
        .transition(.opacity)
    }

    /// Menu on the leading edge, microphone on the trailing. Writing style
    /// sits next to language inside the menu, the same way the globe does.
    ///
    /// Idle and the dashboard are the same row so the leading glass keeps its
    /// identity. Swapping two rows made the menu interpolate into the close
    /// control and dragged the toggle along with that spring.
    private var compactControlsRow: some View {
        ZStack {
            if centresAction {
                compactTrailingActionButton
            }
            HStack(spacing: 0) {
                compactMenuButton
                if state.presentedPanel != nil {
                    Spacer(minLength: 0)
                    compactTrailingChromeGlass
                    Color.clear
                        .frame(
                            width: CompactRunningSwitch.intrinsicSize.width,
                            height: buttonDiameter
                        )
                        .padding(.trailing, strip.sideAir)
                        .id("compactSwitchSlot")
                        .accessibilityHidden(true)
                } else {
                    if state.showsWritingButton {
                        writingButton
                    }
                    // Candidates swap with the spacer only. The action stays
                    // in this trailing slot so appearing predictions do not
                    // destroy and recreate the glass.
                    if let notice = state.notice {
                        noticeLine(notice)
                    } else if isSuggesting {
                        CandidateRow(state: state.typing, strip: strip)
                    } else {
                        Spacer()
                    }
                    favouriteLanguageButton
                    if !centresAction {
                        compactTrailingActionButton
                    }
                }
            }
        }
        // Slide only centre → corner. Coming back centred on a new field
        // must not animate, or Start jumps.
        .animation(
            layoutAnimationEnabled && !centresAction ? .snappy(duration: 0.24) : nil,
            value: centresAction
        )
        // Mounted for the life of the row so an already-on switch is not
        // created on menu open. Parked off the trailing edge when closed —
        // sitting on `.leading` covered the More button and left a hole.
        .overlay(alignment: .trailing) {
            compactVocaPhoneToggle
                .padding(.trailing, strip.sideAir)
                .opacity(state.presentedPanel != nil ? 1 : 0)
                .allowsHitTesting(state.presentedPanel != nil)
                .offset(x: state.presentedPanel != nil ? 0 : 280)
        }
        .animation(nil, value: state.presentedPanel)
        .animation(nil, value: state.quickDictationReady)
    }

    /// Writing check's button. Observes the panel's model only, so a new
    /// report redraws the button and not the surface.
    private var writingButton: some View {
        WritingCheckButton(
            model: state.writing,
            isDark: state.isDark,
            foreground: controlForeground,
            strip: strip
        )
        // A fade, not a grow: a button caught part way through growing in is
        // a button drawn too small.
        .transition(.opacity)
    }

    /// The language switch (#422): the current dictation language as a code,
    /// beside the microphone. Only while nothing is recording or open — a
    /// switch mid-dictation would change nothing — and only once there are two
    /// favourites to switch between.
    @ViewBuilder
    private var favouriteLanguageButton: some View {
        if let label = state.favouriteLanguageLabel, !sessionIsOpen {
            Button {
                state.onFavouriteLanguage?()
            } label: {
                Text(label)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(controlForeground)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, strip.labelAir)
                    .frame(minWidth: buttonDiameter, minHeight: buttonDiameter)
                    .modifier(GlassCapsuleModifier())
                    .modifier(StripCell(strip: strip))
                    .stripButton("Favourite language")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dictation language, \(state.language.displayName)")
            .accessibilityHint("Switches to \(state.favouriteLanguageNext)")
            .transition(.opacity)
        }
    }

    private var dashboardSettingsButton: some View {
        Button {
            state.onOpenSettings?()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: Self.glyphSize, weight: .semibold))
                .foregroundStyle(controlForeground)
                .frame(width: buttonDiameter, height: buttonDiameter)
                .modifier(GlassButtonModifier(id: "dashboardSettings", namespace: animationNamespace))
                .modifier(StripCell(strip: strip))
                .stripButton("Settings")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open vocaphone settings")
    }

    private var compactVocaPhoneToggle: some View {
        CompactRunningSwitch(
            isOn: state.quickDictationReady,
            isVisible: state.presentedPanel != nil,
            onColor: BrandPalette.accent(isDark: state.isDark),
            onChange: { state.setVocaPhoneRunning($0) }
        )
        .frame(
            width: CompactRunningSwitch.intrinsicSize.width,
            height: CompactRunningSwitch.intrinsicSize.height
        )
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
        .accessibilityHidden(state.presentedPanel == nil)
    }

    private var compactDashboard: some View {
        VStack(spacing: 0) {
            editToolbar
                .padding(.bottom, 4)
            GeometryReader { proxy in
                dashboardPager(size: proxy.size)
            }
            .clipped()

            // Each 7-point dot answers a 15 × 32 point target, which keeps the
            // dots 15 points apart as before. The negative padding gives the
            // extra height back so the dashboard lays out as it did.
            HStack(spacing: 0) {
                ForEach(CompactDashboardPage.allCases) { page in
                    Button {
                        withAnimation(Self.dashboardPageAnimation) {
                            selectedDashboardPage = page
                        }
                    } label: {
                        Circle()
                            .fill(controlForeground.opacity(page == selectedDashboardPage ? 0.9 : 0.25))
                            .frame(width: 7, height: 7)
                            .frame(width: 15, height: 32)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(page.label(for: state.usageStats))
                }
            }
            .padding(.vertical, -12.5)
            .padding(.bottom, 6)

            panelGlobeRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(panelTransition)
        .onAppear { state.refreshDashboard() }
    }

    /// Every page side by side, moved as one strip.
    ///
    /// The page used to be swapped when the finger lifted, so a swipe read as
    /// the number changing under it in one frame. Now the strip follows the
    /// finger and a spring settles it on a page.
    private func dashboardPager(size: CGSize) -> some View {
        let offset = -CGFloat(selectedDashboardPage.rawValue) * size.width + dashboardDrag
        return HStack(spacing: 0) {
            ForEach(CompactDashboardPage.allCases) { page in
                dashboardPage(page, fit: DashboardFit(height: size.height))
                    .padding(.horizontal, 24)
                    .padding(.top, DashboardFit(height: size.height).top)
                    .frame(width: size.width, height: size.height)
                    .accessibilityHidden(page != selectedDashboardPage)
            }
        }
        .offset(x: offset)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .contentShape(.rect)
        .gesture(dashboardSwipe(pageWidth: size.width))
    }

    /// The edit row: the clipboard, Undo, Cut, Copy, Paste, and the
    /// one-handed keyboard. In More rather than above the keys, so it costs
    /// the keyboard no height. No Select All: a keyboard has no way to select.
    private var editToolbar: some View {
        let edit = state.editAvailability
        return HStack(spacing: 0) {
            if edit.showsClipboard {
                editButton("doc.on.clipboard", label: "Clipboard history", action: .clipboard)
            }
            editButton("arrow.uturn.backward", label: "Undo", action: .undo, enabled: edit.canUndo)
            editButton("scissors", label: "Cut", action: .cut, enabled: edit.canCutOrCopy)
            editButton("doc.on.doc", label: "Copy", action: .copy, enabled: edit.canCutOrCopy)
            if edit.hasFullAccess {
                // The system's own control, as on the strip: the clipboard is
                // handed over on this tap only, so iOS asks nothing.
                // It is opaque and exactly the circle's size, so it covers
                // the circle: over a smaller, translucent pill the circle
                // showed as a second border.
                SystemPasteControl(
                    displayMode: .iconOnly,
                    foreground: keyPalette.keyForeground,
                    background: keyPalette.opaqueKey,
                    height: Self.editButtonSize
                ) { state.onPaste?($0) } onUnavailable: { state.onPasteUnavailable?() }
                .frame(width: Self.editButtonSize, height: Self.editButtonSize)
                .background { editCircle }
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Paste")
            }
            if edit.offersOneHanded {
                editButton(
                    edit.oneHanded == .right ? "keyboard.onehanded.left" : "keyboard.onehanded.right",
                    label: edit.oneHanded == .right ? "One-handed keyboard, left" : "One-handed keyboard, right",
                    action: .oneHanded(edit.oneHanded == .right ? .left : .right)
                )
                if edit.oneHanded != .off {
                    editButton("keyboard", label: "Full-width keyboard", action: .oneHanded(.off))
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private func editButton(
        _ symbol: String,
        label: String,
        action: KeyboardEditAction,
        enabled: Bool = true
    ) -> some View {
        Button {
            state.onEditAction?(action)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(controlForeground)
                .frame(width: Self.editButtonSize, height: Self.editButtonSize)
                .background { editCircle }
                .contentShape(Circle())
        }
        .buttonStyle(PickerTileButtonStyle())
        // Each circle centred in an equal share of the row, so the gaps
        // between them are even however many the field allows.
        .frame(maxWidth: .infinity)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private static let editButtonSize: CGFloat = 44

    /// The edit row's shape: a circle in the key colour, with the keys' own
    /// shadow so it reads as something to press, not a box.
    private var editCircle: some View {
        Circle()
            .fill(Color(keyPalette.standardKey))
            .shadow(color: .black.opacity(state.isDark ? 0.35 : 0.18), radius: 0, x: 0, y: 1)
    }

    private func dashboardPage(_ page: CompactDashboardPage, fit: DashboardFit) -> some View {
        Group {
            if fit.isOneLine {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    dashboardNumber(page, size: fit.number)
                    dashboardLabel(page).lineLimit(1)
                }
            } else {
                VStack(spacing: fit.spacing) {
                    dashboardLabel(page)
                    dashboardNumber(page, size: fit.number)
                    Text(page.detail(for: state.usageStats))
                        .font(.system(size: 15, weight: .medium))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(controlForeground.opacity(0.72))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func dashboardLabel(_ page: CompactDashboardPage) -> some View {
        Text(page.label(for: state.usageStats))
            .font(.system(size: 13, weight: .bold))
            .tracking(1.4)
            .textCase(.uppercase)
            .foregroundStyle(controlForeground.opacity(0.62))
    }

    private func dashboardNumber(_ page: CompactDashboardPage, size: CGFloat) -> some View {
        Text(page.value(for: state.usageStats))
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .minimumScaleFactor(0.65)
            .lineLimit(1)
            .foregroundStyle(dashboardAccent)
    }

    private func dashboardSwipe(pageWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($dashboardDrag) { value, drag, _ in
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height) else { return }
                let index = selectedDashboardPage.rawValue
                let pastEdge = (index == 0 && dx > 0)
                    || (index == CompactDashboardPage.allCases.count - 1 && dx < 0)
                // Past the first or last page the strip gives a little and
                // springs back, rather than stopping dead.
                drag = pastEdge ? dx / 3 : dx
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                // The predicted end counts a flick as well as a long drag.
                let travel = value.predictedEndTranslation.width
                let pages = CompactDashboardPage.allCases
                var index = selectedDashboardPage.rawValue
                if travel < -pageWidth / 3 {
                    index += 1
                } else if travel > pageWidth / 3 {
                    index -= 1
                }
                let target = pages[min(max(index, 0), pages.count - 1)]
                withAnimation(Self.dashboardPageAnimation) {
                    selectedDashboardPage = target
                }
            }
    }

    private var controlForeground: Color {
        state.isDark ? .white : .black
    }

    private var dashboardAccent: Color {
        Color(BrandPalette.accent(isDark: state.isDark))
    }

    /// The keys' own palette, so a panel standing in their place is made of
    /// the same material rather than of grey rectangles invented for it.
    private var keyPalette: KeyboardPalette { KeyboardPalette(isDark: state.isDark) }

    /// What is legible on an accent fill: white in light, near-black in dark.
    private var onAccent: Color {
        Color(BrandPalette.onAccent.resolvedColor(
            with: UITraitCollection(userInterfaceStyle: state.isDark ? .dark : .light)
        ))
    }

    @ViewBuilder
    private var leadingGlassContainer: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 0) {
                    leadingGlassGroup
                }
            }
        } else {
            HStack(spacing: 0) {
                leadingGlassGroup
            }
        }
    }

    /// Language, style and settings sit with the toggle, not against More.
    @ViewBuilder
    private var compactTrailingChromeGlass: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) {
                compactTrailingChromeButtons
            }
        } else {
            compactTrailingChromeButtons
        }
    }

    private var compactTrailingChromeButtons: some View {
        HStack(spacing: 0) {
            compactLanguageButton
            compactStyleButton
            dashboardSettingsButton
        }
    }

    // MARK: - Leading Glass Buttons

    @ViewBuilder
    private var leadingGlassGroup: some View {
        if isOpen {
            cancelGlassButton
        } else {
            // The only way to Paste and Clipboard history. It has Writing style
            // too: a button for each would leave the words no room.
            compactMenuButton
            languageMenuButton
        }
    }

    /// Three dots, the iOS "more" glyph. The glass is already a circle, so
    /// this is `ellipsis.circle` without nesting two rings. The same glass
    /// becomes the close control — one identity, so two circles do not
    /// interpolate into each other.
    ///
    /// Square hit shapes on these round controls, here and below: a circle
    /// inscribed in the 44-point frame throws away its corners — a fifth of the
    /// target — and the corner is exactly where a thumb reaching across the
    /// keyboard lands. The glass stays round; only the touch area is square.
    private var compactMenuButton: some View {
        let symbol = compactMenuSymbol
        return Button {
            if state.presentedPanel != nil {
                state.dismissPanel()
            } else {
                selectedDashboardPage = .words
                state.present(.dashboard)
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: Self.glyphSize, weight: .semibold))
                .foregroundStyle(controlForeground)
                .contentTransition(.identity)
                .frame(width: buttonDiameter, height: buttonDiameter)
                .modifier(GlassButtonModifier(id: "compactDisclosure", namespace: animationNamespace))
                .modifier(StripCell(strip: strip))
                .stripButton("More")
        }
        .buttonStyle(.plain)
        .animation(nil, value: symbol)
        .accessibilityLabel(compactMenuAccessibilityLabel)
        .accessibilityHint("Writing style, stats, and vocaphone controls")
    }

    /// More on the idle row, close on the dashboard, back on a picker.
    private var compactMenuSymbol: String {
        switch state.presentedPanel {
        case .language, .style: "chevron.left"
        case .dashboard, .writing, .clipboard: "xmark"
        case nil: "ellipsis"
        }
    }

    private var compactMenuAccessibilityLabel: String {
        switch state.presentedPanel {
        case .language, .style: "Back"
        case .dashboard, .writing, .clipboard: "Close"
        case nil: "More"
        }
    }

    private var compactLanguageButton: some View {
        Button {
            state.present(.language, returningTo: .dashboard)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                Text(state.language.shortLabel)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(controlForeground)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(minWidth: buttonDiameter, minHeight: buttonDiameter)
            .modifier(GlassCapsuleModifier())
            .modifier(StripCell(strip: strip))
            .stripButton("Language")
        }
        .buttonStyle(.plain)
        .animation(nil, value: state.language)
        .accessibilityLabel("Transcription language")
        .accessibilityValue(state.language.displayName)
    }

    /// Icon only: the name already lives on the style page.
    private var compactStyleButton: some View {
        Button {
            state.present(.style, returningTo: .dashboard)
        } label: {
            Image(systemName: state.style.symbolName)
                .font(.system(size: Self.glyphSize, weight: .semibold))
                .foregroundStyle(controlForeground)
                .frame(width: buttonDiameter, height: buttonDiameter)
                .modifier(GlassButtonModifier(id: "compactStyle", namespace: animationNamespace))
                .modifier(StripCell(strip: strip))
                .stripButton("Style")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Writing style")
        .accessibilityValue(state.style.displayName)
    }

    @ViewBuilder
    private var cancelGlassButton: some View {
        Button {
            state.onCancel?()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: Self.glyphSize, weight: .semibold))
                .foregroundStyle(state.isDark ? Color.white : Color.black)
                .frame(width: sessionDiameter, height: sessionDiameter)
                .modifier(GlassButtonModifier(id: "leadGlass", namespace: animationNamespace))
                .modifier(StripCell(strip: strip, sideAir: 0))
                .stripButton("Cancel")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cancel dictation")
    }

    private var languageMenuButton: some View {
        Button {
            state.present(.language)
        } label: {
            Image(systemName: "globe")
                .font(.system(size: Self.glyphSize, weight: .semibold))
                .foregroundStyle(state.isDark ? Color.white : Color.black)
                .frame(width: buttonDiameter, height: buttonDiameter)
                .modifier(GlassButtonModifier(id: "languageGlass", namespace: animationNamespace))
                .modifier(StripCell(strip: strip))
                .stripButton("Transcription language")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Transcription language")
        .accessibilityValue(state.language.displayName)
    }

    // MARK: - Pickers

    /// A panel rises into the room the keys leave, and fades going back.
    ///
    /// A rise rather than the scale this started with: scaling a panel that
    /// fills the keyboard reads as the whole keyboard flexing, while eight
    /// points of travel reads as one layer arriving over another.
    private var panelTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity)
    }

    @ViewBuilder
    private func panelContent(_ panel: SurfacePanel) -> some View {
        switch panel {
        case .dashboard: compactDashboard
        case .style: stylePicker
        case .language: languagePicker
        case .writing: WritingPanelView(model: state.writing, isDark: state.isDark, foreground: controlForeground)
        case .clipboard:
            VStack(spacing: 0) {
                ClipboardPanelView(model: state.clipboard, isDark: state.isDark, foreground: controlForeground)
                panelGlobeRow
            }
            .transition(panelTransition)
        }
    }

    /// Above a picker: the way back, and what is being picked. A chevron when
    /// back is the dashboard it was opened from, a cross when back is the keys.
    private func pickerControlsRow(title: String) -> some View {
        HStack(spacing: 0) {
            Button {
                state.dismissPanel()
            } label: {
                Image(systemName: state.panelReturnsToPrevious ? "chevron.left" : "xmark")
                    .font(.system(size: Self.glyphSize, weight: .semibold))
                    .foregroundStyle(controlForeground)
                    .frame(width: buttonDiameter, height: buttonDiameter)
                    .modifier(GlassButtonModifier(id: "pickerClose", namespace: animationNamespace))
                    .modifier(StripCell(strip: strip))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.panelReturnsToPrevious ? "Back" : "Close")

            Spacer(minLength: 0)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(controlForeground)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // The close button's width again, so the title sits in the middle.
            Color.clear
                .frame(width: strip.cellWidth, height: buttonDiameter)
                .accessibilityHidden(true)
        }
        .padding(.bottom, 8)
    }

    /// Six styles, all visible at once, in the room the keys just left.
    ///
    /// Choosing one stays here so the example under the tiles can confirm it.
    /// Back or the close control is what leaves.
    private var stylePicker: some View {
        let rows = stride(from: 0, to: WritingStyle.allCases.count, by: 3).map {
            Array(WritingStyle.allCases[$0..<min($0 + 3, WritingStyle.allCases.count)])
        }
        return VStack(spacing: 8) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row) { item in
                        pickerTile(
                            title: item.displayName,
                            symbol: item.symbolName,
                            isSelected: item == state.style
                        ) {
                            state.select(style: item)
                        }
                    }
                }
                .frame(maxHeight: 84)
            }
            // What the style does, done to a sentence, rather than described.
            // "Sentence capitalization and a closing full stop" is a rule; the
            // sentence itself is the answer to the question being asked.
            Text("\u{201C}\(state.style.example)\u{201D}")
                .font(.system(size: 15))
                .foregroundStyle(controlForeground.opacity(0.72))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                // Reserved, so swapping one example for a longer one does not
                // move the tiles above it.
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .top)
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .animation(nil, value: state.style)
            Spacer(minLength: 0)
            panelGlobeRow
        }
        .padding(.top, 10)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(panelTransition)
        .gesture(panelDismissGesture)
    }

    /// Automatic and the languages this person uses first, then every language
    /// the loaded model can be asked for, by name.
    ///
    /// The ones it cannot are counted rather than shown. On an English-only
    /// model that is every language but one, and a screen of fifty dimmed
    /// buttons reads as a broken keyboard rather than as a model's limits.
    private var languagePicker: some View {
        let remaining = state.remainingLanguages
        let available = remaining
            .filter(state.isSelectable)
            .sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
        let unavailable = remaining.count - available.count
        return VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    languageSection("Recent", state.languageShortcuts)
                    if !available.isEmpty {
                        languageSection("All languages", available)
                    }
                    if unavailable > 0 {
                        Text(
                            "\(unavailable) more \(unavailable == 1 ? "language needs" : "languages need") "
                                + "a multilingual model. Choose one in vocaphone Settings."
                        )
                        .font(.system(size: 13))
                        .foregroundStyle(controlForeground.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 16)
                .padding(.horizontal, 2)
            }
            // Fade both edges: a hard clip under the chrome reads as a line
            // sawing through the first chips when the list scrolls.
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.07),
                        .init(color: .black, location: 0.86),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            panelGlobeRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(panelTransition)
        .animation(nil, value: state.language)
        .gesture(panelDismissGesture)
    }

    private func languageSection(
        _ title: String,
        _ languages: [TranscriptionLanguage]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .tracking(1)
                .textCase(.uppercase)
                .foregroundStyle(controlForeground.opacity(0.55))
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                spacing: 8
            ) {
                ForEach(languages, id: \.self) { lang in
                    languageChip(lang)
                }
            }
        }
    }

    private func languageChip(_ lang: TranscriptionLanguage) -> some View {
        let isSelected = lang == state.language
        let isSelectable = state.isSelectable(lang)
        return Button {
            state.select(language: lang)
        } label: {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                }
                Text(lang.displayName)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? onAccent : controlForeground)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background {
                Capsule()
                    .fill(pickerFill(isSelected: isSelected))
                    .shadow(
                        color: .black.opacity(state.isDark ? 0 : 0.16),
                        radius: 0.75,
                        y: 1.25
                    )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PickerTileButtonStyle(scales: false))
        .disabled(!isSelectable)
        .opacity(isSelectable ? 1 : 0.35)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func pickerTile(
        title: String,
        symbol: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 6) {
                // One height for every glyph, so the names line up across a
                // row whatever shape the symbol above them is.
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .medium))
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? onAccent : controlForeground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: 58)
            .background {
                shape
                    .fill(pickerFill(isSelected: isSelected))
                    .shadow(
                        color: .black.opacity(state.isDark ? 0 : 0.16),
                        radius: 0.75,
                        y: 1.25
                    )
            }
            .contentShape(shape)
        }
        .buttonStyle(PickerTileButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A key when it is one of several, the accent when it is the one in force
    /// — the same distinction the Return key makes on the keyboard behind it.
    private func pickerFill(isSelected: Bool) -> Color {
        isSelected ? dashboardAccent : Color(keyPalette.standardKey)
    }

    /// A downward drag closes a panel, the way it closes a sheet.
    ///
    /// The keys are underneath and the finger is already there, so the gesture
    /// somebody tries first is pushing the panel back down. Deliberately long
    /// at 60 points: a list that scrolls is under the same finger.
    private var panelDismissGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                guard value.translation.height > 60,
                      abs(value.translation.width) < value.translation.height
                else { return }
                state.dismissPanel()
            }
    }

    @ViewBuilder
    private var panelGlobeRow: some View {
        if state.showsGlobeKey {
            HStack {
                Button {
                    state.onGlobe?()
                } label: {
                    Image(systemName: "globe")
                        .font(.system(size: 20))
                        .foregroundStyle(controlForeground)
                        .frame(width: SurfaceStripMetrics.minimumTouch, height: SurfaceStripMetrics.minimumTouch)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next keyboard")
                Spacer()
            }
        }
    }

    // MARK: - Trailing Primary Action Button (Green Circle)

    /// Wide Start in the middle until somebody types; then a round icon
    /// in the corner. Not the same thing as whether VocaPhone is running.
    private var compactShowsStart: Bool { centresAction }

    /// The hand-off's way out — Open app — is a labelled capsule. Recording's
    /// check and the working spinner stay round: those are the states the
    /// surface is built around, and their meaning is the whole surface.
    private var showsLabelledPrimary: Bool {
        switch state.state {
        case .launchingApp, .awaitingReturn: state.primaryIsEnabled
        default: false
        }
    }

    /// Compact idle action. Same identity in the middle and the corner so
    /// the first keystroke slides it rather than teleporting it. Not glass:
    /// a brand fill, so it stays visible on both light and dark keys.
    private var compactTrailingActionButton: some View {
        trailingActionButton
            .matchedGeometryEffect(id: "compactAction", in: animationNamespace)
            .animation(nil, value: isSuggesting)
    }

    private var trailingActionButton: some View {
        trailingActionCore
            // Push to talk and slide-to-styles ride beside the tap rather than
            // replacing it: a quick tap still does exactly what it did.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !state.holdFired, !state.slideFired,
                              hypot(value.translation.width, value.translation.height) > PushToTalk.slideDistance
                        else { return }
                        state.slideFired = true
                        state.holdOwnsPress = true
                        state.onSlideMenu?()
                    }
                    .onEnded { _ in
                        if state.holdFired { state.onHoldEnded?() }
                        state.holdFired = false
                        state.slideFired = false
                        // The button's own tap, if it fires for this lift, has
                        // run by now; a later real tap must not be eaten.
                        DispatchQueue.main.async { state.holdOwnsPress = false }
                    }
            )
            .simultaneousGesture(
                LongPressGesture(minimumDuration: PushToTalk.holdDelay, maximumDistance: PushToTalk.slideDistance)
                    .onEnded { _ in
                        guard !state.slideFired else { return }
                        if state.onHoldBegan?() == true {
                            state.holdFired = true
                            state.holdOwnsPress = true
                        }
                    }
            )
    }

    private var actionDiameter: CGFloat { sessionIsOpen ? sessionDiameter : buttonDiameter }

    private var trailingActionCore: some View {
        Button {
            // The lift that ends a hold or a slide is not a tap.
            if state.holdOwnsPress {
                state.holdOwnsPress = false
                return
            }
            // Finish, Insert, Retry, Start: the state decides, the surface
            // draws it. `onPrimary` is set for every state the controller
            // drives; the two below are what the lab and the previews use.
            //
            // "Start" is only a readiness label, not a separate setup action.
            // The first tap must create the real shared session and open the
            // containing app on its recording handoff. Requiring a second mic
            // tap after returning made cold starts fundamentally racy.
            if let onPrimary = state.onPrimary {
                onPrimary()
            } else if isRecording {
                state.onFinish?()
            } else {
                state.onStart?()
            }
        } label: {
            Group {
            if compactShowsStart {
                HStack(spacing: 9) {
                    // Struck through where dictation is off (a password
                    // field), with the button disabled below.
                    if state.needsFullAccess {
                        Image(systemName: "lock.fill")
                        Text("Full Access")
                    } else {
                        Image(systemName: state.primaryIsEnabled ? "mic.fill" : "mic.slash.fill")
                        Text("Start")
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(dashboardAccent)
                .frame(width: Self.compactActionWidth, height: actionDiameter)
                .modifier(GlassCapsuleModifier())
            } else if showsLabelledPrimary {
                // Words, not a glyph, whenever the button does something other
                // than start or finish. An arrow out of a box in a circle was
                // the only way out of a stalled hand-off, and nothing said so.
                HStack(spacing: 7) {
                    Image(systemName: state.primarySymbol)
                    Text(state.primaryLabel)
                        .lineLimit(1)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(onAccent)
                .padding(.horizontal, 16)
                .frame(height: actionDiameter)
                .background(Capsule().fill(dashboardAccent))
            } else {
                ZStack {
                    if state.usesCompactControls {
                        Circle()
                            .fill(.clear)
                            .frame(width: actionDiameter, height: actionDiameter)
                            .modifier(GlassButtonModifier(
                                id: "compactPrimary",
                                namespace: animationNamespace
                            ))
                    } else {
                        Circle()
                            .fill(dashboardAccent)
                            .frame(width: actionDiameter, height: actionDiameter)
                            .shadow(
                                color: dashboardAccent.opacity(0.35),
                                radius: 4,
                                x: 0,
                                y: 2
                            )
                    }

                    if isWorking && !state.primaryIsEnabled {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(state.usesCompactControls ? dashboardAccent : onAccent)
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        Image(systemName: isRecording ? "checkmark" : state.primarySymbol)
                            .font(.system(size: Self.glyphSize, weight: .semibold))
                            .foregroundStyle(
                                state.usesCompactControls ? dashboardAccent : onAccent
                            )
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            }
            }
            // A label may be long; the button never gives way to it, nor to
            // anything else on the row.
            .fixedSize()
            .modifier(StripCell(strip: strip, sideAir: sessionIsOpen ? 0 : nil))
            .stripButton("Action")
        }
        .buttonStyle(.plain)
        // The model disables processing but keeps handoff recovery available.
        .disabled(!state.primaryIsEnabled)
        .accessibilityLabel(
            compactShowsStart && state.primaryIsEnabled && !state.needsFullAccess
                ? "Start dictation"
                : state.primaryLabel
        )
        .modifier(TrailingMatchedGeometryModifier(
            enabled: !state.usesCompactControls || !compactShowsStart,
            namespace: animationNamespace
        ))
    }
}

/// The suggestion row.
///
/// Its own view on purpose: it observes ``TypingRowState`` and nothing else, so
/// the letter-by-letter churn of candidates redraws these words and leaves the
/// glass, the waveform and the menus alone.
/// The control row's own numbers, shared by the surface and its candidates.
///
/// An iPad keeps the roomy row it had: its strip is 62 pt and iOS adds nothing
/// above it. A phone's row fills its strip exactly, in either orientation.
@MainActor
struct SurfaceStripMetrics: Equatable {
    static let isPhone = UIDevice.current.userInterfaceIdiom != .pad
    /// The least a control on the strip answers to, sideways always and up and
    /// down wherever the strip is that tall.
    static let minimumTouch: CGFloat = 44

    /// The strip's height, as ``DictationBarMetrics`` lays it out.
    let height: CGFloat
    /// The air above and below a control's circle. On iOS 26 the strip may be
    /// the very top of the keyboard, right under an app's composer
    /// (``KeyboardChrome/systemDrawsPanel``), so there is always some above.
    let topInset: CGFloat
    let bottomInset: CGFloat

    /// The air a control's cell leaves on each side of its shape.
    let sideAir: CGFloat
    /// The air inside a capsule, beside its word.
    let labelAir: CGFloat

    /// A 320 pt keyboard (a small iPhone with Display Zoom): seven buttons fit
    /// it only at the least width a thumb needs.
    static func isNarrow(_ width: CGFloat) -> Bool { width > 0 && width < 340 }

    init(isCompactHeight: Bool, isNarrow: Bool = false, systemDrawsPanel: Bool = KeyboardChrome.systemDrawsPanel) {
        (sideAir, labelAir) = isNarrow ? (3, 5) : (4, 10)
        guard Self.isPhone else {
            (height, topInset, bottomInset) = (54, 6, 4)
            return
        }
        topInset = 2
        if isCompactHeight {
            height = KeyboardChrome.landscapeStripHeight
            bottomInset = 2
        } else {
            height = KeyboardChrome.phoneStripHeight(systemDrawsPanel: systemDrawsPanel)
            // Two points into the 6 pt gap over the keys, which is only
            // air: the drawing is larger and a touch there still types.
            // Before iOS 26 a narrow strip's circles are as small as after.
            bottomInset = systemDrawsPanel ? -2 : isNarrow ? 4 : 2
        }
    }

    /// What a round control is drawn at.
    var controlHeight: CGFloat { height - topInset - bottomInset }

    /// A round control's cell.
    var cellWidth: CGFloat { max(Self.minimumTouch, controlHeight + 2 * sideAir) }
}

/// A control's own cell on the strip: at least 44 pt wide and as tall as the
/// strip, all of it the touch target. It goes inside the button's label: a
/// `contentShape` put around a `Button` does not reach the button's own
/// gesture, which is how More answered to its 32 pt circle alone.
struct StripCell: ViewModifier {
    let strip: SurfaceStripMetrics
    /// The air on each side of the shape. Two shapes nearer than twice this
    /// run together in a `GlassEffectContainer`.
    var sideAir: CGFloat?

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, sideAir ?? strip.sideAir)
            .padding(.top, strip.topInset)
            .padding(.bottom, strip.bottomInset)
            .frame(minWidth: strip.cellWidth, minHeight: strip.height)
            .contentShape(.rect)
    }
}

/// How the candidates share the strip.
enum CandidateRowLayout {
    /// Up to three plain words stand in equal cells, as the system's
    /// prediction bar lays them out. Anything that is not a word (a
    /// writing fix with its own label) or a longer row scrolls instead.
    static func usesEqualCells(_ candidates: [TypingCandidate]) -> Bool {
        let emoji = candidates.count { $0.kind == .emoji }
        let slots = candidates.count - max(0, emoji - 1)
        return !candidates.isEmpty && slots <= 3 && candidates.allSatisfy { candidate in
            !(candidate.kind == .writingFix && candidate.payload != nil)
        }
    }

    /// Two emoji share one slot, so each is this wide at most and the words
    /// keep the room.
    static let sharedEmojiWidth: CGFloat = 44

    static func maximumCellWidth(of candidate: TypingCandidate, in candidates: [TypingCandidate]) -> CGFloat {
        let emoji = candidates.count { $0.kind == .emoji }
        return candidate.kind == .emoji && emoji > 1 && emoji < candidates.count ? sharedEmojiWidth : .infinity
    }
}

private struct CandidateRow: View {
    @ObservedObject var state: TypingRowState
    let strip: SurfaceStripMetrics

    private var rowHeight: CGFloat { strip.controlHeight }

    var body: some View {
        // Scrolls rather than squeezes. Dividing the row equally meant every
        // suggestion got the same width whatever it was, so a long word came out
        // as "correspond…" while a two-letter one sat in a puddle of space — and
        // a word the reader cannot finish reading is not a suggestion.
        //
        // This was taken out on the suspicion that its layout was what made the
        // keyboard feel slow. Three runs on device with suggestions off, on, and
        // switched off entirely said otherwise: the lag was unchanged, and it
        // turned out to be the holds on the key's own highlight and balloon. So
        // the scroll comes back. What does not come back is `ViewThatFits`,
        // which was measured making it worse — it builds and measures every
        // branch it might choose, mask and all.
        //
        // Up to three plain words are the exception, and the common case: they
        // stand in equal cells, as the system's prediction bar does, so the
        // middle word is under the same thumb on every keystroke instead of
        // sliding with the widths of its neighbours. A long word shrinks a
        // little before it is ever cut. Chips that are not words (a
        // writing fix) and longer rows keep the scroll.
        HStack(spacing: 0) {
            if usesEqualCells {
                CandidateCells(state: state, strip: strip, isDark: state.isDark)
                    .frame(height: strip.height)
            } else if state.candidates.isEmpty {
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal) {
                    row
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .modifier(ScrollEdgeEffectHiddenModifier())
                // The fade says "there is more this way" without a scrollbar,
                // which on a strip this short would be most of the strip.
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.04),
                            .init(color: .black, location: 0.96),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
            }
        }
        .frame(maxWidth: .infinity)
        // No cross-fade between one set of words and the next. The words
        // change on every keystroke, and a fade on each made the row lag a
        // tenth of a second behind the keys; the system's bar just swaps.
        .animation(nil, value: state.candidates.map(\.identity))
    }

    /// Whether the candidates stand in equal cells rather than scroll.
    private var usesEqualCells: Bool {
        CandidateRowLayout.usesEqualCells(state.candidates)
    }

    private var row: some View {
        HStack(spacing: 0) {
            // Identified by the word, not by the slot. On `\.offset` SwiftUI
            // treats the candidate for a new prefix as the same chip with new
            // text, and carries a press or a highlight over from the word
            // before it.
            ForEach(Array(state.candidates.enumerated()), id: \.element.identity) { index, candidate in
                if index > 0 {
                    Rectangle()
                        .fill(Color(uiColor: KeyboardPalette(isDark: state.isDark).suggestionRule))
                        .frame(width: 1, height: 20)
                        .padding(.horizontal, 2)
                }
                Button {
                    // The lift after a hold that blocked this word.
                    if state.blockedByHold == candidate.identity {
                        state.blockedByHold = nil
                        return
                    }
                    state.tap()
                    state.onCandidate?(candidate)
                } label: {
                    Group {
                        if candidate.kind == .writingFix, candidate.payload != nil {
                            WritingFixChipLabel(candidate: candidate, isDark: state.isDark)
                        } else {
                            Text(CandidateText.title(for: candidate))
                                .font(.system(
                                    size: 17,
                                    weight: candidate.isEmphasised ? .semibold : .regular
                                ))
                                .foregroundStyle(state.isDark ? Color.white : Color.black)
                        }
                    }
                        .lineLimit(1)
                        // No truncation, each word takes the width it needs.
                        // An ellipsis in a suggestion is a word the reader has
                        // to guess at.
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 14)
                        .frame(minHeight: rowHeight)
                        .background {
                            // The one the keyboard will apply when you press
                            // space still has to be tellable from the rest —
                            // without it the row is five identical words and no
                            // sign which one has already been chosen for you.
                            Capsule()
                                .fill(state.isDark ? Color.white.opacity(0.14) : Color.white)
                                .opacity(candidate.isEmphasised ? 1 : 0)
                        }
                        .modifier(StripCell(strip: strip))
                }
                .buttonStyle(CandidateButtonStyle(isDark: state.isDark, strip: strip))
                .accessibilityLabel(CandidateText.accessibilityLabel(for: candidate))
                .accessibilityHint(candidate.isEmphasised ? "Space applies this word." : "")
                .modifier(BlockWordModifier(candidate: candidate, state: state))
            }
        }
    }
}

/// How a suggestion is written on its chip, and read out.
enum CandidateText {
    /// The literal and the revert are quoted, exactly as the system keyboard
    /// quotes a word it is about to take away or has just taken. The revert
    /// carries the undo arrow too: by the time it appears the replacement is
    /// already in the document, so the chip has to say "put it back".
    /// The arrow and the quotation marks are there for the eye. "Left arrow
    /// hook, quote, whats, quote" tells a VoiceOver user nothing at all.
    static func accessibilityLabel(for candidate: TypingCandidate) -> String {
        switch candidate.kind {
        case .literal: "Keep \(candidate.text)"
        case .revert: "Put \(candidate.text) back"
        case .writingFix: "Writing check: \(candidate.text)"
        case .writingReview: "Writing check, \(candidate.text) suggestions"
        default: candidate.text
        }
    }

    static func title(for candidate: TypingCandidate) -> String {
        switch candidate.kind {
        case .literal: "\u{201C}\(candidate.text)\u{201D}"
        case .revert: "\u{21A9} \u{201C}\(candidate.text)\u{201D}"
        case .writingFix: candidate.text
        case .writingReview: "\u{2713} \(candidate.text)"
        default: candidate.text
        }
    }
}

/// Hold a suggested word to stop it being suggested, and the same as a
/// VoiceOver action. Only on chips that are words the keyboard chose
/// (``TypingCandidate/isBlockable``); nothing is attached to the rest.
private struct BlockWordModifier: ViewModifier {
    let candidate: TypingCandidate
    let state: TypingRowState

    func body(content: Content) -> some View {
        if candidate.isBlockable {
            content
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: TypingCandidate.blockHoldDuration)
                        .onEnded { _ in
                            state.blockedByHold = candidate.identity
                            state.onBlock?(candidate)
                        }
                )
                .accessibilityAction(named: Text(TypingCandidate.blockActionName)) {
                    state.onBlock?(candidate)
                }
        } else {
            content
        }
    }
}

/// A suggestion chip. Flat until it is touched, then a solid capsule — the
/// press has to read on a surface that has no fill of its own.
private struct CandidateButtonStyle: ButtonStyle {
    let isDark: Bool
    let strip: SurfaceStripMetrics

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                // As tall as the round controls in the same row.
                Capsule()
                    .fill(isDark ? Color.white.opacity(0.16) : Color.white)
                    .padding(.top, strip.topInset)
                    .padding(.bottom, strip.bottomInset)
                    .opacity(configuration.isPressed ? 1 : 0)
            }
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Paste

/// The system's paste control at exactly the size and colours it is given.
///
/// SwiftUI's `PasteButton` is the same control, but it keeps its own padding
/// and corner shape inside any frame, so it can only ever sit in a shape of
/// ours as a second, smaller one. This one fills its frame. Being the system's,
/// it hands the clipboard over on the user's tap and iOS asks nothing.
///
/// The background has to be opaque: iOS checks that the control can be read.
struct SystemPasteControl: UIViewRepresentable {
    let displayMode: UIPasteControl.DisplayMode
    let foreground: UIColor
    let background: UIColor
    let height: CGFloat
    let onPaste: (String) -> Void
    let onUnavailable: () -> Void

    func makeUIView(context: Context) -> PasteControlHost { PasteControlHost() }

    func updateUIView(_ view: PasteControlHost, context: Context) {
        view.onPaste = onPaste
        view.onUnavailable = onUnavailable
        view.show(displayMode, foreground: foreground, background: background, height: height)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PasteControlHost, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 84, height: height))
    }
}

/// Holds the control and receives what it pastes. The control takes its
/// configuration once, so a change of colours is a new control.
final class PasteControlHost: UIView {
    var onPaste: ((String) -> Void)?
    var onUnavailable: (() -> Void)?
    /// Whether iOS is keeping the clipboard from this process.
    ///
    /// A keyboard process iOS has just started gets none of it, Full Access or
    /// not, until an app next brings the keyboard up: the clipboard then has
    /// no items and has never changed (iPhone 14 Pro, iOS 27.3). Switching
    /// keyboards or leaving the field and coming back does not help. The
    /// count is not the content, so asking for it shows no prompt.
    ///
    /// Nothing copied since the iPhone started may look the same, and iOS
    /// offers no way to tell the two apart, so the words shown fit both.
    var clipboardIsKept: () -> Bool = { UIPasteboard.general.changeCount == 0 }
    private(set) var control: UIPasteControl?
    private var shown: [AnyHashable] = []

    init() {
        super.init(frame: .zero)
        pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The largest label iOS will draw in a control this tall. In a shorter
    /// one it paints a blank blue box that does not paste (measured on an
    /// iPhone 14 Pro, iOS 27.3; the symbol alone has no such limit).
    static func labelSize(forHeight height: CGFloat) -> UIContentSizeCategory {
        switch height {
        case 40...: .large
        case 39...: .medium
        case 37...: .small
        default: .extraSmall
        }
    }

    func show(_ mode: UIPasteControl.DisplayMode, foreground: UIColor, background: UIColor, height: CGFloat) {
        let labelSize = Self.labelSize(forHeight: height)
        let wanted: [AnyHashable] = [mode.rawValue, foreground, background, labelSize]
        guard wanted != shown else { return }
        shown = wanted
        maximumContentSizeCategory = labelSize
        control?.removeFromSuperview()
        let configuration = UIPasteControl.Configuration()
        configuration.displayMode = mode
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = foreground
        configuration.baseBackgroundColor = background
        let control = UIPasteControl(configuration: configuration)
        control.target = self
        control.frame = bounds
        addSubview(control)
        self.control = control
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        control?.frame = bounds
    }

    /// Greyed out, Paste looks like an empty clipboard. While iOS is keeping
    /// it, the tap is let through and answered with what to do instead.
    override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        super.canPaste(itemProviders) || (itemProviders.isEmpty && clipboardIsKept())
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard !itemProviders.isEmpty else {
            if clipboardIsKept() { onUnavailable?() }
            return
        }
        guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
        provider.loadObject(ofClass: NSString.self) { [weak self] value, _ in
            guard let text = value as? String, !text.isEmpty else { return }
            DispatchQueue.main.async { self?.onPaste?(text) }
        }
    }
}

// MARK: - Glass Button Modifier

/// A picker tile answers the finger the way a key does: it dims while held.
private struct PickerTileButtonStyle: ButtonStyle {
    var scales = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(scales && configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Owns one `UISwitch` for the life of the compact row.
///
/// The thumb sits at a fraction of the control's width. If SwiftUI inserts an
/// already-on switch inside a UIView animation, that width grows from zero and
/// the thumb rides it — Off → On, even with `setOn(animated: false)`.
/// `CATransaction.setDisableActions` does not escape `UIView.animate`;
/// `removeAllAnimations()` on every redraw snaps the iOS 26 thumb when the
/// language changes. Hide with `isHidden`, never recreate, never strip layers.
private struct CompactRunningSwitch: UIViewRepresentable {
    var isOn: Bool
    var isVisible: Bool
    var onColor: UIColor
    var onChange: (Bool) -> Void

    static let intrinsicSize: CGSize = {
        let probe = UISwitch(frame: .zero)
        probe.sizeToFit()
        return probe.bounds.size
    }()

    func makeCoordinator() -> Coordinator {
        Coordinator(onChange: onChange)
    }

    func makeUIView(context: Context) -> FrozenSwitchView {
        let view = FrozenSwitchView()
        view.control.accessibilityLabel = "vocaphone"
        view.control.accessibilityHint =
            "Opens or closes vocaphone. Quick Dictation settings stay as they are."
        view.control.addTarget(
            context.coordinator,
            action: #selector(Coordinator.changed(_:)),
            for: .valueChanged
        )
        view.apply(isOn: isOn, isVisible: isVisible, onColor: onColor)
        return view
    }

    func updateUIView(_ view: FrozenSwitchView, context: Context) {
        context.coordinator.onChange = onChange
        view.apply(isOn: isOn, isVisible: isVisible, onColor: onColor)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FrozenSwitchView, context: Context) -> CGSize {
        Self.intrinsicSize
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (Bool) -> Void
        init(onChange: @escaping (Bool) -> Void) { self.onChange = onChange }
        @objc func changed(_ sender: UISwitch) { onChange(sender.isOn) }
    }
}

/// Hosts a `UISwitch` at a fixed intrinsic size so parent layout animation
/// cannot stretch the thumb.
private final class FrozenSwitchView: UIView {
    let control = UISwitch()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let size = CompactRunningSwitch.intrinsicSize
        control.frame = CGRect(origin: .zero, size: size)
        addSubview(control)
        clipsToBounds = false
        isUserInteractionEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CompactRunningSwitch.intrinsicSize }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CompactRunningSwitch.intrinsicSize
        let desired = CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        guard control.frame != desired else { return }
        withoutInheritedAnimation { control.frame = desired }
    }

    func apply(isOn: Bool, isVisible: Bool, onColor: UIColor) {
        withoutInheritedAnimation {
            if control.onTintColor != onColor { control.onTintColor = onColor }
            if control.isOn != isOn { control.setOn(isOn, animated: false) }
            if isHidden == isVisible { isHidden = !isVisible }
            if control.isUserInteractionEnabled != isVisible {
                control.isUserInteractionEnabled = isVisible
            }
        }
    }

    private func withoutInheritedAnimation(_ body: () -> Void) {
        let wasEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        UIView.performWithoutAnimation(body)
        UIView.setAnimationsEnabled(wasEnabled)
    }
}

/// Recording keeps the trailing circle's geometry. Start is excluded: that
/// id in the same slot as the overlay switch is what stretched into a capsule.
private struct TrailingMatchedGeometryModifier: ViewModifier {
    var enabled: Bool
    var namespace: Namespace.ID

    func body(content: Content) -> some View {
        if enabled {
            content.matchedGeometryEffect(id: "trailingActionCircle", in: namespace)
        } else {
            content
        }
    }
}

/// No system blur at the scroll view's edges.
///
/// On iOS 27 a scroll view inside the keyboard gets the soft scroll edge effect,
/// and on a 44-point strip that blur covers every suggestion. The row already
/// fades its own ends with a mask.
private struct ScrollEdgeEffectHiddenModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

/// The same glass as the leading buttons, in a capsule.
private struct GlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

private struct GlassButtonModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular.interactive(), in: .circle)
                .glassEffectID(id, in: namespace)
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .stroke(Color.white.opacity(0.35), lineWidth: 0.75)
                }
                .shadow(color: Color.black.opacity(0.12), radius: 3, x: 0, y: 1.5)
        }
    }
}

// MARK: - Live Waveform

/// Fifteen bars that breathe with the microphone.
///
/// **The shape is decoration, and deliberately so.** Every level is multiplied
/// by a fixed envelope — 0.45 at the ends, 1.0 in the middle — so the row is
/// always a spindle whatever is said into it. A shaped ribbon that is obviously
/// an ornament is honest in a way a fake meter is not; the line it must not
/// cross is inventing audio. Every bar's height still comes from a level the
/// microphone measured.
///
/// **The motion is what makes it read as a voice.** Levels reach the keyboard
/// in bursts — five at a time, four times a second, on the session poll — and
/// the bars used to jump by five places on each burst and then stand still.
/// That stop-start rhythm is what a tester called mechanical. ``MeterPlayback``
/// releases the levels one at a time at the rate they were measured, and each
/// bar follows its level with a quick rise and a slower fall, the way a needle
/// does, drawn every frame rather than four times a second.
///
/// **The frames come from a clock this keyboard owns.** See ``LiveWaveformView``.
struct LiveWaveformBars: View {
    @ObservedObject var state: MeterState
    /// Whether the recording is over. The bars stop taking new levels and hold
    /// the shape the voice left them in.
    let isHeld: Bool
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let barCount = 15

    init(state: MeterState, isHeld: Bool, tint: Color) {
        self.state = state
        self.isHeld = isHeld
        self.tint = tint
    }

    var body: some View {
        LiveWaveformRepresentable(
            input: LiveWaveformView.Input(
                levels: state.levels,
                appendedCount: state.appendedCount,
                epoch: state.epoch,
                isHeld: isHeld,
                reduceMotion: reduceMotion
            ),
            tint: UIColor(tint)
        )
        .frame(width: LiveWaveformView.width(barCount: Self.barCount), height: LiveWaveformView.maxHeight)
        .accessibilityHidden(true)
    }
}

private struct LiveWaveformRepresentable: UIViewRepresentable {
    let input: LiveWaveformView.Input
    let tint: UIColor

    func makeUIView(context: Context) -> LiveWaveformView {
        LiveWaveformView(barCount: LiveWaveformBars.barCount)
    }

    func updateUIView(_ view: LiveWaveformView, context: Context) {
        view.tint = tint
        view.update(input)
    }

    static func dismantleUIView(_ view: LiveWaveformView, coordinator: ()) {
        view.stopClock()
    }
}

/// The bars themselves: one layer each, moved by a display link the view
/// starts and stops itself.
///
/// They were a `Canvas` inside a `TimelineView`, and nothing but SwiftUI's
/// clock moved them: a level arriving between ticks was queued for a frame
/// that only that clock could draw. The clock is created stopped — the bars
/// are held while the session starts — and a keyboard coming back from
/// vocaphone sometimes showed the first burst and then stood still for the
/// whole recording. Here the link runs whenever the view is in a window and
/// playing, and levels that arrive when no frame has been drawn for a while
/// land on the spot: late, if something stops the frames, but never frozen.
final class LiveWaveformView: UIView {
    struct Input: Equatable {
        var levels: [Float]
        var appendedCount: Int
        var epoch: Int
        var isHeld: Bool
        var reduceMotion: Bool
    }

    static let barWidth: CGFloat = 5
    static let barSpacing: CGFloat = 5
    static let minHeight: CGFloat = 8
    static let maxHeight: CGFloat = 46
    /// How long without a frame before arriving levels stop waiting for one.
    /// Several frames at the slowest rate the link may run, and less than the
    /// quarter second between bursts, so a stopped clock costs one burst of
    /// smoothness and not the waveform.
    static let stalledClockInterval: CFTimeInterval = 0.2

    static func width(barCount: Int) -> CGFloat {
        CGFloat(barCount) * barWidth + CGFloat(max(barCount - 1, 0)) * barSpacing
    }

    var tint: UIColor = .clear {
        didSet {
            guard tint != oldValue else { return }
            let color = tint.cgColor
            for bar in bars { bar.backgroundColor = color }
        }
    }

    /// Each bar's height as a share of its range, as last drawn.
    private(set) var shown: [CGFloat]
    private var playback: MeterPlayback
    private var input = Input(levels: [], appendedCount: 0, epoch: 0, isHeld: true, reduceMotion: false)
    private let bars: [CALayer]
    private var displayLink: CADisplayLink?
    private var lastFrameAt: CFTimeInterval = 0

    init(barCount: Int) {
        playback = MeterPlayback(barCount: barCount)
        shown = Array(repeating: 0, count: barCount)
        bars = (0..<barCount).map { _ in
            let bar = CALayer()
            bar.cornerRadius = Self.barWidth / 2
            return bar
        }
        super.init(frame: CGRect(
            x: 0, y: 0, width: Self.width(barCount: barCount), height: Self.maxHeight
        ))
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        for bar in bars { layer.addSublayer(bar) }
        place(shown)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// What SwiftUI knows: the levels so far, and whether to play them.
    ///
    /// `now` is a parameter so a test can stand in for the clock.
    func update(_ input: Input, now: CFTimeInterval = CACurrentMediaTime()) {
        self.input = input
        updateClock(now: now)
        if Self.landsOnArrival(clockIsRunning: displayLink != nil, lastFrameAt: lastFrameAt, now: now) {
            render(at: now, landing: true)
        }
    }

    /// Whether levels arriving `now` are drawn at once instead of by the next
    /// frame. Waiting is only right when a frame is coming: without a running
    /// link — held, Reduce Motion, not in a window — or with one that has
    /// stopped delivering, they land now.
    static func landsOnArrival(
        clockIsRunning: Bool,
        lastFrameAt: CFTimeInterval,
        now: CFTimeInterval
    ) -> Bool {
        !clockIsRunning || now - lastFrameAt > stalledClockInterval
    }

    func stopClock() {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateClock(now: CACurrentMediaTime())
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        place(shown)
    }

    /// A display link retains its target and the run loop retains the link,
    /// so leaving the window, holding and dismantling all tear it down.
    private func updateClock(now: CFTimeInterval) {
        guard window != nil, !input.isHeld, !input.reduceMotion else {
            stopClock()
            return
        }
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
        // A fresh link has not had the chance to draw yet; give it one
        // interval before an arriving burst decides it has stopped.
        lastFrameAt = now
    }

    @objc private func step(_ link: CADisplayLink) {
        lastFrameAt = CACurrentMediaTime()
        render(at: link.targetTimestamp, landing: false)
    }

    private func render(at time: CFTimeInterval, landing: Bool) {
        // Landing is the playback's Reduce Motion path: every level already
        // measured is placed at once, with no easing towards it.
        let fractions = playback.advance(
            to: time,
            levels: input.levels,
            appendedCount: input.appendedCount,
            epoch: input.epoch,
            isHeld: input.isHeld,
            reduceMotion: input.reduceMotion || landing
        )
        guard fractions != shown else { return }
        shown = fractions
        place(fractions)
    }

    private func place(_ fractions: [CGFloat]) {
        let height = bounds.height > 0 ? bounds.height : Self.maxHeight
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            let fraction = index < fractions.count ? fractions[index] : 0
            let barHeight = Self.minHeight + (Self.maxHeight - Self.minHeight) * fraction
            bar.frame = CGRect(
                x: CGFloat(index) * (Self.barWidth + Self.barSpacing),
                y: (height - barHeight) / 2,
                width: Self.barWidth,
                height: barHeight
            )
        }
        CATransaction.commit()
    }
}

/// Turns bursts of measured levels into a steady stream, and a stream into
/// motion. Pure, so the rhythm can be tested without a display.
struct MeterPlayback {
    /// Twenty levels a second, the rate ``AudioCapturePipeline`` measures them.
    static let releaseInterval: TimeInterval = 1.0 / 20
    /// The most the bars may trail the voice, in levels. Past this a stalled
    /// poll has left a backlog, and catching up beats showing old audio.
    static let maximumBacklog = 8
    /// How fast a bar rises to a louder level and falls from it. Rising fast
    /// keeps a syllable's onset on the beat; falling slowly is what joins one
    /// level to the next instead of stepping between them.
    static let riseTime: TimeInterval = 0.045
    static let fallTime: TimeInterval = 0.14

    let barCount: Int
    /// What each bar is drawing, as a share of its range, leading bar first.
    private(set) var display: [CGFloat]
    /// The levels the bars are heading for, oldest first.
    private(set) var released: [CGFloat]
    private(set) var queue: [CGFloat] = []
    private var consumed = 0
    private var epoch: Int?
    private var lastTime: TimeInterval?
    private var releaseClock: TimeInterval = 0
    private let envelope: [CGFloat]

    init(barCount: Int) {
        self.barCount = barCount
        display = Array(repeating: 0, count: barCount)
        released = Array(repeating: 0, count: barCount)
        envelope = (0..<barCount).map { index in
            let position = CGFloat(index) / CGFloat(max(barCount - 1, 1))
            return 0.45 + 0.55 * sin(position * .pi)
        }
    }

    /// Moves the bars on to `now` and returns each bar's height as a share of
    /// its range.
    mutating func advance(
        to now: TimeInterval,
        levels: [Float],
        appendedCount: Int,
        epoch: Int,
        isHeld: Bool,
        reduceMotion: Bool
    ) -> [CGFloat] {
        if self.epoch != epoch || appendedCount < consumed {
            // A new session, or a keyboard that has just appeared over one
            // already running: start from the latest levels, not by replaying
            // three seconds of somebody's sentence.
            self.epoch = epoch
            let recent = levels.suffix(barCount).map { CGFloat($0) }
            released = Array(repeating: 0, count: barCount - recent.count) + recent
            display = shaped(released)
            queue = []
            consumed = appendedCount
            // Primed, so the first level of the next burst plays on arrival.
            releaseClock = Self.releaseInterval
        }

        let unseen = appendedCount - consumed
        consumed = appendedCount
        if unseen > 0 {
            queue.append(contentsOf: levels.suffix(min(unseen, levels.count)).map { CGFloat($0) })
        }
        let elapsed = lastTime.map { min(max(now - $0, 0), 0.1) } ?? 0
        lastTime = now

        if isHeld || reduceMotion {
            // Held: the recording is over, and the shape it holds has to be its
            // ending — so every level already measured lands now, rather than
            // being dropped and leaving the bars frozen on an earlier syllable.
            // Reduce Motion: no motion of its own, so each level lands at once.
            while !queue.isEmpty { release(queue.removeFirst()) }
            display = shaped(released)
            return display
        } else {
            // Trimmed only while playing live. A held row shows every level it
            // was given, so its ending is continuous rather than the last few
            // levels spliced onto older ones.
            if queue.count > Self.maximumBacklog {
                queue.removeFirst(queue.count - Self.maximumBacklog)
            }
            // Slightly faster than real time while behind, so a late burst is
            // absorbed over a beat rather than leaving the bars a burst behind.
            let interval = queue.count > 5 ? Self.releaseInterval * 0.8 : Self.releaseInterval
            releaseClock += elapsed
            while releaseClock >= interval, !queue.isEmpty {
                releaseClock -= interval
                release(queue.removeFirst())
            }
            // Waiting on the next burst: the first level of it plays the moment
            // it arrives instead of a whole interval later, and idle time is
            // not banked into a sprint through it.
            if queue.isEmpty { releaseClock = min(releaseClock, interval) }
        }

        let targets = shaped(released)
        for index in display.indices {
            let target = targets[index]
            let time = target > display[index] ? Self.riseTime : Self.fallTime
            display[index] += (target - display[index]) * CGFloat(1 - exp(-elapsed / time))
        }
        return display
    }

    private mutating func release(_ level: CGFloat) {
        released.removeFirst()
        released.append(min(max(level, 0), 1))
    }

    /// Speech at a normal distance sits low in the 0-1 range, so a straight
    /// mapping leaves the row nearly flat until somebody shouts. The curve lifts
    /// the quiet end and leaves the loud end where it is.
    private func shaped(_ levels: [CGFloat]) -> [CGFloat] {
        levels.enumerated().map { index, level in
            min(pow(level, 0.55) * envelope[index], 1)
        }
    }
}

/// Push to talk on the dictation button, as on Hex and Apple's dictation key:
/// a still hold starts dictating at once and lifting finishes it; sliding away
/// first opens the writing styles instead.
enum PushToTalk {
    static let holdDelay: Double = 0.35
    static let slideDistance: CGFloat = 10
}

// MARK: - Where the strip's buttons are

/// Where each button of the strip answers, in the surface's own coordinates.
///
/// `KeyboardStack` reads it: while the user types, a touch in the strip's
/// lower half is a letter aimed high, unless it landed on one of these.
@MainActor
final class StripButtons {
    static let space = "surface"

    private var cells: [UUID: (name: String, frame: CGRect)] = [:]

    func place(_ id: UUID, name: String, frame: CGRect) { cells[id] = (name, frame) }
    func remove(_ id: UUID) { cells[id] = nil }

    func contains(_ point: CGPoint) -> Bool { cells.values.contains { $0.frame.contains(point) } }

    var frames: [String: CGRect] {
        Dictionary(cells.values.map { ($0.name, $0.frame) }, uniquingKeysWith: { first, _ in first })
    }
}

extension EnvironmentValues {
    @Entry var stripButtons: StripButtons?
}

private struct StripButtonModifier: ViewModifier {
    let name: String
    /// Its own, so a button fading out does not take away the place of the
    /// one that replaced it.
    @State private var id = UUID()
    @Environment(\.stripButtons) private var buttons

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(StripButtons.space)) } action: { frame in
                buttons?.place(id, name: name, frame: frame)
            }
            .onDisappear { buttons?.remove(id) }
    }
}

extension View {
    /// Marks the touch area of a button on the strip.
    func stripButton(_ name: String) -> some View { modifier(StripButtonModifier(name: name)) }
}
