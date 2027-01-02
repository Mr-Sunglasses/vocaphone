import Foundation

/// One recognizer: sherpa-onnx's, or TinyASR's own engine for `.tinyAsr`. The C
/// bridge keeps the Swift side independent of sherpa-onnx's large generated API
/// surface and exposes only the offline ASR calls VocaPhone needs.
final class SherpaRecognizer: @unchecked Sendable {
    private enum Engine {
        case sherpa(UnsafeMutableRawPointer)
        case tinyAsr(TinyAsrEngine)
    }

    private let engine: Engine
    /// sherpa-onnx recognizers are mutable native objects. Incremental decoding
    /// runs off the main actor while a retry or settings preparation can also
    /// reach this instance, so one recognizer must never decode two streams at
    /// once.
    private let decodeLock = NSLock()
    /// Whether this recognizer was built to translate, which changes how a
    /// recording too long for one decode is put back together. See `transcribe`.
    private let translating: Bool
    /// The feature noise this family needs, applied to the waveform because the
    /// pinned runtime has no `dither` field to ask for it. See
    /// `SherpaFeatureDither` and `SherpaFamily.featureDither`.
    private let featureDither: Float
    /// Whether an all-capitals answer is the model's training casing rather than
    /// the speaker's. See `SherpaFamily.transcribesInCapitals`.
    private let lowercasesCapitals: Bool
    /// Built for transducer hotwords; see `SherpaSearch`.
    private let takesHotwords: Bool
    /// The language of a model that has only one, which no family reports: the
    /// writing styles would otherwise guess it from the text. Empty for others.
    private let soleLanguage: String

    private init(
        engine: Engine,
        translating: Bool = false,
        featureDither: Float = 0,
        lowercasesCapitals: Bool = false,
        takesHotwords: Bool = false,
        soleLanguage: String = ""
    ) {
        self.engine = engine
        self.translating = translating
        self.featureDither = featureDither
        self.lowercasesCapitals = lowercasesCapitals
        self.takesHotwords = takesHotwords
        self.soleLanguage = soleLanguage
    }

    deinit {
        if case let .sherpa(native) = engine { VocaPhoneSherpaDestroy(native) }
    }

    static func create(
        model: LocalModelDescriptor,
        directory: URL,
        language: String,
        threads: Int,
        quality: TranscriptionQuality,
        translateTo: String = "",
        hotwordVocabulary: URL? = nil
    ) throws -> SherpaRecognizer {
        guard let family = model.sherpaFamily else {
            throw LocalModelManagerError.unsupportedModel(model.id)
        }
        if family == .tinyAsr {
            return SherpaRecognizer(
                engine: .tinyAsr(try TinyAsrEngine.create(model: model, directory: directory, threads: threads))
            )
        }

        func path(_ name: String) throws -> String {
            let url = directory.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw LocalModelManagerError.integrityFileMissing(name)
            }
            return url.path
        }

        /// The quantized file where the model ships one, the plain file where
        /// it does not. Upstream quantizes per graph rather than per model:
        /// GigaAM's transducer ships an int8 encoder beside a full-precision
        /// decoder and joiner, because those two are small enough that
        /// quantizing them costs accuracy for nothing.
        func quantizedOrPlain(_ stem: String) throws -> String {
            let int8 = directory.appendingPathComponent("\(stem).int8.onnx")
            return FileManager.default.fileExists(atPath: int8.path)
                ? int8.path
                : try path("\(stem).onnx")
        }

        /// An icefall graph, whose file name carries its training checkpoint
        /// (`encoder-epoch-99-avg-1.int8.onnx`). Only the pinned files are ever
        /// downloaded, so the one file with this stem is the one to load.
        /// The Hugging Face tokenizer an LLM decoder reads, as a directory.
        func tokenizerDirectory() throws -> String {
            _ = try path("tokenizer/vocab.json")
            return directory.appendingPathComponent("tokenizer", isDirectory: true).path
        }

        func icefallGraph(_ stem: String) throws -> String {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            let candidates = names.filter { $0.hasPrefix(stem) && $0.hasSuffix(".onnx") }.sorted()
            guard let name = candidates.first(where: { $0.contains(".int8.") }) ?? candidates.first
            else { throw LocalModelManagerError.integrityFileMissing("\(stem).onnx") }
            return try path(name)
        }

        // Qwen3-ASR reads a tokenizer directory in place of a token table.
        let tokens = try family == .qwen3Asr ? "" : path("tokens.txt")
        let models: [String]
        switch family {
        case .nemoTransducer:
            models = try [
                quantizedOrPlain("encoder"), quantizedOrPlain("decoder"),
                quantizedOrPlain("joiner"), ""
            ]
        case .zipformerTransducer:
            models = try [
                icefallGraph("encoder"), icefallGraph("decoder"), icefallGraph("joiner"), ""
            ]
        case .moonshine:
            models = try [
                path("preprocess.onnx"), path("encode.int8.onnx"),
                path("uncached_decode.int8.onnx"), path("cached_decode.int8.onnx")
            ]
        case .moonshineV2:
            models = try [path("encoder_model.ort"), path("decoder_model_merged.ort"), "", ""]
        case .canary:
            models = try [path("encoder.int8.onnx"), path("decoder.int8.onnx"), "", ""]
        case .senseVoice, .dolphinCtc, .paraformer, .omnilingualCtc:
            models = try [path("model.int8.onnx"), "", "", ""]
        case .qwen3Asr:
            models = try [
                path("conv_frontend.onnx"), path("encoder.int8.onnx"),
                path("decoder.int8.onnx"), tokenizerDirectory()
            ]
        case .nemoCtc:
            let name = FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("model.onnx").path
            ) ? "model.onnx" : "model.int8.onnx"
            models = try [path(name), "", "", ""]
        case .tinyAsr:
            throw LocalModelManagerError.unsupportedModel(model.id)
        }

        let languageHint: String
        switch family {
        case .canary:
            // Canary's config has no detection mode, so "auto" has to become a
            // real code — English is the safest guess and the one upstream's
            // own examples use.
            languageHint = language == "auto" ? "en" : language
        case .senseVoice:
            languageHint = language == "auto" ? "" : language
        default:
            languageHint = ""
        }
        // Only Canary has a target at all; the bridge falls back to the source
        // when this is empty, which is what transcription is.
        let targetHint = family == .canary ? translateTo : ""

        // Never `quality.sherpaDecodingMethod` on its own: a family that does
        // not support beam search answers it by killing the process.
        let search = SherpaSearch(
            family: family, quality: quality, vocabulary: hotwordVocabulary?.path
        )
        let decodingMethod = search.decodingMethod
        let bpeVocabulary = search.bpeVocabulary
        let native: UnsafeMutableRawPointer? = models[0].withCString { model1 in
            models[1].withCString { model2 in
                models[2].withCString { model3 in
                    models[3].withCString { model4 in
                        tokens.withCString { tokensPointer in
                            languageHint.withCString { languagePointer in
                                targetHint.withCString { targetPointer in
                                    decodingMethod.withCString { decodingMethodPointer in
                                        bpeVocabulary.withCString { bpePointer in
                                            VocaPhoneSherpaCreate(
                                                Int32(family.bridgeValue),
                                                model1, model2, model3, model4,
                                                tokensPointer, languagePointer, targetPointer,
                                                Int32(threads), decodingMethodPointer,
                                                search.maxActivePaths,
                                                bpePointer, search.hotwordScore
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        guard let native else {
            throw LocalModelManagerError.engineLoadFailed(model.id)
        }
        // Only the families that can honour a target are translating, whatever
        // the caller asked for.
        return SherpaRecognizer(
            engine: .sherpa(native),
            translating: family.acceptsLanguage && !translateTo.isEmpty,
            featureDither: family.featureDither,
            lowercasesCapitals: family.transcribesInCapitals,
            takesHotwords: search.takesHotwords,
            soleLanguage: model.soleLanguage
        )
    }

    /// Decodes the whole recording, in windows if it is longer than one decode
    /// should be.
    ///
    /// Those windows are where translation and transcription part company. A
    /// transcriber returns the same words for the same audio, so a window that
    /// retains a little of the one before it can have the repeat matched and
    /// removed. A translator does not: the retained audio is translated again
    /// inside a different sentence, comes back in different words, and nothing
    /// can pair the two. Worse, a merger still looking for a repeat can only
    /// match a phrase the speaker genuinely said twice — and delete it.
    ///
    /// A boundary the silence search found is already cut clean here, so only
    /// a guessed one carries audio across, and while translating that seam is
    /// left as it decoded rather than merged by matching words.
    ///
    /// `hotwords` is what `RecognitionHints.sherpaHotwords` made of the user's
    /// vocabulary for this family, or nil. Every window decodes with it.
    /// `languages` is what `candidateLanguages` made of the user's languages for
    /// this model; each window listens for which of them it is in.
    func transcribe(
        _ samples: [Float], hotwords: String? = nil, languages: [String] = []
    ) -> SherpaDecodeOutcome {
        var transcript = SherpaTranscript.empty
        var previousEnd = 0
        var loudestSoFar = 0.0
        // Whether the cut that ended the previous window was made in speech.
        var previousCutInSpeech = false
        for chunk in SherpaLongAudio.chunks(samples) {
            // A caller that went away (a closed shared-file screen) gets what
            // was decoded so far and discards it; see `decodeDetached`.
            if Task.isCancelled { break }
            let bounded = Array(samples[chunk.start..<chunk.endExclusive])
            // Whether a short empty answer is ordinary is a question about the
            // audio this window did not inherit from the one before it. A final
            // window that is only the retained overlap has nothing new in it,
            // and an empty answer there is correct. A final window carrying a
            // whole further sentence is the reported failure, and it is that
            // whether or not an earlier window already produced text — judging
            // it by the transcript so far is what let a closing sentence
            // disappear behind a successful opening one.
            let newRegion = SherpaLongAudio.newRegion(
                of: samples, chunk: chunk, previousEnd: previousEnd
            )
            let newRegionLevel = SherpaLongAudio.loudestFrame(newRegion)
            let carriesNewSpeech = SherpaLongAudio.carriesRecoverableSpeech(
                newRegion: newRegion,
                inheritsAudio: chunk.overlapsPrevious,
                loudestFrame: newRegionLevel,
                loudestFrameSoFar: loudestSoFar
            )
            let outcome = SherpaEmptyChunkRecovery.decode(
                samples: bounded,
                decodeOnce: { self.decode($0, hotwords: hotwords, languages: languages) },
                deduplicateOverlap: !translating,
                recoverAudibleShortInput: carriesNewSpeech
            )
            guard case let .decoded(decoded) = outcome else { return outcome }
            loudestSoFar = max(loudestSoFar, newRegionLevel)
            previousEnd = chunk.endExclusive
            transcript = transcript.appending(
                decoded,
                deduplicateOverlap: chunk.overlapsPrevious && !translating,
                cutInSpeech: previousCutInSpeech
            )
            previousCutInSpeech = chunk.cutInSpeech
        }
        return .decoded(transcript.trimmed)
    }

    func transcribeChunk(
        _ samples: [Float], hotwords: String? = nil, languages: [String] = []
    ) -> SherpaDecodeOutcome {
        SherpaEmptyChunkRecovery.decode(
            samples: samples,
            decodeOnce: { self.decode($0, hotwords: hotwords, languages: languages) },
            deduplicateOverlap: !translating
        )
    }

    /// One decode, and for a transducer given hotwords, one more without them
    /// when the first stopped before the speech did or looped on a hotword
    /// (`SherpaHotwordCheck`): the user's spelling is never worth a lost or a
    /// garbled sentence.
    private func decode(_ samples: [Float], hotwords: String?, languages: [String]) -> SherpaDecodeOutcome {
        let native: UnsafeMutableRawPointer
        switch engine {
        case let .tinyAsr(engine):
            decodeLock.lock()
            defer { decodeLock.unlock() }
            return engine.decode(samples, languages: languages)
        case let .sherpa(recognizer):
            native = recognizer
        }
        guard takesHotwords, let hotwords, !hotwords.isEmpty else {
            return decodeOnce(native, samples, hotwords: hotwords).outcome
        }
        let (outcome, lastTokenSeconds) = decodeOnce(native, samples, hotwords: hotwords)
        guard case let .decoded(transcript) = outcome else { return outcome }
        let stoppedEarly = SherpaHotwordCheck.stoppedEarly(samples, lastTokenSeconds: lastTokenSeconds)
        let repeats = SherpaHotwordCheck.repeatsAHotword(transcript.text, hotwords: hotwords)
        guard stoppedEarly || repeats else { return outcome }
        return decodeOnce(native, samples, hotwords: nil).outcome
    }

    private func decodeOnce(
        _ native: UnsafeMutableRawPointer, _ samples: [Float], hotwords: String?
    ) -> (outcome: SherpaDecodeOutcome, lastTokenSeconds: Double?) {
        guard !samples.isEmpty else { return (.failed(.invalidArgument), nil) }
        let samples = SherpaFeatureDither.applied(to: samples, dither: featureDither)
        decodeLock.lock()
        defer { decodeLock.unlock() }
        var output = [CChar](repeating: 0, count: 131_072)
        // Only ever holds a short tag such as "<|en|>".
        var languageOutput = [CChar](repeating: 0, count: 32)
        var lastToken: Float = -1
        // A line of about a dozen bytes per token.
        var confidenceOutput = [CChar](repeating: 0, count: 131_072)
        let result = samples.withUnsafeBufferPointer { sampleBuffer in
            output.withUnsafeMutableBufferPointer { outputBuffer in
                languageOutput.withUnsafeMutableBufferPointer { languageBuffer in
                    confidenceOutput.withUnsafeMutableBufferPointer { confidenceBuffer in
                        VocaPhoneSherpaDecode(
                            native,
                            sampleBuffer.baseAddress,
                            Int32(samples.count),
                            hotwords,
                            outputBuffer.baseAddress,
                            Int32(outputBuffer.count),
                            languageBuffer.baseAddress,
                            Int32(languageBuffer.count),
                            &lastToken,
                            confidenceBuffer.baseAddress,
                            Int32(confidenceBuffer.count)
                        )
                    }
                }
            }
        }
        // A negative status is the engine failing to answer, and it must never
        // reach the caller looking like a model that answered nothing.
        guard result >= 0 else { return (.failed(.forStatus(result)), nil) }
        let reported = SherpaTranscript.languageCode(Self.string(from: languageOutput))
        let transcript = SherpaTranscript(
            text: lowercasesCapitals
                ? SherpaFamily.lowercasingCapitals(Self.string(from: output))
                : Self.string(from: output),
            language: reported.isEmpty ? soleLanguage : reported,
            // A word is its least sure token, as VocaMac reads Parakeet.
            confidence: RecognitionConfidence(
                tokenLines: Self.string(from: confidenceOutput), score: .minimum
            )
        )
        return (.decoded(transcript), lastToken >= 0 ? Double(lastToken) : nil)
    }

    private static func string(from buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

private extension SherpaFamily {
    var bridgeValue: Int {
        switch self {
        case .nemoTransducer: 0
        case .senseVoice: 1
        case .moonshine: 2
        case .dolphinCtc: 3
        case .canary: 4
        case .nemoCtc: 5
        case .paraformer: 6
        case .moonshineV2: 7
        case .omnilingualCtc: 8
        case .zipformerTransducer: 9
        case .qwen3Asr: 10
        // Its own engine; the bridge never sees it.
        case .tinyAsr: -1
        }
    }
}

extension SherpaIncrementalSession {
    /// The session lives in the shared target and takes a decode closure so it
    /// can be tested without the native engine; this is the one call site that
    /// has a real recognizer to give it.
    convenience init(
        chunks: AsyncStream<Data>,
        recognizer: SherpaRecognizer,
        hotwords: String? = nil,
        languages: [String] = [],
        detector: (@Sendable () -> SpeechActivityDetecting?)? = nil,
        onText: (@Sendable (String) -> Void)? = nil
    ) {
        self.init(chunks: chunks, detector: detector, onText: onText) {
            recognizer.transcribeChunk($0, hotwords: hotwords, languages: languages)
        }
    }
}
