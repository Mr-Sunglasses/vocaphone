import AVFoundation
import Foundation

/// Why a shared file could not become audio the engines read.
enum SharedAudioError: LocalizedError, Equatable {
    case unreadable
    case noAudio
    case tooLong(limitMinutes: Int)
    case gatewayLimit(recordingSeconds: TimeInterval, gatewaySeconds: TimeInterval)
    case noSpeech
    case noRoute
    case modelNotDownloaded
    case dictationInProgress

    var errorDescription: String? {
        switch self {
        case .unreadable:
            "vocaphone could not read this file. Voice messages, M4A, MP3 and WAV work."
        case .noAudio:
            "This file has no audio vocaphone can read."
        case let .tooLong(limit):
            "This recording is longer than \(limit) minutes. vocaphone transcribes shared audio up to \(limit) minutes long."
        case let .gatewayLimit(recording, gateway):
            "This recording is \(RecordingLengthLimit.phrase(for: recording.rounded(.up))) long, and your gateway "
                + "accepts up to \(RecordingLengthLimit.phrase(for: gateway)). "
                + "Turn on an on-device model to transcribe it on this iPhone."
        case .noSpeech:
            "No speech was found in this recording."
        case .noRoute:
            "Choose a speech model in vocaphone first: an on-device model, or your gateway."
        case .modelNotDownloaded:
            "Download an on-device model in vocaphone first, then share the file again."
        case .dictationInProgress:
            "A dictation is still being transcribed. Try again when it is done."
        }
    }
}

/// A voice message or audio file shared to vocaphone ("Open in", or the share
/// sheet's copy to the app), turned into the capture format — 16 kHz mono
/// 16-bit WAV — so both routes read it exactly as they read a dictation.
///
/// Retention: vocaphone keeps no copy. The decoded WAV lives in a scratch
/// directory only while it is transcribed and is removed when that ends,
/// however it ends; the copy iOS hands the app in `Documents/Inbox` is removed
/// with it. Nothing here touches the network.
enum SharedAudioFile {
    static let maximumMinutes = 30
    static var maximumSeconds: TimeInterval { TimeInterval(maximumMinutes * 60) }

    /// Decodes [source] (anything AVFoundation reads: Opus in Ogg or CAF, AAC,
    /// MP3, WAV, FLAC) to the capture WAV at [destination], resampled and
    /// mixed down by `AVAudioConverter`. Returns the decoded length in seconds.
    static func decode(
        _ source: URL,
        to destination: URL,
        maximumSeconds: TimeInterval = maximumSeconds,
        progress: @Sendable (Double) -> Void = { _ in }
    ) throws -> TimeInterval {
        let input: AVAudioFile
        do {
            input = try AVAudioFile(forReading: source)
        } catch {
            throw SharedAudioError.unreadable
        }
        let inputFormat = input.processingFormat
        guard input.length > 0, inputFormat.sampleRate > 0 else { throw SharedAudioError.noAudio }
        if Double(input.length) / inputFormat.sampleRate > maximumSeconds {
            throw SharedAudioError.tooLong(limitMinutes: Int(maximumSeconds / 60))
        }
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: CaptureFormat.sampleRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else { throw SharedAudioError.unreadable }
        // Average the channels: the default keeps only the first, which on a
        // stereo interview recording can be the quiet one.
        converter.downmix = true
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue

        let output = try AVAudioFile(
            forWriting: destination,
            settings: captureFileSettings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        let inputChunk: AVAudioFrameCount = 16_384
        let outputChunk = AVAudioFrameCount(
            (Double(inputChunk) * CaptureFormat.sampleRate / inputFormat.sampleRate).rounded(.up)
        ) + 1_024
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: inputChunk),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputChunk)
        else { throw SharedAudioError.unreadable }

        var written: AVAudioFramePosition = 0
        var reachedEnd = false
        var readFailure: Error?
        let total = Double(input.length)
        while true {
            try Task.checkCancellation()
            outputBuffer.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, inputStatus in
                // Reading at the end can throw rather than return nothing.
                if reachedEnd || input.framePosition >= input.length {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try input.read(into: inputBuffer, frameCount: inputChunk)
                } catch {
                    readFailure = error
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                if inputBuffer.frameLength == 0 {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return inputBuffer
            }
            if status == .error || readFailure != nil {
                throw SharedAudioError.unreadable
            }
            if outputBuffer.frameLength > 0 {
                try output.write(from: outputBuffer)
                written += AVAudioFramePosition(outputBuffer.frameLength)
                if Double(written) / CaptureFormat.sampleRate > maximumSeconds {
                    throw SharedAudioError.tooLong(limitMinutes: Int(maximumSeconds / 60))
                }
                progress(min(1, Double(input.framePosition) / total))
            }
            if status == .endOfStream { break }
        }
        guard written > 0 else { throw SharedAudioError.noAudio }
        progress(1)
        return Double(written) / CaptureFormat.sampleRate
    }

    /// The same WAV a dictation is written to (see `AudioCapturePipeline`).
    static var captureFileSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: CaptureFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
    }

    /// Where shared files are decoded: under the temporary directory, which is
    /// never backed up.
    static var scratchDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("shared-audio", isDirectory: true)
    }

    /// Where the selected on-device model stands. A model already on disk is
    /// re-hashed in the background after launch; until that finishes it is
    /// `verifying`, not missing.
    enum ModelState: Equatable, Sendable {
        case ready, verifying, missing
    }

    static func modelState(isDownloaded: Bool, isVerifying: Bool) -> ModelState {
        if isDownloaded { return .ready }
        return isVerifying ? .verifying : .missing
    }

    /// Waits out a launch-time integrity check before the on-device engine is
    /// asked for the model, so a file opened from a cold launch is not refused
    /// for a model that is about to pass. Throws `modelNotDownloaded` when the
    /// model is missing or failed its check, or is still being checked after
    /// [timeout].
    static func waitForModel(
        timeout: Duration = .seconds(120),
        interval: Duration = .milliseconds(200),
        isolation: isolated (any Actor)? = #isolation,
        state: () -> ModelState
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            switch state() {
            case .ready: return
            case .missing: throw SharedAudioError.modelNotDownloaded
            case .verifying:
                guard clock.now < deadline else { throw SharedAudioError.modelNotDownloaded }
                try await Task.sleep(for: interval)
            }
        }
    }

    /// Decodes into a fresh WAV in [directory], hands it to [use], and removes
    /// everything in [directory] afterwards, whether [use] returned, threw or
    /// was cancelled. Leftovers from a killed process are swept first.
    static func withTemporaryWAV<T>(
        in directory: URL = scratchDirectory,
        isolation: isolated (any Actor)? = #isolation,
        decode: (URL) async throws -> TimeInterval,
        use: (URL, TimeInterval) async throws -> T
    ) async throws -> T {
        let fileManager = FileManager.default
        sweep(directory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let wav = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        defer { sweep(directory) }
        let seconds = try await decode(wav)
        return try await use(wav, seconds)
    }

    /// Removes everything under [directory], keeping the directory.
    static func sweep(_ directory: URL) {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return }
        for entry in entries { try? fileManager.removeItem(at: entry) }
    }

    /// The copy iOS made for vocaphone (`Documents/Inbox`, or a temporary
    /// file), never a file the user opened in place from Files.
    static func isAppOwnedCopy(_ url: URL, documents: URL?, temporary: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        var owned = [temporary.standardizedFileURL.resolvingSymlinksInPath().path]
        if let documents {
            owned.append(documents.appendingPathComponent("Inbox").standardizedFileURL.resolvingSymlinksInPath().path)
        }
        return owned.contains { path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }

    /// How old an incoming copy must be before a launch-time sweep treats it as
    /// abandoned. Longer than a launch takes to deliver its file, shorter than
    /// any reason to keep a private recording.
    static let abandonedIncomingAge: TimeInterval = 10 * 60

    /// The folders iOS copies an "Open in" file into for this app:
    /// `Documents/Inbox`, and `tmp/<bundle id>-Inbox` on newer systems.
    static func incomingDirectories(documents: URL?, temporary: URL) -> [URL] {
        var directories: [URL] = []
        if let documents { directories.append(documents.appendingPathComponent("Inbox", isDirectory: true)) }
        let temporaryEntries = (try? FileManager.default.contentsOfDirectory(
            at: temporary, includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        directories += temporaryEntries.filter {
            $0.lastPathComponent.hasSuffix("-Inbox")
                && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        return directories
    }

    /// Incoming copies a transcription never got to delete: iOS ended the app
    /// mid-transcription, or it never opened the file. Everything in the
    /// inboxes except [keeping] (every request still queued or running), and only what is older than [minimumAge]
    /// (zero for all), so a file iOS has just delivered at launch, whose
    /// `onOpenURL` has not arrived yet, is left for it.
    static func abandonedIncomingCopies(
        documents: URL?,
        temporary: URL,
        keeping: [URL],
        minimumAge: TimeInterval,
        now: Date = Date()
    ) -> [URL] {
        let kept = Set(keeping.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
        return incomingDirectories(documents: documents, temporary: temporary).flatMap { directory in
            (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
            )) ?? []
        }.filter { file in
            guard !kept.contains(file.standardizedFileURL.resolvingSymlinksInPath().path) else { return false }
            guard minimumAge > 0 else { return true }
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return now.timeIntervalSince(modified) >= minimumAge
        }
    }

    /// Deletes ``abandonedIncomingCopies``. Files opened in place from Files
    /// are never in these folders, so they are never touched.
    static func sweepIncomingCopies(keeping: [URL], minimumAge: TimeInterval) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        for file in abandonedIncomingCopies(
            documents: documents,
            temporary: FileManager.default.temporaryDirectory,
            keeping: keeping,
            minimumAge: minimumAge
        ) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Runs [body] against gateway session [id] and, if it throws or is
    /// cancelled, deletes that session so the gateway drops the audio it may
    /// already hold. The delete is not awaited: cancelled, this task's own
    /// requests would fail at once, and the next file should not wait on a
    /// gateway that has gone away.
    static func withGatewaySession<T>(
        _ id: UUID,
        isolation: isolated (any Actor)? = #isolation,
        delete: @escaping @Sendable (UUID) async -> Void,
        _ body: () async throws -> T
    ) async throws -> T {
        do {
            return try await body()
        } catch {
            Task.detached(priority: .utility) { await delete(id) }
            throw error
        }
    }

    /// Removes the incoming file if it is a copy iOS made for this app.
    static func removeIncomingCopy(_ url: URL) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard isAppOwnedCopy(url, documents: documents, temporary: FileManager.default.temporaryDirectory)
        else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Shared files run one at a time, the newest first. Opening a file while
/// another is queued or running cancels that one; the newest waits for the
/// one before it to stop (a decode stops at its next window).
///
/// Only a request that is actually about to run sweeps the inboxes, and it
/// keeps every request still queued or running. A cancelled request that was
/// waiting deletes its own copy and nothing else, so it cannot reach a newer
/// file iOS has just delivered.
@MainActor
final class SharedAudioQueue {
    static let shared = SharedAudioQueue()

    private var running: Task<Void, Never>?
    /// Incoming copies of every request queued or running, oldest first.
    private(set) var inFlight: [URL] = []

    @discardableResult
    func enqueue(
        _ url: URL,
        sweep: @escaping @MainActor ([URL]) -> Void,
        discard: @escaping @MainActor (URL) -> Void,
        work: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let previous = running
        previous?.cancel()
        inFlight.append(url)
        let task = Task { @MainActor in
            await previous?.value
            defer { self.finish(url) }
            guard !Task.isCancelled else {
                discard(url)
                return
            }
            sweep(self.inFlight)
            await work()
        }
        running = task
        return task
    }

    private func finish(_ url: URL) {
        if let index = inFlight.firstIndex(of: url) { inFlight.remove(at: index) }
    }
}
