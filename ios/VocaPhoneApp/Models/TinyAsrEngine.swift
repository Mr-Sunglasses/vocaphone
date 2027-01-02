import Foundation

/// Telegram's TinyASR, through `native/tinyasr`.
///
/// One model holds one to a few languages and recognizes in exactly one at a
/// time. Which one is decided natively, for each part of the audio between two
/// pauses, among the languages it is given; see `native/tinyasr/src/plan.rs`,
/// which Android shares.
///
/// Not safe to decode with from two threads at once: `SherpaRecognizer` holds
/// its lock around every call.
final class TinyAsrEngine: @unchecked Sendable {
    private static let vad = "silero_vad.onnx"
    private static let detector = "tinylid.bin"

    private let native: OpaquePointer

    private init(native: OpaquePointer) { self.native = native }

    deinit { vocaphone_tinyasr_destroy(native) }

    static func create(model: LocalModelDescriptor, directory: URL, threads: Int) throws -> TinyAsrEngine {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        guard let weights = names.first(where: { $0.hasSuffix(".tzf") }) else {
            throw LocalModelManagerError.integrityFileMissing("\(model.id).tzf")
        }
        guard names.contains(vad) else { throw LocalModelManagerError.integrityFileMissing(vad) }
        // A model with one language has nothing to detect, and ships without it.
        let needsDetector = model.languageCodes.count > 1
        guard !needsDetector || names.contains(detector) else {
            throw LocalModelManagerError.integrityFileMissing(detector)
        }
        func path(_ name: String) -> String { directory.appendingPathComponent(name).path }
        guard let native = vocaphone_tinyasr_create(
            path(weights), path(vad), needsDetector ? path(detector) : "", Int32(threads), nil, 0
        ) else {
            throw LocalModelManagerError.engineLoadFailed(model.id)
        }
        return TinyAsrEngine(native: native)
    }

    /// `languages` are the codes this speaker may be using, their own first:
    /// one is used without detection, and none allows every language the model
    /// has.
    func decode(_ samples: [Float], languages: [String]) -> SherpaDecodeOutcome {
        guard !samples.isEmpty else { return .failed(.invalidArgument) }
        let transcript = samples.withUnsafeBufferPointer {
            vocaphone_tinyasr_decode(
                native, $0.baseAddress, $0.count, languages.joined(separator: ","), nil, 0
            )
        }
        guard let transcript else { return .failed(.resultMissing) }
        defer { vocaphone_tinyasr_transcript_free(transcript) }
        let language = String(cString: vocaphone_tinyasr_language(transcript))
        return .decoded(SherpaTranscript(
            text: String(cString: vocaphone_tinyasr_text(transcript)),
            language: SherpaTranscript.languageCode(
                language.split(separator: "-").first.map(String.init) ?? ""
            )
        ))
    }
}
