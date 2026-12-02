import Testing

/// What happens to Quick Dictation and to a silent recording when another app
/// takes the audio session.
struct CaptureInterruptionTests {
    private func rearm(
        shouldResume: Bool = true,
        enabled: Bool = true,
        foreground: Bool = false,
        wasReady: Bool = true
    ) -> Bool {
        QuickDictationInterruptionPolicy.shouldRearm(
            shouldResume: shouldResume,
            quickDictationEnabled: enabled,
            appIsForeground: foreground,
            wasReadyWhenInterrupted: wasReady
        )
    }

    /// The common case: the user was in another app with Quick Dictation
    /// armed, took a call, and hung up. Standby used to stay off until they
    /// next opened vocaphone.
    @Test func standbyComesBackAfterACallInTheBackground() {
        #expect(rearm(foreground: false, wasReady: true))
    }

    @Test func theForegroundBehaviourIsUnchanged() {
        #expect(rearm(foreground: true, wasReady: false))
        #expect(rearm(foreground: true, wasReady: true))
    }

    /// iOS withholding `.shouldResume` means stay quiet, wherever the app is.
    @Test func withoutShouldResumeNothingRearms() {
        #expect(!rearm(shouldResume: false, foreground: false))
        #expect(!rearm(shouldResume: false, foreground: true))
    }

    /// The background never opens the microphone for a window nobody had.
    @Test func theBackgroundRestoresOnlyWhatWasRunning() {
        #expect(!rearm(foreground: false, wasReady: false))
    }

    @Test func turningQuickDictationOffWins() {
        #expect(!rearm(enabled: false, foreground: true))
        #expect(!rearm(enabled: false, foreground: false, wasReady: true))
    }

    // MARK: - Across the interruption

    private func endInterruption(
        _ interruption: inout QuickDictationInterruption,
        shouldResume: Bool = true,
        armable: Bool = true,
        foreground: Bool = false
    ) -> Bool {
        interruption.ended(
            shouldResume: shouldResume,
            quickDictationArmable: armable,
            appIsForeground: foreground
        )
    }

    /// Standby is torn down by the interruption itself, so what was running
    /// is remembered from its beginning to its end.
    @Test func standbyRunningWhenTheCallCameIsRestoredWhenItEnds() {
        var interruption = QuickDictationInterruption()
        interruption.began(running: true)
        #expect(endInterruption(&interruption))
        // Consumed: the next end, with nothing running, restores nothing.
        #expect(!endInterruption(&interruption))
    }

    @Test func nothingRunningWhenTheCallCameStaysOffInTheBackground() {
        var interruption = QuickDictationInterruption()
        interruption.began(running: false)
        #expect(!endInterruption(&interruption))
    }

    /// A call, then Siri before the call's end arrives: by the second
    /// beginning standby is already gone, because of the call.
    @Test func aSecondInterruptionKeepsWhatTheFirstFound() {
        var interruption = QuickDictationInterruption()
        interruption.began(running: true)
        interruption.began(running: false)
        #expect(endInterruption(&interruption))
    }

    /// Pausing from the Live Activity, or turning Quick Dictation off, during
    /// the call is the user ending the window; the end of the call does not
    /// override it.
    @Test func aPauseDuringTheCallKeepsStandbyOff() {
        var paused = QuickDictationInterruption()
        paused.began(running: true)
        paused.forget()
        #expect(!endInterruption(&paused))

        // The pause flag alone blocks it as well, foreground or not.
        var flagged = QuickDictationInterruption()
        flagged.began(running: true)
        #expect(!endInterruption(&flagged, armable: false))
        flagged.began(running: true)
        #expect(!endInterruption(&flagged, armable: false, foreground: true))
    }

    /// iOS does not deliver an end for every beginning. Once standby has been
    /// armed again, a later, unrelated interruption must not bring back a
    /// window that was not running when it began.
    @Test func anInterruptionThatNeverEndedIsForgottenOnceStandbyIsBack() {
        var interruption = QuickDictationInterruption()
        interruption.began(running: true)
        interruption.forget()
        interruption.began(running: false)
        #expect(!endInterruption(&interruption))
    }

    @Test func withoutShouldResumeTheInterruptionIsStillForgotten() {
        var interruption = QuickDictationInterruption()
        interruption.began(running: true)
        #expect(!endInterruption(&interruption, shouldResume: false))
        #expect(!interruption.wasRunning)
    }

    /// A call is named only when one was actually seen.
    @Test func silenceBlamesACallOnlyWhenTheAudioWasInterrupted() {
        let interrupted = SilentCapturePolicy.failureMessage(audioWasInterrupted: true)
        #expect(interrupted.contains("Another app or a call"))

        let quiet = SilentCapturePolicy.failureMessage(audioWasInterrupted: false)
        #expect(quiet.contains("No speech was heard"))
        #expect(!quiet.contains("call"))
        #expect(!quiet.contains("was using the microphone"))
        // Not asserted, but not ruled out either: a mixing session can be
        // handed zeros without an interruption.
        #expect(quiet.contains("another app"))
    }

    // MARK: - The Live Activity through a call

    /// The reported bug: standby armed, a call comes and goes, and the island
    /// shows iOS's generic microphone instead of vocaphone. The activity had
    /// been ended when the call began and could not be requested again from
    /// the background. It is now kept whenever standby will come back.
    @Test func theActivityIsKeptThroughACallStandbyWillComeBackFrom() {
        #expect(LiveActivityInterruptionPolicy.holdsActivity(quickDictationArmable: true, wasRunning: true))
    }

    /// Nothing will re-arm, so nothing is worth keeping: it ends as before.
    @Test func theActivityEndsWhenStandbyWillNotComeBack() {
        #expect(!LiveActivityInterruptionPolicy.holdsActivity(quickDictationArmable: false, wasRunning: true))
        #expect(!LiveActivityInterruptionPolicy.holdsActivity(quickDictationArmable: true, wasRunning: false))
    }

    @Test func aDictationCutShortByACallWaitsWithTheWindow() {
        #expect(
            LiveActivityInterruptionPolicy.afterSession(standbyLive: false, holdingForInterruption: true)
                == .waitForMicrophone
        )
    }

    @Test func aDictationFinishingAfterStandbyCameBackReturnsToIt() {
        #expect(
            LiveActivityInterruptionPolicy.afterSession(standbyLive: true, holdingForInterruption: true)
                == .returnToStandby
        )
        #expect(
            LiveActivityInterruptionPolicy.afterSession(standbyLive: true, holdingForInterruption: false)
                == .returnToStandby
        )
    }

    @Test func aDictationWithNothingAfterItEnds() {
        #expect(
            LiveActivityInterruptionPolicy.afterSession(standbyLive: false, holdingForInterruption: false)
                == .end
        )
    }

    /// The deferred end standby's teardown schedules must not take an activity
    /// that is being kept for the end of the call.
    @Test func aDeferredEndLeavesAKeptActivityAlone() {
        #expect(!LiveActivityInterruptionPolicy.deferredEndProceeds(
            standbyRequested: false, sessionActive: false, holdingForInterruption: true
        ))
        #expect(!LiveActivityInterruptionPolicy.deferredEndProceeds(
            standbyRequested: true, sessionActive: false, holdingForInterruption: false
        ))
        #expect(!LiveActivityInterruptionPolicy.deferredEndProceeds(
            standbyRequested: false, sessionActive: true, holdingForInterruption: false
        ))
        #expect(LiveActivityInterruptionPolicy.deferredEndProceeds(
            standbyRequested: false, sessionActive: false, holdingForInterruption: false
        ))
    }

    // MARK: - Keeping the activity through every teardown of one interruption

    /// The cleanup after a recording cut short by a call tears standby's
    /// readiness down again. It must still see the hold, or the activity is
    /// retired before the call has ended.
    @Test func theHoldLastsUntilTheInterruptionEnds() {
        var interruption = QuickDictationInterruption()
        interruption.began(running: true, quickDictationArmable: true)
        #expect(interruption.holdsLiveActivity)
        #expect(interruption.holdsLiveActivity, "a later teardown in the same interruption still reads the hold")
        _ = interruption.ended(shouldResume: true, quickDictationArmable: true, appIsForeground: false)
        #expect(!interruption.holdsLiveActivity)
    }

    @Test func aSecondInterruptionKeepsTheFirstHold() {
        var interruption = QuickDictationInterruption()
        interruption.began(running: true, quickDictationArmable: true)
        // Siri during the call: standby is already down by then.
        interruption.began(running: false, quickDictationArmable: true)
        #expect(interruption.holdsLiveActivity)
    }

    @Test func nothingIsHeldWhenStandbyCannotComeBack() {
        var off = QuickDictationInterruption()
        off.began(running: true, quickDictationArmable: false)
        #expect(!off.holdsLiveActivity)
        var idle = QuickDictationInterruption()
        idle.began(running: false, quickDictationArmable: true)
        #expect(!idle.holdsLiveActivity)
    }

    /// Pausing or switching Quick Dictation off during the call ends the
    /// activity: the user's stop forgets the interruption, hold included.
    @Test func theUsersOwnStopDropsTheHold() {
        var interruption = QuickDictationInterruption()
        interruption.began(running: true, quickDictationArmable: true)
        interruption.forget()
        #expect(!interruption.holdsLiveActivity)
    }

    // MARK: - The standby watcher

    /// A call cancels the watcher while it sleeps. The cancelled sleep returns
    /// at once, and the watcher used to go on, find standby stopped and tear
    /// it down again, ending the activity the call was keeping.
    @Test func aCancelledWatcherTearsNothingDown() {
        #expect(StandbyWatcherStep.next(
            cancelled: true, leaseLive: true, standbyActive: false,
            audioSessionAvailable: false, markerPresent: false
        ) == .stop)
    }

    @Test func aWatcherFindingTheWindowGoneTearsItDown() {
        #expect(StandbyWatcherStep.next(
            cancelled: false, leaseLive: false, standbyActive: true,
            audioSessionAvailable: true, markerPresent: true
        ) == .tearDown)
        #expect(StandbyWatcherStep.next(
            cancelled: false, leaseLive: true, standbyActive: false,
            audioSessionAvailable: true, markerPresent: true
        ) == .tearDown)
        #expect(StandbyWatcherStep.next(
            cancelled: false, leaseLive: true, standbyActive: true,
            audioSessionAvailable: false, markerPresent: true
        ) == .tearDown)
        #expect(StandbyWatcherStep.next(
            cancelled: false, leaseLive: true, standbyActive: true,
            audioSessionAvailable: true, markerPresent: false
        ) == .tearDown)
    }

    @Test func aLiveWindowIsRenewed() {
        #expect(StandbyWatcherStep.next(
            cancelled: false, leaseLive: true, standbyActive: true,
            audioSessionAvailable: true, markerPresent: true
        ) == .renew)
    }
}
