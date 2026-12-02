import AVFAudio
import Foundation
import Testing

/// Audio shared to vocaphone arrives at 48 kHz (voice notes), 44.1 kHz (MP3,
/// M4A), in stereo and compressed; the engines take the capture WAV, 16 kHz
/// mono 16-bit. And vocaphone keeps no copy of it.
struct SharedAudioFileTests {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("shared-audio-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A tone in every channel, written with [settings].
    private func writeTone(
        to url: URL,
        hz: Double,
        sampleRate: Double,
        channels: AVAudioChannelCount,
        seconds: Double,
        settings: [String: Any]
    ) throws {
        let format = try #require(AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false
        ))
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(sampleRate * seconds)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            let data = try #require(buffer.floatChannelData?[channel])
            for index in 0..<Int(frames) {
                data[index] = Float(0.5 * sin(2 * .pi * hz * Double(index) / sampleRate))
            }
        }
        try file.write(from: buffer)
    }

    private func pcmSettings(sampleRate: Double, channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
    }

    private func samples(of url: URL) throws -> (format: AVAudioFormat, fileFormat: AVAudioFormat, samples: [Float]) {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
        ))
        try file.read(into: buffer)
        let data = try #require(buffer.floatChannelData?[0])
        return (file.processingFormat, file.fileFormat, Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))))
    }

    /// Upward zero crossings per second, away from the edges.
    private func frequency(_ samples: [Float], sampleRate: Double) -> Double {
        let middle = samples[samples.count / 4 ..< samples.count * 3 / 4]
        var crossings = 0
        var previous = middle.first ?? 0
        for sample in middle.dropFirst() {
            if previous < 0, sample >= 0 { crossings += 1 }
            previous = sample
        }
        return Double(crossings) / (Double(middle.count) / sampleRate)
    }

    private func rms(_ samples: [Float]) -> Double {
        let middle = samples[samples.count / 4 ..< samples.count * 3 / 4]
        return sqrt(middle.reduce(0) { $0 + Double($1) * Double($1) } / Double(middle.count))
    }

    @Test func stereoAt44kBecomesTheCaptureFormat() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("song.wav")
        try writeTone(to: source, hz: 440, sampleRate: 44_100, channels: 2, seconds: 2,
                      settings: pcmSettings(sampleRate: 44_100, channels: 2))
        let output = directory.appendingPathComponent("decoded.wav")

        let seconds = try SharedAudioFile.decode(source, to: output)

        #expect(abs(seconds - 2) < 0.02)
        let decoded = try samples(of: output)
        #expect(decoded.fileFormat.sampleRate == 16_000)
        #expect(decoded.fileFormat.channelCount == 1)
        #expect(decoded.fileFormat.streamDescription.pointee.mBitsPerChannel == 16)
        #expect(abs(decoded.samples.count - 32_000) < 160)
        #expect(abs(frequency(decoded.samples, sampleRate: 16_000) - 440) < 5)
        // Both channels carry the tone, so the mix keeps its level.
        #expect(abs(rms(decoded.samples) - 0.5 / sqrt(2)) < 0.02)
    }

    @Test func compressedVoiceNoteAt48kIsDecoded() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("voice.m4a")
        try writeTone(to: source, hz: 300, sampleRate: 48_000, channels: 1, seconds: 3, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        let output = directory.appendingPathComponent("decoded.wav")

        let seconds = try SharedAudioFile.decode(source, to: output)

        #expect(abs(seconds - 3) < 0.1)
        let decoded = try samples(of: output)
        #expect(decoded.fileFormat.sampleRate == 16_000)
        #expect(abs(frequency(decoded.samples, sampleRate: 16_000) - 300) < 5)
    }

    @Test func upsamplesNarrowbandRecordings() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("call.wav")
        try writeTone(to: source, hz: 250, sampleRate: 8_000, channels: 1, seconds: 1,
                      settings: pcmSettings(sampleRate: 8_000, channels: 1))
        let output = directory.appendingPathComponent("decoded.wav")

        _ = try SharedAudioFile.decode(source, to: output)

        let decoded = try samples(of: output)
        #expect(abs(decoded.samples.count - 16_000) < 160)
        #expect(abs(frequency(decoded.samples, sampleRate: 16_000) - 250) < 5)
    }

    @Test func refusesRecordingsOverTheLimit() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("long.wav")
        try writeTone(to: source, hz: 440, sampleRate: 16_000, channels: 1, seconds: 2,
                      settings: pcmSettings(sampleRate: 16_000, channels: 1))
        #expect(throws: SharedAudioError.tooLong(limitMinutes: 0)) {
            try SharedAudioFile.decode(source, to: directory.appendingPathComponent("out.wav"), maximumSeconds: 1)
        }
    }

    @Test func refusesAFileThatIsNotAudio() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("note.ogg")
        try Data("not audio at all".utf8).write(to: source)
        #expect(throws: SharedAudioError.unreadable) {
            try SharedAudioFile.decode(source, to: directory.appendingPathComponent("out.wav"))
        }
    }

    // MARK: - No copy kept

    @Test func successRemovesTheDecodedAudio() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let scratch = root.appendingPathComponent("shared-audio")
        var used: URL?
        let text = try await SharedAudioFile.withTemporaryWAV(
            in: scratch,
            decode: { wav in try Data(count: 100).write(to: wav); return 1 },
            use: { wav, seconds in
                used = wav
                #expect(FileManager.default.fileExists(atPath: wav.path))
                #expect(seconds == 1)
                // An upload copy beside it.
                try Data(count: 10).write(to: scratch.appendingPathComponent("upload.m4a"))
                return "hello"
            }
        )
        #expect(text == "hello")
        #expect(!FileManager.default.fileExists(atPath: try #require(used).path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
    }

    @Test func failuresRemoveTheDecodedAudio() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let scratch = root.appendingPathComponent("shared-audio")
        struct Failure: Error {}

        await #expect(throws: Failure.self) {
            _ = try await SharedAudioFile.withTemporaryWAV(
                in: scratch,
                decode: { wav in try Data(count: 100).write(to: wav); throw Failure() },
                use: { _, _ in "never" }
            )
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)

        await #expect(throws: Failure.self) {
            _ = try await SharedAudioFile.withTemporaryWAV(
                in: scratch,
                decode: { wav in try Data(count: 100).write(to: wav); return 1 },
                use: { _, _ -> String in throw Failure() }
            )
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
    }

    @Test func cancellationRemovesTheDecodedAudio() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let scratch = root.appendingPathComponent("shared-audio")
        let task = Task {
            try await SharedAudioFile.withTemporaryWAV(
                in: scratch,
                decode: { wav in try Data(count: 100).write(to: wav); return 1 },
                use: { _, _ in
                    try await Task.sleep(for: .seconds(30))
                    return "never"
                }
            )
        }
        // Wait for the file to exist, then close the screen.
        for _ in 0..<200 {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? []
            if !entries.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        _ = await task.result
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
    }

    @Test func leftoversFromAKilledProcessAreSwept() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let scratch = root.appendingPathComponent("shared-audio")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try Data(count: 100).write(to: scratch.appendingPathComponent("orphan.wav"))
        let names = try await SharedAudioFile.withTemporaryWAV(
            in: scratch,
            decode: { wav in try Data(count: 1).write(to: wav); return 1 },
            use: { _, _ in try FileManager.default.contentsOfDirectory(atPath: scratch.path) }
        )
        #expect(names.count == 1)
        #expect(names.first != "orphan.wav")
    }

    @Test func onlyCopiesMadeForTheAppAreDeleted() {
        let documents = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/X/Documents")
        let temporary = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/X/tmp")
        #expect(SharedAudioFile.isAppOwnedCopy(
            documents.appendingPathComponent("Inbox/voice.opus"), documents: documents, temporary: temporary
        ))
        #expect(SharedAudioFile.isAppOwnedCopy(
            temporary.appendingPathComponent("com.vocahq.vocaphone-Inbox/a.m4a"), documents: documents, temporary: temporary
        ))
        // A file opened from Files stays the user's.
        #expect(!SharedAudioFile.isAppOwnedCopy(
            URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/voice.m4a"),
            documents: documents, temporary: temporary
        ))
        #expect(!SharedAudioFile.isAppOwnedCopy(
            documents.appendingPathComponent("Inboxes/x.m4a"), documents: documents, temporary: temporary
        ))
        #expect(!SharedAudioFile.isAppOwnedCopy(
            documents.appendingPathComponent("recording.wav"), documents: documents, temporary: temporary
        ))
    }

    @Test func aModelStillBeingCheckedIsNotMissing() {
        #expect(SharedAudioFile.modelState(isDownloaded: true, isVerifying: false) == .ready)
        #expect(SharedAudioFile.modelState(isDownloaded: false, isVerifying: true) == .verifying)
        #expect(SharedAudioFile.modelState(isDownloaded: false, isVerifying: false) == .missing)
    }

    @Test @MainActor func waitsForTheLaunchCheckToPass() async throws {
        var polls = 0
        try await SharedAudioFile.waitForModel(interval: .milliseconds(1)) {
            polls += 1
            return polls < 4 ? .verifying : .ready
        }
        #expect(polls == 4)
    }

    @Test @MainActor func aModelThatFailsItsCheckIsReportedMissing() async {
        var polls = 0
        await #expect(throws: SharedAudioError.modelNotDownloaded) {
            try await SharedAudioFile.waitForModel(interval: .milliseconds(1)) {
                polls += 1
                return polls < 3 ? .verifying : .missing
            }
        }
        #expect(polls == 3)
    }

    @Test @MainActor func aCheckThatNeverEndsTimesOut() async {
        await #expect(throws: SharedAudioError.modelNotDownloaded) {
            try await SharedAudioFile.waitForModel(
                timeout: .milliseconds(20), interval: .milliseconds(2)
            ) { .verifying }
        }
    }

    @Test func abandonedIncomingCopiesAreFoundInBothInboxes() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let temporary = root.appendingPathComponent("tmp", isDirectory: true)
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
        let tmpInbox = temporary.appendingPathComponent("com.vocahq.vocaphone-Inbox", isDirectory: true)
        for directory in [inbox, tmpInbox, temporary.appendingPathComponent("shared-audio")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let stale = inbox.appendingPathComponent("old.opus")
        let staleTmp = tmpInbox.appendingPathComponent("old.m4a")
        let current = inbox.appendingPathComponent("current.m4a")
        let unrelated = documents.appendingPathComponent("notes.txt")
        for file in [stale, staleTmp, current, unrelated] { try Data([1]).write(to: file) }

        let found = SharedAudioFile.abandonedIncomingCopies(
            documents: documents, temporary: temporary, keeping: [current], minimumAge: 0
        ).map(\.lastPathComponent).sorted()
        #expect(found == ["old.m4a", "old.opus"])
    }

    @Test func aCopyDeliveredWithThisLaunchIsLeftForItsOpenURL() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let fresh = inbox.appendingPathComponent("fresh.opus")
        let old = inbox.appendingPathComponent("old.opus")
        try Data([1]).write(to: fresh)
        try Data([1]).write(to: old)
        let now = Date()
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-2 * SharedAudioFile.abandonedIncomingAge)],
            ofItemAtPath: old.path
        )

        let found = SharedAudioFile.abandonedIncomingCopies(
            documents: documents,
            temporary: root.appendingPathComponent("tmp"),
            keeping: [],
            minimumAge: SharedAudioFile.abandonedIncomingAge,
            now: now
        ).map(\.lastPathComponent)
        #expect(found == ["old.opus"])
    }

    @Test func everyQueuedRequestsCopyIsKept() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let names = ["running.m4a", "queued.opus", "orphan.opus"]
        for name in names { try Data([1]).write(to: inbox.appendingPathComponent(name)) }
        let found = SharedAudioFile.abandonedIncomingCopies(
            documents: documents,
            temporary: root.appendingPathComponent("tmp"),
            keeping: [inbox.appendingPathComponent("running.m4a"), inbox.appendingPathComponent("queued.opus")],
            minimumAge: 0
        ).map(\.lastPathComponent)
        #expect(found == ["orphan.opus"])
    }

    /// A is running, B waits for it, C is opened (cancelling B). When A ends,
    /// B must not sweep, and must not delete C's newly delivered copy.
    @Test @MainActor func aCancelledQueuedRequestTouchesOnlyItsOwnCopy() async {
        let queue = SharedAudioQueue()
        let a = URL(fileURLWithPath: "/inbox/a.m4a")
        let b = URL(fileURLWithPath: "/inbox/b.m4a")
        let c = URL(fileURLWithPath: "/inbox/c.m4a")
        var sweeps: [[URL]] = []
        var discarded: [URL] = []
        var ran: [URL] = []
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (started, didStart) = AsyncStream.makeStream(of: Void.self)

        queue.enqueue(a, sweep: { sweeps.append($0) }, discard: { discarded.append($0) }, work: {
            ran.append(a)
            didStart.yield()
            // A finishes its window regardless of B and C arriving.
            for await _ in gate { break }
        })
        for await _ in started { break }
        queue.enqueue(b, sweep: { sweeps.append($0) }, discard: { discarded.append($0) }, work: { ran.append(b) })
        let last = queue.enqueue(c, sweep: { sweeps.append($0) }, discard: { discarded.append($0) }, work: { ran.append(c) })
        open.yield()
        open.finish()
        await last.value

        #expect(ran == [a, c])
        #expect(discarded == [b])
        // A's own sweep ran before B and C existed; C's keeps only C.
        #expect(sweeps == [[a], [c]])
        #expect(queue.inFlight.isEmpty)
    }

    @Test @MainActor func aFailedGatewayTranscriptionDeletesItsSession() async throws {
        let id = UUID()
        let deleted = AsyncStream.makeStream(of: UUID.self)
        await #expect(throws: SharedAudioError.noSpeech) {
            try await SharedAudioFile.withGatewaySession(id, delete: { deleted.continuation.yield($0) }) {
                throw SharedAudioError.noSpeech
            }
        }
        var iterator = deleted.stream.makeAsyncIterator()
        #expect(await iterator.next() == id)
    }

    @Test @MainActor func aCancelledGatewayTranscriptionDeletesItsSession() async throws {
        let id = UUID()
        let deleted = AsyncStream.makeStream(of: UUID.self)
        let task = Task { @MainActor in
            try await SharedAudioFile.withGatewaySession(id, delete: { deleted.continuation.yield($0) }) {
                try await Task.sleep(for: .seconds(60))
            }
        }
        task.cancel()
        _ = await task.result
        var iterator = deleted.stream.makeAsyncIterator()
        #expect(await iterator.next() == id)
    }

    @Test @MainActor func aSuccessfulGatewayTranscriptionKeepsItsSession() async throws {
        var deletes = 0
        let deleted = AsyncStream.makeStream(of: UUID.self)
        let result = try await SharedAudioFile.withGatewaySession(UUID(), delete: { deleted.continuation.yield($0) }) {
            "hello"
        }
        deleted.continuation.finish()
        for await _ in deleted.stream { deletes += 1 }
        #expect(result == "hello")
        #expect(deletes == 0)
    }
}
