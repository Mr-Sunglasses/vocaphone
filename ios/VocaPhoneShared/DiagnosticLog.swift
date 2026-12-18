import Foundation

enum DiagnosticSource: String, Codable, Sendable {
    case app
    case keyboard
    case liveActivity
    case tests

    static var current: DiagnosticSource {
        let identifier = Bundle.main.bundleIdentifier ?? ""
        if identifier.hasSuffix(".keyboard") { return .keyboard }
        if identifier.hasSuffix(".liveactivity") { return .liveActivity }
        if identifier.contains("Tests") || identifier.contains("tests") { return .tests }
        return .app
    }
}

/// Deliberately finite and content-free. There is no API here that accepts a
/// transcript, typed text, audio path, URL, token, microphone name, or arbitrary
/// metadata, so private user content cannot accidentally enter an export.
enum DiagnosticEvent: String, Codable, Sendable {
    case appStarted
    case keyboardShown
    /// The keyboard left the screen at more than its share of its memory limit
    /// and ended its own process, with the headroom it had left. The next field
    /// gets a cold start instead of a kill mid-word.
    case keyboardRecycled
    case sessionStateChanged
    case sessionExpired
    case quickDictationArmed
    case quickDictationStopped
    case quickDictationStale
    /// The keyboard recorded a dictation itself, for the gateway, without
    /// opening vocaphone: how long the microphone took to start after the tap,
    /// and whether the capture page was already loaded.
    case keyboardCaptureStarted
    /// A gateway dictation finished: how long the user waited from Finish to
    /// the transcript, and whether the audio had already been sent while they
    /// spoke. Recorded by whichever process ran it — the app or the keyboard —
    /// so the two paths can be compared on one phone.
    case gatewayTranscriptionTimed
    /// The keyboard could not record itself and opened vocaphone instead, or
    /// lost its recording part-way.
    case keyboardCaptureFailed
    /// The loaded speech model was dropped, with how much room that left.
    case localEngineReleased
    /// The selected model was loaded because Quick Dictation armed, ahead of
    /// any dictation. Its `localEngineLoaded` line follows the load itself.
    case localEngineWarmedForStandby
    /// "Fix grammar" could not load its model, so dictation went on without
    /// it. Recorded once per install of the files, not per dictation.
    case grammarLoadFailed
    /// The grammar model failed on one transcript, which was used as it was.
    case grammarFailed
    /// One sentence ran well past the grammar stage's time budget.
    case grammarSlow
    /// An on-device engine finished building, with how long it took, whether
    /// the app was in front, and the headroom left. A cold load in the
    /// background is the usual story behind a first dictation that fails and a
    /// second one that works, and this line is what tells the two apart.
    case localEngineLoaded
    /// A load or decode failed and is being tried once more on a fresh engine.
    /// The failure itself is the `operationFailed` line just before it.
    case localEngineRetried
    /// A Whisper window that sounded like speech decoded to no text. Nothing
    /// failed and the rest of the transcript went in, so without this line a
    /// dictation missing half its words looks like one that worked.
    case localWindowEmpty
    /// An on-device transcription finished: how long the user waited from
    /// the start of transcribing to the text, whether the words had already
    /// been decoded during the pause before Finish, and how much trailing
    /// non-speech was left out. The number every speed change is judged by.
    case localTranscriptionTimed
    case stopQuickDictationRequested
    /// Toggle dictation asked for a recording from Shortcuts, Siri or a
    /// hardware-key combination, outside any text field.
    case shortcutDictationRequested
    case audioInterruptionBegan
    case audioInterruptionEnded
    case audioMediaServicesReset
    case audioInputUnavailable
    case liveActivityStarted
    case liveActivityEnded
    case finishRequested
    case captureStopped
    case streamHandshakeStarted
    case streamReady
    case batchFallback
    case uploadStarted
    case uploadCompleted
    case transcriptionStarted
    case transcriptReady
    case insertionStarted
    case insertionCompleted
    /// Automatic insertion was declined, with the reason. A transcript that
    /// silently fails to appear is the hardest thing in this product to report
    /// and the hardest to reproduce: it depends on whether iOS kept the
    /// keyboard extension alive and on whether the host app kept the same
    /// document identifier. Without this line there is nothing to look at.
    case insertionSkipped
    case operationFailed
    /// The keyboard found the "vocaphone is on screen" flag set with no recent
    /// heartbeat behind it — left by a crash or a kill — and ignored it, so
    /// the dictation still gets its swipe-back screen.
    case handoffForegroundFlagStale
    /// The keyboard turned Dictate off in a field because of what the field
    /// says it is (its `reason`). Logged once per field, so a greyed mic in
    /// some app can be traced to the trait that app set.
    case dictationOffInField
    /// vocaphone claimed a keyboard request marked as dictation into its own
    /// field, so no swipe-back screen was shown. Logged so a missing screen can
    /// be told apart from one that was never asked for.
    case handoffTreatedAsInApp
}

enum DiagnosticReason: String, Codable, Sendable {
    case userRequested
    /// Quick Dictation was stopped from the Live Activity, which pauses the
    /// current window instead of changing the durable preference.
    case pausedUntilRelaunch
    /// VocaPhone was switched off from the keyboard: the running window ended
    /// as if the app had been closed, with every preference left alone.
    case closedFromKeyboard
    case quickDictationOff
    case sessionFinished
    case processExit
    /// A Live Activity outlived the process that created it — a jetsam kill or
    /// a crash mid-recording — and was cleared on the next launch.
    case orphanRecovered
    /// Field traits behind ``DiagnosticEvent/dictationOffInField``.
    case fieldSecureEntry
    case fieldPassword
    case fieldNewPassword
    case fieldCreditCardNumber
    case resumeAllowed
    case resumeNotAllowed
    /// The field the cursor is in is not the field the transcript was dictated
    /// for, so the session parked itself instead of inserting.
    case targetFieldChanged
    /// The transcript came back empty — everything in it was a model
    /// annotation, or the sanitizer had nothing left after cleaning it.
    case transcriptEmpty
    /// An insertion was already running. Re-entrancy, not a failure: the text
    /// is going in from the first call.
    case insertionInFlight
    /// A keyboard ended between persisting `inserting` and `inserted`. The
    /// transcript is offered again behind Insert rather than inserted, because
    /// it may already be in the field.
    case insertionInterrupted
}

enum DiagnosticPhase: String, Codable, Sendable {
    case standby
    case recording
}

enum DiagnosticErrorCode: String, Codable, Sendable {
    case audioMissing
    case diagnosticExportFailed
    case gatewayNotConfigured
    case languageUnsupported
    /// Refused in the chosen language and again as Automatic: a misread of
    /// the recording, not a language the model lacks.
    case languageMisread
    case localModelCleanupFailed
    /// The on-device engine could not be built from files already on disk.
    case localEngineLoadFailed
    /// The engine was built and then failed while decoding.
    case localDecodeFailed
    case microphonePermissionDenied
    /// Recording succeeded but another app held the input, so it captured only
    /// silence. Distinct from a permission problem, which the user fixes once.
    case microphoneSilenced
    case quickDictationArmFailed
    case recordingStartFailed
    case serverUnavailable
    case transcriptionFailed
    case transcriptCleanupFailed
    case uploadFailed
}

/// Which framework an error came from, reduced to a closed set. The domain
/// string itself is not recorded: it is the framework's own, but keeping the
/// field an enum is what keeps the log free of any text it did not choose.
enum DiagnosticErrorDomain: String, Codable, Sendable {
    case coreML
    case whisperKit
    /// A sherpa-onnx native status, from the bridge rather than an `Error`.
    case sherpa
    case localModel
    case audio
    case cocoa
    case posix
    case osStatus
    case mach
    case cancellation
    case other

    init(_ error: Error) {
        let domain = (error as NSError).domain
        switch domain {
        case "com.apple.CoreML": self = .coreML
        case "com.apple.coreaudio.avfaudio": self = .audio
        case NSCocoaErrorDomain: self = .cocoa
        case NSPOSIXErrorDomain: self = .posix
        case NSOSStatusErrorDomain: self = .osStatus
        case NSMachErrorDomain: self = .mach
        default:
            // A Swift error bridges with its type's qualified name as the domain.
            if error is CancellationError {
                self = .cancellation
            } else if domain.hasPrefix("WhisperKit.") {
                self = .whisperKit
            } else if domain.hasSuffix(".LocalModelManagerError") {
                self = .localModel
            } else {
                self = .other
            }
        }
    }
}

struct DiagnosticMetadata: Codable, Equatable, Sendable {
    let state: SessionState?
    let reason: DiagnosticReason?
    let phase: DiagnosticPhase?
    let errorCode: DiagnosticErrorCode?
    let hasFullAccess: Bool?
    /// Whole megabytes of headroom the process had left. A count and nothing
    /// else — a keyboard extension is killed for exceeding its budget, and
    /// without this number the only symptom is a keyboard that will not open.
    let megabytesAvailable: Int?
    /// Where an error came from and its numeric code — the outermost error and,
    /// when Core ML wraps the real cause, the innermost one it carries. Numbers
    /// and a closed domain only; an error's message is never recorded.
    let errorDomain: DiagnosticErrorDomain?
    let errorNumber: Int?
    let underlyingErrorDomain: DiagnosticErrorDomain?
    let underlyingErrorNumber: Int?
    /// Whether the containing app was on screen. iOS treats a backgrounded app
    /// very differently — suspension, no GPU — and a failure reads differently
    /// once you know which side of that it happened on.
    let appInForeground: Bool?
    /// A duration, in whole milliseconds.
    let milliseconds: Int?
    /// Which decoding window of how many, counted from zero.
    let windowIndex: Int?
    let windowCount: Int?
    /// Whether a transcript was decoded during the pause before Finish rather
    /// than after it.
    let decodedEarly: Bool?
    /// Trailing non-speech left out of a decode, in whole milliseconds.
    let trimmedMilliseconds: Int?
    /// Whether the gateway already had the audio when Finish was tapped
    /// (streamed during the recording) rather than receiving it afterwards.
    let audioSentEarly: Bool?
    /// Whether the keyboard's capture page was already loaded at the tap.
    let captureWarm: Bool?

    static let empty = DiagnosticMetadata()

    private init(
        state: SessionState? = nil,
        reason: DiagnosticReason? = nil,
        phase: DiagnosticPhase? = nil,
        errorCode: DiagnosticErrorCode? = nil,
        hasFullAccess: Bool? = nil,
        megabytesAvailable: Int? = nil,
        errorDomain: DiagnosticErrorDomain? = nil,
        errorNumber: Int? = nil,
        underlyingErrorDomain: DiagnosticErrorDomain? = nil,
        underlyingErrorNumber: Int? = nil,
        appInForeground: Bool? = nil,
        milliseconds: Int? = nil,
        windowIndex: Int? = nil,
        windowCount: Int? = nil,
        decodedEarly: Bool? = nil,
        trimmedMilliseconds: Int? = nil,
        audioSentEarly: Bool? = nil,
        captureWarm: Bool? = nil
    ) {
        self.state = state
        self.reason = reason
        self.phase = phase
        self.errorCode = errorCode
        self.hasFullAccess = hasFullAccess
        self.megabytesAvailable = megabytesAvailable
        self.errorDomain = errorDomain
        self.errorNumber = errorNumber
        self.underlyingErrorDomain = underlyingErrorDomain
        self.underlyingErrorNumber = underlyingErrorNumber
        self.appInForeground = appInForeground
        self.milliseconds = milliseconds
        self.windowIndex = windowIndex
        self.windowCount = windowCount
        self.decodedEarly = decodedEarly
        self.trimmedMilliseconds = trimmedMilliseconds
        self.audioSentEarly = audioSentEarly
        self.captureWarm = captureWarm
    }

    static func gatewayTranscriptionTimed(milliseconds: Int, audioSentEarly: Bool) -> DiagnosticMetadata {
        DiagnosticMetadata(milliseconds: milliseconds, audioSentEarly: audioSentEarly)
    }

    static func keyboardCaptureStarted(milliseconds: Int, warm: Bool) -> DiagnosticMetadata {
        DiagnosticMetadata(milliseconds: milliseconds, captureWarm: warm)
    }

    static func state(_ state: SessionState) -> DiagnosticMetadata {
        DiagnosticMetadata(state: state)
    }

    static func reason(_ reason: DiagnosticReason) -> DiagnosticMetadata {
        DiagnosticMetadata(reason: reason)
    }

    static func phase(_ phase: DiagnosticPhase) -> DiagnosticMetadata {
        DiagnosticMetadata(phase: phase)
    }

    static func error(_ errorCode: DiagnosticErrorCode) -> DiagnosticMetadata {
        DiagnosticMetadata(errorCode: errorCode)
    }

    static func fullAccess(_ hasFullAccess: Bool) -> DiagnosticMetadata {
        DiagnosticMetadata(hasFullAccess: hasFullAccess)
    }

    static func megabytesAvailable(_ megabytes: Int) -> DiagnosticMetadata {
        DiagnosticMetadata(megabytesAvailable: megabytes)
    }

    /// An on-device engine failure, with the error reduced to numbers.
    static func localEngineFailure(
        _ errorCode: DiagnosticErrorCode,
        underlying error: Error,
        appInForeground: Bool,
        megabytesAvailable: Int
    ) -> DiagnosticMetadata {
        let outer = error as NSError
        var innermost = outer
        // Bounded: a cyclic chain is not expected, but it must not hang a log line.
        for _ in 0..<8 {
            guard let next = innermost.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            innermost = next
        }
        let hasUnderlying = innermost !== outer
        return DiagnosticMetadata(
            errorCode: errorCode,
            megabytesAvailable: megabytesAvailable,
            errorDomain: DiagnosticErrorDomain(error),
            errorNumber: outer.code,
            underlyingErrorDomain: hasUnderlying ? DiagnosticErrorDomain(innermost) : nil,
            underlyingErrorNumber: hasUnderlying ? innermost.code : nil,
            appInForeground: appInForeground
        )
    }

    /// A sherpa decode that failed natively. The bridge returns a status, not an
    /// `Error`, so the status itself is the number; one it does not name has none.
    static func sherpaDecodeFailure(
        _ failure: SherpaNativeFailure,
        appInForeground: Bool,
        megabytesAvailable: Int
    ) -> DiagnosticMetadata {
        DiagnosticMetadata(
            errorCode: .localDecodeFailed,
            megabytesAvailable: megabytesAvailable,
            errorDomain: .sherpa,
            errorNumber: failure.status.map(Int.init),
            appInForeground: appInForeground
        )
    }

    static func emptyWindow(index: Int, count: Int, milliseconds: Int) -> DiagnosticMetadata {
        DiagnosticMetadata(milliseconds: milliseconds, windowIndex: index, windowCount: count)
    }

    static func localTranscriptionTimed(
        milliseconds: Int,
        decodedEarly: Bool,
        trimmedMilliseconds: Int
    ) -> DiagnosticMetadata {
        DiagnosticMetadata(
            milliseconds: milliseconds,
            decodedEarly: decodedEarly,
            trimmedMilliseconds: trimmedMilliseconds
        )
    }

    static func localEngineLoaded(
        milliseconds: Int,
        appInForeground: Bool,
        megabytesAvailable: Int
    ) -> DiagnosticMetadata {
        DiagnosticMetadata(
            megabytesAvailable: megabytesAvailable,
            appInForeground: appInForeground,
            milliseconds: milliseconds
        )
    }
}

struct DiagnosticEntry: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    let schemaVersion: Int
    let timestamp: Date
    /// Monotonic across processes for one device boot, with enough resolution
    /// to distinguish notification, capture, upload and insertion delays.
    /// Optional so diagnostics written by earlier builds still decode.
    let uptimeMilliseconds: UInt64?
    let source: DiagnosticSource
    let event: DiagnosticEvent
    let metadata: DiagnosticMetadata
    let appVersion: String
    let buildNumber: String

    init(
        timestamp: Date = Date(),
        uptimeMilliseconds: UInt64? = nil,
        source: DiagnosticSource,
        event: DiagnosticEvent,
        metadata: DiagnosticMetadata = .empty
    ) {
        schemaVersion = Self.schemaVersion
        self.timestamp = timestamp
        self.uptimeMilliseconds = uptimeMilliseconds ?? UInt64(
            (ProcessInfo.processInfo.systemUptime * 1_000).rounded()
        )
        self.source = source
        self.event = event
        self.metadata = metadata
        appVersion = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "unknown"
        buildNumber = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "unknown"
    }
}

enum DiagnosticLog {
    static let maximumFileSize = 200_000
    static let retentionInterval: TimeInterval = 7 * 24 * 60 * 60

    private static let fileName = "vocaphone-diagnostics.ndjson"
    private static let lock = NSLock()
    private static let writeQueue = DispatchQueue(
        label: "com.vocahq.vocaphone.diagnostics",
        qos: .utility
    )

    static func record(
        _ event: DiagnosticEvent,
        source: DiagnosticSource = .current,
        metadata: DiagnosticMetadata = .empty
    ) {
        guard let fileURL else { return }
        let entry = DiagnosticEntry(source: source, event: event, metadata: metadata)
        writeQueue.async {
            append(entry, to: fileURL)
        }
    }

    /// Waits for the lines recorded so far to reach the file, for at most
    /// `timeout`. For a process about to end: a diagnostic line is not worth
    /// holding the main thread for, and a coordinated write can wait on the
    /// other process indefinitely.
    @discardableResult
    static func flush(timeout: DispatchTimeInterval = .milliseconds(150)) -> Bool {
        let done = DispatchSemaphore(value: 0)
        writeQueue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    static func read() -> String {
        guard let fileURL else { return "" }
        return writeQueue.sync { coordinatedRead(from: fileURL) }
    }

#if DEBUG
    /// The keyboard's touch and frame trace, alongside this log.
    ///
    /// Written by the extension into the App Group, which `devicectl` will not
    /// transfer; the app's Documents directory it will.
    static func mirrorKeyboardTraceForDeviceTransfer() {
        guard let group = FileManager.default.containerURL(
                  forSecurityApplicationGroupIdentifier: AppConfiguration.appGroupIdentifier
              ),
              let documents = FileManager.default.urls(
                  for: .documentDirectory,
                  in: .userDomainMask
              ).first
        else { return }
        let source = group.appendingPathComponent("touch-trace.txt")
        let destination = documents.appendingPathComponent("touch-trace-latest.txt")
        writeQueue.async {
            guard let data = try? Data(contentsOf: source) else { return }
            try? data.write(to: destination, options: .atomic)
        }
    }

    /// Copies the log where a Mac can fetch it with `devicectl`.
    ///
    /// The log itself lives at the root of the App Group container, and
    /// `devicectl` refuses to transfer anything there — it lists only
    /// `Library/` and answers a root path with "File paths cannot contain
    /// '..'". The app's own Documents directory it will hand over, so a debug
    /// build leaves a copy there and the diagnosing loop stops depending on the
    /// user exporting and pasting a file the clipboard expires in minutes.
    static func mirrorForDeviceTransfer() {
        guard let fileURL,
              let documents = FileManager.default.urls(
                  for: .documentDirectory,
                  in: .userDomainMask
              ).first
        else { return }
        let destination = documents.appendingPathComponent("diagnostics-latest.ndjson")
        writeQueue.async {
            guard let data = try? Data(contentsOf: fileURL) else { return }
            try? data.write(to: destination, options: .atomic)
        }
    }
#endif

    static func clear() {
        guard let fileURL else { return }
        writeQueue.sync { coordinatedWrite(Data(), to: fileURL) }
    }

    static func makeExportFile(now: Date = Date()) throws -> URL {
        let entries = retainedEntries(from: read(), now: now)
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "unknown"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "unknown"
        let header = """
        VocaPhone diagnostics
        App: \(version) (\(build))
        OS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        Privacy: state and lifecycle metadata only; no transcript, typed text, audio, or credentials.
        ---

        """
        let body = entries.joined(separator: "\n")
        let exportURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocaphone-diagnostics-\(Int(now.timeIntervalSince1970)).txt")
        try Data((header + body + (body.isEmpty ? "" : "\n")).utf8)
            .write(to: exportURL, options: .atomic)
        return exportURL
    }

    /// Internal entry point used by tests with an isolated temporary file.
    static func append(_ entry: DiagnosticEntry, to fileURL: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard var line = try? encoder.encode(entry) else { return }
        line.append(0x0A)

        lock.lock()
        defer { lock.unlock() }
        let parent = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        coordinator.coordinate(
            writingItemAt: fileURL,
            options: .forMerging,
            error: &coordinationError
        ) { coordinatedURL in
            if !FileManager.default.fileExists(atPath: coordinatedURL.path) {
                FileManager.default.createFile(atPath: coordinatedURL.path, contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: coordinatedURL) else { return }
            let size: UInt64
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
                size = try handle.offset()
                try handle.close()
            } catch {
                try? handle.close()
                return
            }
            if size > UInt64(maximumFileSize) { trim(coordinatedURL) }
        }
    }

    static func retainedEntries(from contents: String, now: Date) -> [String] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return contents.split(separator: "\n").compactMap { line in
            guard let entry = try? decoder.decode(DiagnosticEntry.self, from: Data(line.utf8)),
                  now.timeIntervalSince(entry.timestamp) <= retentionInterval
            else { return nil }
            return String(line)
        }
    }

    private static var fileURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppConfiguration.appGroupIdentifier
        )?.appendingPathComponent(fileName)
    }

    private static func coordinatedRead(from fileURL: URL) -> String {
        lock.lock()
        defer { lock.unlock() }
        var result = ""
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        coordinator.coordinate(readingItemAt: fileURL, options: [], error: &coordinationError) {
            coordinatedURL in
            result = (try? String(contentsOf: coordinatedURL, encoding: .utf8)) ?? ""
        }
        return result
    }

    private static func coordinatedWrite(_ data: Data, to fileURL: URL) {
        lock.lock()
        defer { lock.unlock() }
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        coordinator.coordinate(
            writingItemAt: fileURL,
            options: .forReplacing,
            error: &coordinationError
        ) { coordinatedURL in
            try? data.write(to: coordinatedURL, options: .atomic)
        }
    }

    /// What a trim keeps: half the cap.
    ///
    /// Trimming only back to the cap meant the very next line crossed it
    /// again, so once the log was full every event — including each keyboard
    /// appearance — read the whole 200 KB file and rewrote it. Halving leaves
    /// room for a few hundred lines before the next rewrite. The size comes
    /// from the write offset, so an append that does not trim reads nothing.
    static let trimmedFileSize = maximumFileSize / 2

    private static func trim(_ fileURL: URL) {
        guard let data = try? Data(contentsOf: fileURL),
              data.count > maximumFileSize
        else { return }

        let suffix = data.suffix(trimmedFileSize)
        guard let newline = suffix.firstIndex(of: 0x0A) else {
            try? Data(suffix).write(to: fileURL, options: .atomic)
            return
        }
        let start = suffix.index(after: newline)
        try? Data(suffix[start...]).write(to: fileURL, options: .atomic)
    }
}
