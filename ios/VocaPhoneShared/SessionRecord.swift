import Foundation

enum SessionState: String, Codable, CaseIterable, Sendable {
    case idle
    case launchingApp
    case awaitingReturn
    case recording
    case finalizing
    case uploading
    case transcribing
    case readyToInsert
    case inserting
    case inserted
    case completed
    case canceled
    case permissionDenied
    case serverUnavailable
    case uploadFailedRecoverable
    case transcriptionFailedRecoverable
    case transcriptionFailedPermanent
    case targetContextChanged
    case expired

    /// What the state is called on screen. The raw values are wire and storage
    /// identifiers, and the main screen was showing them to the reader verbatim
    /// — "uploadFailedRecoverable" is a case name, not a sentence.
    var displayName: String {
        switch self {
        case .idle: "Idle"
        case .launchingApp: "Opening vocaphone"
        case .awaitingReturn: "Waiting to return"
        case .recording: "Recording"
        case .finalizing: "Finishing"
        case .uploading: "Uploading"
        case .transcribing: "Transcribing"
        case .readyToInsert: "Ready to insert"
        case .inserting: "Inserting"
        case .inserted: "Inserted"
        case .completed: "Done"
        case .canceled: "Canceled"
        case .permissionDenied: "Microphone access denied"
        case .serverUnavailable: "Gateway unreachable"
        case .uploadFailedRecoverable: "Upload failed, can retry"
        case .transcriptionFailedRecoverable: "Transcription failed, can retry"
        case .transcriptionFailedPermanent: "Transcription failed"
        case .targetContextChanged: "Text field changed"
        case .expired: "Expired"
        }
    }

    var isTerminal: Bool {
        switch self {
        case .completed, .canceled, .permissionDenied, .transcriptionFailedPermanent,
             .expired:
            true
        default:
            false
        }
    }

    /// Whether vocaphone keeps the screen awake while a session is in this
    /// state (#403): recording and the wait for its transcript. Only the app's
    /// own screen can do this, and only while it is in front; a dictation
    /// handed off from the keyboard records in the background either way.
    var keepsScreenOn: Bool {
        switch self {
        case .recording, .finalizing, .uploading, .transcribing:
            true
        default:
            false
        }
    }

    /// States that can still write a session record or its live sidecars.
    /// Deletion must not race one of these writers and claim the files are gone.
    var hasActiveWriter: Bool {
        switch self {
        case .launchingApp, .awaitingReturn, .recording, .finalizing,
             .uploading, .transcribing, .inserting:
            true
        default:
            false
        }
    }
}

/// Where a session's speech-to-text actually runs.
///
/// Written by the containing app when it claims a hand-off, because that is the
/// only process that knows which route is selected *and* the only one that can
/// resolve it before any audio moves. The keyboard and the Live Activity read
/// it so that all three surfaces name the same place.
///
/// There is no `unknown` case on purpose. An absent value is a real state — a
/// record written before this field existed, or a session interrupted before the
/// app claimed it — and it is answered with neutral wording rather than a guess.
enum SessionProcessingLocation: String, Codable, Sendable {
    /// A downloaded speech-to-text model running on this iPhone.
    case onDevice
    /// The self-hosted gateway the user configured. Deliberately not "your Mac":
    /// a gateway may be a Linux box, a home server, or a VPS.
    case gateway
}

/// `sourceDocumentID` values for sessions no keyboard field started. A
/// keyboard-started session stores the field's document identifier there, so
/// these are kept out of that format on purpose.
enum SessionOrigin {
    /// The microphone test on Home. Nothing is inserted anywhere.
    static let microphoneTest = "in-app-test"
    /// "Start dictation" from Shortcuts, Siri or the Action button. The
    /// transcript waits for whichever field the user goes to next.
    static let shortcut = "shortcut"
    /// An audio file shared to vocaphone, saved to History by the user's Save.
    /// Never offered for insertion: it is already finished.
    static let sharedAudio = "shared-audio"
}

struct SessionFailure: Codable, Equatable, Sendable {
    let code: String
    let message: String
    let recoverable: Bool
}

struct SessionRecord: Codable, Equatable, Identifiable, Sendable {
    static let schemaVersion = 1

    var id: UUID { sessionID }
    let schemaVersion: Int
    let sessionID: UUID
    var revision: Int
    var state: SessionState
    let createdAt: Date
    var updatedAt: Date
    var sourceDocumentID: String?
    var language: String
    var style: String
    var meterLevel: Float
    var localAudioReference: String?
    var serverJobID: String?
    var transcript: String?
    /// The transcript as it would have been without Fix grammar, kept only
    /// when the grammar model changed something, so History can show what it
    /// changed and give the original back. Optional so older records decode.
    var transcriptWithoutGrammar: String?
    /// The language `transcript` is written in when it differs from what was
    /// asked for: a translation's target, or the language an on-device model
    /// detected under Automatic. Insertion fit reads it, so a German dictation
    /// translated into English is fitted as English. Nil means `language`.
    /// Optional so older records decode.
    var transcriptLanguage: String?
    var error: SessionFailure?
    /// Set when the keyboard was hosted by vocaphone itself. Such a session has
    /// no other app to return to, so the hand-off guidance must be suppressed.
    /// Optional so records written before this field still decode.
    var startedInContainingApp: Bool?
    /// Captured by the keyboard when it finds a fresh Quick Dictation heartbeat.
    /// It records the requested no-switch route for this session, not a promise
    /// that capture has already started: the containing app still independently
    /// validates its active audio input before it can claim the request. It flips
    /// to `false` if the keyboard has to foreground vocaphone as a fallback.
    /// Optional so records written before this field still decode.
    var prefersQuickDictation: Bool?
    /// When the containing app took ownership of a hand-off, written before the
    /// microphone is warm. The keyboard's launch fallback waits on this: warming
    /// the graph can take longer than the fallback window — a first on-device
    /// model load, or a microphone another app is still releasing — and opening
    /// vocaphone anyway pulls the user out of the app they are typing in for a
    /// Quick Dictation that was about to succeed. Optional so records written
    /// before this field still decode.
    var claimedAt: Date?
    /// Where transcription runs for this session, resolved by the containing app
    /// when it claims the request. Optional so records written before this field
    /// still decode — and so that an interrupted session says "Transcribing"
    /// rather than naming a route nobody confirmed. See
    /// ``SessionProcessingLocation``.
    var processingLocation: SessionProcessingLocation?
    /// A one-way fingerprint of the field the keyboard started this dictation
    /// in, written once at creation. A keyboard that adopts the session in a
    /// later appearance compares it with the field it is in now, so a
    /// transcript dictated in one app does not insert itself into another. Never
    /// the text itself: see ``InsertionTargetFingerprint``. Optional so records
    /// written before this field still decode, and an absent value keeps the
    /// earlier behaviour.
    var targetFingerprint: String?
    /// Set when a keyboard found this session stuck in `inserting` — the
    /// extension that started the insertion ended before recording the result —
    /// and offered the transcript again. The text may already be in the field,
    /// so a flagged transcript is never inserted automatically. Optional so
    /// records written before this field still decode.
    var insertionInterrupted: Bool?

    var recordedSeconds: Double?
    /// Set when writing the recording's file failed part-way — a full disk,
    /// most often — so the file holds only its start, and cleared once the
    /// user has been told so. Until then no retry may quietly transcribe or
    /// send the file as if it were the whole recording. Optional so records
    /// written before this field still decode.
    var fileIncompleteUntold: Bool?
    /// Set when the keyboard recorded this session itself and sends it to the
    /// gateway without vocaphone (`KeyboardDictation`). The app never claims,
    /// finishes or uploads such a session: the keyboard is its only writer
    /// until it ends. Optional so records written before this field still
    /// decode.
    var capturedInKeyboard: Bool?
    /// A one-way fingerprint of the text selected when the dictation started
    /// (`InsertionTargetFingerprint.selection`): the transcript replaces that
    /// selection, and only that one. Optional so older records decode.
    var selectionFingerprint: String?
    /// When the transcript first became ready to insert. Parking it in
    /// another field and re-arming it change `updatedAt`, so the 30-second
    /// auto-insert window is measured from this instead and never restarts.
    /// Optional so older records decode.
    var readyAt: Date?

    init(
        sessionID: UUID = UUID(),
        state: SessionState = .idle,
        sourceDocumentID: String? = nil,
        language: String = "auto",
        style: String = WritingStyle.casual.rawValue,
        now: Date = Date()
    ) {
        let timestamp = Self.normalizedTimestamp(now)
        schemaVersion = Self.schemaVersion
        self.sessionID = sessionID
        revision = 0
        self.state = state
        createdAt = timestamp
        updatedAt = timestamp
        self.sourceDocumentID = sourceDocumentID
        self.language = language
        self.style = style
        meterLevel = 0
        startedInContainingApp = nil
        prefersQuickDictation = nil
        claimedAt = nil
        processingLocation = nil
        targetFingerprint = nil
        insertionInterrupted = nil
        recordedSeconds = nil
        fileIncompleteUntold = nil
        capturedInKeyboard = nil
        selectionFingerprint = nil
        readyAt = nil
    }

    mutating func transition(to next: SessionState, now: Date = Date()) throws {
        guard Self.allowedTransitions[state, default: []].contains(next) else {
            throw SessionTransitionError.invalid(from: state, to: next)
        }
        state = next
        revision += 1
        updatedAt = Self.normalizedTimestamp(now)
        if next == .readyToInsert, readyAt == nil { readyAt = now }
        if next != .recording {
            meterLevel = 0
        }
    }

    mutating func updateMeter(_ level: Float, now: Date = Date()) {
        guard state == .recording else { return }
        meterLevel = min(max(level, 0), 1)
        revision += 1
        updatedAt = Self.normalizedTimestamp(now)
    }

    mutating func recordCaptureDuration(startedAt: Date?, endedAt: Date = Date()) {
        guard let startedAt else { return }
        recordedSeconds = max(0, endedAt.timeIntervalSince(startedAt))
    }

    private static let retryableFailures: Set<SessionState> = [
        .serverUnavailable, .uploadFailedRecoverable, .transcriptionFailedRecoverable,
    ]

    /// Every waiting state can also expire. Each of them is waiting on another
    /// process that can silently never answer — a host app that swallowed the
    /// hand-off, a containing app iOS killed mid-recording, a gateway that
    /// stopped replying — and without a way out the record stays non-terminal
    /// for the life of the install. See `SessionExpiryPolicy`.
    private static let allowedTransitions: [SessionState: Set<SessionState>] = [
        // Straight to recording when the keyboard records the session itself:
        // there is no app to launch.
        .idle: [.launchingApp, .recording, .canceled],
        // A dictation can also be known impossible before it records: on-device
        // transcription is selected and its model is not on this iPhone. Failing
        // there keeps the microphone closed rather than recording audio that
        // has nowhere to go.
        .launchingApp: [
            .awaitingReturn, .recording, .permissionDenied, .transcriptionFailedPermanent,
            .canceled, .expired,
        ],
        .awaitingReturn: [
            .recording, .permissionDenied, .transcriptionFailedPermanent, .canceled, .expired,
        ],
        .recording: [.finalizing, .canceled, .expired],
        // A capture can be known unusable before anything is ever sent: a
        // microphone another app silenced yields a file that no amount of
        // retrying will turn into a transcript.
        .finalizing: [
            .uploading, .uploadFailedRecoverable, .transcriptionFailedPermanent, .canceled,
            .expired,
        ],
        // The gateway can judge the audio at upload, before transcribing:
        // silence, or a language its model cannot do. Neither is helped by a
        // retry, so the upload ends there as permanent.
        .uploading: [
            .transcribing, .readyToInsert, .serverUnavailable, .uploadFailedRecoverable,
            .transcriptionFailedPermanent, .canceled, .expired,
        ],
        .transcribing: [
            .readyToInsert, .transcriptionFailedRecoverable,
            .transcriptionFailedPermanent, .serverUnavailable, .canceled, .expired,
        ],
        .readyToInsert: [.inserting, .targetContextChanged, .canceled, .expired],
        // The transcript survives a detour into another text field. Returning to
        // the originating document restores the pending insertion instead of
        // discarding work the user already spoke.
        .targetContextChanged: [.readyToInsert, .canceled, .expired],
        // An insertion is one synchronous call inside the keyboard. Finding it
        // still `inserting` later means that extension ended mid-call, so the
        // transcript goes back to waiting for a tap, or expires.
        .inserting: [.inserted, .readyToInsert, .expired],
        .inserted: [.completed],
        .serverUnavailable: [.uploading, .canceled, .expired],
        .uploadFailedRecoverable: [.uploading, .canceled, .expired],
        .transcriptionFailedRecoverable: [.transcribing, .uploading, .canceled, .expired],
    ]

    var canRetry: Bool {
        Self.retryableFailures.contains(state)
    }

    /// Started by Shortcuts, Siri or the Action button rather than a field.
    var isFromShortcut: Bool {
        sourceDocumentID == SessionOrigin.shortcut
    }

    /// Whether another process may still write this record or its sidecars.
    ///
    /// The state alone answers that for everything except `inserting`, whose
    /// only writer is a keyboard in the middle of one synchronous call. Past
    /// the insertion window that keyboard is gone, and refusing to delete the
    /// record would keep it — and Delete all — blocked for the life of the
    /// install.
    func hasActiveWriter(now: Date = Date()) -> Bool {
        guard state.hasActiveWriter else { return false }
        guard state == .inserting else { return true }
        return !SessionExpiryPolicy.isStale(self, now: now)
    }

    private static func normalizedTimestamp(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}

enum SessionTransitionError: Error, Equatable {
    case invalid(from: SessionState, to: SessionState)
}

/// How long a session may sit in one state before every process should stop
/// treating it as live.
///
/// A session that nothing retires stays non-terminal forever, and the keyboard
/// adopts the newest non-terminal session on *every* appearance in *every* app.
/// That is how a hand-off the host app silently refused becomes a permanent
/// "Opening vocaphone" bar, and how a transcript abandoned yesterday gets
/// auto-inserted into an unrelated field today.
///
/// The windows are generous on purpose: expiring is a watchdog for a process
/// that is gone, never a deadline for a slow one.
enum SessionExpiryPolicy {
    /// The containing app claims a hand-off within seconds. Two minutes still
    /// covers a cold launch behind Face ID and a first on-device model load.
    static let handoffWindow: TimeInterval = 120
    /// Capture is hard-capped by the user's maximum recording length, so
    /// anything past the longest choice plus a wide margin means the recorder
    /// is gone, not slow. The longest, not the chosen one: the keyboard expires
    /// sessions too and does not know which length the app applied.
    static let captureWindow: TimeInterval = MaximumRecordingLength.longest.seconds + 120
    /// Upload and transcription run on the user's own gateway or on device.
    static let processingWindow: TimeInterval = 10 * 60
    /// A transcript waiting for a tap stays useful for a while, but not for the
    /// rest of the install — it is offered by whichever field is focused next.
    static let pendingUserActionWindow: TimeInterval = 60 * 60
    /// A finished transcript is offered in whatever field comes next for this
    /// long: long enough to switch apps and come back, short enough that an
    /// old dictation does not turn up in an unrelated field later. Every
    /// transcript is in History regardless.
    static let transcriptOfferWindow: TimeInterval = 10 * 60
    /// An insertion takes microseconds inside one keyboard process. Anything
    /// left in `inserting` this long belongs to an extension that ended
    /// mid-insertion, and nothing else will ever move it on.
    static let insertionWindow: TimeInterval = 30

    static func window(for state: SessionState) -> TimeInterval? {
        switch state {
        case .launchingApp, .awaitingReturn:
            handoffWindow
        case .recording:
            captureWindow
        case .finalizing, .uploading, .transcribing:
            processingWindow
        case .readyToInsert, .targetContextChanged:
            transcriptOfferWindow
        case .serverUnavailable, .uploadFailedRecoverable, .transcriptionFailedRecoverable:
            pendingUserActionWindow
        case .inserting:
            insertionWindow
        // `idle` and `inserted` last microseconds inside a single process, and
        // the terminal states need no watchdog at all.
        default:
            nil
        }
    }

    static func isStale(_ record: SessionRecord, now: Date = Date()) -> Bool {
        guard let window = window(for: record.state) else { return false }
        return now.timeIntervalSince(record.updatedAt) > window
    }

    /// Retires a stale session durably, so the other process learns about it
    /// through the shared record rather than each one keeping its own timer.
    /// Returns the expired record, or nil when the session is still live.
    @discardableResult
    static func expireIfStale(
        _ record: SessionRecord,
        in store: SharedStore,
        now: Date = Date()
    ) -> SessionRecord? {
        guard isStale(record, now: now) else { return nil }
        var expiring = record
        do {
            try expiring.transition(to: .expired, now: now)
            try store.save(expiring)
        } catch {
            // A state with no expiry path keeps whatever recovery it offers.
            return nil
        }
        DiagnosticLog.record(.sessionExpired, metadata: .state(record.state))
        return expiring
    }
}

/// A transcript a keyboard was in the middle of inserting when its extension
/// ended.
///
/// The keyboard persists `inserting` before it touches the document and
/// `inserted` after, so that an extension killed in between cannot insert the
/// same text twice. The cost of that was a record nothing would ever move on:
/// `inserting` had no way out but the two writes that never came, every
/// appearance of the keyboard adopted it and hid the keys behind "Inserting",
/// and only reinstalling recovered.
///
/// A keyboard that finds one it is not inserting itself offers it again behind
/// an explicit Insert, flagged so that nothing inserts it automatically: the
/// text may already be in the field, and a duplicate is worse than one more tap.
enum InterruptedInsertion {
    /// Longer than any real insertion, so a keyboard never takes over one that
    /// is still running. Timestamps are stored to the second, which this
    /// absorbs too.
    static let gracePeriod: TimeInterval = 2

    enum Decision: Equatable {
        /// Not an interrupted insertion, or too old to offer: expiry retires it.
        case notApplicable
        /// Possibly still running. Look again on the next refresh.
        case wait
        /// Offer the transcript again, without inserting it.
        case offerAgain
    }

    static func decision(
        for record: SessionRecord,
        insertingHere: Bool,
        now: Date = Date()
    ) -> Decision {
        guard record.state == .inserting, !insertingHere else { return .notApplicable }
        let age = now.timeIntervalSince(record.updatedAt)
        if age < gracePeriod { return .wait }
        // A transcript waiting for a tap is offered for this long and no
        // longer; an interrupted one has no claim to more.
        if age > SessionExpiryPolicy.transcriptOfferWindow { return .notApplicable }
        return .offerAgain
    }

    /// Moves an interrupted insertion back to `readyToInsert`, durably, so every
    /// keyboard instance agrees it is waiting for a tap. Returns the recovered
    /// record, or nil when there was nothing to recover.
    @discardableResult
    static func recoverIfInterrupted(
        _ record: SessionRecord,
        in store: SharedStore,
        insertingHere: Bool,
        now: Date = Date()
    ) -> SessionRecord? {
        guard decision(for: record, insertingHere: insertingHere, now: now) == .offerAgain
        else { return nil }
        var recovered = record
        do {
            try recovered.transition(to: .readyToInsert, now: now)
            recovered.insertionInterrupted = true
            try store.save(recovered)
        } catch {
            return nil
        }
        DiagnosticLog.record(.insertionSkipped, metadata: .reason(.insertionInterrupted))
        return recovered
    }
}

/// Polling is only a recovery path for a dropped Darwin notification. Keep it
/// responsive while the user is waiting for Finish or insertion, then relax it
/// for states that require an explicit user action rather than background work.
enum SessionPollingPolicy {
    static let responsiveInterval: TimeInterval = 0.25
    static let relaxedInterval: TimeInterval = 1.5

    static func interval(for state: SessionState?) -> TimeInterval? {
        guard let state, !state.isTerminal else { return nil }
        switch state {
        case .recording, .finalizing, .uploading, .transcribing:
            return responsiveInterval
        default:
            return relaxedInterval
        }
    }
}

/// A recent health response is authoritative enough to avoid opening a socket
/// that the selected model explicitly cannot use. Unknown or stale capability
/// data still negotiates normally, so changing models in the gateway recovers
/// without requiring the app to be re-paired.
enum GatewayStreamingPolicy {
    static let capabilityFreshnessInterval: TimeInterval = 5 * 60

    /// From a health response read just now: try the WebSocket unless the
    /// gateway says its loaded model cannot stream. Silence (an older
    /// gateway) still negotiates on the socket.
    static func attemptsStream(reported supported: Bool?) -> Bool {
        supported != false
    }

    static func shouldAttemptStreaming(
        supported: Bool?,
        checkedAt: Date?,
        cachedBaseURL: String?,
        currentBaseURL: URL,
        now: Date = Date()
    ) -> Bool {
        guard let supported,
              let checkedAt,
              cachedBaseURL == currentBaseURL.absoluteString,
              now.timeIntervalSince(checkedAt) >= 0,
              now.timeIntervalSince(checkedAt) <= capabilityFreshnessInterval
        else { return true }
        return supported
    }
}
