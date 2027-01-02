import Foundation
import Observation

/// An audio file opened in vocaphone ("Open in", or the share sheet's copy to
/// the app).
struct SharedAudioRequest: Identifiable, Equatable {
    let id = UUID()
    let url: URL
}

/// Turns a shared voice message or audio file into text with the route the
/// user already chose for dictation: the selected on-device model, or their
/// own gateway when that is their route. The transcript goes through the same
/// finishing as a dictation.
///
/// Retention: vocaphone keeps no copy of the audio (see `SharedAudioFile`),
/// and History gets the transcript only when the user taps Save.
@MainActor
@Observable
final class SharedAudioTranscription {
    enum Phase: Equatable {
        case reading(Double?)
        case transcribing(onGateway: Bool)
        case done
        case failed(String)
    }

    private(set) var phase: Phase = .reading(nil)
    private(set) var transcript = ""
    private(set) var onGateway = false
    private(set) var saved = false

    let request: SharedAudioRequest
    @ObservationIgnored private weak var coordinator: RecordingCoordinator?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var language = "auto"
    @ObservationIgnored private var style = WritingStyle.casual.rawValue

    init(request: SharedAudioRequest, coordinator: RecordingCoordinator) {
        self.request = request
        self.coordinator = coordinator
    }

    /// What the screen says while the model loads, when it does.
    var loadingMessage: String? {
        guard case .transcribing(onGateway: false) = phase else { return nil }
        return coordinator?.localModels.loadingMessage
    }

    func start() {
        guard task == nil else { return }
        let url = request.url
        task = SharedAudioQueue.shared.enqueue(
            url,
            // Copies an earlier run never deleted (iOS ended the app while it
            // transcribed) go now, and only now that this one runs.
            sweep: { SharedAudioFile.sweepIncomingCopies(keeping: $0, minimumAge: 0) },
            discard: { SharedAudioFile.removeIncomingCopy($0) },
            work: { [weak self] in
                guard let self else {
                    SharedAudioFile.removeIncomingCopy(url)
                    return
                }
                await self.run(url)
            }
        )
    }

    func cancel() {
        task?.cancel()
    }

    func save() {
        guard phase == .done, !saved, !transcript.isEmpty else { return }
        var record = SessionRecord(
            state: .completed,
            sourceDocumentID: SessionOrigin.sharedAudio,
            language: language,
            style: style
        )
        record.transcript = transcript
        record.processingLocation = onGateway ? .gateway : .onDevice
        if (try? SharedStore.shared.save(record)) != nil {
            saved = true
        }
    }

    private func run(_ url: URL) async {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
            SharedAudioFile.removeIncomingCopy(url)
        }
        guard let coordinator else { return }
        coordinator.isTranscribingSharedAudio = true
        defer { coordinator.sharedAudioTranscriptionEnded() }
        language = KeyboardPreferences.effectiveTranscriptionLanguage.rawValue
        style = KeyboardPreferences.writingStyle.rawValue
        do {
            if coordinator.isDictationBusy { throw SharedAudioError.dictationInProgress }
            let route = try Self.route(coordinator)
            onGateway = route.gateway != nil
            // Loaded while the file decodes, as a dictation loads it while the
            // user speaks: a cold `correct` only starts the load and hands the
            // text back unchanged.
            if route.gateway == nil, KeyboardPreferences.fixGrammar { coordinator.grammar.warm() }
            let text = try await SharedAudioFile.withTemporaryWAV(
                decode: { wav in try await self.decode(url, to: wav) },
                use: { wav, seconds in
                    if let client = route.gateway {
                        return try await self.transcribeOnGateway(wav, seconds: seconds, client: client)
                    }
                    return try await self.transcribeOnDevice(wav, coordinator: coordinator)
                }
            )
            try Task.checkCancellation()
            transcript = text
            phase = .done
        } catch {
            if Task.isCancelled || error is CancellationError { return }
            phase = .failed(Self.message(for: error))
        }
    }

    private struct Route {
        let gateway: GatewayClient?
    }

    private static func route(_ coordinator: RecordingCoordinator) throws -> Route {
        if AppleSpeechRoute.isActive { return Route(gateway: nil) }
        if LocalTranscriptionPreferences.enabled {
            guard let id = LocalTranscriptionPreferences.modelIdentifier,
                  LocalModelCatalog.descriptor(for: id) != nil,
                  Self.modelState(coordinator, id: id) != .missing
            else { throw SharedAudioError.modelNotDownloaded }
            return Route(gateway: nil)
        }
        guard let client = coordinator.sharedAudioGatewayClient() else { throw SharedAudioError.noRoute }
        return Route(gateway: client)
    }

    private static func modelState(_ coordinator: RecordingCoordinator, id: String) -> SharedAudioFile.ModelState {
        SharedAudioFile.modelState(
            isDownloaded: coordinator.localModels.isDownloaded(id),
            isVerifying: coordinator.localModels.verifyingModelIDs.contains(id)
        )
    }

    private func decode(_ source: URL, to wav: URL) async throws -> TimeInterval {
        phase = .reading(nil)
        let work = Task.detached(priority: .userInitiated) {
            try SharedAudioFile.decode(source, to: wav) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, case .reading = self.phase else { return }
                    self.phase = .reading(fraction)
                }
            }
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private func transcribeOnDevice(_ wav: URL, coordinator: RecordingCoordinator) async throws -> String {
        phase = .transcribing(onGateway: false)
        // A model hashed after a cold launch (the usual case for a file opened
        // from another app) is on disk but not yet usable; the engine refuses
        // it until the check passes. The decode has usually outlasted it.
        let transcribed: LocalModelManager.LocalTranscription
        if #available(iOS 26, *), AppleSpeechRoute.isActive {
            transcribed = try await RecordingCoordinator.transcribeWithAppleSpeech(
                audioURL: wav, language: self.language, contextTerms: []
            )
        } else {
            if let id = LocalTranscriptionPreferences.modelIdentifier {
                try await SharedAudioFile.waitForModel { Self.modelState(coordinator, id: id) }
            }
            transcribed = try await coordinator.localModels.transcribe(audioURL: wav, language: self.language)
        }
        try Task.checkCancellation()
        let style = WritingStyle(rawValue: self.style) ?? .casual
        let language = ModelLanguageSupport.outputLanguage(
            requested: self.language,
            reported: transcribed.language,
            translateTo: KeyboardPreferences.translationTarget
        )
        let text = transcribed.text
        let speech = transcribed.speech
        let repairSpeech = KeyboardPreferences.repairSpeech
        let spokenPunctuation = KeyboardPreferences.spokenPunctuation
        let numbersAsDigits = KeyboardPreferences.numbersAsDigits
        let smallNumbersAsWords = KeyboardPreferences.smallNumbersAsWords
        let spokenEmoji = KeyboardPreferences.spokenEmoji
        let chineseScript = KeyboardPreferences.chineseScript
        let serbianLatin = KeyboardPreferences.serbianLatin
        let snippets = SnippetStore.snippets
        let vocabulary = CustomVocabulary.terms(LocalTranscriptionPreferences.customVocabulary)
        let replacements = LocalTranscriptionPreferences.replacements
        let lowConfidenceWords = transcribed.confidence.lowConfidenceWords
        // As for dictation: Fix grammar runs on this iPhone's transcripts only.
        let grammar: GrammarCorrector? = KeyboardPreferences.fixGrammar ? coordinator.grammar : nil
        let learnedWords = grammar == nil ? [] : LearnedWordStore().snapshot().words
        let finished = await Task.detached(priority: .userInitiated) {
            DictatedTranscript.finished(
                text,
                style: style,
                language: language,
                speech: speech,
                repairSpeech: repairSpeech,
                spokenPunctuation: spokenPunctuation,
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
                tagger: { PosTagger.appShared }
            )
        }.value
        try Task.checkCancellation()
        guard !finished.isEmpty else { throw SharedAudioError.noSpeech }
        return finished
    }

    private func transcribeOnGateway(_ wav: URL, seconds: TimeInterval, client: GatewayClient) async throws -> String {
        phase = .transcribing(onGateway: true)
        let health = try await client.health()
        GatewayStatusPreferences.storeMaximumDuration(health, for: client.baseURL)
        if RecordingLengthLimit.exceedsGateway(
            recordedSeconds: seconds,
            gatewayReportedSeconds: health.maximumDurationSeconds
        ) {
            let reported = health.maximumDurationSeconds.flatMap { $0 > 0 ? TimeInterval($0) : nil }
            throw SharedAudioError.gatewayLimit(
                recordingSeconds: seconds,
                gatewaySeconds: reported ?? RecordingLengthLimit.unreportedGatewaySeconds
            )
        }
        let sessionID = UUID()
        let language = self.language
        let style = self.style
        let finished = try await SharedAudioFile.withGatewaySession(
            sessionID,
            delete: { try? await client.delete(sessionID: $0) }
        ) {
            _ = try await client.createSession(id: sessionID, language: language, style: style)
            let uploaded = try await client.uploadAudio(sessionID: sessionID, fileURL: wav, finishOnUpload: true)
            return try await client.finishUploaded(sessionID: sessionID, uploaded: uploaded)
        }
        guard let raw = finished.transcript, !raw.isEmpty else { throw SharedAudioError.noSpeech }
        let text = try await DictatedTranscript.offCaller {
            DictatedTranscript.finished(
                raw,
                style: WritingStyle(rawValue: style) ?? .casual,
                language: language,
                styledUpstream: true,
                repairSpeech: KeyboardPreferences.repairSpeech,
                spokenPunctuation: KeyboardPreferences.spokenPunctuation,
                numbersAsDigits: KeyboardPreferences.numbersAsDigits,
                smallNumbersAsWords: KeyboardPreferences.smallNumbersAsWords,
                spokenEmoji: KeyboardPreferences.spokenEmoji,
                chineseScript: KeyboardPreferences.chineseScript,
                serbianLatin: KeyboardPreferences.serbianLatin,
                tagger: { PosTagger.appShared }
            )
        }
        try Task.checkCancellation()
        guard !text.isEmpty else { throw SharedAudioError.noSpeech }
        return text
    }

    private static func message(for error: Error) -> String {
        if let shared = error as? SharedAudioError { return shared.errorDescription ?? "" }
        if let gateway = error as? GatewayError, let description = gateway.errorDescription { return description }
        if error is LocalModelManagerError {
            return "On-device transcription failed. Check the selected model in Settings and try again."
        }
        return "vocaphone could not transcribe this recording."
    }
}
