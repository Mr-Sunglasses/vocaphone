import Foundation
import os
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
@Observable
final class RecordingCoordinator {
    private(set) var activeRecord: SessionRecord?
    /// The one line of status. Setting it is about the app or the session on
    /// screen; a pipeline uses `say(_:about:)`.
    private(set) var message: String? {
        get { statusLine.text }
        set { statusLine.say(newValue) }
    }
    private var statusLine = StatusLine()
    private(set) var quickDictationExpiresAt: Date?
    /// The window the armed standby is running under, so the home card can say
    /// "until 4:20 PM" or "until you close vocaphone" without re-reading the
    /// preference behind the arming.
    private(set) var quickDictationDuration: QuickDictationDuration?
    private(set) var currentMicrophoneName: String?
    /// Kept separate from `activeRecord` so a level update several times a
    /// second invalidates only the views that draw the meter.
    private(set) var meterLevel: Float = 0
    /// Levels produced in the current recording, counted so the keyboard can
    /// tell new audio from a re-read of the same file.
    private var meterSequence = 0
    /// Listens for the end of speech when Stop after a pause is on, reset for
    /// every recording.
    private var pauseDetector = PauseDetector()
    private var pauseDetectorSessionID: UUID?
    private var pauseDetectorLastBatchAt: TimeInterval?
    /// Guided setup reads system state that emits no change notifications —
    /// keyboard installation, a permission flipped in iOS Settings — so it is
    /// snapshotted here and refreshed deliberately rather than polled.
    private(set) var setupStatus = SetupStatus()

#if DEBUG
    /// True only for a coordinator built by the preview initializer below.
    ///
    /// A `#Preview` is live, not a screenshot: `ContentView`'s `.task` runs the
    /// moment the canvas appears. Unguarded, `refreshSetupStatus` would replace
    /// the fixture with whatever this developer's simulator happens to be
    /// within a frame — so every home and setup preview would show one state,
    /// the real one. `prepareQuickDictationIfEnabled` would arm the microphone
    /// for a canvas nobody is speaking into.
    private(set) var isPreviewFixture = false
    /// `isRecording` is derived from the live `AudioRecorder`, which a canvas
    /// has no way to start. A fixture sets the answer instead of producing it.
    fileprivate var previewIsRecording = false
    /// Stands in for the session files on disk. `nonisolated(unsafe)` because
    /// `loadRecentTranscripts` is nonisolated by design, and this is written
    /// once during construction and only read afterwards.
    @ObservationIgnored nonisolated(unsafe) fileprivate var previewTranscripts: [SessionRecord]?
#endif

    /// Whether this instance declines to touch audio, the network, the shared
    /// container, or the system's own state. Always `false` outside DEBUG,
    /// where the initializer that can set it does not exist.
    private var isInert: Bool {
#if DEBUG
        isPreviewFixture
#else
        false
#endif
    }

    private let recorder = AudioRecorder()
    private let store = SharedStore.shared
    private var pollingTask: Task<Void, Never>?
    private var pipelineTask: Task<Void, Never>?
    /// Releases the loaded speech model once a window has gone quiet. See
    /// ``LocalModelManager/releaseLoadedEngines()``.
    private var localEngineReleaseTask: Task<Void, Never>?
    /// The model load started when Quick Dictation armed, and what has been
    /// asked of it since. See `warmModelForStandby()`.
    private var standbyWarmUp = StandbyWarmUp()
    /// Whether this process has had a frame on screen. See ``StandbyArmTiming``.
    private var hasDrawnFirstFrame = false
    /// How often Quick Dictation was turned off, by any switch, so an arming
    /// that was waiting when it happened can tell.
    private(set) var standbyOffCount = 0
    /// `standbyOffCount` when the user last asked for the microphone: by
    /// dictating, opening vocaphone or changing a Quick Dictation setting.
    /// Standby follows a dictation only if nothing turned it off since.
    private var wantedAtOffCount = 0
    private var memoryWarningObservation: (any NSObjectProtocol)?
    private var memoryPressureSource: (any DispatchSourceMemoryPressure)?
    /// What the pipeline in flight is working on. A claim rather than an ID: a
    /// Retry of a session taken from this app needs a pipeline of its own.
    private var pipelineClaim: SessionClaim?
    /// The sessions this app is recording and transcribing, and the heartbeats
    /// that tell the keyboard it still is. See ``AbandonedSession``.
    private var workClaims: [UUID: SessionClaim] = [:]
    private let sessionHeartbeat = SessionHeartbeat(store: .shared)
    /// The gateway stream of a session that was taken over, being closed. The
    /// Retry that follows waits for it, or it could be answered by it.
    private var standDownTask: Task<Void, Never>?
    private var cancellationMonitorTask: Task<Void, Never>?
    private var quickDictationWatcherTask: Task<Void, Never>?
    private var startingSessionID: UUID?
    /// Who the recorder, the gateway stream and the early decoder were last
    /// started for.
    private var captureClaim: SessionClaim?
    /// Decides who may touch what when two sessions meet.
    private var desk: DictationDesk {
        DictationDesk(
            starting: startingSessionID,
            recording: recorder.isRecording ? captureClaim : nil,
            capture: captureClaim,
            pipeline: pipelineClaim
        )
    }
    /// Prepared when a keyboard request is claimed, so the buzz that confirms
    /// recording lands on time instead of after the Taptic Engine wakes.
    @ObservationIgnored private var recordingStartFeedback: UINotificationFeedbackGenerator?
    private var transcriptDeletionTask: Task<Int, Error>?
    private var gatewayClient: GatewayClient?
    private var lastMicrophoneName: String?
    private var audioAvailability = AudioAvailability.available
    private var audioSessionAvailable: Bool { audioAvailability == .available }
    private var audioLifecycleGeneration = 0
    /// Whether Quick Dictation was standing by, or recording, when an
    /// interruption took the audio session. The end of that interruption
    /// restores it, even in the background. See ``QuickDictationInterruption``.
    private var quickDictationInterruption = QuickDictationInterruption()
    /// The capture in progress lost its audio — an interruption, a reset, or
    /// the input disappearing — so silence in it has a known cause.
    private var captureLostAudio = false
    private var darwinObservations: [VocaPhoneDarwinObservation] = []
    private let liveActivity = LiveActivityManager.shared
    private let streamingBridge = StreamingAudioBridge()
    private let soundFeedback = RecordingSoundFeedback()
    /// Held as the work rather than the result: the ONNX graph takes 1.8-2.7 s
    /// to build the first time in a process, and nothing before the transcript
    /// needs it. Awaited once, at finish.
    private var localSherpaSession: Task<SherpaIncrementalSession?, Never>?
    /// The Whisper counterpart: it loads the model and decodes during pauses
    /// while the user is still speaking. See `WhisperIncrementalSession`.
    private var localWhisperSession: WhisperIncrementalSession?
    let localModels: LocalModelManager
    /// "Fix grammar (English)": its downloaded model, and the stage that runs
    /// it on on-device transcripts. Only this app loads it, never the keyboard.
    let grammarModel: GrammarModelStore
    let grammar: GrammarCorrector
    /// A Writing check screen to show, with the text it opens on: from the
    /// keyboard's "Open app", Settings or a transcript.
    var writingCheckRequest: WritingCheckRequest?

    func openWritingCheck(text: String?) {
        writingCheckRequest = WritingCheckRequest(text: text ?? "")
    }

    /// A voice message or audio file opened in vocaphone, to transcribe.
    var sharedAudioRequest: SharedAudioRequest?

    func openSharedAudio(_ url: URL) {
        sharedAudioRequest = SharedAudioRequest(url: url)
    }

    /// Set while a shared file is being transcribed, so the idle release does
    /// not take the model out from under it.
    var isTranscribingSharedAudio = false

    /// A dictation owns the engine from its start until its transcript is
    /// ready; a shared file waits rather than reloading it underneath.
    var isDictationBusy: Bool {
        startingSessionID != nil || recorder.isRecording || pipelineTask != nil
    }

    func sharedAudioTranscriptionEnded() {
        isTranscribingSharedAudio = false
        scheduleLocalEngineRelease(after: EngineWarmPolicy.idleRelease)
    }

    /// The configured gateway, for a shared file on the gateway route.
    func sharedAudioGatewayClient() -> GatewayClient? {
        if gatewayClient == nil { loadGatewaySettings() }
        return gatewayClient
    }

    /// Voice model, pushed on Home: the keyboard's language switch landed on
    /// a favourite whose model is not on this iPhone, and that page offers it.
    var voiceModelRequested = false
    /// "Check grammar while typing": answers the keyboard's questions with the
    /// same model, while this app is running to hear them.
    private let typedGrammar: TypedGrammarResponder

    var isRecording: Bool {
#if DEBUG
        if isPreviewFixture { return previewIsRecording }
#endif
        return activeRecord?.state == .recording && recorder.isRecording
    }
    var canDeleteAllTranscripts: Bool {
        transcriptDeletionTask == nil && startingSessionID == nil
            && !recorder.isRecording && pipelineTask == nil
            && activeRecord?.hasActiveWriter() != true
    }
    var hasError: Bool { activeRecord?.error != nil }
    var transcript: String? { activeRecord?.transcript }
    var isQuickDictationReady: Bool {
        guard let quickDictationExpiresAt else { return false }
#if DEBUG
        if isPreviewFixture { return quickDictationExpiresAt > Date() }
#endif
        return recorder.isStandbyActive && quickDictationExpiresAt > Date()
    }
    /// Only true for a dictation started from another app, which is the only
    /// case where the user has somewhere to swipe back to.
    var isKeyboardRecording: Bool {
        isRecording
            && activeRecord?.sourceDocumentID != "in-app-test"
            && activeRecord?.startedInContainingApp != true
    }

    /// Dictation aimed at vocaphone's own text field. The keyboard stays on
    /// screen, so the transcript lands without any app switch.
    var isDictatingIntoContainingApp: Bool {
        isRecording && activeRecord?.startedInContainingApp == true
    }
    var canChangeMicrophone: Bool {
        !recorder.isRecording && startingSessionID == nil
    }
    var microphoneAccess: MicrophoneAccess {
#if DEBUG
        // A fixture's setup status is the single answer for every surface that
        // asks; the canvas has no audio session to ask instead.
        if isPreviewFixture { return setupStatus.microphone }
#endif
        switch recorder.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    /// iOS rewrites `AppleKeyboards` after the Keyboards pane. Reading that
    /// key on the main thread during the rewrite hangs long enough for the
    /// watchdog to kill the process — the crash after turning vocaphone off.
    private var keyboardListQuietUntil: Date?
    /// A single empty read after toggling Full Access is a reload, not
    /// removal. Two false answers a second apart are removal.
    private var keyboardListedFalseAt: Date?

    /// Call before Settings, and on the way back, so the next status read
    /// does not touch the keyboard list while iOS is still rewriting it.
    func noteKeyboardListMayReload() {
        keyboardListQuietUntil = Date().addingTimeInterval(0.45)
    }

    var isKeyboardListReadUnsafe: Bool {
        if UIApplication.shared.applicationState != .active { return true }
        if let until = keyboardListQuietUntil, Date() < until { return true }
        return false
    }

    /// Re-reads every setup signal. Called on foreground and after any action
    /// that could have changed one, because none of them are observable: iOS
    /// exposes no API for whether a keyboard extension is installed, and a
    /// permission can be revoked from Settings while the app is suspended.
    func refreshSetupStatus() {
        guard !isInert else { return }
        // Before the comparison below: this is read by another process, so it
        // has to follow the model on disk even when nothing on screen changes.
        LocalTranscriptionPreferences.selectedModelUnavailable =
            localModelUnavailableMessage() != nil
        // The keyboard's language switch offers only models on this iPhone,
        // and the keyboard cannot look in the app's container for them.
        FavouriteLanguages.downloadedModelIDs = localModels.downloadedModelIDs
        let keyboardStatus = try? store.loadKeyboardStatus()
        let lackedFullAccessAt = KeyboardPreferences.keyboardLackedFullAccessAt
        // Either report means the extension has run, which is better evidence
        // of installation than the undocumented preference key — that one can
        // simply decline to answer, and `nil` there must never read as "no".
        let hasRun = KeyboardSetupState.hasRun(
            status: keyboardStatus,
            lackedFullAccessAt: lackedFullAccessAt
        )
        // Keep the last answer while the list is in flux or the app is not
        // active. A stale "yes" is safer than a hang; SetupView drops back
        // once a later read says the keyboard is gone.
        let isKeyboardInstalled = resolvedKeyboardInstallation(
            hasRun: hasRun
        )
        let refreshed = SetupStatus(
            source: transcriptionSource,
            microphone: microphoneAccess,
            keyboard: KeyboardSetupState.resolve(
                keyboardStatus,
                isInstalled: isKeyboardInstalled,
                lackedFullAccessAt: lackedFullAccessAt
            ),
            isKeyboardInstalled: isKeyboardInstalled,
            hasDictatedOnce: KeyboardPreferences.hasCompletedFirstDictation
        )
        // Guided setup re-reads this several times a second while it waits for
        // the keyboard. Assigning an identical value would still invalidate
        // every observer, so the comparison earns its keep.
        guard refreshed != setupStatus else { return }
        setupStatus = refreshed
        reportSetupProgress(refreshed)
    }

    /// `AppleKeyboards` goes empty for a beat while Keyboards rewrites it.
    /// Believing the first `false` is how Full Access off/on stranded first
    /// run on Open Settings with the keyboard still in the list.
    private func resolvedKeyboardInstallation(hasRun: Bool) -> Bool? {
        if isKeyboardListReadUnsafe {
            return setupStatus.isKeyboardInstalled
        }
        let listed = InstalledKeyboards.includesVocaPhone()
        switch listed {
        case true:
            keyboardListedFalseAt = nil
            return true
        case false:
            if setupStatus.isKeyboardInstalled == true {
                if keyboardListedFalseAt == nil {
                    keyboardListedFalseAt = Date()
                }
                if let started = keyboardListedFalseAt,
                   Date().timeIntervalSince(started) < 1
                {
                    return true
                }
            }
            return false
        case nil:
            return setupStatus.isKeyboardInstalled ?? (hasRun ? true : nil)
        }
    }

    /// Reports each setup step the first time it is satisfied.
    ///
    /// Driven from the refreshed status rather than from the buttons that start
    /// each step, because every one of them is finished somewhere else — iOS
    /// Settings, a permission alert, the keyboard itself — and comes back as
    /// state rather than as a callback. Each step is a once-ever milestone
    /// inside `Telemetry`, so the several-times-a-second refresh this method
    /// runs under reports nothing after the first time.
    /// When capture began, and how long the last completed capture ran.
    ///
    /// `SessionRecord` carries `createdAt`/`updatedAt`, but neither is the
    /// recording length — a session that waits on a model load or a slow upload
    /// would report a duration far longer than anyone spoke for. This is the
    /// microphone's own clock, and it only feeds the bucketed telemetry value.
    private var captureStartedAt: Date?
    private var lastRecordingDuration: TimeInterval = 0

    /// The last reported transcription route, so `source_selected` reports a
    /// change rather than the mere fact that setup was re-read.
    private var lastReportedSource: TelemetrySource?

    /// The on-device settings the work in flight was claimed with.
    ///
    /// Captured for exactly the reason the route is (see
    /// ``selectedProcessingLocation()``): a model or accuracy changed between two
    /// dictations must describe the next one, not rewrite the one already
    /// running. Reading them again at report time would attribute a slow
    /// dictation to whatever the user switched to *because* it was slow, which
    /// inverts the signal the events exist to carry.
    ///
    /// Both stay `nil` for a session this process never claimed — one resumed
    /// after a relaunch — and a nil model is reported as `unknown` rather than
    /// guessed at.
    private var claimedModel: LocalModelDescriptor?
    private var claimedQuality: TranscriptionQuality?

    /// Names and identifiers the keyboard found around the cursor, for the
    /// one session that carried them. Taken off disk when the session is
    /// claimed, held here and nowhere else, and dropped once that session's
    /// transcript is finished or it ends (`commit`). See `ContextTerms`.
    private var cursorContext: (sessionID: UUID, terms: [String])?

    /// The cursor-context terms for `sessionID`; empty for any other session.
    private func contextTerms(for sessionID: UUID) -> [String] {
        guard let cursorContext, cursorContext.sessionID == sessionID,
              LocalTranscriptionPreferences.usesNearbyText
        else { return [] }
        return cursorContext.terms
    }

    /// Takes the keyboard's terms for `id` off disk whatever the setting says,
    /// so none are left behind, and keeps them only when it is on.
    private func claimCursorContext(for id: UUID) {
        let terms = store.takeCursorContextTerms(for: id)
        cursorContext = LocalTranscriptionPreferences.usesNearbyText && !terms.isEmpty ? (id, terms) : nil
    }

    private func captureClaimedTranscriptionSettings() {
        // Apple's model is none of vocaphone's: none is claimed for it.
        claimedModel = AppleSpeechRoute.isActive ? nil : LocalModelCatalog.descriptor(
            for: LocalTranscriptionPreferences.modelIdentifier
        )
        claimedQuality = LocalTranscriptionPreferences.quality
    }

    private func reportSourceIfChanged(_ selected: SessionProcessingLocation) {
        let source: TelemetrySource = selected == .onDevice ? .onDevice : .gateway
        guard source != lastReportedSource else { return }
        lastReportedSource = source
        Telemetry.shared.sourceSelected(source)
    }

    private func reportSetupProgress(_ status: SetupStatus) {
        if status.isSatisfied(.microphone) {
            Telemetry.shared.setupStepCompleted(.microphone)
        }
        if status.isSatisfied(.keyboard) {
            Telemetry.shared.setupStepCompleted(.keyboard)
        }
        if status.isSatisfied(.source) {
            Telemetry.shared.setupStepCompleted(.source)
        }
        // Deliberately not reported from here. `refreshSetupStatus` runs on any
        // change to any field — microphone, keyboard, gateway health — and
        // `source_selected` repeats by design, so emitting it here fired it over
        // and over for someone who never touched the setting. Android reports it
        // only where the source actually changes, and the two platforms' counts
        // have to mean the same thing.
        reportSourceIfChanged(status.source.selected)
        if status.isSatisfied(.firstDictation) {
            Telemetry.shared.firstDictationEver()
        }
    }

    /// The selected route and everything known about whether it can work.
    ///
    /// Both routes are described whichever one is selected, so the summary can
    /// say what switching would get you without presenting the unselected route
    /// as broken.
    var transcriptionSource: TranscriptionSourceStatus {
#if DEBUG
        if isPreviewFixture { return setupStatus.source }
#endif
        let modelID = LocalTranscriptionPreferences.modelIdentifier
        let descriptor = modelID.flatMap(LocalModelCatalog.descriptor(for:))
        let apple = AppleSpeechModels.shared
        return TranscriptionSourceStatus(
            selected: Self.selectedProcessingLocation(),
            onDeviceModelName: descriptor?.displayName,
            // Downloaded means every pinned file, tokenizer included, passed its
            // SHA-256 check. Nothing short of that may claim offline readiness.
            isOnDeviceReady: modelID.map(localModels.isDownloaded) ?? false,
            usesAppleSpeech: AppleSpeechRoute.isActive,
            isAppleSpeechReady: apple.isReady,
            appleSpeechLanguage: apple.languageName,
            appleSpeechMessage: apple.status.summary ?? "",
            gatewayAddress: UserDefaults.standard.string(forKey: "gatewayURL") ?? "",
            isGatewayReady: UserDefaults.standard.bool(
                forKey: GatewayStatusPreferences.engineReadyKey
            ),
            gatewayMessage: UserDefaults.standard.string(
                forKey: GatewayStatusPreferences.healthMessageKey
            ) ?? ""
        )
    }

    /// The route the *next* piece of work will take.
    ///
    /// One switch decides it, so every surface that reports a location agrees
    /// with the one that performs the work. It is read at claim time rather than
    /// stored per preference change, because a route switched between two
    /// dictations must not rewrite the one already in flight.
    static func selectedProcessingLocation() -> SessionProcessingLocation {
        // Apple's speech recognition is on this iPhone too.
        LocalTranscriptionPreferences.enabled || AppleSpeechRoute.isActive ? .onDevice : .gateway
    }

    /// The cap for a recording starting now: the user's maximum recording
    /// length, and on the gateway route no more than the gateway accepts.
    static func maximumRecordingSeconds() -> TimeInterval {
        let gatewayURL = UserDefaults.standard.string(forKey: "gatewayURL")
            .flatMap(GatewayEndpoint.validatedURL(from:))
        return RecordingLengthLimit.effectiveSeconds(
            choice: KeyboardPreferences.maximumRecordingLength,
            location: selectedProcessingLocation(),
            gatewayReportedSeconds: GatewayStatusPreferences.reportedMaximumDuration(for: gatewayURL)
        )
    }

    /// Removes one transcript from this iPhone.
    ///
    /// If it is the session currently on screen, the home card lets go of it
    /// too — a card describing a transcript that no longer exists is worse than
    /// an empty one.
    func deleteTranscript(_ id: UUID) async throws {
        guard !isInert else { return }
        do {
            try await Task.detached(priority: .userInitiated) {
                try SharedStore.shared.delete(id)
            }.value
        } catch {
            await clearActiveRecordIfMissing(id)
            throw error
        }
        if activeRecord?.sessionID == id {
            activeRecord = nil
            message = nil
        }
    }

    func deleteAllTranscripts() async throws {
        guard !isInert else { return }
        guard canDeleteAllTranscripts else { throw SharedStoreError.sessionInProgress }
        let deletion = Task.detached(priority: .userInitiated) {
            try SharedStore.shared.deleteAllSessions()
        }
        transcriptDeletionTask = deletion
        defer { transcriptDeletionTask = nil }
        do {
            try await deletion.value
        } catch {
            if let id = activeRecord?.sessionID { await clearActiveRecordIfMissing(id) }
            throw error
        }
        if let id = activeRecord?.sessionID { await clearActiveRecordIfMissing(id) }
    }

    /// A bulk removal can partly succeed. Do not leave Home showing a
    /// transcript whose record was removed before a different file failed.
    private func clearActiveRecordIfMissing(_ id: UUID) async {
        guard activeRecord?.sessionID == id else { return }
        let exists = await Task.detached(priority: .utility) {
            (try? SharedStore.shared.load(id)) != nil
        }.value
        if !exists {
            activeRecord = nil
            message = nil
        }
    }

    nonisolated func loadRecentTranscripts(limit: Int = 50) async -> [SessionRecord] {
#if DEBUG
        if let previewTranscripts { return Array(previewTranscripts.prefix(limit)) }
#endif
        return await Task.detached(priority: .userInitiated) {
            (try? SharedStore.shared.recentTranscripts(limit: limit)) ?? []
        }.value
    }
    var microphoneStatusLabel: String {
        if let currentMicrophoneName { return currentMicrophoneName }
        if let lastMicrophoneName { return "Last used: \(lastMicrophoneName)" }
        switch KeyboardPreferences.microphonePreference {
        case .automatic: return "Selected when recording starts"
        case .iPhone: return "iPhone Microphone"
        }
    }

    init() {
        KeyboardPreferences.migrateKeyboardPracticeIfNeeded()
        localModels = LocalModelManager()
        let grammarModel = GrammarModelStore()
        self.grammarModel = grammarModel
        let grammar = GrammarCorrector(
            directory: { grammarModel.modelDirectory },
            isReady: { grammarModel.isReady }
        )
        self.grammar = grammar
        // An update that moved the grammar pin leaves the old model behind
        // and the new one missing. Whoever agreed to the model (Fix grammar,
        // or Writing check's download offer) agreed to this download already;
        // Fix grammar left on over a missing model would quietly stop
        // correcting anything. A download that failed (offline, or the app
        // killed mid-way) is retried on every launch while that agreement
        // stands. "Check while typing" alone is not an agreement: it works
        // without the model.
        Task { @MainActor in
            // Before restore() sweeps the retired folders: they are what shows
            // an earlier build's download was agreed to.
            GrammarModelConsent.migrate(grammarModel)
            let downloaded = await grammarModel.restore { GrammarModelConsent.wantedAtLaunch(grammarModel) }
            if downloaded { grammar.modelChanged() }
        }
        // The keyboard asks only while "Check while typing" is on or when the
        // user taps its Writing check button, so a downloaded model answers
        // either; the setting is the keyboard's to apply, not the app's.
        typedGrammar = TypedGrammarResponder(
            isEnabled: { grammarModel.isReady },
            correct: { text, keep, thorough in grammar.correctTyped(text, keeping: keep, thorough: thorough) }
        )
        // A process exit can leave an otherwise valid-looking availability
        // marker behind. The new app process is not warm until it arms audio.
        try? store.clearQuickDictationAvailability()
        recorder.microphonePreference = KeyboardPreferences.microphonePreference
        meterSequence = 0
        recorder.onMeter = { [weak self] levels in self?.persistMeter(levels) }
        recorder.onMaximumDuration = { [weak self] in self?.requestFinish() }
        recorder.onInputRouteChanged = { [weak self] inputName in
            guard let self else { return }
            self.currentMicrophoneName = inputName
            if let inputName {
                self.lastMicrophoneName = inputName
                self.audioAvailability.restore()
            }
        }
        recorder.onAudioSessionLifecycleEvent = { [weak self] event in
            self?.handleAudioSessionLifecycleEvent(event)
        }
        installDarwinObservers()
        loadGatewaySettings()
        refreshSetupStatus()
        adoptPendingHandoff()
        DiagnosticLog.record(.appStarted)
    }

    /// A hand-off is the only reason this app is opened by something other than
    /// the user, and the record that says so is already on disk. Read here
    /// rather than in the first `task`, which runs after the first frame: the
    /// home screen would paint, and then be covered — and a flash of somewhere
    /// else, after a microphone was tapped, reads as the request being lost.
    private func adoptPendingHandoff() {
        guard let recent = try? store.mostRecent() else { return }
        // First, or a dictation the last process died in would open this one
        // on "Swipe back to your app" for a recording nobody is making.
        let record = recoverLeftover(recent)
        guard KeyboardHandoffPresentation.shouldPresent(record) else { return }
        activeRecord = record
    }

    // MARK: - Sessions a process died in

    private func beginWork(on record: SessionRecord) {
        workClaims[record.sessionID] = SessionClaim(record)
        sessionHeartbeat.start(for: record.sessionID)
    }

    private func endWork(on id: UUID) {
        workClaims[id] = nil
        sessionHeartbeat.stop(for: id)
    }

    private func putOnScreen(_ record: SessionRecord) {
        if activeRecord?.sessionID != record.sessionID { statusLine.show(record.sessionID) }
        activeRecord = record
    }

    /// Says something about a session: now if it is the one on screen, or once
    /// it is.
    private func say(_ text: String, about record: SessionRecord) {
        statusLine.say(text, about: record.sessionID, onScreen: activeRecord?.sessionID == record.sessionID)
    }

    /// Puts what a pipeline did on screen, unless a newer dictation is there.
    private func show(_ record: SessionRecord) {
        if desk.mayShow(record.sessionID) { putOnScreen(record) }
    }

    /// Puts the running recording on screen, if there is one and something else
    /// is there: whatever ends a recording has to act on that one.
    private func showRunningRecording() {
        guard let running = desk.recording?.sessionID, activeRecord?.sessionID != running,
              let stored = try? store.load(running)
        else { return }
        activeRecord = stored
    }

    /// The Live Activity, for a session that may speak through it.
    private func activity(for record: SessionRecord) -> LiveActivityManager? {
        desk.mayShow(record.sessionID) ? liveActivity : nil
    }

    /// Throws away the recording of `id`, and nobody else's.
    private func cancelRecording(of id: UUID, keepAudioSessionActive: Bool) {
        guard desk.recording == nil || desk.recording?.sessionID == id else { return }
        recorder.cancelSession(keepAudioSessionActive: keepAudioSessionActive)
    }

    /// Stops the transcription of `id`, and nobody else's.
    private func cancelPipeline(of id: UUID) {
        guard pipelineClaim?.sessionID == id else { return }
        pipelineTask?.cancel()
        pipelineTask = nil
        pipelineClaim = nil
        cancellationMonitorTask?.cancel()
    }

    /// Closes the stream and the early decoder of `id`, and nobody else's.
    @discardableResult
    private func closeCapture(of id: UUID) -> Task<Void, Never>? {
        guard let captureClaim, captureClaim.sessionID == id else { return nil }
        discardIncrementalSession(of: captureClaim)
        return Task { await streamingBridge.cancel(owner: captureClaim) }
    }

    /// A session still marked as this app's work that this process is not
    /// doing: the one that was doing it ended. There is only ever one app
    /// process, so there is no heartbeat to wait out.
    private func recoverLeftover(_ record: SessionRecord) -> SessionRecord {
        guard !desk.isAtWork(record.sessionID),
              AbandonedSession.isLeftover(record, heartbeat: store.lastHeartbeat(for: record.sessionID))
        else { return record }
        return AbandonedSession.recover(record, in: store)
    }

    /// The keyboard took this session over because this app looked dead, and
    /// it was not. Everything still running for it stops without a word: the
    /// session already says what happened, and offers Retry. Unlike a cancel,
    /// the recording is closed and kept, since it is what Retry sends.
    private func standDown(from claim: SessionClaim) {
        let mayShow = desk.mayShow(claim.sessionID)
        cancelPipeline(of: claim.sessionID)
        endWork(on: claim.sessionID)
        if cursorContext?.sessionID == claim.sessionID { cursorContext = nil }
        if desk.ownsCapture(claim) {
            standDownTask = closeCapture(of: claim.sessionID)
            captureStartedAt = nil
            if recorder.isRecording {
                meterLevel = 0
                let shouldRemainReady = activeRecord.map { shouldKeepQuickDictationReady(after: $0) } ?? false
                _ = recorder.stopSession(keepAudioSessionActive: shouldRemainReady)
                if shouldRemainReady {
                    armQuickDictation()
                } else {
                    clearQuickDictationReadiness(deactivateAudioSession: true)
                }
            }
        }
        if mayShow { liveActivity.end(status: "Recording kept", dismissAfter: 0) }
        scheduleLocalEngineRelease(after: EngineWarmPolicy.release(after: .endedByKeyboard))
    }

    /// The only way a pipeline deletes a recording: after its transcript is
    /// saved, or when it turned out to hold nothing worth sending.
    private func deleteAudio(_ url: URL, of record: SessionRecord) {
        guard DictationDesk.mayDelete(url, of: record, stored: try? store.load(record.sessionID)) else { return }
        try? FileManager.default.removeItem(at: url)
    }

#if DEBUG
    /// A coordinator frozen in one state, for `#Preview` only.
    ///
    /// Deliberately not a `convenience init`: the designated initializer above
    /// clears the Quick Dictation marker, installs Darwin observers, reads the
    /// keychain and writes a diagnostic event. A canvas should do none of that.
    /// This one assigns the state being previewed and stops.
    ///
    /// Every stored property it does not name keeps its inline default, so a
    /// new one added above cannot silently leave a fixture half-built.
    init(
        preview record: SessionRecord? = nil,
        setupStatus: SetupStatus = SetupStatus(),
        message: String? = nil,
        meterLevel: Float = 0,
        isRecording: Bool = false,
        quickDictationExpiresAt: Date? = nil,
        quickDictationDuration: QuickDictationDuration? = nil,
        microphoneName: String? = nil,
        transcripts: [SessionRecord]? = nil,
        models: LocalModelManager = LocalModelManager(preview: [])
    ) {
        localModels = models
        let grammarModel = GrammarModelStore(pins: nil, root: nil)
        self.grammarModel = grammarModel
        grammar = GrammarCorrector(directory: { nil }, isReady: { false })
        typedGrammar = TypedGrammarResponder(isEnabled: { false }, correct: { _, _, _ in nil })
        isPreviewFixture = true
        previewIsRecording = isRecording
        previewTranscripts = transcripts
        activeRecord = record
        self.setupStatus = setupStatus
        self.message = message
        self.meterLevel = meterLevel
        self.quickDictationExpiresAt = quickDictationExpiresAt
        self.quickDictationDuration = quickDictationDuration
            ?? (quickDictationExpiresAt == nil ? nil : .tenMinutes)
        currentMicrophoneName = microphoneName
    }
#endif

    func handleDeepLink(_ url: URL) {
        guard !isInert else { return }
        guard url.scheme == AppConfiguration.urlScheme else {
            message = "The keyboard sent an invalid recording request."
            return
        }
        if url.host == "full-access" {
            wantsSystemSettings = true
            openSystemSettingsIfPossible()
            return
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let value = components.queryItems?.first(where: { $0.name == "session" })?.value,
              let id = UUID(uuidString: value)
        else {
            message = "The keyboard sent an invalid recording request."
            return
        }
        switch url.host {
        case "dictate":
            if let requested = try? store.load(id), desk.admitsRecording(id) {
                activeRecord = requested
                // The hand-off can arrive after the keyboard already gave up on
                // it. Announcing a recording that `startSession` will decline to
                // start left the app insisting it was listening when it was not.
                if [.launchingApp, .awaitingReturn].contains(requested.state) {
                    message = "Starting the recording requested by the keyboard…"
                } else if requested.state == .expired {
                    message = "That dictation timed out. Tap Dictate again."
                }
            }
            Task { await startSession(id: id) }
        case "retry":
            retrySession(id: id)
        default:
            message = "The keyboard sent an unsupported action."
        }
    }

    /// The keyboard asked for Settings and the app is still launching.
    ///
    /// `openSettingsURLString` is dropped on the floor while the scene is
    /// inactive, which is exactly the moment a deep link from the keyboard
    /// arrives — so the Locked button appeared to do nothing at all. The
    /// request is held until the scene is active instead.
    private var wantsSystemSettings = false

    /// vocaphone's page in iOS Settings. Keyboards (and Allow Full Access)
    /// live there; there is no public URL for the switch itself.
    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// Spends a held request once iOS will honour it. Safe to call on every
    /// activation: it does nothing unless the keyboard asked.
    func openSystemSettingsIfPossible() {
        guard wantsSystemSettings else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        wantsSystemSettings = false
        openSystemSettings()
    }

    /// Sends the preserved recording again, from the home screen rather than
    /// from the keyboard's deep link. The audio outlives a failed upload or a
    /// failed transcription, and Retry is the action that spends it — a new
    /// recording is the one that throws it away.
    func retryPreservedRecording() {
        guard !isInert else { return }
        guard var record = activeRecord, record.canRetry, desk.admitsRetry(SessionClaim(record)) else { return }
        do {
            record.error = nil
            // The app takes a keyboard recording over: from here it is the
            // only writer, and no keyboard may treat it as its own or orphaned.
            record.capturedInKeyboard = nil
            try record.transition(to: .uploading)
            try commit(&record)
            activeRecord = record
            message = "Retrying with the preserved recording…"
            startPipeline(record)
        } catch {
            message = "The preserved recording is no longer retryable."
        }
    }

    func requestMicrophonePermission(armQuickDictationOnGrant: Bool = true) {
        guard !isInert else { return }
        recorder.requestPermission { [weak self] granted in
            guard let self else { return }
            if granted {
                self.message = "Microphone permission granted."
                if armQuickDictationOnGrant, KeyboardPreferences.quickDictationArmable {
                    self.armQuickDictation()
                }
            } else {
                self.message = "Microphone permission denied."
            }
            self.refreshSetupStatus()
        }
    }

    private func noteUserArms() {
        audioAvailability.userArms()
        wantedAtOffCount = standbyOffCount
    }

    func prepareQuickDictationIfEnabled() {
        guard !isInert else { return }
        debugQuickDictation(
            "prepare enabled=\(KeyboardPreferences.quickDictationEnabled) "
                + "paused=\(KeyboardPreferences.quickDictationPausedUntilRelaunch) "
                + "permission=\(recorder.recordPermission.rawValue) "
                + "recording=\(recorder.isRecording)"
        )
        noteUserArms()
        guard KeyboardPreferences.setupCompleted,
              KeyboardPreferences.quickDictationArmable,
              audioSessionAvailable,
              recorder.recordPermission == .granted,
              !recorder.isRecording,
              startingSessionID == nil
        else { return }
        armQuickDictation()
    }

    /// Arms because the app came to the front, once there is something on
    /// screen to come back to. Only a cold launch waits; a return arms at once.
    /// Asks whether the app is active at the moment it would arm, not when the
    /// caller set out: callers recover a session first, and the user can leave
    /// during that or during the wait for a frame.
    ///
    /// - Parameter offCount: `standbyOffCount` when arming was asked for,
    ///   before anything was awaited.
    func armQuickDictationOnForeground(offCount: Int) async {
        guard !isInert else { return }
        // UIKit's own state. The shared foreground flag can outlive the
        // process that wrote it.
        var isActive: Bool { UIApplication.shared.applicationState == .active }
        switch StandbyArmTiming.onForeground(isActive: isActive, hasDrawn: hasDrawnFirstFrame) {
        case .leaveToActivation:
            return
        case .afterFirstFrame:
            await FrameWaiter.waitForFrame()
            hasDrawnFirstFrame = true
        case .now:
            break
        }
        guard StandbyArmTiming.stillArms(
            isActive: isActive,
            turnedOffMeanwhile: standbyOffCount != offCount
        ) else { return }
        prepareQuickDictationIfEnabled()
    }

    /// First-run must not look like dictation. The orange status-bar dot is
    /// Quick Dictation waiting to record, and it used to arm on the way back
    /// from Settings.
    func suspendQuickDictationDuringFirstRun() {
        guard !isInert else { return }
        guard !KeyboardPreferences.setupCompleted else { return }
        clearQuickDictationReadiness(deactivateAudioSession: true)
    }

    /// Called every time vocaphone reaches the foreground. A pause taken from
    /// the Live Activity lasts exactly until the user comes back — which is the
    /// whole point of it being a pause — so this runs before the arming check
    /// rather than being folded into it.
    func endQuickDictationPause() {
        guard !isInert else { return }
        guard KeyboardPreferences.quickDictationPausedUntilRelaunch else { return }
        KeyboardPreferences.quickDictationPausedUntilRelaunch = false
        debugQuickDictation("pause cleared on foreground")
    }

    /// - Parameter whenOnScreen: for a request that can arrive while the app is
    ///   still launching: arm as coming to the front does, not at once.
    func setQuickDictationEnabled(_ enabled: Bool, whenOnScreen: Bool = false) {
        guard !isInert else { return }
        KeyboardPreferences.quickDictationEnabled = enabled
        noteUserArms()
        // Either way the pause has been overtaken by a deliberate choice: on,
        // and the user wants it armed now; off, and the durable switch is the
        // stronger statement. The same goes for the recovery offer: the user has
        // just answered the question it exists to ask.
        KeyboardPreferences.quickDictationPausedUntilRelaunch = false
        KeyboardPreferences.quickDictationRecoveryOfferPending = false
        if enabled {
            if recorder.recordPermission == .granted {
                if whenOnScreen {
                    let offCount = standbyOffCount
                    Task { await armQuickDictationOnForeground(offCount: offCount) }
                } else {
                    armQuickDictation()
                }
            } else {
                requestMicrophonePermission()
            }
        } else {
            disableQuickDictation()
        }
    }

    /// The standby window the user asked for. Changing it re-arms so the new
    /// window starts now, instead of waiting out the old one.
    ///
    /// The preference is assigned rather than compared: Settings binds the
    /// picker straight to the same App Group key, so by the time this runs the
    /// stored value is already the new one and an equality check would never
    /// fire.
    func setQuickDictationDuration(_ duration: QuickDictationDuration) {
        guard !isInert else { return }
        KeyboardPreferences.quickDictationDuration = duration
        noteUserArms()
        guard quickDictationDuration != duration,
              KeyboardPreferences.quickDictationArmable,
              recorder.recordPermission == .granted,
              !recorder.isRecording,
              startingSessionID == nil
        else { return }
        armQuickDictation()
    }

    /// The Settings switch turned off: durable, and it stays off until the user
    /// turns it back on.
    func disableQuickDictation() {
        guard !isInert else { return }
        standbyOffCount &+= 1
        KeyboardPreferences.quickDictationEnabled = false
        quickDictationInterruption.forget()
        clearQuickDictationReadiness(deactivateAudioSession: true)
        message = "Quick Dictation is off. The keyboard will open vocaphone next time."
        DiagnosticLog.record(
            .quickDictationStopped,
            metadata: .reason(.userRequested)
        )
    }

    /// The keyboard's VocaPhone switch turned off — the same end as swiping
    /// VocaPhone away in the app switcher. The live window, its microphone and
    /// its Live Activity go; Quick Dictation, its duration and the pause flag
    /// stay exactly as they were, so the next launch (the switch turned back
    /// on, or the keyboard's Start) arms the usual window again.
    func closeFromKeyboard() {
        guard !isInert else { return }
        standbyOffCount &+= 1
        quickDictationInterruption.forget()
        clearQuickDictationReadiness(deactivateAudioSession: true)
        DiagnosticLog.record(
            .quickDictationStopped,
            metadata: .reason(.closedFromKeyboard)
        )
    }

    /// The Live Activity's stop button: this window only. The preference is left
    /// alone, and the next foreground clears the pause flag the intent set.
    func pauseQuickDictation() {
        guard !isInert else { return }
        standbyOffCount &+= 1
        KeyboardPreferences.quickDictationPausedUntilRelaunch = true
        quickDictationInterruption.forget()
        clearQuickDictationReadiness(deactivateAudioSession: true)
        message = "Quick Dictation is paused. Opening vocaphone starts a new window."
        DiagnosticLog.record(
            .quickDictationStopped,
            metadata: .reason(.pausedUntilRelaunch)
        )
    }

    func updateGateway(baseURL: URL, token: String) {
        gatewayClient = GatewayClient(baseURL: baseURL, token: token)
        publishGatewayToKeyboard(baseURL)
    }

    /// The keyboard records gateway dictations itself (`KeyboardDictation`),
    /// so it needs the address the app uses; the token is already in the
    /// shared keychain group.
    private func publishGatewayToKeyboard(_ baseURL: URL) {
        KeyboardGatewayAccess.publish(
            baseURL: baseURL,
            maximumDurationSeconds: GatewayStatusPreferences.reportedMaximumDuration(for: baseURL)
        )
    }

    /// A gateway configured last week may be unreachable today, so the setup
    /// checklist re-verifies rather than trusting the stored result.
    func refreshGatewayHealth() async {
        guard !isInert else { return }
        defer { refreshSetupStatus() }
        guard let value = UserDefaults.standard.string(forKey: "gatewayURL"),
              let baseURL = GatewayEndpoint.validatedURL(from: value),
              let token = try? KeychainStore.loadToken(),
              !token.isEmpty
        else {
            GatewayStatusPreferences.store(
                message: "Not tested",
                engine: "",
                ready: false
            )
            GatewayStatusPreferences.storeLanguageSupport(nil)
            GatewayStatusPreferences.storeStreamingSupport(nil, for: nil)
            GatewayStatusPreferences.clearMaximumDuration()
            KeyboardGatewayAccess.clear()
            return
        }
        let client = GatewayClient(baseURL: baseURL, token: token)
        do {
            try await client.verifyAuthentication()
            let health = try await client.health()
            gatewayClient = client
            GatewayStatusPreferences.store(
                message: health.engineReady
                    ? "Gateway, token, and model are ready."
                    : "Gateway reachable; model is not ready.",
                engine: health.engine.trimmingCharacters(in: .whitespacesAndNewlines),
                ready: health.engineReady
            )
            GatewayStatusPreferences.storeLanguageSupport(health)
            GatewayStatusPreferences.storeStreamingSupport(
                health.streamingSupported,
                for: baseURL
            )
            GatewayStatusPreferences.storeMaximumDuration(health, for: baseURL)
            publishGatewayToKeyboard(baseURL)
        } catch let GatewayError.api(status, _) where status == 401 {
            GatewayStatusPreferences.store(
                message: "Gateway reachable, but the pairing token was rejected.",
                engine: "",
                ready: false
            )
            GatewayStatusPreferences.storeLanguageSupport(nil)
            GatewayStatusPreferences.storeStreamingSupport(nil, for: nil)
        } catch {
            GatewayStatusPreferences.store(
                message: GatewayFailureCopy.message(for: error),
                engine: "",
                ready: false
            )
            GatewayStatusPreferences.storeLanguageSupport(nil)
            GatewayStatusPreferences.storeStreamingSupport(nil, for: nil)
        }
    }

    func setMicrophonePreference(_ preference: MicrophonePreference) {
        guard !isInert else { return }
        guard !recorder.isRecording, startingSessionID == nil else {
            message = "Finish the current recording before changing microphones."
            return
        }
        let shouldRearmQuickDictation = recorder.isStandbyActive
        if shouldRearmQuickDictation {
            clearQuickDictationReadiness(deactivateAudioSession: true)
        }
        KeyboardPreferences.microphonePreference = preference
        recorder.microphonePreference = preference
        currentMicrophoneName = nil
        lastMicrophoneName = nil
        if shouldRearmQuickDictation {
            armQuickDictation()
        } else {
            message = "Microphone set to \(preference.displayName)."
        }
    }

    func startInAppTest() {
        guard !isInert else { return }
        guard transcriptDeletionTask == nil else {
            message = "Wait for transcript deletion to finish before recording."
            return
        }
        guard !recorder.isRecording, startingSessionID == nil else { return }
        var record = SessionRecord(
            state: .idle,
            sourceDocumentID: "in-app-test",
            language: KeyboardPreferences.effectiveTranscriptionLanguage.rawValue,
            style: KeyboardPreferences.writingStyle.rawValue
        )
        record.processingLocation = Self.selectedProcessingLocation()
        captureClaimedTranscriptionSettings()
        do {
            try record.transition(to: .launchingApp)
            try store.save(record)
            activeRecord = record
            message = "Starting the iPhone microphone…"
            Task { await startSession(id: record.sessionID) }
        } catch {
            message = "Could not create the microphone test: \(error.localizedDescription)"
        }
    }

    func requestFinish() {
        guard !isInert else { return }
        // The time limit ends up here too.
        showRunningRecording()
        guard var record = activeRecord, record.state == .recording else { return }
        DiagnosticLog.record(.finishRequested)
        do {
            try record.transition(to: .finalizing)
            try commit(&record)
            activeRecord = record
            liveActivity.update(status: "Finishing recording", canFinish: false)
            startPipeline(record)
        } catch is CancellationError {
            // Cancelled from the keyboard a moment earlier. The shared-state
            // signal tears the recording down; finishing it would bring back a
            // dictation the user threw away.
        } catch {
            message = "Could not finish the recording."
        }
    }

    func cancel() {
        guard !isInert else { return }
        // The pipeline cancelled below would have scheduled this on its way
        // out; cancelled, it never gets there. Deferred so that every exit,
        // including the one with no record, still schedules it.
        defer { scheduleLocalEngineRelease(after: EngineWarmPolicy.release(after: .canceled)) }
        guard var record = activeRecord else { return }
        cancelPipeline(of: record.sessionID)
        endWork(on: record.sessionID)
        closeCapture(of: record.sessionID)
        let shouldRemainReady = shouldKeepQuickDictationReady(after: record)
        cancelRecording(of: record.sessionID, keepAudioSessionActive: shouldRemainReady)
        meterLevel = 0
        do {
            if !record.state.isTerminal {
                try record.transition(to: .canceled)
                try store.save(record)
            }
            store.deleteAudioOfDiscardedSession(record.sessionID)
            activeRecord = record
            if shouldRemainReady {
                armQuickDictation()
                message = "Recording canceled. Quick Dictation is still ready."
            } else {
                clearQuickDictationReadiness(deactivateAudioSession: true)
                message = "Recording canceled."
            }
            liveActivity.end(status: "Canceled", dismissAfter: 0)
        } catch {
            message = "Could not cancel the session."
        }
        // Ends at once, unless another session is still being recorded.
        beginPolling()
    }

    /// Housekeeping runs in the containing app rather than the extension, which
    /// has far less headroom for file work.
    nonisolated func pruneSharedStorage() {
        let store = SharedStore.shared
        let retention = LocalTranscriptionPreferences.transcriptRetention.maximumAge
        Task.detached(priority: .utility) {
            var transcriptCleanupFailed = false
            do {
                try store.pruneSessions()
            } catch {
                transcriptCleanupFailed = true
            }
            try? store.pruneOrphanedAudio()
            // The retention the user chose, which is a promise rather than a
            // storage bound — it deletes finished transcripts however few there
            // are.
            do {
                try store.pruneTranscripts(olderThan: retention)
            } catch {
                transcriptCleanupFailed = true
            }
            do {
                try store.pruneOrphanedSessionSidecars()
            } catch {
                transcriptCleanupFailed = true
            }
            if transcriptCleanupFailed {
                DiagnosticLog.record(.operationFailed, metadata: .error(.transcriptCleanupFailed))
            }
        }
    }

    func recoverRecentSession() async {
        guard !isInert else { return }
        pruneSharedStorage()
        // A shared recording whose transcription iOS ended with the app is
        // still in the inbox, and nothing would ever open it again. One
        // delivered with this launch is minutes old at most and is kept.
        SharedAudioFile.sweepIncomingCopies(
            keeping: SharedAudioQueue.shared.inFlight + [sharedAudioRequest?.url].compactMap { $0 },
            minimumAge: SharedAudioFile.abandonedIncomingAge
        )
        // And the WAV decoded from it, which only the next shared file would
        // otherwise sweep.
        if SharedAudioQueue.shared.inFlight.isEmpty, !isTranscribingSharedAudio {
            SharedAudioFile.sweep(SharedAudioFile.scratchDirectory)
        }
        // A Live Activity belongs to the system and outlives its app, so a
        // jetsam kill or a crash mid-recording strands one in the Dynamic
        // Island still offering Finish for a session that no longer exists.
        // Nothing else notices, because the process that owned it is gone.
        // Whether an activity is genuinely orphaned is the manager's own
        // question — a stale record still says `recording` in exactly the case
        // this is here to clean up, so it cannot be answered from one.
        liveActivity.discardOrphanedActivities()
        // It has the screen and has said how it went.
        if await startWaitingRequest() { return }
        // The session at work first. Any write to an older one makes that the
        // most recent, and on screen it would leave this one without a Finish.
        let recovered = desk.current.flatMap { try? store.load($0) } ?? (try? store.mostRecent())
        // Before the expiry check below, which would throw the recording away.
        guard let record = recovered.map(recoverLeftover) else {
            activeRecord = nil
            message = nil
            return
        }
        // A shared file's transcript saved to History is not a dictation the
        // home card should describe as inserted.
        if record.sourceDocumentID == SessionOrigin.sharedAudio {
            activeRecord = nil
            message = nil
            return
        }
        putOnScreen(record)
        guard !record.state.isTerminal else {
            store.deleteAudioOfDiscardedSession(record.sessionID)
            switch record.state {
            case .completed:
                message = "The transcript was inserted successfully."
            case .canceled:
                message = "Recording canceled."
            case .expired:
                message = "The last dictation timed out and was discarded."
            default:
                message = record.error?.message
            }
            return
        }
        // Never against a capture this process is still making: the watchdog is
        // for a recorder that is gone, and the audio is the one thing here that
        // cannot be recreated. Nor against its own transcription, which can
        // outlast the window without saving anything.
        if !desk.isAtWork(record.sessionID),
           let expired = SessionExpiryPolicy.expireIfStale(record, in: store)
        {
            activeRecord = expired
            store.deleteAudioOfDiscardedSession(expired.sessionID)
            // An insertion that never recorded its result may well have put the
            // text in the field; "discarded" would be wrong, and the transcript
            // is still in the history either way.
            message = record.state == .inserting
                ? "The last insertion was interrupted. Its transcript is in your history."
                : "The last dictation timed out and was discarded."
            return
        }
        if [.launchingApp, .awaitingReturn].contains(record.state) {
            message = "Starting the recording requested by the keyboard…"
            await startSession(id: record.sessionID)
            return
        }
        if record.state == .targetContextChanged {
            message = "A transcript is waiting. Return to the field you dictated for."
            return
        }
        if record.canRetry {
            message = "A recording is preserved and ready to retry."
        }
        // A Retry the keyboard asked for as it opened vocaphone. Its link
        // starts the pipeline, and this does if the link never arrives.
        if record.state == .uploading, record.capturedInKeyboard != true, pipelineClaim == nil { beginPolling() }
    }

    /// Why on-device transcription cannot run right now, or nil when it can
    /// (or is not the route). A model still being hashed after launch counts
    /// as present: it is on disk, and failing a dictation over a check that has
    /// not finished would be the false alarm this is meant to prevent.
    private func localModelUnavailableMessage() -> String? {
        // Apple's model is downloaded by iOS; a missing one is said at the
        // dictation, which downloads it if it can.
        guard LocalTranscriptionPreferences.enabled, !AppleSpeechRoute.isActive else { return nil }
        let id = LocalTranscriptionPreferences.modelIdentifier
        if let id, LocalModelCatalog.descriptor(for: id) != nil,
           localModels.isDownloaded(id) || localModels.verifyingModelIDs.contains(id)
        {
            return nil
        }
        return LocalModelManagerError.modelNotDownloaded(id ?? "none").errorDescription
    }

    /// The recorder may still run for a dictation its keyboard has ended. That
    /// one is stopped first, and again after a start that came to nothing: once
    /// the new one is on screen nobody else looks at it.
    private func startSession(id: UUID) async {
        // Read before anything is awaited: turning vocaphone off wins over a
        // start already under way.
        let offCount = standbyOffCount
        await settleEndedRecording()
        await openSession(id: id, offCount: offCount)
        await settleEndedRecording()
    }

    /// Asked at every signal and poll as well, whoever is on screen.
    private func settleEndedRecording() async {
        guard let end = desk.endOfRecording(in: store), let running = desk.recording else { return }
        if let stored = try? store.load(running.sessionID) {
            let (shown, text) = (activeRecord, message)
            activeRecord = stored
            await follow(stored)
            // Only the recorder's business. What was on screen stays, unless
            // something has started meanwhile.
            if let shown, shown.sessionID != running.sessionID, activeRecord?.sessionID == running.sessionID {
                activeRecord = shown
                message = text
            }
        }
        // Stopped by now, or by its pipeline as that begins. Otherwise here.
        guard desk.recording == running, pipelineClaim != running else { return }
        if end == .discard {
            cancelRecording(of: running.sessionID, keepAudioSessionActive: false)
            clearQuickDictationReadiness(deactivateAudioSession: true)
        }
        standDown(from: running)
    }

    private func openSession(id: UUID, offCount: Int) async {
        // A keyboard request arriving during Delete all waits rather than
        // starting a writer in the middle of the directory sweep.
        if let transcriptDeletionTask { _ = try? await transcriptDeletionTask.value }
        guard startingSessionID == nil || startingSessionID == id else { return }
        guard startingSessionID != id else { return }
        // A recording that is still wanted is not given up for another.
        if let running = desk.recording?.sessionID, running != id,
           (try? store.load(running))?.state == .recording
        {
            refuseStart(id)
            return
        }
        // A dictation is starting; the model it may need must not be dropped
        // out from under it by a release scheduled after the last one.
        localEngineReleaseTask?.cancel()
        startingSessionID = id
        let wantedBefore = wantedAtOffCount
        wantedAtOffCount = offCount
        // Without an open microphone nothing else keeps a background app awake
        // until this is recording or has saved why it is not.
        let assertion = BackgroundAssertion(name: "start-dictation")
        assertion.begin()
        defer {
            assertion.end()
            startingSessionID = nil
            recordingStartFeedback = nil
            // A start that ended without recording (refused, expired,
            // withdrawn, failed) never reaches a pipeline to schedule the
            // release cancelled above, so it schedules it here. One that is
            // recording leaves it to its pipeline.
            if !recorder.isRecording, pipelineTask == nil {
                scheduleLocalEngineRelease(after: EngineWarmPolicy.release(after: .abandoned))
            }
        }

        do {
            guard var record = try store.load(id) else {
                message = "The shared keyboard session was not found."
                return
            }
            guard [.launchingApp, .awaitingReturn].contains(record.state) else { return }
            if record.sourceDocumentID != "in-app-test" {
                if record.startedInContainingApp == true {
                    DiagnosticLog.record(.handoffTreatedAsInApp)
                } else {
                    let feedback = UINotificationFeedbackGenerator()
                    feedback.prepare()
                    recordingStartFeedback = feedback
                }
            }
            // Claim the request before anything slow, so the keyboard's launch
            // fallback knows this app has it. Warming the microphone can take
            // seconds — a first on-device model load, another app releasing the
            // input — and without the claim the keyboard opens vocaphone on top
            // of a Quick Dictation that was seconds from recording.
            record.claimedAt = Date()
            // Resolved here because this is the process that knows the answer,
            // and written before any audio moves so the keyboard and the Live
            // Activity can name the same place the whole way through.
            record.processingLocation = Self.selectedProcessingLocation()
        captureClaimedTranscriptionSettings()
            claimCursorContext(for: id)
            do {
                try commit(&record)
            } catch is CancellationError {
                return
            } catch {
                // The claim is advisory; a failed write must not stop the
                // dictation the user asked for.
            }
            clearQuickDictationMarker()
            activeRecord = record
            // Before the microphone, not at delivery: a selected model that is
            // not on this iPhone — most often the replacement the retired-model
            // migration chose, which still has to be downloaded — would
            // otherwise record a whole dictation and fail at the end of it.
            if let unavailable = localModelUnavailableMessage() {
                try record.transition(to: .transcriptionFailedPermanent)
                record.error = SessionFailure(
                    code: "local_model_unavailable",
                    message: unavailable,
                    recoverable: false
                )
                try commit(&record)
                activeRecord = record
                message = unavailable
                return
            }
            // Asked only when the answer is not already known. Every dictation
            // paid a cross-process round trip to be told what
            // `AVAudioApplication` had already cached, in the moment between
            // the tap and the microphone opening.
            let granted: Bool
            if recorder.recordPermission == .granted {
                granted = true
            } else {
                granted = await withCheckedContinuation { continuation in
                    recorder.requestPermission { continuation.resume(returning: $0) }
                }
            }
            guard granted else {
                try record.transition(to: .permissionDenied)
                record.error = SessionFailure(
                    code: "microphone_permission_denied",
                    message: "Enable microphone access in Settings.",
                    recoverable: false
                )
                try commit(&record)
                activeRecord = record
                message = record.error?.message
                return
            }

            let directory = try localAudioDirectory()
            // Whether the dictation is still wanted, asked on both sides of the
            // chime: before it, so one cancelled while the microphone warmed up
            // does not chime at all, and after it, because the chime is awaited.
            // One that is not ends the way any cancelled start does.
            func stillRequested() throws -> SessionRecord {
                guard standbyOffCount == offCount,
                      let latest = try store.load(id),
                      [.launchingApp, .awaitingReturn].contains(latest.state)
                else { throw CancellationError() }
                return latest
            }
            try await recorder.prepareForRecording { _ = try stillRequested() }
            _ = try stillRequested()
            await soundFeedback.play(.start)
            // The hardware can change during the chime too.
            try await recorder.prepareForRecording { _ = try stillRequested() }
            if let running = desk.recording, running.sessionID != id {
                // Ended while this start waited, and not stopped yet.
                let ended = try? store.load(running.sessionID)
                if let ended, !ended.state.isTerminal, running.wasTakenOver(in: ended) {
                    standDown(from: running)
                } else if ended?.state.isTerminal ?? true {
                    await closeCapture(of: running.sessionID)?.value
                    cancelRecording(of: running.sessionID, keepAudioSessionActive: true)
                    endWork(on: running.sessionID)
                } else {
                    // Still to be transcribed. Its recording is not this
                    // start's to throw away.
                    refuseStart(id)
                    // Nor did it ask for standby: a refused dictation must not
                    // bring back what was turned off before it.
                    wantedAtOffCount = wantedBefore
                    activeRecord = ended
                    await handleSharedStateSignal()
                    return
                }
            }
            // Last, after everything that waits.
            record = try stillRequested()
            let localEngine = LocalTranscriptionPreferences.enabled && !AppleSpeechRoute.isActive
                ? LocalTranscriptionPreferences.modelIdentifier.flatMap {
                    LocalModelCatalog.descriptor(for: $0)?.engine
                }
                : nil
            let shouldUseSherpaIncremental = localEngine == .sherpaOnnx
            // A few hundred milliseconds of tokenizer and session, loaded while
            // the user is still talking rather than after.
            if localEngine != nil, KeyboardPreferences.fixGrammar { grammar.warm() }
            // Stamped here, not at claim: permission prompts and a first
            // on-device model load sit between the two and can take seconds,
            // which would inflate every duration bucket by however long the
            // user waited rather than spoke.
            captureStartedAt = Date()
            captureLostAudio = false
            let audioURL = try recorder.start(
                sessionID: record.sessionID,
                directory: directory,
                includeLocalModelChunks: localEngine != nil,
                maximumDuration: Self.maximumRecordingSeconds()
            )
            // Whatever the last capture left open goes before this one's is.
            if let captureClaim { discardIncrementalSession(of: captureClaim) }
            let claim = SessionClaim(record)
            captureClaim = claim
            if shouldUseSherpaIncremental, let chunks = recorder.localPcmChunks {
                // Started, not awaited. Capture is already running and the
                // chunks queue while the graph builds, so waiting here bought
                // nothing and cost everything downstream of it: the recording
                // state, the Live Activity, and the Finish button the user
                // reaches for the moment they have swiped back.
                //
                // A failure keeps the intact WAV fallback — the finish path
                // retries the same model in batch mode.
                let language = record.language
                let sessionID = record.sessionID
                let nearbyTerms = contextTerms(for: sessionID)
                localSherpaSession = Task { [localModels] in
                    try? await localModels.startSherpaIncrementalSession(
                        chunks: chunks,
                        language: language,
                        contextTerms: nearbyTerms
                    ) { [weak self] text in
                        Task { @MainActor in
                            self?.publishLiveTranscript(text, for: sessionID)
                        }
                    }
                }
            }
            if localEngine == .whisperKit, let chunks = recorder.localPcmChunks {
                let sessionID = record.sessionID
                localWhisperSession = localModels.startWhisperIncrementalSession(
                    chunks: chunks,
                    language: record.language,
                    contextTerms: contextTerms(for: sessionID)
                ) { [weak self] text in
                    self?.publishLiveTranscript(text, for: sessionID)
                }
            }
            if Self.selectedProcessingLocation() == .gateway,
               let client = gatewayClient, let chunks = recorder.pcmChunks {
                let sessionID = record.sessionID
                let language = record.language
                let style = record.style
                let sampleRate = Int(recorder.transcriptionSampleRate)
                let attemptStream = GatewayStatusPreferences.shouldAttemptStreaming(for: client.baseURL)
                await streamingBridge.start(chunks: chunks, owner: claim) { [weak self] in
                    try await client.recordingTransport(
                        sessionID: sessionID, language: language, style: style,
                        sampleRate: sampleRate, attemptTranscriptionStream: attemptStream,
                        onUploadFinished: { [weak self] in
                            await self?.gatewayUploadBodyFinished(sessionID: sessionID)
                        }
                    )
                }
            }
            if record.state == .launchingApp {
                try record.transition(to: .recording)
            } else if record.state == .awaitingReturn {
                try record.transition(to: .recording)
            }
            record.localAudioReference = audioURL.lastPathComponent
            // The write this whole function waits for, and the one a Cancel
            // during the waits above used to lose to.
            try commit(&record)
            beginWork(on: record)
            activeRecord = record
            message = record.isFromShortcut
                ? "Recording. Tap Finish when you are done."
                : record.startedInContainingApp == true
                ? "Recording. Tap Finish on the keyboard when you are done."
                : "Recording. Swipe back to the app where you want to type."
            if record.sourceDocumentID != "in-app-test" {
                // Only while vocaphone is on screen: iOS plays no haptic for an
                // app in the background, so after a quick swipe back this was
                // dropped — silently, which is what made the buzz feel random.
                // The swipe-back screen now taps on arrival instead, which is
                // always on screen; this one adds "recording" for whoever stayed.
                if UIApplication.shared.applicationState == .active {
                    (recordingStartFeedback ?? UINotificationFeedbackGenerator())
                        .notificationOccurred(.success)
                }
                recordingStartFeedback = nil
                liveActivity.start(sessionID: record.sessionID)
            } else {
                // The microphone test stays entirely inside the app and never
                // needs a Dynamic Island handoff.
                liveActivity.stopStandby()
            }
            beginPolling()
        } catch is CancellationError {
            await abandonEndedStart(id)
        } catch {
            cancelRecording(of: id, keepAudioSessionActive: false)
            clearQuickDictationReadiness(deactivateAudioSession: true)
            if var failedRecord = try? store.load(id),
               [.launchingApp, .awaitingReturn].contains(failedRecord.state)
            {
                try? failedRecord.transition(to: .canceled)
                failedRecord.error = SessionFailure(
                    code: DictationFailure.recordingStartFailedCode,
                    message: "The microphone could not start. Try dictating again.",
                    recoverable: false
                )
                try? commit(&failedRecord)
                activeRecord = failedRecord
            }
            DiagnosticLog.record(
                .operationFailed,
                metadata: .error(.recordingStartFailed)
            )
            message = "Recording could not start: \(error.localizedDescription)"
        }
    }

    /// Ends a start that would have interrupted another recording, the way one
    /// ends when the microphone cannot be opened.
    private func refuseStart(_ id: UUID) {
        if cursorContext?.sessionID == id { cursorContext = nil }
        guard var refused = try? store.load(id), [.launchingApp, .awaitingReturn].contains(refused.state)
        else { return }
        refused.error = SessionFailure(
            code: DictationFailure.recordingStartFailedCode,
            message: "Another dictation is still recording. Finish it, then dictate again.",
            recoverable: false
        )
        try? refused.transition(to: .canceled)
        try? commit(&refused)
        DiagnosticLog.record(.operationFailed, metadata: .error(.recordingStartFailed))
    }

    /// Writes this coordinator's copy of a session unless the keyboard ended it
    /// meanwhile; see ``SharedStore/saveUnlessEnded(_:)``. Most writes here
    /// follow an await, and an ended session throws `CancellationError`, which
    /// every caller treats as "stop quietly". `record` becomes what was written.
    private func commit(_ record: inout SessionRecord) throws {
        defer {
            if cursorContext?.sessionID == record.sessionID, !Self.needsCursorContext(record.state) {
                cursorContext = nil
            }
        }
        record = try store.saveUnlessEnded(record)
    }

    /// States in which a session's transcript is still to be decoded or
    /// finished. Past them, its cursor-context terms are forgotten.
    private static func needsCursorContext(_ state: SessionState) -> Bool {
        [.idle, .launchingApp, .awaitingReturn, .recording, .finalizing, .uploading, .transcribing]
            .contains(state)
    }

    /// The keyboard cancelled, expiry retired the session, or vocaphone was
    /// turned off, while it was starting. Its record is the truth, so everything this start set going
    /// stops — the same teardown a Cancel during recording gets. The
    /// shared-state signal may already have done some of it; all of it is safe
    /// to repeat.
    private func abandonEndedStart(_ id: UUID) async {
        if cursorContext?.sessionID == id { cursorContext = nil }
        await closeCapture(of: id)?.value
        if captureClaim?.sessionID == id { captureStartedAt = nil }
        var latest = try? store.load(id)
        // Turned off rather than cancelled: the request is still open, and
        // would be started again.
        if var open = latest, [.launchingApp, .awaitingReturn].contains(open.state) {
            try? open.transition(to: .canceled)
            try? commit(&open)
            latest = open
        }
        let shouldRemainReady = latest.map { shouldKeepQuickDictationReady(after: $0) } ?? false
        cancelRecording(of: id, keepAudioSessionActive: shouldRemainReady)
        if shouldRemainReady {
            armQuickDictation()
        } else {
            clearQuickDictationReadiness(deactivateAudioSession: true)
        }
        if let latest { activeRecord = latest }
        showRunningRecording()
        message = latest?.state == .expired
            ? "The dictation timed out and was discarded."
            : "Recording canceled."
    }

    private func retrySession(id: UUID) {
        // Already running, or another session is at work. Then nothing is
        // written: the keyboard, which is waiting for this app to take the
        // Retry up, offers it again when it does not.
        if let stored = try? store.load(id), !desk.admitsRetry(SessionClaim(stored)) { return }
        guard var record = try? store.load(id),
              record.state == .uploading,
              record.localAudioReference != nil
        else {
            message = "The preserved recording is no longer retryable."
            return
        }
        if record.capturedInKeyboard == true {
            // Taken over by the app, as in `retryPreservedRecording`.
            record.capturedInKeyboard = nil
            try? commit(&record)
        }
        activeRecord = record
        startPipeline(record)
    }

    private func startPipeline(_ incoming: SessionRecord) {
        var record = incoming
        let claim = SessionClaim(record)
        guard pipelineClaim != claim else { return }
        // Retry can arrive before the notice that the session was taken over,
        // with the first attempt still recording or decoding. It ends here, so
        // this one reads the recording and nothing the other left open.
        if let old = desk.superseded(by: claim) { standDown(from: old) }
        // The last dictation, still being transcribed as this one ends: its
        // session goes back to Retry.
        if let displaced = desk.displaced(by: claim) {
            AbandonedSession.returnToRetry(displaced, in: store)
            endWork(on: displaced.sessionID)
        }
        pipelineTask?.cancel()
        localEngineReleaseTask?.cancel()
        pipelineClaim = claim
        beginWork(on: record)
        if record.retryRequestedAt != nil {
            // Taken up: from here a kill leaves an interrupted upload, not a
            // request.
            record.retryRequestedAt = nil
            try? commit(&record)
            if activeRecord?.sessionID == record.sessionID { activeRecord = record }
        }
        pipelineTask = Task { [weak self, record, standDownTask] in
            await standDownTask?.value
            // Canceled or replaced during that wait: whoever did it settled
            // this session.
            guard let self, self.pipelineClaim == claim else { return }
            await self.finalizeAndTranscribe(record)
            // A pipeline that stopped because the keyboard cancelled or expired
            // the session leaves the teardown — the Live Activity, the record
            // this app shows — to the shared-state signal. Polling stopped when
            // the pipeline began, so if iOS dropped that Darwin notification
            // nothing else is watching any more. Ask once now; a signal that
            // already ran has made `activeRecord` terminal and this is skipped.
            if let active = self.activeRecord,
               active.sessionID == record.sessionID, !active.state.isTerminal,
               let stored = try? self.store.load(record.sessionID),
               [.canceled, .expired].contains(stored.state) || claim.wasTakenOver(in: stored)
            {
                await self.handleSharedStateSignal()
            }
            guard self.pipelineClaim == claim else { return }
            self.pipelineClaim = nil
            self.pipelineTask = nil
            self.endWork(on: claim.sessionID)
            self.scheduleLocalEngineRelease(after: EngineWarmPolicy.release(after: .pipelineFinished))
        }
    }

    /// The backstop, not the mechanism.
    ///
    /// A clock is the wrong instrument here: thirty seconds of quiet costs the
    /// next dictation the two or three seconds of rebuilding a model nothing
    /// was short of. So the model is dropped when memory is actually wanted —
    /// the system says so — or the standby window it belonged to has ended, and
    /// this is only the long stop for a window that stays armed all day with
    /// nothing happening in it.
    private func scheduleLocalEngineRelease(after delay: Duration) {
        localEngineReleaseTask?.cancel()
        localEngineReleaseTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.releaseLocalEnginesIfIdle()
        }
    }

    /// Loads the selected on-device model for an armed standby window, and
    /// schedules its release if no dictation comes. A model already loaded or
    /// loading is left alone, with the release it already has. See
    /// `armQuickDictation`.
    private func warmModelForStandby(_ arming: EngineWarmPolicy.StandbyArming) {
        guard EngineWarmPolicy.warmsModel(
            on: arming,
            appInForeground: localModels.isInForeground
        ), let id = EngineWarmPolicy.standbyTarget(
            onDeviceRoute: LocalTranscriptionPreferences.enabled && !AppleSpeechRoute.isActive,
            selectedModelID: LocalTranscriptionPreferences.modelIdentifier,
            isDownloaded: localModels.isDownloaded,
            // A shared file counts: its decode holds the loaded engine, so a
            // different model would be loaded beside it.
            dictationInProgress: isDictationBusy || isTranscribingSharedAudio
        ), let descriptor = LocalModelCatalog.descriptor(for: id)
        else { return }
        // A load already in flight stays the owner: it is the one that will
        // install the model, so it is the one that has to let it go.
        guard standbyWarmUp.begin() else { return }
        let language = KeyboardPreferences.effectiveTranscriptionLanguage.rawValue
        Task { [weak self] in
            guard let self else { return }
            let loaded = await self.localModels.warm(descriptor, language: language)
            if loaded { DiagnosticLog.record(.localEngineWarmedForStandby) }
            // A dictation that started meanwhile owns the model now, and
            // schedules the usual idle release when it ends.
            let dictationOwnsModel = self.pipelineTask != nil || self.recorder.isRecording
                || self.startingSessionID != nil
            switch self.standbyWarmUp.finish(loaded: loaded, dictationOwnsModel: dictationOwnsModel) {
            case .nothingToRelease:
                break
            case .releaseNow:
                self.releaseLocalEnginesIfIdle()
            case .hold:
                self.scheduleLocalEngineRelease(after: EngineWarmPolicy.standbyHold)
            }
        }
    }

    /// Never mid-dictation: a recording in flight is about to need the model, a
    /// transcription in flight is holding it, and a session that has stopped
    /// recording but not yet reached its end is between the two — which is
    /// exactly where the finish path clears standby, so the record's own state
    /// is checked rather than the pipeline alone.
    private func releaseLocalEnginesIfIdle() {
        // Asked while a standby load is still building finds nothing to drop
        // yet; the load applies it when it lands.
        standbyWarmUp.noteReleaseRequest()
        guard !isInert, !isTranscribingSharedAudio,
              EngineWarmPolicy.enginesIdle(
                  pipelineRunning: pipelineTask != nil,
                  recording: recorder.isRecording,
                  starting: startingSessionID != nil
              )
        else { return }
        grammar.release()
        // Only when something was actually let go: a line saying a release
        // recovered nothing is a line that makes the log harder to read.
        guard localModels.releaseLoadedEngines() else { return }
        // The pending timer was for the model that just went, and could cut
        // short the next one. Restarted rather than cancelled: a Writing check
        // can load the grammar model again, and nothing else would release it.
        scheduleLocalEngineRelease(after: EngineWarmPolicy.idleRelease)
        // The number this exists to move, recorded where the keyboard's own
        // headroom is recorded, so the two can be read against each other.
        DiagnosticLog.record(
            .localEngineReleased,
            metadata: .megabytesAvailable(Int(os_proc_available_memory() / (1024 * 1024)))
        )
    }

    private func beginPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard let interval = SessionPollingPolicy.interval(
                    for: self.activeRecord?.state, isRecording: self.recorder.isRecording
                ) else { return }
                try? await Task.sleep(for: .milliseconds(Int(interval * 1_000)))
                guard !Task.isCancelled else { return }
                await self.handleSharedStateSignal()
            }
        }
    }

    private func gatewayUploadBodyFinished(sessionID: UUID) {
        guard !Task.isCancelled, var record = activeRecord, record.sessionID == sessionID,
              record.state == .uploading else { return }
        do {
            try record.transition(to: .transcribing)
            try commit(&record)
            show(record)
            DiagnosticLog.record(.uploadCompleted)
            DiagnosticLog.record(.transcriptionStarted)
            say("Transcribing on your gateway…", about: record)
            activity(for: record)?.update(status: "Transcribing on your gateway", canFinish: false)
        } catch is CancellationError {
            // Cancelled while the body was in flight; the pipeline stops too.
        } catch {
            DiagnosticLog.record(.operationFailed)
        }
    }

    private func finalizeAndTranscribe(_ incoming: SessionRecord) async {
        let finishStarted = ContinuousClock.now
        // Finishing usually runs with this app behind whatever the user is
        // typing into, and once Quick Dictation stops standing by, the audio
        // session is released below — after which nothing keeps the process
        // running. A cold model load takes seconds, and without this iOS can
        // suspend it half-way: the first dictation after a quiet spell failed
        // where the next one, on a model already loaded, succeeded.
        let backgroundAssertion = BackgroundAssertion(name: "finish-dictation")
        backgroundAssertion.begin()
        defer { backgroundAssertion.end() }
        let claim = SessionClaim(incoming)
        // A newer dictation can have begun already. It has the recorder and the
        // screen then, and this one its file.
        let ownsScreen = desk.mayShow(claim.sessionID)
        if ownsScreen { pollingTask?.cancel() }
        // This pipeline's own: a Retry may have replaced both by the time it
        // unwinds.
        let monitor = beginCancellationMonitoring(claim)
        defer { monitor.cancel() }
        var record = incoming
        let shouldRemainReady = shouldKeepQuickDictationReady(after: record)
        let wasRecording = desk.recording == claim
        let captured = wasRecording ? recorder.stopSession(keepAudioSessionActive: true) : nil
        let output = captured?.file ?? resolvedAudioURL(for: record)
        // Left by a process that was killed while writing it, the file says it
        // is empty.
        let audioUnreadable = !wasRecording
            && output.map { RecordingWAV.repairIfUnfinished(at: $0) == .failed } ?? false
        DiagnosticLog.record(.captureStopped)
        if desk.ownsCapture(claim), let started = captureStartedAt {
            record.recordCaptureDuration(startedAt: started)
            lastRecordingDuration = record.recordedSeconds ?? 0
            captureStartedAt = nil
            // Only a capture made by this process may replace the duration.
            // A retry has no microphone clock and must keep the value already
            // persisted on its session instead of borrowing another session's.
        }
        if wasRecording {
            // Feedback is optional and should never sit in front of gateway work.
            Task { await soundFeedback.play(.stop) }
        }
        if ownsScreen {
            meterLevel = 0
            if shouldRemainReady {
                armQuickDictation()
            } else {
                clearQuickDictationReadiness(deactivateAudioSession: true)
            }
        }
        guard let output, FileManager.default.fileExists(atPath: output.path) else {
            discardIncrementalSession(of: claim)
            await fail(
                &record,
                state: .uploadFailedRecoverable,
                code: "audio_missing",
                message: "The recording file is missing."
            )
            return
        }
        // Read as it is, it would pass for silence and be deleted.
        guard !audioUnreadable else {
            await fail(
                &record,
                state: .uploadFailedRecoverable,
                code: RecordingWAV.unreadableCode,
                message: "The recording could not be opened. It is kept. Retry to try again."
            )
            return
        }

        // A recording of digital silence is what iOS hands an app whose
        // microphone another app took mid-session. Transcribing it would spend
        // the whole wait to report an empty transcript, which tells the user
        // nothing they can act on.
        if let captured, captured.peakLevel <= CaptureFormat.silenceThreshold {
            await streamingBridge.cancel(owner: claim)
            discardIncrementalSession(of: claim)
            deleteAudio(output, of: record)
            await fail(
                &record,
                state: .transcriptionFailedPermanent,
                code: "microphone_silenced",
                message: SilentCapturePolicy.failureMessage(audioWasInterrupted: captureLostAudio),
                recoverable: false
            )
            return
        }

        // Writing the file failed part-way — a full disk, most often — so it
        // holds only the start of what was said. The streamed copy is whole,
        // and both routes use it first; where the file is all there is, the
        // user is told rather than handed a transcript of half a dictation.
        // Kept on the record, saved just below, so that a retry after some
        // other failure — one that has no stream left — still tells them.
        if captured?.fileIncomplete == true {
            record.fileIncompleteUntold = true
        }
        let fileIncomplete = record.fileIncompleteUntold == true

        // Re-resolved and persisted before any of finalizing, uploading or
        // transcribing. The route in force *now* is the one about to run, and a
        // session claimed by an older build carries no route at all — either way
        // this is where the record stops being able to mislead.
        record.processingLocation = Self.selectedProcessingLocation()

        captureClaimedTranscriptionSettings()
        do {
            try commit(&record)
        } catch is CancellationError {
            await streamingBridge.cancel(owner: claim)
            discardIncrementalSession(of: claim)
            return
        } catch {
            // As before: the route is advisory, and the writes below retry it.
        }

        // Local inference deliberately happens before the gateway guard. A
        // device configured for on-device transcription must still work with no
        // gateway URL, token, network, or server health result at all.
        if Self.selectedProcessingLocation() == .onDevice {
            await streamingBridge.cancel(owner: claim)
            await finalizeLocally(&record, audioURL: output, captured: captured, fileIncomplete: fileIncomplete)
            return
        }

        guard let client = gatewayClient else {
            await streamingBridge.cancel(owner: claim)
            await fail(
                &record,
                state: .serverUnavailable,
                code: "gateway_not_configured",
                message: "Configure and test the transcription gateway in vocaphone."
            )
            return
        }

        do {
            if record.state == .finalizing || record.canRetry {
                try record.transition(to: .uploading)
            }
            try commit(&record)
            show(record)

            // Checked before anything is sent: see `exceedsGateway`. The gateway
            // is only asked again when its saved limit would refuse this one.
            let gatewayCheck = await RecordingLengthLimit.checkGateway(
                recordedSeconds: record.recordedSeconds,
                savedSeconds: GatewayStatusPreferences.reportedMaximumDuration(for: client.baseURL),
                askGateway: {
                    let health = try await client.health()
                    GatewayStatusPreferences.storeMaximumDuration(health, for: client.baseURL)
                    return health.maximumDurationSeconds
                }
            )
            if gatewayCheck.exceeds {
                await streamingBridge.cancel(owner: claim)
                await fail(
                    &record,
                    state: .uploadFailedRecoverable,
                    code: DictationFailure.tooLongForGatewayCode,
                    message: RecordingLengthLimit.tooLongForGatewayMessage(
                        gatewayReportedSeconds: gatewayCheck.gatewaySeconds
                    )
                )
                return
            }

            say("Finishing the recording…", about: record)
            activity(for: record)?.update(status: "Finishing recording", canFinish: false)

            if let transcript = await streamingBridge.finish(
                // Without a capture of its own there is no telling, so the file.
                droppedChunks: captured?.droppedStreamChunks ?? 1, owner: claim
            ) {
                // A gateway transcript: Fix grammar is on-device only.
                record.transcriptWithoutGrammar = nil
                record.transcriptLanguage = nil
                let finished = try await finishedFromGateway(transcript, for: record)
                // Again here, on the main actor: a cancel can land between the pass
                // ending and this resuming. Nothing suspends from here to delivery.
                try Task.checkCancellation()
                record.transcript = finished
                record.error = nil
                try record.transition(to: .readyToInsert)
                try commit(&record)
                show(record)
                DiagnosticLog.record(.transcriptReady)
                Self.recordGatewayTiming(since: finishStarted, audioSentEarly: true)
                UserDefaults.standard.set(
                    "Gateway and speech-to-text model are ready.",
                    forKey: GatewayStatusPreferences.healthMessageKey
                )
                deleteAudio(output, of: record)
                let readyStatus = markTranscriptDelivered(for: record)
                activity(for: record)?.end(status: readyStatus)
                return
            }

            if fileIncomplete {
                // Told now, so the retry this offers sends what was saved.
                record.fileIncompleteUntold = nil
                await fail(
                    &record,
                    state: .uploadFailedRecoverable,
                    code: "audio_missing",
                    message: Self.incompleteRecordingMessage(retrying: "send")
                )
                return
            }

            say("Uploading to your gateway…", about: record)
            activity(for: record)?.update(status: "Sending to your gateway", canFinish: false)

            // A reachable server can still have no usable model. Check before
            // sending audio or entering the long-running transcription request.
            let health = try await client.health()
            GatewayStatusPreferences.storeMaximumDuration(health, for: client.baseURL)
            guard health.engineReady else {
                await fail(
                    &record,
                    state: .serverUnavailable,
                    code: "engine_not_ready",
                    message: "Your gateway's speech-to-text model is not ready. "
                        + "Select and load a model in the gateway, then retry. Your recording is kept."
                )
                return
            }
            let created = try await client.createSession(
                id: record.sessionID,
                language: record.language,
                style: record.style
            )
            record.serverJobID = created.jobID
            try commit(&record)
            show(record)
            DiagnosticLog.record(.uploadStarted)
            let sessionID = record.sessionID
            let transcript: String
            do {
                let uploaded = try await client.uploadAudio(
                    sessionID: sessionID, fileURL: output, finishOnUpload: true,
                    onUploadFinished: { [weak self] in
                        await self?.gatewayUploadBodyFinished(sessionID: sessionID)
                    }
                )
                try record.transition(to: .transcribing)
                try commit(&record)
                show(record)
                let finished = try await client.finishUploaded(sessionID: record.sessionID, uploaded: uploaded)
                guard let text = finished.transcript, !text.isEmpty else {
                    throw GatewayError.api(status: 500, code: finished.errorCode ?? "empty_transcript")
                }
                transcript = text
            } catch let GatewayError.api(_, code)
                where GatewayLanguageFallback.shouldResend(code: code, language: record.language) {
                // Usually a misread of a clear recording rather than a language
                // the model lacks: see `GatewayLanguageFallback`.
                transcript = try await client.resendAsAutomatic(
                    refusedSessionID: sessionID, fileURL: output,
                    requested: record.language, style: record.style
                )
                if record.state == .uploading {
                    try record.transition(to: .transcribing)
                    try commit(&record)
                    show(record)
                }
            }
            // A gateway transcript: Fix grammar is on-device only.
            record.transcriptWithoutGrammar = nil
            record.transcriptLanguage = nil
            let finished = try await finishedFromGateway(transcript, for: record)
            // On the main actor, as above: nothing suspends from here to delivery.
            try Task.checkCancellation()
            record.transcript = finished
            record.error = nil
            try record.transition(to: .readyToInsert)
            try commit(&record)
            show(record)
            DiagnosticLog.record(.transcriptReady)
            Self.recordGatewayTiming(since: finishStarted, audioSentEarly: false)
            UserDefaults.standard.set(
                "Gateway and model are ready.",
                forKey: GatewayStatusPreferences.healthMessageKey
            )
            deleteAudio(output, of: record)
            let readyStatus = markTranscriptDelivered(for: record)
            activity(for: record)?.end(status: readyStatus)
        } catch {
            if Task.isCancelled || error is CancellationError {
                return
            }
            let code = redactedErrorCode(error)
            // Nothing in the recording was speech. That is not the gateway
            // failing, and a Retry that resends the same silence cannot work,
            // so it ends here with a new recording as the way on.
            if DictationFailure.gatewayFoundNoSpeech(code: code) {
                deleteAudio(output, of: record)
                await failForNoSpeech(&record)
                return
            }
            // The gateway's model cannot transcribe the chosen language. Retrying
            // replays the same pairing, so this fails permanently and says what to
            // change instead of promising a retry that cannot succeed.
            if code == "language_unsupported" {
                await fail(
                    &record,
                    state: .transcriptionFailedPermanent,
                    code: code,
                    message: "Your gateway's model does not support this language. "
                        + "Choose Automatic or another language in Settings.",
                    recoverable: false
                )
                return
            }
            // Refused in the chosen language and again as Automatic. The same
            // audio cannot do better, and saying it again usually does.
            if code == GatewayLanguageFallback.misreadCode {
                await fail(
                    &record,
                    state: .transcriptionFailedPermanent,
                    code: code,
                    message: GatewayLanguageFallback.misreadMessage,
                    recoverable: false
                )
                return
            }
            let state: SessionState
            if error is URLError {
                state = .serverUnavailable
            } else if record.state == .uploading {
                state = .uploadFailedRecoverable
            } else {
                state = .transcriptionFailedRecoverable
            }
            await fail(
                &record,
                state: state,
                code: code,
                message: error is URLError
                    ? "Check that your gateway is running and connected, then retry. Your recording is kept."
                    : "Check your gateway and its selected model, then retry. Your recording is kept."
            )
        }
    }

    /// A gateway's transcript, finished off the main actor. Throws if the
    /// dictation was cancelled meanwhile.
    private func finishedFromGateway(_ transcript: String, for record: SessionRecord) async throws -> String {
        let style = WritingStyle(rawValue: record.style) ?? .casual
        let language = record.language
        // Spelling on this iPhone only: the terms are never sent.
        let nearbyTerms = contextTerms(for: record.sessionID)
        return try await DictatedTranscript.offCaller {
            DictatedTranscript.finished(
                transcript,
                style: style,
                // Only repair reads this on a gateway route — the style is
                // already applied — but a German transcript keeps its "um"
                // only if this stage is told the language.
                language: language,
                styledUpstream: true,
                repairSpeech: KeyboardPreferences.repairSpeech,
                spokenPunctuation: KeyboardPreferences.spokenPunctuation,
                spokenLists: KeyboardPreferences.spokenLists,
                numbersAsDigits: KeyboardPreferences.numbersAsDigits,
                smallNumbersAsWords: KeyboardPreferences.smallNumbersAsWords,
                spokenEmoji: KeyboardPreferences.spokenEmoji,
                chineseScript: KeyboardPreferences.chineseScript,
                serbianLatin: KeyboardPreferences.serbianLatin,
                contextTerms: nearbyTerms,
                tagger: { PosTagger.appShared }
            )
        }
    }

    /// Finish to transcript on the gateway route, comparable with the same
    /// line the keyboard writes when it records a dictation itself.
    private static func recordGatewayTiming(since start: ContinuousClock.Instant, audioSentEarly: Bool) {
        DiagnosticLog.record(
            .gatewayTranscriptionTimed,
            metadata: .gatewayTranscriptionTimed(
                milliseconds: Int((ContinuousClock.now - start) / .milliseconds(1)),
                audioSentEarly: audioSentEarly
            )
        )
    }

    /// The recording file was cut short and nothing whole could stand in for it.
    private struct IncompleteRecording: Error {}

    private static func incompleteRecordingMessage(retrying verb: String) -> String {
        "Only part of this recording could be saved — this iPhone may be out of storage. "
            + "Retry to \(verb) the part that was saved."
    }

    private func finalizeLocally(
        _ record: inout SessionRecord,
        audioURL: URL,
        captured: CaptureOutcome?,
        fileIncomplete: Bool = false
    ) async {
        do {
            if record.state == .finalizing || record.canRetry {
                try record.transition(to: .uploading)
            }
            try commit(&record)
            show(record)
            say("Transcribing on this iPhone…", about: record)
            activity(for: record)?.update(status: "Transcribing on this iPhone", canFinish: false)
            try record.transition(to: .transcribing)
            try commit(&record)
            show(record)

            let started = ContinuousClock.now
            // The only place the graph is waited for. By now the user has
            // spoken, which is usually longer than it took to build.
            //
            // Taken before the wait, and only by the session they heard: a new
            // recording can put its own here meanwhile.
            let heardHere = desk.ownsCapture(SessionClaim(record))
            let building = heardHere ? localSherpaSession : nil
            let whisperSession = heardHere ? localWhisperSession : nil
            // A chunk the queue refused never reached the decoder, so the
            // session cannot know it is short. Only the recorder can say.
            let droppedLocalChunks = captured?.droppedLocalChunks == true
            if heardHere {
                localSherpaSession = nil
                localWhisperSession = nil
            }
            let incremental = await building?.value
            let transcribed: LocalModelManager.LocalTranscription
            if #available(iOS 26, *), AppleSpeechRoute.isActive {
                // Apple's model reads the finished file; nothing ran early.
                if fileIncomplete { throw IncompleteRecording() }
                transcribed = try await Self.transcribeWithAppleSpeech(
                    audioURL: audioURL,
                    language: record.language,
                    contextTerms: contextTerms(for: record.sessionID)
                )
            } else if let incremental {
                let incrementalResult = await incremental.finish()
                let partial = LocalModelManager.LocalTranscription(
                    text: incrementalResult.transcript.text,
                    language: incrementalResult.transcript.language,
                    decodedEarly: incrementalResult.reusedEarlyDecode,
                    trimmedMilliseconds: incrementalResult.trimmedMilliseconds,
                    confidence: incrementalResult.transcript.confidence
                )
                // A whole-file retry for an empty result, and equally for one
                // that lost a chunk: the attention families answer a long
                // waveform with no tokens often enough that a partial result is
                // the common case, not the rare one, and the seconds it is
                // missing are invisible in the text it did produce. The retry
                // levels the gain over the whole recording and splits on
                // different boundaries, which is what recovers them.
                let needsWholeFile = partial.text.isEmpty || incrementalResult.droppedAudibleChunk
                    || droppedLocalChunks
                if needsWholeFile, fileIncomplete {
                    // The whole-file retry would read only the file's first part.
                    // What the session heard is the better answer, if it has one.
                    guard !partial.text.isEmpty else { throw IncompleteRecording() }
                    transcribed = partial
                } else if needsWholeFile {
                    do {
                        let wholeFile = try await localModels.transcribe(
                            audioURL: audioURL,
                            language: record.language,
                            contextTerms: contextTerms(for: record.sessionID)
                        )
                                transcribed = incrementalResult.supersededBy(wholeFile.text)
                            ? wholeFile
                            : partial
                    } catch {
                        // Incomplete beats nothing, but only when there is
                        // something, and never for a session the user has
                        // already walked away from.
                        guard !partial.text.isEmpty,
                              !Task.isCancelled,
                              !(error is CancellationError)
                        else { throw error }
                        transcribed = partial
                    }
                } else {
                    transcribed = partial
                }
            } else {
                // Its capture is only the recording if none of it was refused.
                let streamed = droppedLocalChunks ? nil : whisperSession
                if droppedLocalChunks { await whisperSession?.cancel() }
                // And only a Whisper model reads it: a dictation started under
                // Whisper and finished under another engine is decoded from the
                // file, which is then all there is.
                if fileIncomplete, streamed == nil || !localModels.selectedModelReadsStreamedCapture {
                    await whisperSession?.cancel()
                    throw IncompleteRecording()
                }
                transcribed = try await localModels.transcribe(
                    audioURL: audioURL,
                    language: record.language,
                    whisperSession: streamed,
                    contextTerms: contextTerms(for: record.sessionID)
                )
            }
            DiagnosticLog.record(
                .localTranscriptionTimed,
                metadata: .localTranscriptionTimed(
                    milliseconds: Int((ContinuousClock.now - started) / .milliseconds(1)),
                    decodedEarly: transcribed.decodedEarly,
                    trimmedMilliseconds: transcribed.trimmedMilliseconds
                )
            )
            let text = transcribed.text
            // The styles punctuate by script, so the language has to be the one
            // the finished text is written in. With Automatic selected the
            // record only says "auto", and a model that detected Hindi would
            // otherwise have its Devanagari finished with a Latin full stop.
            // When translating, that language is the target rather than the one
            // that was spoken — which is why the target has to be named here
            // and not left to the requested language to win.
            let style = WritingStyle(rawValue: record.style) ?? .casual
            let language = ModelLanguageSupport.outputLanguage(
                requested: record.language,
                reported: transcribed.language,
                translateTo: KeyboardPreferences.translationTarget
            )
            let speech = transcribed.speech
            let repairSpeech = KeyboardPreferences.repairSpeech
            let spokenPunctuation = KeyboardPreferences.spokenPunctuation
            let spokenLists = KeyboardPreferences.spokenLists
            let numbersAsDigits = KeyboardPreferences.numbersAsDigits
            let smallNumbersAsWords = KeyboardPreferences.smallNumbersAsWords
            let spokenEmoji = KeyboardPreferences.spokenEmoji
            let chineseScript = KeyboardPreferences.chineseScript
            let serbianLatin = KeyboardPreferences.serbianLatin
            let snippets = SnippetStore.snippets
            let vocabulary = CustomVocabulary.terms(LocalTranscriptionPreferences.customVocabulary)
            let replacements = LocalTranscriptionPreferences.replacements
            let lowConfidenceWords = transcribed.confidence.lowConfidenceWords
            let nearbyTerms = contextTerms(for: record.sessionID)
            // The on-device route only: the gateway calls above pass
            // `styledUpstream` and no grammar.
            let grammar: GrammarCorrector? = KeyboardPreferences.fixGrammar ? grammar : nil
            let learnedWords = grammar == nil ? [] : LearnedWordStore().snapshot().words
            let finish: @Sendable (GrammarCorrector?) -> String = { grammar in
                DictatedTranscript.finished(
                    text,
                    style: style,
                    language: language,
                    speech: speech,
                    repairSpeech: repairSpeech,
                    spokenPunctuation: spokenPunctuation,
                    spokenLists: spokenLists,
                    numbersAsDigits: numbersAsDigits,
                    smallNumbersAsWords: smallNumbersAsWords,
                    spokenEmoji: spokenEmoji,
                    chineseScript: chineseScript,
                    serbianLatin: serbianLatin,
                    snippets: snippets,
                    vocabulary: vocabulary,
                    replacements: replacements,
                    lowConfidenceWords: lowConfidenceWords,
                    grammar: grammar,
                    learnedWords: learnedWords,
                    contextTerms: nearbyTerms,
                    tagger: { PosTagger.appShared }
                )
            }
            // Off the main actor, so the app keeps drawing meanwhile. Each is
            // followed by a check on the main actor, since a cancel can land
            // between the pass ending and this resuming; nothing suspends from
            // there to delivery.
            if let grammar {
                // The same funnel without the model, for History to offer back.
                let finished = try await DictatedTranscript.offCaller(
                    corrected: { finish(grammar) }, uncorrected: { finish(nil) }
                )
                try Task.checkCancellation()
                record.transcript = finished.corrected
                record.transcriptWithoutGrammar = finished.uncorrected == finished.corrected
                    ? nil : finished.uncorrected
            } else {
                let finished = try await DictatedTranscript.offCaller { finish(nil) }
                try Task.checkCancellation()
                record.transcript = finished
                record.transcriptWithoutGrammar = nil
            }
            // Only the hallucination guard empties a transcript the engine
            // returned: a stock phrase over a recording with no speech in it.
            if record.transcript?.isEmpty ?? true { throw LocalModelManagerError.emptyTranscript }
            // What the finished text is written in, when that is not what was
            // asked for, for fitting it where it lands.
            record.transcriptLanguage = language == record.language ? nil : language
            record.error = nil
            try record.transition(to: .readyToInsert)
            try commit(&record)
            show(record)
            DiagnosticLog.record(.transcriptReady)
            deleteAudio(audioURL, of: record)
            let readyStatus = markTranscriptDelivered(for: record)
            activity(for: record)?.end(status: readyStatus)
            // A copied transcript's message says where it went, which matters
            // more than where it was made.
            if readyStatus != Self.copiedStatus {
                say("Transcribed privately on this iPhone.", about: record)
            }
        } catch {
            if Task.isCancelled || error is CancellationError { return }
            if case LocalModelManagerError.emptyTranscript = error {
                deleteAudio(audioURL, of: record)
                await failForNoSpeech(&record)
                return
            }
            if error is IncompleteRecording {
                // Told now, so the retry this offers transcribes what was saved.
                record.fileIncompleteUntold = nil
                await fail(
                    &record,
                    state: .transcriptionFailedRecoverable,
                    code: "audio_missing",
                    message: Self.incompleteRecordingMessage(retrying: "transcribe")
                )
                return
            }
            if let apple = error as? AppleSpeechError {
                await fail(
                    &record,
                    state: .transcriptionFailedRecoverable,
                    code: "apple_speech_failed",
                    message: (apple.errorDescription ?? "Apple's speech recognition failed.")
                        + " The recording is preserved."
                )
                return
            }
            await fail(
                &record,
                state: .transcriptionFailedRecoverable,
                code: "local_transcription_failed",
                message: AppleSpeechRoute.isActive
                    ? "Apple's speech recognition couldn't transcribe this. The recording is preserved; retry."
                    : "On-device transcription failed. The recording is preserved; retry after checking the selected model."
            )
        }
    }

    /// The model heard the recording and found no speech in it, after its own
    /// recovery attempts. Said as that — "Didn't catch any speech" — rather
    /// than as the model or the gateway failing, and ended rather than kept
    /// for a Retry: the same audio would give the same answer, and the audio
    /// has already been deleted, as it is after any transcript.
    private func failForNoSpeech(_ record: inout SessionRecord) async {
        await fail(
            &record,
            state: .transcriptionFailedPermanent,
            code: DictationFailure.noSpeechCode,
            message: DictationFailure.noSpeechMessage,
            recoverable: false
        )
    }

    private func beginCancellationMonitoring(_ claim: SessionClaim) -> Task<Void, Never> {
        cancellationMonitorTask?.cancel()
        let monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(750))
                guard let self, !Task.isCancelled else { return }
                guard let record = try? self.store.load(claim.sessionID) else { continue }
                if record.state == .canceled || claim.wasTakenOver(in: record) {
                    if self.pipelineClaim == claim { self.pipelineTask?.cancel() }
                    return
                }
            }
        }
        cancellationMonitorTask = monitor
        return monitor
    }

    private func fail(
        _ record: inout SessionRecord,
        state: SessionState,
        code: String,
        message failureMessage: String,
        recoverable: Bool = true
    ) async {
        DiagnosticLog.record(
            .operationFailed,
            metadata: .error(diagnosticErrorCode(for: code, state: state))
        )
        // Counted unless the user cancelled first: that dictation did not fail.
        let countFailure = { [claimedModel, claimedQuality, source = record.telemetrySource] in
            Telemetry.shared.dictationFailed(
                stage: TelemetryFailureMapping.stage(for: code),
                reason: TelemetryFailureMapping.reason(for: code),
                source: source,
                model: claimedModel,
                quality: claimedQuality
            )
        }
        do {
            try record.transition(to: state)
            record.error = SessionFailure(code: code, message: failureMessage, recoverable: recoverable)
            try commit(&record)
            countFailure()
            show(record)
            say(failureMessage, about: record)
            // A reason, and long enough to read it. "Needs attention" for five
            // seconds was gone before most people looked at the Lock Screen.
            activity(for: record)?.end(
                status: DictationFailure.liveActivityStatus(state: state, code: code),
                dismissAfter: 60
            )
            beginPolling()
        } catch is CancellationError {
            // The user cancelled first. Reporting a failure for a dictation
            // they already threw away would only contradict them.
        } catch {
            countFailure()
            say("The session failed and its state could not be saved.", about: record)
        }
    }

    /// The first transcript to come back is the only proof that recording,
    /// upload and transcription work together, so guided setup stops asking for
    /// a trial run once one has arrived.
    /// - Returns: what the Live Activity says as it ends.
    private func markTranscriptDelivered(for record: SessionRecord) -> String {
        KeyboardPreferences.hasCompletedFirstDictation = true
        // Both the gateway route and the on-device route converge here, which is
        // why the outcome is reported from this method rather than twice.
        Telemetry.shared.dictationSucceeded(
            source: record.telemetrySource,
            duration: .of(lastRecordingDuration),
            model: claimedModel,
            quality: claimedQuality
        )
        refreshSetupStatus()
        let copied = copyShortcutTranscriptIfWanted(record)
        let text = record.sourceDocumentID == "in-app-test"
            ? "Transcript ready. Your gateway is working end to end."
            : copied
            ? "Transcript copied. Paste it anywhere, or tap Insert on the vocaphone keyboard."
            : record.isFromShortcut
            ? "Transcript ready. Open a text field and tap Insert on the vocaphone keyboard."
            : "Transcript ready. Return to the keyboard to insert it."
        say(text, about: record)
        return copied ? Self.copiedStatus : "Transcript ready"
    }

    private static let copiedStatus = "Copied. Paste to insert"

    /// A dictation from outside any field (Shortcuts, Siri, the Action button,
    /// a hardware-key combination on iPad) has no field waiting for it, and
    /// with a hardware keyboard attached the vocaphone keyboard may never be on
    /// screen to offer Insert. The clipboard is the one place every app can
    /// take it from. Writing it needs no permission and works from the
    /// background; only reading is guarded.
    ///
    /// Local only, so Universal Clipboard never carries a transcript to
    /// another device. The record keeps it for Insert as before.
    private func copyShortcutTranscriptIfWanted(_ record: SessionRecord) -> Bool {
        guard record.isFromShortcut,
              KeyboardPreferences.copyShortcutTranscripts,
              let transcript = record.transcript,
              !transcript.isEmpty
        else { return false }
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: transcript]],
            options: [.localOnly: true]
        )
        return true
    }

    /// The recording read by Apple's speech recognition, its model downloaded
    /// first if it is missing. Empty text is "no speech", as for vocaphone's
    /// own models.
    @available(iOS 26, *)
    static func transcribeWithAppleSpeech(
        audioURL: URL,
        language: String,
        contextTerms: [String]
    ) async throws -> LocalModelManager.LocalTranscription {
        guard let apple = await AppleSpeechLanguage.resolve(language) else { throw AppleSpeechError.unsupported }
        if !(await apple.isInstalled()) { try await apple.install() }
        let vocabulary = CustomVocabulary.terms(LocalTranscriptionPreferences.customVocabulary) + contextTerms
        let text = try await apple.transcribe(audioURL, vocabulary: vocabulary)
        guard !text.isEmpty else { throw LocalModelManagerError.emptyTranscript }
        return LocalModelManager.LocalTranscription(
            text: text,
            language: apple.locale.language.languageCode?.identifier ?? language
        )
    }

    /// Drops the incremental engine whether it finished building or not.
    private func discardIncrementalSession(of claim: SessionClaim) {
        guard desk.ownsCapture(claim) else { return }
        if let whisper = localWhisperSession {
            localWhisperSession = nil
            Task { await whisper.cancel() }
        }
        guard let building = localSherpaSession else { return }
        localSherpaSession = nil
        building.cancel()
        Task { await building.value?.cancel() }
    }

    /// Hands the keyboard the words heard so far, while the recording is
    /// still going, when the user turned Show words while speaking on. Only
    /// the on-device engines produce them — the early
    /// decodes they already make at every pause — so this costs no extra
    /// decoding. The store drops the text as soon as the session leaves
    /// `recording`.
    private func publishLiveTranscript(_ text: String, for sessionID: UUID) {
        guard KeyboardPreferences.liveWords,
              activeRecord?.sessionID == sessionID,
              activeRecord?.state == .recording,
              (try? store.load(sessionID))?.state == .recording
        else { return }
        try? store.saveLiveTranscript(text, for: sessionID)
    }

    private func persistMeter(_ levels: [Float]) {
        guard let record = activeRecord, record.state == .recording else { return }
        guard let last = levels.last else { return }
        // Only the level changes here. Leaving `activeRecord` untouched keeps
        // this from invalidating every view observing the session.
        meterLevel = min(max(last, 0), 1)
        // The whole run goes across, not just the newest level: the keyboard
        // draws one bar per level, and the levels it never saw are the motion
        // it used to invent.
        meterSequence += levels.count
        finishIfSpeechEnded(levels, sessionID: record.sessionID)
        // Meter updates are intentionally stored separately from the session
        // record. Otherwise a stale meter write from the app can overwrite a
        // finalizing/canceled state written by the keyboard extension.
        try? store.saveMeter(
            MeterSample(sequence: meterSequence, levels: levels),
            for: record.sessionID
        )
    }

    /// Meter levels are the square root of their RMS (see
    /// `AudioCapturePipeline.normalizedLevel`); the detector wants the RMS
    /// back. A batch of levels covers however much audio was drained since the
    /// last one — the pipeline always splits a drain into five, whatever its
    /// length — so the time is measured, not assumed: capture is real time, and
    /// the clock between batches is the audio they hold. Finishing goes through
    /// ``requestFinish()``, the same path the recording limit takes.
    private func finishIfSpeechEnded(_ levels: [Float], sessionID: UUID) {
        guard KeyboardPreferences.stopAfterPause, !levels.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if pauseDetectorSessionID != sessionID {
            pauseDetector = PauseDetector()
            pauseDetectorSessionID = sessionID
            pauseDetectorLastBatchAt = nil
        }
        // The first batch has nothing to measure against; a stalled one is
        // capped, so a suspended app catching up cannot count as a pause.
        let elapsed = pauseDetectorLastBatchAt.map { min(max(now - $0, 0), 1) } ?? 0.25
        pauseDetectorLastBatchAt = now
        let perLevel = elapsed / Double(levels.count)
        var ended = false
        for level in levels {
            let rms = level * level
            ended = pauseDetector.observe(rms: rms, seconds: perLevel) || ended
        }
        guard ended else { return }
        pauseDetectorSessionID = nil
        requestFinish()
    }

    private func shouldKeepQuickDictationReady(after record: SessionRecord) -> Bool {
        KeyboardPreferences.quickDictationArmable
            && audioSessionAvailable
            && standbyOffCount == wantedAtOffCount
            && record.sourceDocumentID != "in-app-test"
    }

    private func armQuickDictation() {
        guard KeyboardPreferences.setupCompleted,
              KeyboardPreferences.quickDictationArmable,
              audioSessionAvailable,
              !recorder.isRecording
        else { return }

        // Already armed on the same terms. Several paths arm on return from the
        // background — the scene going active, the pause being cleared, the
        // keyboard's own switch — and they arrive within a second of each
        // other. Each one used to tear the window down and build another: a
        // Live Activity ended and a new one requested, which is the Dynamic
        // Island blinking out and back for nothing. Renewing the lease says the
        // same thing without the flicker.
        if recorder.isStandbyActive,
           quickDictationDuration == KeyboardPreferences.quickDictationDuration,
           let expiresAt = quickDictationExpiresAt,
           expiresAt > Date(),
           let availability = try? store.loadQuickDictationAvailability(),
           availability.isReady()
        {
            try? store.saveQuickDictationAvailability(
                availability.renewingLease(KeyboardPreferences.quickDictationDuration)
            )
            warmModelForStandby(.renewed)
            return
        }

        clearQuickDictationMarker()
        let duration = KeyboardPreferences.quickDictationDuration
        do {
            try recorder.startStandby()
            // Running again, so an interruption whose end never arrived has
            // nothing left to restore.
            quickDictationInterruption.forget()
            let activatedAt = Date()
            let availability = QuickDictationAvailability(
                activatedAt: activatedAt,
                expiresAt: duration.expiry(from: activatedAt)
            )
            try store.saveQuickDictationAvailability(availability)
            quickDictationDuration = duration
            quickDictationExpiresAt = availability.expiresAt
            beginQuickDictationWatcher(availability, duration: duration)
            liveActivity.startStandby(expiresAt: availability.expiresAt)
            // The first dictation of a session spends 1.8-2.7 s building the
            // engine; every one after it spends 9 ms. So the model is loaded
            // now, while the user is still on their way back to the field.
            //
            // Bounded, because an unbounded warm-up here once took the app to
            // its three-gigabyte limit within the hour: arming happens after
            // every session, and the model then stayed resident for the whole
            // standby window. Killing the containing app takes the standby,
            // the Live Activity and any unsaved session with it — worse than a
            // slow first dictation. So it loads only in the foreground and with
            // room to spare (`EngineWarmPolicy.hasRoom`), is let go after
            // `EngineWarmPolicy.standbyHold` if no dictation claims it, and
            // goes sooner on memory pressure or the window ending. Renewing an
            // armed window reloads it only with the app on screen
            // (`EngineWarmPolicy.warmsModel`).
            warmModelForStandby(.opened)
            DiagnosticLog.record(.quickDictationArmed)
            debugQuickDictation("armed until \(availability.expiresAt)")
        } catch {
            DiagnosticLog.record(
                .operationFailed,
                metadata: .error(.quickDictationArmFailed)
            )
            debugQuickDictation("arming failed: \(error.localizedDescription)")
            clearQuickDictationReadiness(deactivateAudioSession: true)
            message = "Quick Dictation could not stay ready: \(error.localizedDescription)"
        }
    }

    /// How far a renewing window's deadline has to move before the observable
    /// copy is updated. Well under the lease, so the published value is always
    /// minutes ahead of now.
    private static let standbyDeadlinePublishInterval: TimeInterval = 60

    private func beginQuickDictationWatcher(
        _ availability: QuickDictationAvailability,
        duration: QuickDictationDuration
    ) {
        quickDictationWatcherTask?.cancel()
        quickDictationWatcherTask = Task { [weak self] in
            var refreshedAvailability = availability
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                // The keyboard's VocaPhone switch removes the marker itself
                // before it asks this process to close, so a dropped Darwin
                // ping still ends the window here rather than being rewritten.
                //
                // A cancelled sleep returns at once (`try?` swallows the
                // error), so cancellation is checked first: a call that took
                // the microphone cancels this watcher, and a watcher that went
                // on to find standby stopped tore it down again and ended the
                // Live Activity the interruption was keeping.
                switch StandbyWatcherStep.next(
                    cancelled: Task.isCancelled,
                    leaseLive: refreshedAvailability.expiresAt > Date(),
                    standbyActive: self.recorder.keepStandbyRunning(),
                    audioSessionAvailable: self.audioSessionAvailable,
                    markerPresent: (try? self.store.loadQuickDictationAvailability()) != nil
                ) {
                case .stop:
                    return
                case .tearDown:
                    self.clearQuickDictationReadiness(deactivateAudioSession: true)
                    return
                case .renew:
                    break
                }
                refreshedAvailability = refreshedAvailability.renewingLease(duration)
                // Only a renewing window has a deadline that moves, and it moves
                // every two seconds. Publishing each one would re-render the
                // home card at that rate for the whole life of an all-day
                // standby — for a card that shows this window no clock time at
                // all. Publish rarely enough to keep the deadline comfortably
                // in the future, which is all `isQuickDictationReady` asks, and
                // no more. `renewStandby` throttles itself the same way.
                if duration.renewsLease {
                    let published = self.quickDictationExpiresAt ?? .distantPast
                    if refreshedAvailability.expiresAt.timeIntervalSince(published)
                        >= Self.standbyDeadlinePublishInterval
                    {
                        self.quickDictationExpiresAt = refreshedAvailability.expiresAt
                    }
                    self.liveActivity.renewStandby(expiresAt: refreshedAvailability.expiresAt)
                }
                do {
                    try self.store.saveQuickDictationAvailability(
                        refreshedAvailability,
                        notifyObservers: false
                    )
                } catch {
                    self.clearQuickDictationReadiness(deactivateAudioSession: true)
                    return
                }
                await self.startPendingQuickDictationIfNeeded(
                    availability: refreshedAvailability
                )
            }
        }
    }

    /// - Parameter holdLiveActivity: keep the Live Activity for the end of an
    ///   audio interruption. Unset, it follows the interruption in progress,
    ///   so the cleanup after a cut-short recording keeps it too; the user's
    ///   own stops `forget()` the interruption first and end it.
    private func clearQuickDictationReadiness(
        deactivateAudioSession: Bool,
        holdLiveActivity: Bool? = nil
    ) {
        clearQuickDictationMarker()
        recorder.stopStandby(deactivateAudioSession: deactivateAudioSession)
        if holdLiveActivity ?? quickDictationInterruption.holdsLiveActivity {
            liveActivity.holdThroughInterruption()
        } else {
            liveActivity.stopStandby()
        }
        // The window the model was kept warm for has ended — by expiry, by the
        // switch in the keyboard, or by the Live Activity. Nothing is coming
        // that needs it, and the next dictation starts by opening this app
        // anyway, which is seconds this load can hide behind.
        releaseLocalEnginesIfIdle()
    }

    private func clearQuickDictationMarker() {
        quickDictationWatcherTask?.cancel()
        quickDictationWatcherTask = nil
        quickDictationExpiresAt = nil
        quickDictationDuration = nil
        try? store.clearQuickDictationAvailability()
    }

    private func localAudioDirectory() throws -> URL {
        guard let group = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppConfiguration.appGroupIdentifier
        ) else {
            throw SharedStoreError.appGroupUnavailable
        }
        return group.appendingPathComponent("pending-audio", isDirectory: true)
    }

    private func resolvedAudioURL(for record: SessionRecord) -> URL? {
        guard let reference = record.localAudioReference,
              !reference.contains("/"),
              let directory = try? localAudioDirectory()
        else { return nil }
        return directory.appendingPathComponent(reference)
    }

    private func installDarwinObservers() {
        typedGrammar.start()
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.sessionChanged) { [weak self] in
                Task { @MainActor [weak self] in
                    // The request can be saved after vocaphone came to the
                    // front. Only there may it open the microphone.
                    if UIApplication.shared.applicationState == .active { _ = await self?.startWaitingRequest() }
                    await self?.handleSharedStateSignal()
                }
            }
        )
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.keyboardStatusChanged) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.refreshSetupStatus()
                }
            }
        )
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.keyboardLacksFullAccess) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.noteKeyboardRanWithoutFullAccess()
                }
            }
        )
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.stopQuickDictationRequested) { [weak self] in
                Task { @MainActor [weak self] in
                    DiagnosticLog.record(.stopQuickDictationRequested)
                    self?.pauseQuickDictation()
                }
            }
        )
        // The one warning iOS gives this process before it starts killing
        // things.
        memoryWarningObservation = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMemorySignal(.memoryWarning) }
        }
        // And the one the *system* gives, which arrives earlier and for the
        // whole device. This is the signal that matters: the app is rarely
        // short of memory itself, while the phone around it can be.
        let pressure = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.handleMemorySignal(.systemPressure) }
        }
        pressure.resume()
        memoryPressureSource = pressure
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.keyboardLowOnMemory) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleMemorySignal(.keyboardLowOnMemory)
                }
            }
        )
        darwinObservations.append(
            VocaPhoneDarwinCenter.observe(.closeVocaPhoneRequested) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.closeFromKeyboard()
                }
            }
        )
    }

    private func handleMemorySignal(_ signal: EngineWarmPolicy.MemorySignal) {
        if signal == .keyboardLowOnMemory { DiagnosticLog.record(.keyboardLowOnMemory) }
        guard EngineWarmPolicy.releasesModel(on: signal) else { return }
        releaseLocalEnginesIfIdle()
    }

    /// The keyboard cannot record this itself — no container, no write — so the
    /// containing app is the only process that can remember it happened.
    private func noteKeyboardRanWithoutFullAccess() {
        guard !isInert else { return }
        DiagnosticLog.record(.keyboardShown, metadata: .fullAccess(false))
        KeyboardPreferences.keyboardLackedFullAccessAt = Date()
        refreshSetupStatus()
        enforceClipboardHistory()
    }

    /// Clipboard history's file, held to its rules from this side too: expired
    /// clips deleted at launch, and the whole file deleted while the history
    /// is off or the keyboard last ran without Full Access. That keyboard
    /// cannot reach the file to delete it itself. The file only; this app
    /// never reads the clipboard for it.
    func enforceClipboardHistory() {
        guard !isInert else { return }
        let lacksFullAccess: Bool
        if case .seenWithoutFullAccess = setupStatus.keyboard {
            lacksFullAccess = true
        } else {
            lacksFullAccess = false
        }
        ClipboardHistoryStore.shared.enforce(
            isEnabled: KeyboardPreferences.clipboardHistoryEnabled && !lacksFullAccess,
            retention: KeyboardPreferences.clipboardRetention.interval
        )
    }

    /// Fast path for keyboard and Live Activity writes. Adaptive polling remains
    /// as recovery if iOS drops a Darwin notification or recreates one process
    /// between the durable write and its signal.
    private func handleSharedStateSignal() async {
        await settleEndedRecording()
        await followSessionOnScreen()
    }

    private func followSessionOnScreen() async {
        guard let current = activeRecord, !current.state.isTerminal else {
            await startPendingQuickDictationIfNeeded()
            return
        }
        guard let shared = try? store.load(current.sessionID) else { return }
        if shared != current { activeRecord = shared }
        await follow(shared)
    }

    /// Acts on what another process, or this one, has saved about a session.
    private func follow(_ shared: SessionRecord) async {
        // Before anything below acts on the new state: a Retry may already
        // have moved it to `uploading`, which starts afresh from here.
        // One that expired as it was taken over is thrown away further down.
        if !shared.state.isTerminal, let work = workClaims[shared.sessionID], work.wasTakenOver(in: shared) {
            message = shared.error?.message
            standDown(from: work)
        }

        // The keyboard records and uploads its own sessions; finishing or
        // sending one of those here would upload it twice.
        let keyboardOwned = shared.capturedInKeyboard == true
        switch shared.state {
        case .finalizing where !keyboardOwned:
            liveActivity.update(status: "Finishing recording", canFinish: false)
            startPipeline(shared)
        case .uploading where !keyboardOwned && desk.admitsRetry(SessionClaim(shared)):
            startPipeline(shared)
        // Expiry is the keyboard acting as watchdog for an app that stopped
        // answering. It has to tear down exactly as far as a cancel does:
        // retiring only the record would leave this recorder holding the
        // microphone for a session no other process believes in.
        case .canceled, .expired:
            cancelPipeline(of: shared.sessionID)
            endWork(on: shared.sessionID)
            // As in `cancel()`: the pipeline stopped here never reaches the
            // end that would schedule the release.
            scheduleLocalEngineRelease(after: EngineWarmPolicy.release(after: .endedByKeyboard))
            if cursorContext?.sessionID == shared.sessionID { cursorContext = nil }
            await closeCapture(of: shared.sessionID)?.value
            let shouldRemainReady = shouldKeepQuickDictationReady(after: shared)
            cancelRecording(of: shared.sessionID, keepAudioSessionActive: shouldRemainReady)
            // Stopped before the cancel, it is no longer the recorder's to delete.
            store.deleteAudioOfDiscardedSession(shared.sessionID)
            let headline = shared.state == .expired
                ? "The dictation timed out and was discarded."
                : "Recording canceled."
            if shouldRemainReady {
                armQuickDictation()
                message = headline + " Quick Dictation is still ready."
            } else {
                clearQuickDictationReadiness(deactivateAudioSession: true)
                message = headline
            }
            liveActivity.end(
                status: shared.state == .expired ? "Timed out" : "Canceled",
                dismissAfter: 0
            )
            await startPendingQuickDictationIfNeeded()
        default:
            if shared.state.isTerminal {
                await startPendingQuickDictationIfNeeded()
            }
        }
    }

    /// Starts a dictation asked for without a link, whatever is still being
    /// transcribed. See ``DictationDesk/requestToStart(in:now:)``.
    /// - Returns: whether there was one, started or not.
    private func startWaitingRequest() async -> Bool {
        guard let recent = try? store.recent(limit: 8), let id = desk.requestToStart(in: recent) else { return false }
        await startSession(id: id)
        return true
    }

    private func startPendingQuickDictationIfNeeded(
        availability suppliedAvailability: QuickDictationAvailability? = nil
    ) async {
        guard recorder.isStandbyActive, audioSessionAvailable else { return }
        let availability = suppliedAvailability
            ?? (try? store.loadQuickDictationAvailability())
        guard let availability, availability.isReady() else { return }
        guard let pending = try? store.recent(limit: 8).first(where: {
            [.launchingApp, .awaitingReturn].contains($0.state)
                && availability.acceptsRequest(createdAt: $0.createdAt)
        }) else { return }
        await startSession(id: pending.sessionID)
    }

    private func handleAudioSessionLifecycleEvent(_ event: AudioSessionLifecycleEvent) {
        switch event {
        case .interruptionBegan:
            DiagnosticLog.record(.audioInterruptionBegan)
            // Read before the loss below tears standby down.
            quickDictationInterruption.began(
                running: recorder.isStandbyActive || recorder.isRecording,
                quickDictationArmable: KeyboardPreferences.quickDictationArmable
            )
            handleAudioLoss(
                reason: "Audio was interrupted. Finishing what was captured.",
                holdLiveActivity: quickDictationInterruption.holdsLiveActivity
            )
        case let .interruptionEnded(shouldResume):
            audioLifecycleGeneration &+= 1
            audioAvailability.restore()
            DiagnosticLog.record(
                .audioInterruptionEnded,
                metadata: .reason(shouldResume ? .resumeAllowed : .resumeNotAllowed)
            )
            // The background audio mode lets a session that was running when
            // the call came resume once iOS says it may. Only foregrounding
            // vocaphone brought standby back before, and nobody does that
            // between hanging up and going back to typing.
            if quickDictationInterruption.ended(
                shouldResume: shouldResume,
                quickDictationArmable: KeyboardPreferences.quickDictationArmable,
                appIsForeground: KeyboardPreferences.containingAppIsForeground
            ) {
                // Re-arming takes over the activity kept through the call.
                prepareQuickDictationIfEnabled()
            }
            // Standby did not come back, so the activity kept through the
            // interruption has nothing to wait for. A dictation still finishing
            // keeps its own card until it is done.
            if !recorder.isStandbyActive {
                liveActivity.releaseInterruptionHold()
            }
        case .mediaServicesReset:
            DiagnosticLog.record(.audioMediaServicesReset)
            handleAudioLoss(reason: "iPhone audio restarted. Finishing what was captured.")
            let recoveryGeneration = audioLifecycleGeneration
            let offCount = standbyOffCount
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self,
                      self.audioLifecycleGeneration == recoveryGeneration
                else { return }
                self.audioAvailability.restore()
                if KeyboardPreferences.containingAppIsForeground,
                   KeyboardPreferences.quickDictationEnabled,
                   self.standbyOffCount == offCount
                {
                    self.prepareQuickDictationIfEnabled()
                }
            }
        case .inputUnavailable:
            DiagnosticLog.record(.audioInputUnavailable)
            // Already handled when the interruption began, and ending standby
            // again would end the Live Activity kept for it. A dictation
            // waiting for the microphone tries it once more itself, and cleans
            // up if that fails too.
            guard audioAvailability != .interrupted,
                  startingSessionID == nil || recorder.isRecording
            else { return }
            handleAudioLoss(
                reason: "The microphone input became unavailable.",
                availability: .inputLost
            )
        }
    }

    /// - Parameter holdLiveActivity: standby is expected back when this loss
    ///   ends (an interruption, not a lost input), so the Live Activity is kept
    ///   rather than ended. See ``LiveActivityInterruptionPolicy``.
    private func handleAudioLoss(
        reason: String,
        availability: AudioAvailability = .interrupted,
        holdLiveActivity: Bool = false
    ) {
        audioLifecycleGeneration &+= 1
        audioAvailability.lose(to: availability)
        showRunningRecording()
        if activeRecord?.state == .recording, recorder.isRecording {
            if holdLiveActivity { liveActivity.holdThroughInterruption() }
            captureLostAudio = true
            message = reason
            // Ending the activity here retired the manager's session, which
            // then silently dropped every later update: the Dynamic Island
            // disappeared the instant a call arrived, while the app went on to
            // transcribe what it had already captured, and the transcript
            // arrived with nothing outside the app to say so. What was captured
            // is still being finished, so the activity follows it there.
            liveActivity.update(status: "Audio interrupted", canFinish: false)
            requestFinish()
        } else {
            clearQuickDictationReadiness(
                deactivateAudioSession: true,
                holdLiveActivity: holdLiveActivity
            )
            message = reason
        }
    }

    private func loadGatewaySettings() {
        guard let value = UserDefaults.standard.string(forKey: "gatewayURL"),
              let baseURL = GatewayEndpoint.validatedURL(from: value),
              let token = try? KeychainStore.loadToken(),
              !token.isEmpty
        else {
            KeyboardGatewayAccess.clear()
            return
        }
        gatewayClient = GatewayClient(baseURL: baseURL, token: token)
        publishGatewayToKeyboard(baseURL)
    }

    private func redactedErrorCode(_ error: Error) -> String {
        if let gateway = error as? GatewayError {
            switch gateway {
            case .invalidResponse: return "invalid_gateway_response"
            case let .api(_, code): return code
            }
        }
        if error is URLError { return "server_unavailable" }
        return "transcription_failed"
    }

    private func diagnosticErrorCode(
        for code: String,
        state: SessionState
    ) -> DiagnosticErrorCode {
        switch code {
        case "audio_missing": .audioMissing
        case "gateway_not_configured": .gatewayNotConfigured
        case "microphone_permission_denied": .microphonePermissionDenied
        case "microphone_silenced": .microphoneSilenced
        case "language_unsupported": .languageUnsupported
        case GatewayLanguageFallback.misreadCode: .languageMisread
        case "server_unavailable": .serverUnavailable
        default:
            state == .uploadFailedRecoverable ? .uploadFailed : .transcriptionFailed
        }
    }

    private func debugQuickDictation(_ value: String) {
#if DEBUG
        print("[QuickDictation] \(value)")
#endif
    }
}

/// Waits until a frame has reached the screen: the second tick of a display
/// link, because the first can come before anything was committed. A display
/// link stops with the app in the background, so a wait cut off there ends
/// when the user is back.
@MainActor
private final class FrameWaiter: NSObject {
    private var continuation: CheckedContinuation<Void, Never>?
    private var ticks = 0

    static func waitForFrame() async {
        let waiter = FrameWaiter()
        await withCheckedContinuation { continuation in
            waiter.continuation = continuation
            // Retains its target until it is invalidated.
            CADisplayLink(target: waiter, selector: #selector(tick)).add(to: .main, forMode: .common)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        ticks += 1
        guard ticks >= 2 else { return }
        link.invalidate()
        continuation?.resume()
        continuation = nil
    }
}
