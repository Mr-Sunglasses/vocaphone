import Foundation

/// Dictation started from outside any text field: Shortcuts, Siri, the Action
/// button, and a hardware-keyboard combination that runs a Shortcut (Full
/// Keyboard Access on iPad). See docs/ipad-hardware-keyboard.md.
///
/// Pure rules, so the intents stay thin and the decisions are testable.
enum ShortcutDictation {
    /// A fresh request, written where the containing app looks for one: a
    /// standing-by Quick Dictation claims it at once, and an app opened in
    /// the foreground claims it on activation.
    static func makeRequest(
        language: String,
        style: String,
        now: Date = Date()
    ) throws -> SessionRecord {
        var record = SessionRecord(
            sourceDocumentID: SessionOrigin.shortcut,
            language: language,
            style: style,
            now: now
        )
        // No field in another app waits for this, so there is nothing to swipe
        // back to: the hand-off screen and its haptic stay out of the way.
        record.startedInContainingApp = true
        try record.transition(to: .launchingApp, now: now)
        return record
    }

    /// What one press of the toggle does.
    enum ToggleAction: Equatable {
        /// Nothing in flight: start a dictation.
        case start
        /// A dictation is recording: finish it and transcribe.
        case finish(SessionRecord)
        /// A start is still waiting for the app and the user pressed again
        /// while Quick Dictation stands by: they changed their mind.
        case cancelPending(SessionRecord)
        /// A start is still waiting but nothing will claim it in the
        /// background (most often a "Continue in vocaphone?" prompt that was
        /// dismissed). Retire it and ask again, rather than spending this press
        /// on cancelling a request the user has already forgotten.
        case replacePending(SessionRecord)
        /// Something else owns the session: a transcript on its way, or a
        /// dictation the keyboard started. A key press must not take it over.
        case busy(SessionState)
    }

    /// - Parameters:
    ///   - recent: the store's recent sessions, newest first.
    ///   - standbyReady: Quick Dictation is standing by, so a request is
    ///     claimed without opening vocaphone.
    static func toggleAction(
        recent: [SessionRecord],
        standbyReady: Bool,
        now: Date = Date()
    ) -> ToggleAction {
        guard let live = recent.first(where: {
            inFlight.contains($0.state) && !SessionExpiryPolicy.isStale($0, now: now)
        }) else { return .start }

        switch live.state {
        case .recording:
            // The keyboard records its own gateway and Apple-speech sessions
            // and finishes them itself; finishing one here would upload it twice.
            return live.capturedInKeyboard == true ? .busy(live.state) : .finish(live)
        case .launchingApp, .awaitingReturn:
            guard live.isFromShortcut else { return .busy(live.state) }
            return standbyReady ? .cancelPending(live) : .replacePending(live)
        default:
            return .busy(live.state)
        }
    }

    /// The session a Cancel press throws away, if any: a recording or a
    /// pending start that the containing app owns.
    static func cancellable(recent: [SessionRecord], now: Date = Date()) -> SessionRecord? {
        recent.first(where: {
            [.launchingApp, .awaitingReturn, .recording].contains($0.state)
                && $0.capturedInKeyboard != true
                && !SessionExpiryPolicy.isStale($0, now: now)
        })
    }

    private static let inFlight: Set<SessionState> = [
        .launchingApp, .awaitingReturn, .recording, .finalizing, .uploading, .transcribing,
    ]
}
