import AVFAudio
import Foundation
import Speech

/// The third speech-to-text route beside "On this iPhone" and "Your gateway":
/// Apple's on-device speech recognition (`SpeechAnalyzer`, iOS 26 and later).
///
/// Chosen in Settings, never by default. When it is the route, the app
/// transcribes with it, and the keyboard records and transcribes by itself
/// whenever Quick Dictation is not standing by: Apple's models run in a
/// system process, not in the keyboard's, so unlike vocaphone's own models
/// they fit. Either way the audio stays on this iPhone.
///
/// Stored apart from `LocalTranscriptionPreferences.enabled`, which keeps the
/// choice between the other two, so switching away from Apple returns to
/// whichever of them was in use.
enum AppleSpeechRoute {
    static let selectedKey = "appleSpeechRoute"

    nonisolated(unsafe) private static let defaults = UserDefaults(
        suiteName: AppConfiguration.appGroupIdentifier
    )

    /// Off unless chosen in Settings.
    static var selected: Bool {
        get { defaults?.bool(forKey: selectedKey) ?? false }
        set { defaults?.set(newValue, forKey: selectedKey) }
    }

    /// Chosen, and this iPhone can run it. A choice restored onto an older
    /// iOS falls back to the other route rather than to nothing.
    static var isActive: Bool { selected && isSupported }

    /// Whether this iPhone's iOS has `SpeechAnalyzer` at all.
    static var isSupported: Bool {
        if #available(iOS 26, *) { true } else { false }
    }

    static let readyLanguagesKey = "appleSpeechReadyLanguages"
    static let languagesKey = "appleSpeechLanguages"

    /// Whether the app has Apple's model for `language` (a
    /// ``TranscriptionLanguage`` raw value) on this iPhone. Only the app
    /// downloads it (``AppleSpeechModels``): the keyboard dictates in a
    /// language only once this says so, and otherwise opens vocaphone.
    static func isReady(_ language: String) -> Bool {
        readyLocales[language] != nil
    }

    /// Marks `language` ready with the Apple locale (BCP 47) whose model
    /// serves it, or not ready when `locale` is nil.
    static func setReady(_ language: String, locale: String?) {
        var ready = readyLocales
        ready[language] = locale
        readyLocales = ready
    }

    /// The languages served by `locale` are no longer ready: its
    /// reservation was released. Others keep theirs.
    static func forgetReady(locale: String) {
        readyLocales = readyLocales.filter { $0.value != locale }
    }

    /// Dictation language → the Apple locale whose model the app has.
    private static var readyLocales: [String: String] {
        get { defaults?.dictionary(forKey: readyLanguagesKey) as? [String: String] ?? [:] }
        set { defaults?.set(newValue, forKey: readyLanguagesKey) }
    }

    /// The dictation languages Apple has a model for on this iPhone, as the
    /// app last read them. Empty until then, which restricts nothing.
    static var languages: Set<String> {
        get { Set(defaults?.stringArray(forKey: languagesKey) ?? []) }
        set { defaults?.set(newValue.sorted(), forKey: languagesKey) }
    }
}

/// The language Apple's speech recognition will transcribe a dictation in,
/// and which of its two models does it.
@available(iOS 26, *)
struct AppleSpeechLanguage: Sendable, Equatable {
    enum Module: String, Sendable {
        /// `SpeechTranscriber`: the newer, more accurate model, fewer languages.
        case speech
        /// `DictationTranscriber`: the model behind the system's dictation.
        case dictation
    }

    let locale: Locale
    let module: Module

    var identifier: String { locale.identifier(.bcp47) }

    /// The language for vocaphone's transcription language setting (`"auto"`
    /// or a language code). Automatic follows the iPhone's languages in order.
    /// Nil where Apple transcribes none of them.
    static func resolve(_ language: String) async -> AppleSpeechLanguage? {
        for candidate in AppleSpeechCandidates.locales(for: language) {
            let wanted = Locale(identifier: candidate)
            if SpeechTranscriber.isAvailable,
               let found = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
                return AppleSpeechLanguage(locale: found, module: .speech)
            }
            if let found = await DictationTranscriber.supportedLocale(equivalentTo: wanted) {
                return AppleSpeechLanguage(locale: found, module: .dictation)
            }
        }
        return nil
    }

    fileprivate func makeModule() -> AppleSpeechTranscriber {
        switch module {
        case .speech:
            .speech(SpeechTranscriber(locale: locale, preset: .transcription))
        case .dictation:
            // Punctuated, and meant for dictations longer than a phrase.
            .dictation(DictationTranscriber(locale: locale, preset: .longDictation))
        }
    }

    /// The dictation languages either of Apple's modules can transcribe.
    static func supportedLanguages() async -> Set<String> {
        var locales = await DictationTranscriber.supportedLocales
        if SpeechTranscriber.isAvailable { locales += await SpeechTranscriber.supportedLocales }
        let codes = Set(locales.compactMap { $0.language.languageCode?.identifier })
        return Set(TranscriptionLanguage.allCases.map(\.rawValue).filter { codes.contains($0) })
    }

    /// Whether the model for this language is on the iPhone.
    func isInstalled() async -> Bool {
        await AssetInventory.status(forModules: [makeModule().module]) == .installed
    }

    /// Downloads the model if it is missing, reserving the language first.
    /// Apple's own download, run by the system. Throws when this iPhone
    /// cannot have it.
    func install() async throws {
        let module = makeModule().module
        switch await AssetInventory.status(forModules: [module]) {
        case .installed: return
        case .unsupported: throw AppleSpeechError.unsupported
        default: break
        }
        await reserve()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
    }

    /// A language must be reserved for its model to stay installed. Only a
    /// few can be: the oldest are released to make room.
    private func reserve() async {
        var reserved = await AssetInventory.reservedLocales
        guard !reserved.contains(where: { $0.identifier(.bcp47) == identifier }) else { return }
        while reserved.count >= max(1, AssetInventory.maximumReservedLocales), let oldest = reserved.first {
            reserved.removeFirst()
            _ = await AssetInventory.release(reservedLocale: oldest)
            // iOS may now remove that model: languages it served are no
            // longer ready until the app checks again, so the keyboard opens
            // the app rather than fetching one itself.
            AppleSpeechRoute.forgetReady(locale: oldest.identifier(.bcp47))
        }
        _ = try? await AssetInventory.reserve(locale: locale)
    }

    /// The text Apple's model hears in the recording at `url`, its final
    /// results joined. Empty when it heard nothing.
    func transcribe(_ url: URL, vocabulary: [String]) async throws -> String {
        let transcriber = makeModule()
        let analyzer = SpeechAnalyzer(
            modules: [transcriber.module],
            options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .whileInUse)
        )
        return try await withTaskCancellationHandler {
            let file = try AVAudioFile(forReading: url)
            // The analyzer takes only the formats its model reads: the 16-bit
            // WAV the keyboard writes is converted first.
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(
                compatibleWith: [transcriber.module], considering: file.processingFormat
            ) ?? file.processingFormat
            let chunks = AudioChunks(reader: try AudioChunkReader(file: file, format: format))
            if !vocabulary.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = vocabulary
                // Best effort: a model that takes no hints still transcribes.
                try? await analyzer.setContext(context)
            }
            async let text = transcriber.finalText()
            try await analyzer.start(inputSequence: chunks)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await text
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

}

/// The recording at `url`, one second at a time, in the analyzer's format.
/// Read and converted only as the analyzer asks for the next piece, so a
/// ten-minute dictation never sits in the keyboard's memory whole.
private final class AudioChunkReader: @unchecked Sendable {
    private let file: AVAudioFile
    private let format: AVAudioFormat
    private let converter: AVAudioConverter?
    private let chunk: AVAudioFrameCount
    private var inputEnded = false
    private var finished = false

    init(file: AVAudioFile, format: AVAudioFormat) throws {
        self.file = file
        self.format = format
        let source = file.processingFormat
        chunk = AVAudioFrameCount(max(source.sampleRate, 1_000))
        if source == format {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: source, to: format) else { throw AppleSpeechError.audio }
            self.converter = converter
        }
    }

    /// The next piece of the recording read from the file, or nil at its end.
    private func readSource(upTo frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        let left = file.length - file.framePosition
        guard left > 0 else { return nil }
        let count = AVAudioFrameCount(min(Int64(frames), left))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
            throw AppleSpeechError.audio
        }
        try file.read(into: buffer, frameCount: count)
        return buffer.frameLength > 0 ? buffer : nil
    }

    func next() throws -> AVAudioPCMBuffer? {
        guard !finished else { return nil }
        guard let converter else {
            let buffer = try readSource(upTo: chunk)
            if buffer == nil { finished = true }
            return buffer
        }
        let ratio = format.sampleRate / file.processingFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(chunk) * ratio).rounded(.up)) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw AppleSpeechError.audio
        }
        var readFailure: Error?
        var failure: NSError?
        let status = converter.convert(to: out, error: &failure) { [self] wanted, state in
            if inputEnded {
                state.pointee = .endOfStream
                return nil
            }
            do {
                if let buffer = try readSource(upTo: min(AVAudioFrameCount(wanted), chunk)) {
                    state.pointee = .haveData
                    return buffer
                }
            } catch {
                readFailure = error
            }
            inputEnded = true
            state.pointee = .endOfStream
            return nil
        }
        if let readFailure { throw readFailure }
        switch status {
        case .error: throw failure ?? AppleSpeechError.audio
        case .endOfStream: finished = true
        default: break
        }
        return out.frameLength > 0 ? out : nil
    }
}

/// ``AudioChunkReader`` as the analyzer's input: pulled, so never ahead of it.
@available(iOS 26, *)
private struct AudioChunks: AsyncSequence, Sendable {
    typealias Element = AnalyzerInput
    let reader: AudioChunkReader

    struct AsyncIterator: AsyncIteratorProtocol {
        let reader: AudioChunkReader
        mutating func next() async throws -> AnalyzerInput? {
            try reader.next().map { AnalyzerInput(buffer: $0) }
        }
    }

    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(reader: reader) }
}

/// Which locales to ask Apple's models about for a transcription language.
enum AppleSpeechCandidates {
    /// Locales to try, most wanted first. Apple's models are regional, so a
    /// language code is tried in the iPhone's own regions (an Indian English
    /// iPhone gets en-IN for "en") before it is left to Apple to match alone.
    static func locales(
        for language: String,
        preferred: [String] = Locale.preferredLanguages,
        current: Locale = .current
    ) -> [String] {
        var out: [String] = []
        func add(_ identifier: String) {
            if !out.contains(identifier) { out.append(identifier) }
        }
        if language == "auto" || language.isEmpty {
            preferred.forEach(add)
            add(current.identifier(.bcp47))
            return out
        }
        let code = Locale(identifier: language).language.languageCode?.identifier ?? language
        for identifier in preferred
        where Locale(identifier: identifier).language.languageCode?.identifier == code {
            add(identifier)
        }
        if let region = current.region?.identifier { add("\(code)-\(region)") }
        add(language)
        return out
    }
}

@available(iOS 26, *)
private enum AppleSpeechTranscriber {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    var module: any SpeechModule {
        switch self {
        case let .speech(transcriber): transcriber
        case let .dictation(transcriber): transcriber
        }
    }

    func finalText() async throws -> String {
        var segments: [String] = []
        switch self {
        case let .speech(transcriber):
            for try await result in transcriber.results where result.isFinal {
                segments.append(String(result.text.characters))
            }
        case let .dictation(transcriber):
            for try await result in transcriber.results where result.isFinal {
                segments.append(String(result.text.characters))
            }
        }
        return AppleSpeechSegments.joined(segments)
    }
}

enum AppleSpeechError: LocalizedError {
    /// Apple has no model for this language on this iPhone.
    case unsupported
    /// The recording could not be read or converted.
    case audio
    /// The model is not downloaded yet; vocaphone downloads it.
    case notInstalled

    var errorDescription: String? {
        switch self {
        case .unsupported:
            "Apple's speech recognition has no model for this language on this iPhone. "
                + "Choose another language or another speech-to-text source."
        case .audio:
            "The recording couldn't be read for Apple's speech recognition."
        case .notInstalled:
            "Apple's speech model isn't on this iPhone yet. Open vocaphone to download it, then retry."
        }
    }
}

/// How one dictation's final results become one transcript.
enum AppleSpeechSegments {
    /// The results back to back, as Apple writes them (each carries its own
    /// leading space), trimmed. Between two pieces of Chinese or Japanese
    /// where the first has no closing mark, a comma: Apple cuts those at a
    /// pause and leaves the cut unpunctuated, which reads as one run-on clause.
    static func joined(_ segments: [String]) -> String {
        var transcript = ""
        for segment in segments {
            if let last = transcript.last(where: { !$0.isWhitespace }),
               let first = segment.first(where: { !$0.isWhitespace }),
               isHanOrKana(last), isHanOrKana(first) {
                transcript = String(transcript.reversed().drop(while: \.isWhitespace).reversed())
                transcript += (transcript + segment).contains(where: isKana) ? "、" : "，"
                transcript += String(segment.drop(while: \.isWhitespace))
            } else {
                transcript += segment
            }
        }
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isHanOrKana(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x3041...0x30FF).contains(scalar) && scalar != 0x30FB
            || (0x3400...0x4DBF).contains(scalar)
            || (0x4E00...0x9FFF).contains(scalar)
            || (0xF900...0xFAFF).contains(scalar)
            || (0x20000...0x3134F).contains(scalar)
    }

    private static func isKana(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x3041...0x30FA).contains(scalar)
    }
}
