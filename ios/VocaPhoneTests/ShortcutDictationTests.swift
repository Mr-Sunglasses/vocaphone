import Foundation
import Testing

/// Toggle dictation, the action a hardware-key combination runs on iPad: one
/// press starts, the next finishes, and nothing it does may take over a
/// session something else owns.
struct ShortcutDictationTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(
        _ path: [SessionState],
        origin: String? = SessionOrigin.shortcut,
        capturedInKeyboard: Bool? = nil,
        at date: Date? = nil
    ) throws -> SessionRecord {
        let date = date ?? now
        var record = SessionRecord(sourceDocumentID: origin, now: date)
        for state in path { try record.transition(to: state, now: date) }
        record.capturedInKeyboard = capturedInKeyboard
        return record
    }

    @Test func requestIsAShortcutWaitingForTheApp() throws {
        let request = try ShortcutDictation.makeRequest(language: "en", style: "casual", now: now)
        #expect(request.state == .launchingApp)
        #expect(request.isFromShortcut)
        #expect(request.startedInContainingApp == true)
        #expect(request.language == "en")
    }

    @Test func nothingInFlightStarts() throws {
        let done = try record([.launchingApp, .recording, .finalizing, .uploading, .readyToInsert])
        #expect(ShortcutDictation.toggleAction(recent: [], standbyReady: true, now: now) == .start)
        #expect(ShortcutDictation.toggleAction(recent: [done], standbyReady: true, now: now) == .start)
    }

    @Test func recordingFinishes() throws {
        let recording = try record([.launchingApp, .recording])
        #expect(
            ShortcutDictation.toggleAction(recent: [recording], standbyReady: true, now: now)
                == .finish(recording)
        )
    }

    /// Any recording the app makes, not only a shortcut's: the key is the
    /// user's Finish button, wherever the dictation began.
    @Test func keyboardHandoffRecordingFinishesToo() throws {
        let recording = try record([.launchingApp, .recording], origin: "doc-1")
        #expect(
            ShortcutDictation.toggleAction(recent: [recording], standbyReady: true, now: now)
                == .finish(recording)
        )
    }

    @Test func keyboardCapturedRecordingIsLeftToTheKeyboard() throws {
        let recording = try record([.launchingApp, .recording], origin: "doc-1", capturedInKeyboard: true)
        #expect(
            ShortcutDictation.toggleAction(recent: [recording], standbyReady: true, now: now)
                == .busy(.recording)
        )
        #expect(ShortcutDictation.cancellable(recent: [recording], now: now) == nil)
    }

    @Test func transcribingIsBusy() throws {
        let finishing = try record([.launchingApp, .recording, .finalizing])
        #expect(
            ShortcutDictation.toggleAction(recent: [finishing], standbyReady: true, now: now)
                == .busy(.finalizing)
        )
    }

    @Test func pendingShortcutIsCancelledWhileStandbyWillClaimIt() throws {
        let pending = try record([.launchingApp])
        #expect(
            ShortcutDictation.toggleAction(recent: [pending], standbyReady: true, now: now)
                == .cancelPending(pending)
        )
    }

    /// Without standby the request waits on a "Continue in vocaphone?" prompt.
    /// A user who dismissed it and pressed again wants a dictation, not a
    /// silent cancel of the one they gave up on.
    @Test func pendingShortcutWithoutStandbyIsReplaced() throws {
        let pending = try record([.launchingApp])
        #expect(
            ShortcutDictation.toggleAction(recent: [pending], standbyReady: false, now: now)
                == .replacePending(pending)
        )
    }

    /// The app clears the standby marker when it claims a request, so while
    /// the microphone warms standby reads as gone. A press then is a change of
    /// mind about a start in progress, not a dismissed prompt to replace.
    @Test func claimedPendingShortcutIsCancelledEvenWithoutStandby() throws {
        var pending = try record([.launchingApp])
        pending.claimedAt = now
        #expect(
            ShortcutDictation.toggleAction(recent: [pending], standbyReady: false, now: now)
                == .cancelPending(pending)
        )
    }

    @Test func claimIsTheAppTakingTheRequestOn() throws {
        var pending = try record([.launchingApp])
        #expect(!ShortcutDictation.isClaimed(pending))
        pending.claimedAt = now
        #expect(ShortcutDictation.isClaimed(pending))
        #expect(ShortcutDictation.isClaimed(try record([.launchingApp, .recording])))
        #expect(ShortcutDictation.isClaimed(try record([.launchingApp, .canceled])))
    }

    @Test func keyboardHandoffInFlightIsBusy() throws {
        let pending = try record([.launchingApp], origin: "doc-1")
        #expect(
            ShortcutDictation.toggleAction(recent: [pending], standbyReady: true, now: now)
                == .busy(.launchingApp)
        )
    }

    /// A session the watchdog would retire is not in flight: a crash mid-
    /// recording must not leave the key finishing a ghost forever.
    @Test func staleSessionsAreIgnored() throws {
        let old = now.addingTimeInterval(-(SessionExpiryPolicy.handoffWindow + 1))
        let pending = try record([.launchingApp], at: old)
        #expect(ShortcutDictation.toggleAction(recent: [pending], standbyReady: true, now: now) == .start)
        #expect(ShortcutDictation.cancellable(recent: [pending], now: now) == nil)
    }

    @Test func newestLiveSessionDecides() throws {
        let recording = try record([.launchingApp, .recording])
        let older = try record([.launchingApp, .recording, .finalizing], at: now.addingTimeInterval(-30))
        #expect(
            ShortcutDictation.toggleAction(recent: [recording, older], standbyReady: true, now: now)
                == .finish(recording)
        )
    }

    @Test func cancelTakesRecordingOrPending() throws {
        let recording = try record([.launchingApp, .recording])
        let finishing = try record([.launchingApp, .recording, .finalizing])
        #expect(ShortcutDictation.cancellable(recent: [recording], now: now) == recording)
        #expect(ShortcutDictation.cancellable(recent: [finishing], now: now) == nil)
    }
}
