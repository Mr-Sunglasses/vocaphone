import AVFAudio
import Foundation
import Testing

struct ReliabilityFeatureTests {
    @Test func latencySensitiveSessionStatesUseResponsiveFallbackPolling() {
        for state in [
            SessionState.recording,
            .finalizing,
            .uploading,
            .transcribing,
        ] {
            #expect(
                SessionPollingPolicy.interval(for: state)
                    == SessionPollingPolicy.responsiveInterval
            )
        }
        #expect(
            SessionPollingPolicy.interval(for: .readyToInsert)
                == SessionPollingPolicy.relaxedInterval
        )
        #expect(SessionPollingPolicy.interval(for: .completed) == nil)
    }

    @Test func freshBatchCapabilitySkipsOnlyTheMatchingGateway() throws {
        let gateway = try #require(URL(string: "http://gateway.local:8765"))
        let checkedAt = Date(timeIntervalSince1970: 10_000)

        #expect(!GatewayStreamingPolicy.shouldAttemptStreaming(
            supported: false,
            checkedAt: checkedAt,
            cachedBaseURL: gateway.absoluteString,
            currentBaseURL: gateway,
            now: checkedAt.addingTimeInterval(30)
        ))
        #expect(GatewayStreamingPolicy.shouldAttemptStreaming(
            supported: false,
            checkedAt: checkedAt,
            cachedBaseURL: "http://another-gateway.local:8765",
            currentBaseURL: gateway,
            now: checkedAt.addingTimeInterval(30)
        ))
        #expect(GatewayStreamingPolicy.shouldAttemptStreaming(
            supported: false,
            checkedAt: checkedAt,
            cachedBaseURL: gateway.absoluteString,
            currentBaseURL: gateway,
            now: checkedAt.addingTimeInterval(
                GatewayStreamingPolicy.capabilityFreshnessInterval + 1
            )
        ))
    }

    @Test func startDownloadAllowsTwoModelsAndQueuesAThird() {
        #expect(
            ModelDownloadStartDecision.decide(downloadingIDs: ["a"], requestedID: "a")
                == .alreadyThisModel
        )
        #expect(
            ModelDownloadStartDecision.decide(downloadingIDs: ["a"], requestedID: "b")
                == .allowed
        )
        #expect(
            ModelDownloadStartDecision.decide(downloadingIDs: ["a", "b"], requestedID: "c")
                == .atCapacity
        )
        #expect(
            ModelDownloadStartDecision.decide(
                downloadingIDs: ["a", "b"],
                queuedIDs: ["c"],
                requestedID: "c"
            ) == .alreadyQueued
        )
        #expect(
            ModelDownloadStartDecision.decide(downloadingIDs: [], requestedID: "a")
                == .allowed
        )
    }

    @Test func completingKeyboardPracticePingsDarwinAndWritesAMarker() {
        let original = KeyboardPreferences.hasCompletedKeyboardPractice
        defer { KeyboardPreferences.hasCompletedKeyboardPractice = original }

        KeyboardPreferences.hasCompletedKeyboardPractice = false
        #expect(!KeyboardPreferences.refreshKeyboardPracticeProof())

        let semaphore = DispatchSemaphore(value: 0)
        let observation = VocaPhoneDarwinCenter.observe(.keyboardPracticeCompleted) {
            semaphore.signal()
        }
        defer { observation.invalidate() }

        KeyboardPreferences.hasCompletedKeyboardPractice = true
        #expect(semaphore.wait(timeout: .now() + 1) == .success)
        #expect(KeyboardPreferences.refreshKeyboardPracticeProof())
    }

    @Test func multipleDarwinObserversReceiveTheSameSignal() {
        let semaphore = DispatchSemaphore(value: 0)
        let callbackQueue = DispatchQueue(
            label: "com.vocahq.vocaphone.tests.darwin",
            attributes: .concurrent
        )
        let first = VocaPhoneDarwinCenter.observe(
            .quickDictationChanged,
            queue: callbackQueue
        ) {
            semaphore.signal()
        }
        let second = VocaPhoneDarwinCenter.observe(
            .quickDictationChanged,
            queue: callbackQueue
        ) {
            semaphore.signal()
        }
        defer {
            first.invalidate()
            second.invalidate()
        }

        VocaPhoneDarwinCenter.post(.quickDictationChanged)
        #expect(semaphore.wait(timeout: .now() + 1) == .success)
        #expect(semaphore.wait(timeout: .now() + 1) == .success)
    }

    @Test func quickDictationRequiresAFreshHeartbeat() {
        let now = Date(timeIntervalSince1970: 10_000)
        let availability = QuickDictationAvailability(
            activatedAt: now,
            expiresAt: now.addingTimeInterval(600),
            heartbeatAt: now
        )

        #expect(availability.isReady(at: now.addingTimeInterval(5)))
        #expect(!availability.isReady(at: now.addingTimeInterval(7)))
    }

    @Test func refreshingHeartbeatPreservesTheStandbyWindow() {
        let started = Date(timeIntervalSince1970: 10_000)
        let expires = started.addingTimeInterval(600)
        let refreshedAt = started.addingTimeInterval(4)
        let availability = QuickDictationAvailability(
            activatedAt: started,
            expiresAt: expires
        ).refreshingHeartbeat(at: refreshedAt)

        #expect(availability.activatedAt == started)
        #expect(availability.expiresAt == expires)
        #expect(availability.heartbeatAt == refreshedAt)
        #expect(availability.isReady(at: refreshedAt))
    }

    /// The bug this replaced: stopping standby from the Dynamic Island wrote the
    /// durable preference, so Quick Dictation stayed off until the user found
    /// the switch in Settings. The two states are separate now, and every
    /// arming path asks for both at once through `quickDictationArmable`.
    @Test func pausingLeavesTheDurablePreferenceOn() {
        let enabled = KeyboardPreferences.quickDictationEnabled
        let paused = KeyboardPreferences.quickDictationPausedUntilRelaunch
        defer {
            KeyboardPreferences.quickDictationEnabled = enabled
            KeyboardPreferences.quickDictationPausedUntilRelaunch = paused
        }

        KeyboardPreferences.quickDictationEnabled = true
        KeyboardPreferences.quickDictationPausedUntilRelaunch = false
        #expect(KeyboardPreferences.quickDictationArmable)

        // The Live Activity's Pause button, which is what
        // `StopQuickDictationIntent` writes.
        KeyboardPreferences.quickDictationPausedUntilRelaunch = true
        #expect(!KeyboardPreferences.quickDictationArmable)
        #expect(KeyboardPreferences.quickDictationEnabled)

        // Reopening vocaphone, which is `endQuickDictationPause`.
        KeyboardPreferences.quickDictationPausedUntilRelaunch = false
        #expect(KeyboardPreferences.quickDictationArmable)

        // The Settings switch is the one that persists: clearing the pause does
        // not undo it.
        KeyboardPreferences.quickDictationEnabled = false
        #expect(!KeyboardPreferences.quickDictationArmable)
        KeyboardPreferences.quickDictationPausedUntilRelaunch = false
        #expect(!KeyboardPreferences.quickDictationArmable)
    }

    /// Both new preferences are absent for everyone upgrading, and the defaults
    /// they fall back to have to be the behaviour those users already have.
    @Test func newQuickDictationPreferencesDefaultToTodaysBehaviour() {
        let storedDuration = KeyboardPreferences.defaults?
            .string(forKey: KeyboardPreferences.quickDictationDurationKey)
        let paused = KeyboardPreferences.quickDictationPausedUntilRelaunch
        defer {
            if let storedDuration {
                KeyboardPreferences.defaults?
                    .set(storedDuration, forKey: KeyboardPreferences.quickDictationDurationKey)
            } else {
                KeyboardPreferences.defaults?
                    .removeObject(forKey: KeyboardPreferences.quickDictationDurationKey)
            }
            KeyboardPreferences.quickDictationPausedUntilRelaunch = paused
        }

        KeyboardPreferences.defaults?
            .removeObject(forKey: KeyboardPreferences.quickDictationDurationKey)
        KeyboardPreferences.defaults?
            .removeObject(forKey: KeyboardPreferences.quickDictationPausedKey)

        #expect(KeyboardPreferences.quickDictationDuration == .tenMinutes)
        #expect(!KeyboardPreferences.quickDictationPausedUntilRelaunch)
    }

    @Test func standbyWindowsMatchTheDurationTheUserPicked() {
        let armedAt = Date(timeIntervalSince1970: 10_000)

        #expect(
            QuickDictationDuration.tenMinutes.expiry(from: armedAt)
                == armedAt.addingTimeInterval(600)
        )
        #expect(
            QuickDictationDuration.twentyMinutes.expiry(from: armedAt)
                == armedAt.addingTimeInterval(1_200)
        )
        #expect(!QuickDictationDuration.tenMinutes.renewsLease)
        #expect(!QuickDictationDuration.twentyMinutes.renewsLease)
        #expect(QuickDictationDuration.untilAppCloses.renewsLease)
        // An unlimited window still takes a bounded lease, so a process that
        // dies between heartbeats cannot leave a marker claiming the microphone
        // is ready forever.
        #expect(QuickDictationDuration.untilAppCloses.leaseSeconds > 0)
    }

    /// Every raw value is persisted, so renaming a case silently resets the
    /// preference for everyone who chose it.
    @Test func durationRawValuesAreStable() {
        #expect(QuickDictationDuration.tenMinutes.rawValue == "tenMinutes")
        #expect(QuickDictationDuration.twentyMinutes.rawValue == "twentyMinutes")
        #expect(QuickDictationDuration.untilAppCloses.rawValue == "untilAppCloses")
        #expect(QuickDictationDuration(rawValue: "nonsense") == nil)
    }

    @Test func onlyAnUnlimitedWindowMovesItsDeadline() {
        let started = Date(timeIntervalSince1970: 10_000)
        let bounded = QuickDictationAvailability(
            activatedAt: started,
            expiresAt: QuickDictationDuration.tenMinutes.expiry(from: started)
        )
        let laterOn = started.addingTimeInterval(120)

        let heldWindow = bounded.renewingLease(.tenMinutes, at: laterOn)
        #expect(heldWindow.expiresAt == bounded.expiresAt)
        #expect(heldWindow.heartbeatAt == laterOn)
        #expect(heldWindow.isReady(at: laterOn))

        let rolling = QuickDictationAvailability(
            activatedAt: started,
            expiresAt: QuickDictationDuration.untilAppCloses.expiry(from: started)
        ).renewingLease(.untilAppCloses, at: laterOn)
        #expect(rolling.activatedAt == started)
        #expect(rolling.expiresAt == QuickDictationDuration.untilAppCloses.expiry(from: laterOn))
        #expect(rolling.isReady(at: laterOn))
        // And it dies on its own once the heartbeats stop.
        #expect(!rolling.isReady(at: laterOn.addingTimeInterval(30)))
    }

    /// The offer exists for people an older build switched off, and it must not
    /// reach anybody else — nor reappear after it has been answered.
    @Test func theRecoveryOfferIsRaisedOnlyForInstallsThatArriveTurnedOff() {
        #expect(QuickDictationRecoveryOffer.make(isPending: true, isEnabled: false) != nil)
        // Already on: nothing to ask, whoever turned it on.
        #expect(QuickDictationRecoveryOffer.make(isPending: true, isEnabled: true) == nil)
        // Answered, or never affected.
        #expect(QuickDictationRecoveryOffer.make(isPending: false, isEnabled: false) == nil)
        #expect(QuickDictationRecoveryOffer.make(isPending: false, isEnabled: true) == nil)
    }

    /// The migration marks the offer; it must never turn the microphone back on
    /// by itself, and it must run exactly once so "Not now" stays answered.
    @Test func theRecoveryMigrationAsksRatherThanReArmingTheMicrophone() {
        let defaults = KeyboardPreferences.defaults
        let enabled = KeyboardPreferences.quickDictationEnabled
        let offer = KeyboardPreferences.quickDictationRecoveryOfferPending
        let migrated = defaults?
            .object(forKey: KeyboardPreferences.quickDictationRecoveryMigrationKey)
        defer {
            KeyboardPreferences.quickDictationEnabled = enabled
            KeyboardPreferences.quickDictationRecoveryOfferPending = offer
            if let migrated {
                defaults?.set(migrated, forKey: KeyboardPreferences.quickDictationRecoveryMigrationKey)
            } else {
                defaults?.removeObject(forKey: KeyboardPreferences.quickDictationRecoveryMigrationKey)
            }
        }

        func resetMigration() {
            defaults?.removeObject(forKey: KeyboardPreferences.quickDictationRecoveryMigrationKey)
            KeyboardPreferences.quickDictationRecoveryOfferPending = false
        }

        // An install that arrives with the feature off is asked, and the stored
        // preference is left exactly as the user's older build left it.
        resetMigration()
        KeyboardPreferences.quickDictationEnabled = false
        KeyboardPreferences.markQuickDictationRecoveryOfferIfNeeded()
        #expect(KeyboardPreferences.quickDictationRecoveryOfferPending)
        #expect(!KeyboardPreferences.quickDictationEnabled)

        // Answering it sticks: the migration has already run, so a later launch
        // does not raise the card again.
        KeyboardPreferences.quickDictationRecoveryOfferPending = false
        KeyboardPreferences.markQuickDictationRecoveryOfferIfNeeded()
        #expect(!KeyboardPreferences.quickDictationRecoveryOfferPending)

        // An install that arrives with the feature on is never asked anything.
        resetMigration()
        KeyboardPreferences.quickDictationEnabled = true
        KeyboardPreferences.markQuickDictationRecoveryOfferIfNeeded()
        #expect(!KeyboardPreferences.quickDictationRecoveryOfferPending)
    }

    @Test func standbyAcceptsARequestThatRacedWithRearming() {
        let started = Date(timeIntervalSince1970: 10_000)
        let availability = QuickDictationAvailability(
            activatedAt: started,
            expiresAt: started.addingTimeInterval(600)
        )

        #expect(availability.acceptsRequest(createdAt: started.addingTimeInterval(-1)))
        #expect(!availability.acceptsRequest(createdAt: started.addingTimeInterval(-3)))
        #expect(!availability.acceptsRequest(createdAt: availability.expiresAt))
    }

    @Test func oldAvailabilityFilesWithoutAHeartbeatAreStale() throws {
        let json = """
        {"activatedAt":"2026-01-01T00:00:00Z","expiresAt":"2027-01-01T00:00:00Z",\
        "schemaVersion":1}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let availability = try decoder.decode(
            QuickDictationAvailability.self,
            from: Data(json.utf8)
        )

        #expect(availability.heartbeatAt == nil)
        #expect(!availability.isReady(at: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    /// The trackpad used to quantise the *absolute* translation at a fixed ten
    /// points per character, and this test asserted that ruler. The ruler is
    /// gone: a fixed rate puts the far end of a seventy-character line off the
    /// glass, so reaching it cost a lift and another third of a second of
    /// holding. What replaced it is a rate, and this is its contract.
    @Test func cursorTravelPerCharacterFollowsHowFastTheFingerIsGoing() {
        let slow = CursorTrackpad.pointsPerCharacter(atSpeed: 0)
        let fast = CursorTrackpad.pointsPerCharacter(atSpeed: 10_000)
        #expect(slow == CursorTrackpad.slowPointsPerCharacter)
        #expect(fast == CursorTrackpad.fastPointsPerCharacter)
        // A crawl places the cursor between two specific letters; a flick
        // crosses a line. Anything else is one of them at the other's price.
        #expect(slow > fast)

        // Clamped outside the two speeds it interpolates between, so a fast
        // flick cannot run away and a stationary finger cannot divide by zero.
        #expect(CursorTrackpad.pointsPerCharacter(atSpeed: -50) == slow)
        #expect(CursorTrackpad.pointsPerCharacter(atSpeed: CursorTrackpad.slowSpeed) == slow)
        #expect(CursorTrackpad.pointsPerCharacter(atSpeed: CursorTrackpad.fastSpeed) == fast)

        // Monotonic between them: no speed costs more travel per character than
        // a slower one, which is the property that makes the gesture feel like
        // a surface rather than a switch.
        var previous = slow
        for speed in stride(from: CGFloat(0), through: 2_000, by: 50) {
            let rate = CursorTrackpad.pointsPerCharacter(atSpeed: speed)
            #expect(rate <= previous + 0.001, "rate rose at \(speed) pt/s")
            previous = rate
        }
    }

    /// Measured on Apple's keyboard: 14 characters for a 90 pt drag at
    /// 250 pt/s, 11 at 100 pt/s. The steady rate has to be near that.
    @Test func cursorGoesAsFarAsOnApplesKeyboard() {
        let walk = 90 / CursorTrackpad.pointsPerCharacter(atSpeed: 250)
        #expect(walk > 12.5 && walk < 15.5)
        let crawl = 90 / CursorTrackpad.pointsPerCharacter(atSpeed: 100)
        #expect(crawl > 10 && crawl < 12.5)
    }

    /// iOS 27.3 does not report the keyboard's own edits. One wait per burst,
    /// and nothing twice where iOS does report them.
    @MainActor @Test func anEditNobodyReportsIsSettledOnce() {
        var waiting: [@MainActor () -> Void] = []
        var settled = 0
        var now: TimeInterval = 100
        let followUp = TextChangeFollowUp(
            schedule: { _, work in waiting.append(work) }, clock: { now }, settle: { settled += 1 }
        )

        followUp.expect()
        followUp.expect()
        #expect(waiting.count == 1)
        now += TextChangeFollowUp.patience
        waiting.removeFirst()()
        #expect(settled == 1)
        #expect(!followUp.isWaiting)

        // Reported in time: nothing left to do, whenever the wait ends.
        followUp.expect()
        followUp.reported()
        now += TextChangeFollowUp.patience
        waiting.removeFirst()()
        #expect(settled == 1)
        #expect(waiting.isEmpty)

        // A wait from before a report does not answer for a later edit.
        followUp.expect()
        followUp.reported()
        now += TextChangeFollowUp.patience / 2
        followUp.expect()
        now += TextChangeFollowUp.patience / 2
        waiting.removeFirst()()
        #expect(settled == 1)
        now += TextChangeFollowUp.patience / 2
        waiting.removeFirst()()
        #expect(settled == 2)
    }

    /// Between two quick letters the main thread belongs to the next finger,
    /// so the work waits for a pause; a burst without one still gets it.
    @MainActor @Test func theFollowUpWaitsForAPauseInTheTyping() {
        var waiting: [@MainActor () -> Void] = []
        var settled = 0
        var now: TimeInterval = 100
        let followUp = TextChangeFollowUp(
            schedule: { _, work in waiting.append(work) }, clock: { now }, settle: { settled += 1 }
        )
        func type(for duration: TimeInterval) {
            let end = now + duration
            while now < end {
                followUp.expect()
                now += 0.1
                while !waiting.isEmpty, settled == 0 {
                    let count = waiting.count
                    waiting.removeFirst()()
                    if waiting.count == count { break }
                }
            }
        }

        type(for: TextChangeFollowUp.limit - 0.2)
        #expect(settled == 0)
        #expect(waiting.count == 1)
        type(for: 0.4)
        #expect(settled == 1)
    }

    /// The keyboard's own recording offers a headset's microphone only when
    /// the setting allows one, and then as the app's recorder does.
    @Test func theKeyboardOffersHeadsetMicrophonesOnlyOnAutomatic() {
        let builtIn = KeyboardMicrophoneCapture.categoryOptions(preferBuiltIn: true)
        #expect(builtIn == [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        let automatic = KeyboardMicrophoneCapture.categoryOptions(preferBuiltIn: false)
        #expect(!automatic.contains(.allowBluetoothA2DP))
        #expect(automatic.contains(.allowBluetoothHFP))
        if #available(iOS 26.0, *) { #expect(automatic.contains(.bluetoothHighQualityRecording)) }
    }

    /// iOS gives nobody a touch on a fully clear pixel, and the outermost
    /// points of the keyboard are the view behind the keys.
    @MainActor @Test func theKeyboardsOwnViewIsNeverFullyClear() {
        for isDark in [false, true] {
            let palette = KeyboardPalette(isDark: isDark)
            let alpha = KeyboardStack.backdrop(palette).cgColor.alpha
            #expect(alpha > 0)
            if palette.usesSystemKeyboardBackdrop { #expect(alpha < 0.01) }
        }
    }

    @Test func diagnosticsHaveNoPrivateContentFields() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("diagnostics.ndjson")
        DiagnosticLog.append(
            DiagnosticEntry(
                timestamp: Date(timeIntervalSince1970: 10_000),
                uptimeMilliseconds: 42_123,
                source: .keyboard,
                event: .finishRequested,
                metadata: .state(.recording)
            ),
            to: file
        )

        let contents = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        #expect(contents.contains("finishRequested"))
        #expect(contents.contains("recording"))
        #expect(contents.contains("42123"))
        #expect(!contents.localizedCaseInsensitiveContains("transcript"))
        #expect(!contents.localizedCaseInsensitiveContains("audioPath"))
        #expect(!contents.localizedCaseInsensitiveContains("token"))
        #expect(!contents.localizedCaseInsensitiveContains("gatewayURL"))
    }

    @Test func localEngineFailureRecordsNumbersNotMessages() throws {
        let underlying = NSError(
            domain: NSPOSIXErrorDomain,
            code: 12,
            userInfo: [NSLocalizedDescriptionKey: "secret-underlying-message"]
        )
        let error = NSError(
            domain: "com.apple.CoreML",
            code: 0,
            userInfo: [
                NSLocalizedDescriptionKey: "secret-outer-message /private/var/model",
                NSUnderlyingErrorKey: underlying,
            ]
        )
        let metadata = DiagnosticMetadata.localEngineFailure(
            .localEngineLoadFailed,
            underlying: error,
            appInForeground: false,
            megabytesAvailable: 812
        )
        #expect(metadata.errorDomain == .coreML)
        #expect(metadata.errorNumber == 0)
        #expect(metadata.underlyingErrorDomain == .posix)
        #expect(metadata.underlyingErrorNumber == 12)
        #expect(metadata.appInForeground == false)

        let encoded = String(
            decoding: try JSONEncoder().encode(
                DiagnosticEntry(source: .tests, event: .operationFailed, metadata: metadata)
            ),
            as: UTF8.self
        )
        #expect(encoded.contains("localEngineLoadFailed"))
        #expect(!encoded.contains("secret"))
        #expect(!encoded.contains("/private"))
        #expect(!encoded.contains("com.apple"))
    }

    @Test func errorWithoutAnUnderlyingCauseRecordsOnlyItself() {
        let metadata = DiagnosticMetadata.localEngineFailure(
            .localDecodeFailed,
            underlying: CancellationError(),
            appInForeground: true,
            megabytesAvailable: 1
        )
        #expect(metadata.errorDomain == .cancellation)
        #expect(metadata.underlyingErrorDomain == nil)
        #expect(metadata.underlyingErrorNumber == nil)
    }

    @Test func emptyWindowRecordsOnlyWhereAndHowLong() throws {
        let entry = DiagnosticEntry(
            source: .tests,
            event: .localWindowEmpty,
            metadata: .emptyWindow(index: 0, count: 2, milliseconds: 29_500)
        )
        let encoded = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        #expect(encoded.contains(#""event":"localWindowEmpty""#))
        #expect(encoded.contains(#""windowIndex":0"#))
        #expect(encoded.contains(#""windowCount":2"#))
        #expect(encoded.contains(#""milliseconds":29500"#))
        let decoded = try JSONDecoder().decode(DiagnosticEntry.self, from: Data(encoded.utf8))
        #expect(decoded.metadata == .emptyWindow(index: 0, count: 2, milliseconds: 29_500))
    }

    @Test func transcriptionTimingRecordsNumbersAndAFlagOnly() throws {
        let metadata = DiagnosticMetadata.localTranscriptionTimed(
            milliseconds: 42, decodedEarly: true, trimmedMilliseconds: 1_600
        )
        let entry = DiagnosticEntry(source: .tests, event: .localTranscriptionTimed, metadata: metadata)
        let encoded = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        #expect(encoded.contains(#""event":"localTranscriptionTimed""#))
        #expect(encoded.contains(#""milliseconds":42"#))
        #expect(encoded.contains(#""decodedEarly":true"#))
        #expect(encoded.contains(#""trimmedMilliseconds":1600"#))
        let decoded = try JSONDecoder().decode(DiagnosticEntry.self, from: Data(encoded.utf8))
        #expect(decoded.metadata == metadata)
    }

    @Test func sherpaDecodeFailureRecordsTheNativeStatus() {
        let named = DiagnosticMetadata.sherpaDecodeFailure(
            .outputTruncated, appInForeground: false, megabytesAvailable: 300
        )
        #expect(named.errorCode == .localDecodeFailed)
        #expect(named.errorDomain == .sherpa)
        #expect(named.errorNumber == -4)
        #expect(SherpaNativeFailure.forStatus(-4).status == -4)

        let unnamed = DiagnosticMetadata.sherpaDecodeFailure(
            .forStatus(-99), appInForeground: true, megabytesAvailable: 300
        )
        #expect(unnamed.errorDomain == .sherpa)
        #expect(unnamed.errorNumber == nil)
    }

    @Test func entriesWrittenBeforeTheErrorFieldsStillDecode() throws {
        let legacy = """
        {"appVersion":"1.0","buildNumber":"1","event":"operationFailed",\
        "metadata":{"errorCode":"transcriptionFailed"},"schemaVersion":1,\
        "source":"app","timestamp":"2026-09-01T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(DiagnosticEntry.self, from: Data(legacy.utf8))
        #expect(entry.metadata.errorCode == .transcriptionFailed)
        #expect(entry.metadata.errorDomain == nil)
    }

    @Test func diagnosticExportDropsEntriesOlderThanSevenDays() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let old = DiagnosticEntry(
            timestamp: now.addingTimeInterval(-8 * 24 * 60 * 60),
            source: .app,
            event: .appStarted
        )
        let recent = DiagnosticEntry(
            timestamp: now.addingTimeInterval(-60),
            source: .app,
            event: .quickDictationArmed
        )
        let contents = try [old, recent]
            .map { String(decoding: try encoder.encode($0), as: UTF8.self) }
            .joined(separator: "\n")

        let retained = DiagnosticLog.retainedEntries(from: contents, now: now)
        #expect(retained.count == 1)
        #expect(retained[0].contains("quickDictationArmed"))
    }

    @Test func diagnosticFileIsBounded() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("diagnostics.ndjson")
        try Data(repeating: 0x78, count: DiagnosticLog.maximumFileSize + 1_000)
            .write(to: file)

        DiagnosticLog.append(
            DiagnosticEntry(source: .tests, event: .appStarted),
            to: file
        )

        let size = try #require(file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(size <= DiagnosticLog.trimmedFileSize)
    }

    /// A full log used to be read and rewritten whole for every line after it
    /// first reached the cap. A trim now leaves room, so the next line appends.
    @Test func aTrimLeavesRoomForTheLinesAfterIt() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("diagnostics.ndjson")
        let line = Data((String(repeating: "x", count: 99) + "\n").utf8)
        var contents = Data()
        while contents.count <= DiagnosticLog.maximumFileSize { contents.append(line) }
        try contents.write(to: file)

        let entry = DiagnosticEntry(source: .tests, event: .appStarted)
        DiagnosticLog.append(entry, to: file)
        let trimmed = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        #expect(trimmed <= DiagnosticLog.trimmedFileSize)

        DiagnosticLog.append(entry, to: file)
        let appended = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        #expect(appended > trimmed)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.components(separatedBy: "appStarted").count - 1 == 2)
        // Whole lines only: the trim cuts at a newline.
        #expect(text.hasPrefix("x"))
    }
}
