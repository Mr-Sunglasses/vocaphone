import Foundation
import os
import UIKit

/// A dictation the keyboard records and transcribes by itself, so the user
/// never leaves the app they are typing in: through their gateway, or with
/// Apple's on-device speech recognition when that is the chosen route
/// (``AppleSpeechRoute``, iOS 26 and later).
///
/// It drives the same shared `SessionRecord` the app would — `recording`,
/// `finalizing`, `uploading`, `transcribing`, `readyToInsert` — so the
/// dictation bar, Finish, Cancel, Retry and insertion all work unchanged. The
/// record carries `capturedInKeyboard`, which keeps the app from claiming or
/// uploading it.
///
/// The audio goes to the gateway while the user is still speaking, through
/// the app's own `StreamingAudioBridge` and `GatewayClient`: the incremental
/// WebSocket when the model decodes as it hears, otherwise a streamed upload
/// that the gateway finishes the moment Finish closes it. The WAV written
/// beside it is the fallback, exactly as in the app: a stream that fails or
/// falls behind is abandoned and the file is sent after Finish instead.
///
/// Used only when the gateway is the route, Quick Dictation is not standing
/// by, the app has shared the gateway and its token, and vocaphone already has
/// microphone permission. Anything else, or a microphone that does not start,
/// falls back to opening vocaphone exactly as before. vocaphone's own
/// on-device models never run here: they do not fit in a keyboard's memory.
/// Apple's do, because they run in a system process (`SpeechAnalyzer`).
@MainActor
final class KeyboardDictation {
    struct Gateway: Sendable {
        let baseURL: URL
        let token: String

        var client: GatewayClient { GatewayClient(baseURL: baseURL, token: token) }
    }

    /// Apple's speech recognition, ready for one transcription language: its
    /// model is on the iPhone. Erased to a closure so nothing outside needs
    /// iOS 26 to hold one.
    struct AppleSpeech: Sendable {
        /// vocaphone's transcription language this was resolved for.
        let language: String
        let transcribe: @Sendable (_ file: URL, _ vocabulary: [String]) async throws -> String
    }

    /// What transcribes a dictation the keyboard records.
    enum Engine: Sendable {
        case gateway(Gateway)
        case appleSpeech(AppleSpeech)

        var location: SessionProcessingLocation {
            switch self {
            case .gateway: .gateway
            case .appleSpeech: .onDevice
            }
        }
    }

    private enum Phase {
        case idle
        /// The tap happened; the microphone has not delivered audio yet, and
        /// nothing is saved.
        case starting
        case recording
        /// Finish was asked for and the page has not reported `stopped` yet.
        /// The record already says `finalizing` in this window, and a refresh
        /// must not read that back as another request to finish.
        case stopping
        case sending
    }

    /// One dictation's state, dropped as a whole when it ends.
    private struct Dictation {
        let sessionID: UUID
        /// The record as the caller built it, until there is a saved one.
        var template: SessionRecord?
        let engine: Engine
        let language: String
        let style: String
        let contextTerms: [String]
        let tappedAt: ContinuousClock.Instant
        /// One bridge per dictation: a cancel still in flight for the last one
        /// can never reach this one's stream.
        let bridge = StreamingAudioBridge()
        var file: KeyboardRecordingFile?
        /// The recording being sent when there is no file being written: a
        /// Retry sends a WAV saved earlier, and cancelling it must delete
        /// that one.
        var savedAudioURL: URL?
        var chunks: AsyncStream<Data>.Continuation?
        var droppedChunks = 0
        var finishedAt: ContinuousClock.Instant?
        var pendingLevels: [Float] = []
        var meterSequence = 0
        var lastMeterFlush = Date.distantPast
    }

    /// About 30 seconds of 16 kHz audio waiting on a slow network. Past that
    /// the stream is abandoned for the file rather than growing in a process
    /// iOS kills at a few tens of megabytes.
    private static let streamBacklogChunks = 700

    /// How long Finish waits for a stream still opening — a short dictation
    /// can end before its handshake does. Buffered samples sent on an open
    /// stream beat the complete-file fallback, which encodes and uploads
    /// everything after Finish.
    private static let streamOpenGrace: Duration = .seconds(3)

    /// One per keyboard process. iOS recreates the keyboard's view controller
    /// while the process lives on, and a dictation still sending must belong
    /// to the process, not to the controller that started it.
    static let shared = KeyboardDictation(store: .shared)

    private let store: SharedStore
    /// Kept loaded between dictations while the keyboard is on screen, so the
    /// second dictation does not wait for WebKit to start again.
    private var capture: (any KeyboardCapturing)?
    private let makeCapture: (UIView) -> any KeyboardCapturing
    private var phase = Phase.idle
    private var dictation: Dictation?
    private var fallback: (() -> Void)?
    private var bridgeStarted: Task<Void, Never>?
    private var startTimeout: Task<Void, Never>?
    private var lengthCap: Task<Void, Never>?
    private var stopTimeout: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var releaseWhenIdle = false
    private var appleSpeechCheck: Task<Void, Never>?

    /// Called after every change this object makes to the record, on a later
    /// turn of the run loop.
    var onChange: (() -> Void)?

    init(
        store: SharedStore,
        makeCapture: @escaping (UIView) -> any KeyboardCapturing = { KeyboardMicrophoneCapture(host: $0) }
    ) {
        self.store = store
        self.makeCapture = makeCapture
    }

    /// What the keyboard needs to record a new dictation, or nil when it
    /// should go through vocaphone instead.
    static func gateway(quickDictationReady: Bool) -> Gateway? {
        guard KeyboardGatewayAccess.enabled,
              !LocalTranscriptionPreferences.enabled,
              !AppleSpeechRoute.isActive,
              !quickDictationReady,
              KeyboardMicrophoneCapture.isPermitted
        else { return nil }
        return credentials()
    }

    /// Apple's speech recognition, when it is the chosen route. Not while
    /// Quick Dictation is ready (the app records then, and transcribes with
    /// Apple too), nor when the model for `language` is not on the iPhone or
    /// the keyboard is short of memory: vocaphone takes those.
    func appleSpeech(quickDictationReady: Bool, language: String) -> AppleSpeech? {
        guard appleSpeechRefusal(quickDictationReady: quickDictationReady, language: language) == nil,
              #available(iOS 26, *)
        else { return nil }
        return AppleSpeech(language: language) { file, vocabulary in
            guard let resolved = await AppleSpeechLanguage.resolve(language) else {
                throw AppleSpeechError.unsupported
            }
            try await Self.register(resolved, language: language)
            return try await resolved.transcribe(file, vocabulary: vocabulary)
        }
    }

    /// Apple keeps a model per reservation, and the app's is not the
    /// keyboard's: asked from here, a model the app downloaded reads as
    /// missing until the keyboard reserves it too. Done only for a language
    /// the app has the model for (``AppleSpeechRoute/isReady(_:)``), where
    /// the system finds it on the iPhone: the keyboard never fetches one.
    @available(iOS 26, *)
    private static func register(_ resolved: AppleSpeechLanguage, language: String) async throws {
        guard AppleSpeechRoute.isReady(language) else { throw AppleSpeechError.notInstalled }
        if !(await resolved.isInstalled()) { try await resolved.install() }
    }

    /// Why the keyboard will not dictate with Apple's speech recognition for
    /// a tap now, in words for the user; nil when it will. Only on the Apple
    /// route: elsewhere the question does not arise.
    func appleSpeechRefusal(quickDictationReady: Bool, language: String) -> String? {
        guard AppleSpeechRoute.isActive, !quickDictationReady else { return "" }
        guard KeyboardMicrophoneCapture.isPermitted else {
            return "Opening vocaphone to allow the microphone…"
        }
        // Read from the App Group at the tap, so it never waits on a check.
        // Covers a model not downloaded yet and a language Apple lacks: the
        // app downloads the one and explains the other.
        guard AppleSpeechRoute.isReady(language) else {
            return "Opening vocaphone to get Apple's speech model…"
        }
        guard Self.hasRoomForAppleSpeech() else {
            return "Not enough memory in the keyboard. Opening vocaphone…"
        }
        return nil
    }

    /// What the keyboard can transcribe a new dictation with by itself, or
    /// nil when it should go through vocaphone. The gateway first.
    func engine(quickDictationReady: Bool, language: String) -> Engine? {
        if let gateway = Self.gateway(quickDictationReady: quickDictationReady) { return .gateway(gateway) }
        return appleSpeech(quickDictationReady: quickDictationReady, language: language).map(Engine.appleSpeech)
    }

    /// What a dictation adds to this process: the recording read back and
    /// converted for the analyzer a second at a time, well under a megabyte. Apple's model
    /// runs in its own process and WebKit records in its own, so this is far
    /// below the 32 MB Hex asks for, which this keyboard, holding its word
    /// lists in memory, can be short of while still having plenty for this.
    private static let appleSpeechMemoryFloor = 12 * 1024 * 1024

    private static func hasRoomForAppleSpeech() -> Bool {
        os_proc_available_memory() >= appleSpeechMemoryFloor
    }

    /// Registers Apple's model for `language` with the keyboard, off the
    /// keystroke path, so a tap on Dictate does not wait for it. Only once
    /// the app has the model (see ``register(_:language:)``).
    func refreshAppleSpeech(language: String) {
        guard AppleSpeechRoute.isActive, AppleSpeechRoute.isReady(language),
              #available(iOS 26, *)
        else { return }
        appleSpeechCheck?.cancel()
        appleSpeechCheck = Task {
            // Speech can answer nothing in a keyboard; Finish tries again.
            guard let resolved = await AppleSpeechLanguage.resolve(language) else { return }
            try? await Self.register(resolved, language: language)
        }
    }

    /// The gateway and token the app shared. Enough to resend a saved
    /// recording, which needs neither the microphone nor the setting.
    static func credentials() -> Gateway? {
        guard let baseURL = KeyboardGatewayAccess.baseURL,
              let token = KeychainStore.loadSharedToken(), !token.isEmpty
        else { return nil }
        return Gateway(baseURL: baseURL, token: token)
    }

    // MARK: Liveness across processes

    /// A file per session, touched every two seconds by the process recording
    /// or sending it. A keyboard in another app — another process — reads its
    /// age to tell a dictation still being sent from one whose keyboard iOS
    /// ended. A file rather than a lock: iOS terminates a suspended process
    /// that holds a lock in a shared container. Holds no content.
    private nonisolated static let heartbeatInterval: Duration = .seconds(2)
    /// Several missed beats: the process is gone or suspended.
    nonisolated static let heartbeatTimeout: TimeInterval = 8

    private nonisolated static func heartbeatURL(for id: UUID) -> URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppConfiguration.appGroupIdentifier
        )?.appendingPathComponent("keyboard-dictation-\(id.uuidString).alive")
    }

    /// Whether some keyboard process is still working on `id`.
    nonisolated static func isAlive(_ id: UUID, now: Date = Date()) -> Bool {
        guard let url = heartbeatURL(for: id),
              let touched = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
        else { return false }
        return now.timeIntervalSince(touched) < heartbeatTimeout
    }

    private func startHeartbeat(for id: UUID) {
        heartbeat?.cancel()
        heartbeat = Task.detached(priority: .utility) {
            guard let url = Self.heartbeatURL(for: id) else { return }
            while !Task.isCancelled {
                // Atomic, so the file is replaced and its date moves even
                // though its (empty) content never changes.
                try? Data().write(to: url, options: .atomic)
                try? await Task.sleep(for: Self.heartbeatInterval)
            }
            // Removed by the beating task itself, after its last write.
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Removes the heartbeat a process that died left behind.
    nonisolated static func forgetHeartbeat(_ id: UUID) {
        if let url = heartbeatURL(for: id) { try? FileManager.default.removeItem(at: url) }
    }

    private func stopHeartbeat() {
        heartbeat?.cancel()
        heartbeat = nil
    }

    /// Deletes the saved recording of a keyboard session that ended without
    /// this process: cancelled or expired from another keyboard, or put away
    /// by a new dictation. Otherwise only the app's sweep would remove it.
    static func discardAudio(of record: SessionRecord) {
        guard record.capturedInKeyboard == true,
              let reference = record.localAudioReference,
              let url = KeyboardRecordingFile.url(for: reference)
        else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Recording, stopping or sending: the process must stay alive for it.
    var isBusy: Bool { phase != .idle }

    func owns(_ id: UUID) -> Bool { dictation?.sessionID == id }

    /// The dictation whose microphone is still opening, as a record to draw:
    /// nothing is saved until audio flows, so the store has none to offer.
    var startingRecord: SessionRecord? {
        guard phase == .starting, var record = dictation?.template else { return nil }
        record.capturedInKeyboard = true
        try? record.transition(to: .launchingApp)
        return record
    }

    /// Cancel while the microphone is still opening. Nothing was saved, so
    /// there is no session to cancel. False when nothing was starting.
    func cancelStart() -> Bool {
        guard phase == .starting else { return false }
        end(deleteAudio: true)
        return true
    }

    /// The dictation in hand, from the tap on — before its record exists.
    var currentSessionID: UUID? { dictation?.sessionID }

    // MARK: Starting

    /// Starts the microphone for `template`, an `idle` record the caller built.
    /// The record is saved only once audio is flowing, so a microphone that
    /// does not start leaves nothing behind and `fallback` opens vocaphone.
    ///
    /// Ignored while an earlier tap's microphone is still opening: starting
    /// over threw away the one about to record, so tapping again because
    /// nothing seemed to happen made sure that nothing did.
    func start(
        _ template: SessionRecord,
        engine: Engine,
        contextTerms: [String],
        host: UIView,
        started: @escaping (SessionRecord) -> Void,
        fallback: @escaping () -> Void
    ) {
        guard phase != .starting else { return }
        end(deleteAudio: true)
        releaseWhenIdle = false
        phase = .starting
        dictation = Dictation(
            sessionID: template.sessionID,
            template: template,
            engine: engine,
            language: template.language,
            style: template.style,
            contextTerms: contextTerms,
            tappedAt: .now
        )
        self.fallback = fallback
        openTransport(for: template)
        let warm = capture?.isWarm == true
        let capture = capture ?? makeCapture(host)
        capture.attach(to: host)
        self.capture = capture
        let id = template.sessionID
        startHeartbeat(for: id)
        capture.onEvent = { [weak self] event in
            guard let self, self.dictation?.sessionID == id else { return }
            switch event {
            case let .started(sampleRate):
                guard self.phase == .starting else { return }
                self.startTimeout?.cancel()
                self.beginRecording(template, sampleRate: sampleRate, warm: warm, started: started)
            case let .samples(data, peak):
                self.receive(data, peak: peak)
            case .stopped:
                self.captureStopped()
            case .failed:
                // A page that failed once is not trusted with the next one.
                self.discardCapture()
                if self.phase == .starting {
                    self.giveUp(id)
                } else {
                    self.captureLost()
                }
            }
        }
        // A web view that never answers is no better than a refusal.
        startTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.discardCapture()
            self?.giveUp(id)
        }
        capture.start()
    }

    /// Connects to the gateway at the tap, alongside the microphone starting
    /// rather than after it: on a slow link the handshake is a couple of round
    /// trips, and a short dictation used to end before it did. Audio waits in
    /// the stream until the transport is ready. A microphone that then fails
    /// to start cancels it, and the gateway's half-made session is either
    /// reused by vocaphone (same session ID) or swept up with its other
    /// abandoned sessions.
    private func openTransport(for template: SessionRecord) {
        // Apple's model reads the finished file: nothing to open early.
        guard var current = dictation, case let .gateway(gateway) = current.engine else { return }
        let (chunks, continuation) = AsyncStream.makeStream(
            of: Data.self, bufferingPolicy: .bufferingOldest(Self.streamBacklogChunks)
        )
        current.chunks = continuation
        dictation = current
        let id = template.sessionID
        let client = gateway.client
        let language = template.language
        let style = template.style
        let bridge = current.bridge
        let uploadFinished: @Sendable () async -> Void = { [weak self] in
            await self?.uploadBodyFinished(id)
        }
        bridgeStarted = Task {
            await bridge.start(chunks: chunks) {
                // Streaming or not is decided by what the gateway says about
                // the model loaded now, every time: a model changed since the
                // last dictation is never assumed either way.
                try await client.negotiatedRecordingTransport(
                    sessionID: id, language: language, style: style,
                    sampleRate: Int(CaptureFormat.sampleRate),
                    onUploadFinished: uploadFinished
                )
            }
        }
    }

    /// The microphone did not start: nothing was saved, so vocaphone takes the
    /// dictation the way it always has.
    private func giveUp(_ id: UUID) {
        guard phase == .starting, dictation?.sessionID == id, let fallback else { return }
        DiagnosticLog.record(.keyboardCaptureFailed)
        end(deleteAudio: true)
        fallback()
    }

    private func beginRecording(
        _ template: SessionRecord,
        sampleRate: Double,
        warm: Bool,
        started: (SessionRecord) -> Void
    ) {
        guard var current = dictation else { return }
        var record = template
        do {
            let file = try KeyboardRecordingFile(sessionID: record.sessionID, inputSampleRate: sampleRate)
            current.file = file
            record.capturedInKeyboard = true
            record.processingLocation = current.engine.location
            record.localAudioReference = file.url.lastPathComponent
            try record.transition(to: .recording)
            _ = try store.save(record)
        } catch {
            // Nothing usable was saved; the app can still take it.
            if let url = current.file?.url { try? FileManager.default.removeItem(at: url) }
            current.file = nil
            dictation = current
            giveUp(record.sessionID)
            return
        }
        fallback = nil
        phase = .recording
        DiagnosticLog.record(
            .keyboardCaptureStarted,
            metadata: .keyboardCaptureStarted(milliseconds: Self.milliseconds(since: current.tappedAt), warm: warm)
        )

        dictation = current
        let id = record.sessionID

        let cap = RecordingLengthLimit.effectiveSeconds(
            choice: KeyboardPreferences.maximumRecordingLength,
            location: current.engine.location,
            gatewayReportedSeconds: KeyboardGatewayAccess.reportedMaximumDurationSeconds
        )
        lengthCap = Task { [weak self] in
            try? await Task.sleep(for: .seconds(cap))
            guard !Task.isCancelled, let self, self.owns(id) else { return }
            self.finish()
        }
        started(record)
    }

    // MARK: Recording

    private func receive(_ data: Data, peak: Float) {
        guard phase == .recording || phase == .stopping, var current = dictation,
              let file = current.file
        else { return }
        if let converted = file.append(int16: data), let chunks = current.chunks,
           case .dropped = chunks.yield(converted)
        {
            current.droppedChunks += 1
        }
        // The same shape as the app's meter: the square root of a level, a
        // handful per write, a few writes a second.
        current.pendingLevels.append(min(1, peak.squareRoot()))
        let now = Date()
        if now.timeIntervalSince(current.lastMeterFlush) >= 0.2 {
            current.lastMeterFlush = now
            current.meterSequence += current.pendingLevels.count
            try? store.saveMeter(
                MeterSample(sequence: current.meterSequence, levels: current.pendingLevels),
                for: current.sessionID
            )
            current.pendingLevels = []
        }
        dictation = current
    }

    /// Finish, from the keyboard's button, the length cap, the keyboard
    /// leaving the screen, or a `finalizing` written by another process.
    func finish() {
        guard phase == .recording, let id = dictation?.sessionID else { return }
        phase = .stopping
        dictation?.finishedAt = .now
        lengthCap?.cancel()
        mutate(id) { record in
            if record.state == .recording { try record.transition(to: .finalizing) }
        }
        capture?.stop()
        // A page that never confirms the stop must not strand the dictation
        // in "Finishing": what was written is sent anyway.
        stopTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.phase == .stopping, self.owns(id) else { return }
            self.captureStopped()
        }
    }

    /// The keyboard is leaving the screen. A recording is finished and sent;
    /// a microphone still starting is stopped before it can record anything
    /// off screen, and does not open vocaphone behind the user's back.
    func keyboardWillHide() {
        switch phase {
        case .starting:
            end(deleteAudio: true)
        case .recording:
            finish()
        case .idle, .stopping, .sending:
            break
        }
    }

    /// The page stopped: on Finish, or on its own (the input went away), which
    /// is treated as Finish.
    private func captureStopped() {
        guard phase == .recording || phase == .stopping, var current = dictation,
              let file = current.file
        else { return }
        stopTimeout?.cancel()
        lengthCap?.cancel()
        if current.finishedAt == nil { current.finishedAt = .now }
        phase = .sending
        current.chunks?.finish()
        current.chunks = nil
        // Closed before anything reads it: the header's sizes and the last
        // samples are written as it closes.
        file.close()
        dictation = current
        let id = current.sessionID
        let seconds = file.seconds
        mutate(id) { record in
            if record.state == .recording { try record.transition(to: .finalizing) }
            record.recordedSeconds = seconds
        }
        if file.peak <= CaptureFormat.silenceThreshold {
            // What a microphone another app has taken delivers.
            try? FileManager.default.removeItem(at: file.url)
            KeyboardMicrophoneCapture.releaseAudioSession()
            fail(id, state: .transcriptionFailedPermanent, code: "microphone_silenced",
                 message: "No sound was recorded. Check that no other app is using the microphone.",
                 recoverable: false)
            return
        }
        send(fileURL: file.url, fileComplete: !file.writeFailed, useStream: true)
        // After the send is under way: giving the route back can take a while.
        KeyboardMicrophoneCapture.releaseAudioSession()
    }

    /// WebKit's content process ended mid-recording. What was written is
    /// kept, and Retry sends it.
    private func captureLost() {
        guard phase == .recording || phase == .stopping, let id = dictation?.sessionID else { return }
        DiagnosticLog.record(.keyboardCaptureFailed)
        KeyboardMicrophoneCapture.releaseAudioSession()
        mutate(id) { record in
            if record.state == .recording { try record.transition(to: .finalizing) }
        }
        fail(id, state: .uploadFailedRecoverable, code: "keyboard_capture_lost",
             message: "The recording stopped early. Retry to send what was recorded.", recoverable: true)
    }

    // MARK: Sending

    enum RetryStart: Equatable {
        case started
        case recordingMissing
        /// The file is there and could not be made readable. Kept, for another
        /// Retry.
        case recordingUnreadable
    }

    /// Retry of a keyboard recording whose upload failed, from its saved file.
    func retry(_ record: SessionRecord, engine: Engine) -> RetryStart {
        guard phase == .idle,
              let reference = record.localAudioReference,
              let url = KeyboardRecordingFile.url(for: reference),
              FileManager.default.fileExists(atPath: url.path)
        else { return .recordingMissing }
        // iOS may have ended the keyboard before it closed the file, which
        // then says it holds no audio.
        guard RecordingWAV.repairIfUnfinished(at: url) != .failed else { return .recordingUnreadable }
        dictation = Dictation(
            sessionID: record.sessionID, engine: engine, language: record.language,
            style: record.style, contextTerms: [], tappedAt: .now, savedAudioURL: url, finishedAt: .now
        )
        phase = .sending
        startHeartbeat(for: record.sessionID)
        send(fileURL: url, fileComplete: true, useStream: false)
        return .started
    }

    private func send(fileURL: URL, fileComplete: Bool, useStream: Bool) {
        guard let current = dictation else { return }
        let gateway: Gateway
        switch current.engine {
        case let .gateway(paired):
            gateway = paired
        case let .appleSpeech(apple):
            transcribeOnIPhone(fileURL: fileURL, fileComplete: fileComplete, with: apple)
            return
        }
        let id = current.sessionID
        mutate(id) { record in
            record.error = nil
            if record.state != .uploading { try record.transition(to: .uploading) }
        }
        let bridge = current.bridge
        let bridgeStarted = bridgeStarted
        let dropped = current.droppedChunks
        let client = gateway.client
        let language = current.language
        let style = current.style
        sending = Task { [weak self] in
            do {
                var transcript: String?
                if useStream {
                    // The stream may still be opening; it has every sample
                    // buffered, so it is waited for, briefly, rather than
                    // skipped for the much slower file.
                    await bridgeStarted?.value
                    await bridge.waitUntilOpen(timeout: Self.streamOpenGrace)
                    transcript = await bridge.finish(droppedChunks: dropped)
                }
                let streamed = transcript != nil
                if transcript == nil {
                    guard fileComplete else { throw GatewayError.api(status: 507, code: "audio_missing") }
                    // Idempotent on the gateway: a session the stream already
                    // created, or finished, is returned as it is.
                    let created = try await client.createSession(id: id, language: language, style: style)
                    if created.state == "completed", let text = created.transcript, !text.isEmpty {
                        transcript = text
                    } else {
                        do {
                            let uploaded = try await client.uploadAudio(
                                sessionID: id, fileURL: fileURL, finishOnUpload: true,
                                onUploadFinished: { [weak self] in await self?.uploadBodyFinished(id) }
                            )
                            let finished = try await client.finishUploaded(sessionID: id, uploaded: uploaded)
                            guard let text = finished.transcript, !text.isEmpty else {
                                throw GatewayError.api(status: 500, code: finished.errorCode ?? "empty_transcript")
                            }
                            transcript = text
                        } catch let GatewayError.api(_, code)
                            where GatewayLanguageFallback.shouldResend(code: code, language: language) {
                            // Usually a misread of a clear recording: see
                            // `GatewayLanguageFallback`.
                            transcript = try await client.resendAsAutomatic(
                                refusedSessionID: id, fileURL: fileURL, requested: language, style: style,
                                onUploadFinished: { [weak self] in await self?.uploadBodyFinished(id) }
                            )
                        }
                    }
                }
                try Task.checkCancellation()
                guard let self, let transcript else { return }
                self.delivered(transcript, streamed: streamed, fileURL: fileURL)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), let self else { return }
                self.handleSendFailure(error, fileURL: fileURL)
            }
        }
    }

    /// Apple's model reads the recording, in a system process; the audio
    /// never leaves the iPhone. Nothing goes over the network.
    private func transcribeOnIPhone(fileURL: URL, fileComplete: Bool, with apple: AppleSpeech) {
        guard let current = dictation else { return }
        let id = current.sessionID
        // Through `uploading`, as the app's on-device route goes: the states
        // say where the work is, and `processingLocation` says it is here.
        mutate(id) { record in
            record.error = nil
            if record.state == .finalizing { try record.transition(to: .uploading) }
            if record.state != .transcribing { try record.transition(to: .transcribing) }
        }
        guard fileComplete else {
            fail(id, state: .transcriptionFailedRecoverable, code: "audio_missing",
                 message: "Only part of this recording could be saved — this iPhone may be out of storage. "
                     + "Retry to transcribe the part that was saved.",
                 recoverable: true)
            return
        }
        let vocabulary = CustomVocabulary.terms(LocalTranscriptionPreferences.customVocabulary)
            + current.contextTerms
        sending = Task { [weak self] in
            do {
                let text = try await apple.transcribe(fileURL, vocabulary)
                try Task.checkCancellation()
                guard let self else { return }
                guard !text.isEmpty else {
                    try? FileManager.default.removeItem(at: fileURL)
                    self.fail(id, state: .transcriptionFailedPermanent, code: DictationFailure.noSpeechCode,
                              message: DictationFailure.noSpeechMessage, recoverable: false)
                    return
                }
                self.delivered(text, streamed: false, fileURL: fileURL)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), let self else { return }
                self.fail(id, state: .transcriptionFailedRecoverable, code: "apple_speech_failed",
                          message: (error as? AppleSpeechError)?.errorDescription
                              ?? "Apple's speech recognition couldn't transcribe this. "
                              + "Retry, or open vocaphone to transcribe it there.",
                          recoverable: true)
            }
        }
    }

    private func delivered(_ raw: String, streamed: Bool, fileURL: URL) {
        guard phase == .sending, let current = dictation else { return }
        let fromGateway: Bool
        if case .gateway = current.engine { fromGateway = true } else { fromGateway = false }
        if fromGateway, let finishedAt = current.finishedAt {
            DiagnosticLog.record(
                .gatewayTranscriptionTimed,
                metadata: .gatewayTranscriptionTimed(
                    milliseconds: Self.milliseconds(since: finishedAt), audioSentEarly: streamed
                )
            )
        }
        let transcript = DictatedTranscript.finished(
            raw,
            style: WritingStyle(rawValue: current.style) ?? .casual,
            language: current.language,
            // The gateway styles what it returns; Apple's text is raw.
            styledUpstream: fromGateway,
            repairSpeech: KeyboardPreferences.repairSpeech,
            spokenPunctuation: KeyboardPreferences.spokenPunctuation,
            spokenLists: KeyboardPreferences.spokenLists,
            numbersAsDigits: KeyboardPreferences.numbersAsDigits,
            smallNumbersAsWords: KeyboardPreferences.smallNumbersAsWords,
            spokenEmoji: KeyboardPreferences.spokenEmoji,
            chineseScript: KeyboardPreferences.chineseScript,
            serbianLatin: KeyboardPreferences.serbianLatin,
            // Spelling in this process only: the terms are never sent.
            contextTerms: current.contextTerms
        )
        let saved = mutate(current.sessionID) { record in
            // Another keyboard may have given up on this one meanwhile; a
            // transcript that arrives late still lands.
            if record.canRetry { try record.transition(to: .uploading) }
            record.transcript = transcript
            record.error = nil
            try record.transition(to: .readyToInsert)
        }
        // Success-path deletion, as in the app — and only once the transcript
        // is safely in the record, so a failed save still leaves Retry. A
        // session cancelled meanwhile has no Retry to keep it for.
        if saved || sessionEnded(current.sessionID) { try? FileManager.default.removeItem(at: fileURL) }
        DiagnosticLog.record(.transcriptReady)
        end(deleteAudio: false)
    }

    /// The body reached the gateway; what is left is the model's work.
    private func uploadBodyFinished(_ id: UUID) {
        guard phase == .sending, owns(id) else { return }
        mutate(id) { record in
            if record.state == .uploading { try record.transition(to: .transcribing) }
        }
    }

    private func handleSendFailure(_ error: Error, fileURL: URL) {
        guard let id = dictation?.sessionID else { return }
        let status: Int?
        let code: String
        if case let GatewayError.api(apiStatus, apiCode) = error {
            status = apiStatus
            code = apiCode
        } else if let url = error as? URLError {
            status = nil
            code = "url_error_\(url.code.rawValue)"
        } else {
            status = nil
            code = "unknown"
        }
        if DictationFailure.gatewayFoundNoSpeech(code: code) {
            try? FileManager.default.removeItem(at: fileURL)
            fail(id, state: .transcriptionFailedPermanent, code: DictationFailure.noSpeechCode,
                 message: DictationFailure.noSpeechMessage, recoverable: false)
        } else if code == "language_unsupported" {
            fail(id, state: .transcriptionFailedPermanent, code: code,
                 message: "Your gateway's model does not support this language. "
                     + "Choose Automatic or another language in Settings.",
                 recoverable: false)
        } else if code == GatewayLanguageFallback.misreadCode {
            fail(id, state: .transcriptionFailedPermanent, code: code,
                 message: GatewayLanguageFallback.misreadMessage, recoverable: false)
        } else if code == "audio_missing" {
            fail(id, state: .uploadFailedRecoverable, code: code,
                 message: "Only part of this recording could be saved — this iPhone may be out of storage. "
                     + "Retry to send the part that was saved.",
                 recoverable: true)
        } else if status == 401 || status == 403 {
            fail(id, state: .uploadFailedRecoverable, code: "token_rejected",
                 message: "The gateway rejected the pairing token. Pair again in vocaphone, then retry.",
                 recoverable: true)
        } else {
            let unreachable = error is URLError
            fail(id, state: unreachable ? .serverUnavailable : .uploadFailedRecoverable, code: code,
                 message: unreachable
                     ? "Check that your gateway is running and connected, then retry. Your recording is kept."
                     : "Check your gateway and its selected model, then retry. Your recording is kept.",
                 recoverable: true)
        }
    }

    private func fail(_ id: UUID, state: SessionState, code: String, message: String, recoverable: Bool) {
        mutate(id) { record in
            record.error = SessionFailure(code: code, message: message, recoverable: recoverable)
            try record.transition(to: Self.failureState(state, from: record.state))
        }
        // The file stays for Retry when the failure is recoverable and the
        // session has not been cancelled meanwhile.
        end(deleteAudio: !recoverable || sessionEnded(id))
    }

    /// Cancelled, expired or deleted by another writer.
    private func sessionEnded(_ id: UUID) -> Bool {
        guard let record = try? store.load(id) else { return true }
        return record.state.isTerminal
    }

    /// The failure as the record can take it from where it is: once the
    /// audio is at the gateway the record says `transcribing`, which only a
    /// transcription failure may follow.
    static func failureState(_ wanted: SessionState, from current: SessionState) -> SessionState {
        switch (current, wanted) {
        case (.transcribing, .uploadFailedRecoverable): .transcriptionFailedRecoverable
        case (.finalizing, .serverUnavailable): .uploadFailedRecoverable
        default: wanted
        }
    }

    // MARK: Ending

    /// Cancel or expiry, written by the keyboard's own button or another
    /// process: stop everything and drop the audio.
    func cancel(_ id: UUID) {
        guard owns(id) else { return }
        end(deleteAudio: true)
    }

    /// Follows a change another writer made: the app's Finish or Cancel, or an
    /// expiry.
    func observe(_ record: SessionRecord) {
        guard owns(record.sessionID) else { return }
        switch record.state {
        case .finalizing where phase == .recording:
            finish()
        case .canceled, .expired:
            cancel(record.sessionID)
        default:
            break
        }
    }

    /// Drops the capture page once nothing is recording or sending: it is the
    /// largest thing this adds to the keyboard's memory. Called when the
    /// keyboard leaves the screen and under memory pressure; a dictation still
    /// sending keeps it until it ends.
    func releaseIdleResources() {
        releaseWhenIdle = true
        if phase == .idle { discardCapture() }
    }

    private func end(deleteAudio: Bool) {
        startTimeout?.cancel()
        lengthCap?.cancel()
        stopTimeout?.cancel()
        sending?.cancel()
        sending = nil
        bridgeStarted = nil
        fallback = nil
        if phase == .recording || phase == .stopping || phase == .starting {
            capture?.stop()
            KeyboardMicrophoneCapture.releaseAudioSession()
        }
        if let current = dictation {
            current.chunks?.finish()
            if deleteAudio, let url = current.file?.url ?? current.savedAudioURL {
                try? FileManager.default.removeItem(at: url)
            }
            let bridge = current.bridge
            Task { await bridge.cancel() }
        }
        dictation = nil
        phase = .idle
        stopHeartbeat()
        if releaseWhenIdle { discardCapture() }
    }

    private func discardCapture() {
        capture?.dispose()
        capture = nil
    }

    /// Applies `change` to the newest stored copy and writes it back with a
    /// compare-and-swap, so a Cancel another process writes in between is
    /// never overwritten: the change is simply made again on top of it, or
    /// dropped once the session has ended. False when nothing was written.
    @discardableResult
    private func mutate(_ id: UUID, _ change: (inout SessionRecord) throws -> Void) -> Bool {
        for _ in 0..<3 {
            guard var record = try? store.load(id), !record.state.isTerminal else { return false }
            let expected = record.revision
            do {
                try change(&record)
            } catch {
                return false
            }
            do {
                _ = try store.save(record, expectingRevision: expected)
            } catch SharedStoreError.revisionConflict {
                continue
            } catch {
                return false
            }
            // On the next turn of the run loop, never from inside this call:
            // the controller's refresh calls back into `observe`, and a
            // synchronous round trip is how one Finish became infinite
            // recursion.
            DispatchQueue.main.async { [weak self] in self?.onChange?() }
            return true
        }
        return false
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        Int((ContinuousClock.now - start) / .milliseconds(1))
    }
}
