import Foundation

/// What the containing app does when the audio session comes back after an
/// interruption — a phone call, FaceTime, Siri, an alarm.
///
/// Losing the audio session ends Quick Dictation's standby, and the end of the
/// interruption used to bring it back only while vocaphone was on screen. The
/// common case is the opposite one: the user is in another app, takes a call,
/// and returns to typing — to a keyboard that now opens vocaphone for every
/// dictation until they think to open it themselves.
enum QuickDictationInterruptionPolicy {
    /// - Parameters:
    ///   - shouldResume: iOS's `.shouldResume` option. Without it the system is
    ///     saying the session should stay quiet, and it does.
    ///   - wasReadyWhenInterrupted: standby — or a dictation — was running when
    ///     the interruption began. In the background, only that is restored:
    ///     the microphone is never opened there for a window nobody had.
    static func shouldRearm(
        shouldResume: Bool,
        quickDictationEnabled: Bool,
        appIsForeground: Bool,
        wasReadyWhenInterrupted: Bool
    ) -> Bool {
        guard shouldResume, quickDictationEnabled else { return false }
        return appIsForeground || wasReadyWhenInterrupted
    }
}

/// What the containing app remembers about Quick Dictation across one audio
/// interruption, from the moment it begins to the moment it ends.
///
/// The interruption itself tears standby down, so whether a window was running
/// has to be read before that and carried to the end. A second interruption
/// that begins before the first has ended — a call, then Siri — keeps the first
/// answer: by then standby is already gone, and it was gone because of the
/// call, not because the user ended it.
///
/// iOS does not promise an end for every beginning. Anything that settles the
/// window in the meantime — arming it again, or the user pausing, closing or
/// switching it off — forgets the interruption, so a later, unrelated one can
/// never bring back a window nobody had.
struct QuickDictationInterruption: Equatable {
    private(set) var wasRunning = false
    /// The Live Activity is being kept for the end of this interruption
    /// (``LiveActivityInterruptionPolicy/holdsActivity(quickDictationArmable:wasRunning:)``).
    /// Every teardown standby and a cut-short recording go through while the
    /// interruption lasts reads this, not just the first: the cleanup after a
    /// recording ends, or a standby watcher waking up, used to tear down the
    /// readiness again with the default and end the activity being kept.
    private(set) var holdsLiveActivity = false

    /// - Parameters:
    ///   - running: standby or a dictation was live when the audio session was
    ///     taken.
    ///   - quickDictationArmable: Quick Dictation can arm again when it ends.
    mutating func began(running: Bool, quickDictationArmable: Bool = false) {
        wasRunning = wasRunning || running
        holdsLiveActivity = holdsLiveActivity || LiveActivityInterruptionPolicy.holdsActivity(
            quickDictationArmable: quickDictationArmable,
            wasRunning: wasRunning
        )
    }

    /// Whether to arm standby again now that the interruption is over. Either
    /// way the interruption is over and forgotten.
    mutating func ended(
        shouldResume: Bool,
        quickDictationArmable: Bool,
        appIsForeground: Bool
    ) -> Bool {
        defer {
            wasRunning = false
            holdsLiveActivity = false
        }
        return QuickDictationInterruptionPolicy.shouldRearm(
            shouldResume: shouldResume,
            quickDictationEnabled: quickDictationArmable,
            appIsForeground: appIsForeground,
            wasReadyWhenInterrupted: wasRunning
        )
    }

    /// The window was settled some other way: armed again, or ended by the user.
    mutating func forget() {
        wasRunning = false
        holdsLiveActivity = false
    }
}

/// What becomes of the Live Activity while a call (or Siri, or an alarm) has
/// the microphone.
///
/// Ending it when the audio session was taken, as standby's teardown did, cost
/// more than the island for the length of the call. The activity could not
/// come back afterwards: standby re-arms in the background, ActivityKit only
/// starts a Live Activity for an app in the foreground, and the request failed
/// in silence. So the microphone was live again with nothing of vocaphone's
/// on screen, and iOS showed its own generic microphone in the island instead.
/// An activity that is still there can be updated from the background, so the
/// one on screen is kept through the interruption and taken over again after.
enum LiveActivityInterruptionPolicy {
    /// What the island says while it waits for the microphone to come back.
    static let waitingStatus = "Waiting for the microphone"

    /// Whether to keep the activity when the interruption begins: only when
    /// standby could come back by itself when it ends. A window that will not
    /// re-arm (Quick Dictation off, nothing running) ends as it always did.
    static func holdsActivity(quickDictationArmable: Bool, wasRunning: Bool) -> Bool {
        quickDictationArmable && wasRunning
    }

    enum AfterSession: Equatable {
        /// Nothing follows the session: the activity goes.
        case end
        /// Standby is running again: back to its card.
        case returnToStandby
        /// The session was cut short by an interruption that has not ended:
        /// the activity waits for the microphone with it.
        case waitForMicrophone
    }

    /// What the activity becomes once a dictation has finished.
    static func afterSession(standbyLive: Bool, holdingForInterruption: Bool) -> AfterSession {
        if standbyLive { return .returnToStandby }
        return holdingForInterruption ? .waitForMicrophone : .end
    }

    /// Whether an end that was put off for a moment still happens. Anything
    /// that took the island in the meantime keeps it: a standby that re-armed,
    /// a session that started, or an interruption the activity is waiting out.
    static func deferredEndProceeds(
        standbyRequested: Bool,
        sessionActive: Bool,
        holdingForInterruption: Bool
    ) -> Bool {
        !standbyRequested && !sessionActive && !holdingForInterruption
    }
}

/// One wake of Quick Dictation's standby watcher, after its two-second sleep.
enum StandbyWatcherStep: Equatable {
    /// The watcher was cancelled while it slept: whatever cancelled it owns
    /// the window now (an interruption keeping the Live Activity, the user
    /// pausing), so it must not tear anything down on its way out.
    case stop
    /// The window has ended: tear standby down.
    case tearDown
    /// Still running: renew the lease and sleep again.
    case renew

    static func next(
        cancelled: Bool,
        leaseLive: Bool,
        standbyActive: Bool,
        audioSessionAvailable: Bool,
        markerPresent: Bool
    ) -> StandbyWatcherStep {
        if cancelled { return .stop }
        guard leaseLive, standbyActive, audioSessionAvailable, markerPresent else { return .tearDown }
        return .renew
    }
}

/// What to tell the user about a recording that is digital silence.
///
/// A microphone another app has taken delivers exact zeros, which is why this
/// case existed. But so does a capture that was finished before any audio
/// arrived, or a muted input, and stating "another app or a call" as fact for
/// those sends people looking for a culprit that is not there. The call is
/// named as the cause only when this app actually saw its audio interrupted or
/// its input disappear.
///
/// Without that, another app is still a candidate rather than ruled out: the
/// session mixes with others, and iOS can hand a mixing app zeros when a
/// foreground app starts recording, without posting an interruption. So the
/// copy lists it among the things to check instead of dropping it.
enum SilentCapturePolicy {
    static func failureMessage(audioWasInterrupted: Bool) -> String {
        if audioWasInterrupted {
            return "Another app or a call was using the microphone, so only "
                + "silence was recorded. Try again once it has finished."
        }
        return "No speech was heard. Check that the microphone isn't muted "
            + "or in use by another app, then try again."
    }
}
