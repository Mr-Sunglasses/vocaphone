import AppIntents
import Foundation
import UIKit

/// "Toggle dictation": press once to start, again to finish.
///
/// Built for a hardware keyboard on iPad: Full Keyboard Access can bind a key
/// combination to any Shortcut, and a Shortcut can run this. iPadOS gives third
/// parties no global key-up, so a press-and-hold cannot be offered; a toggle is
/// the closest supported form. See docs/ipad-hardware-keyboard.md.
///
/// It does not open vocaphone when Quick Dictation is standing by: the
/// containing app is already running in the background with the microphone
/// live, and claims the request the moment the shared record is written, the
/// same path the keyboard's Dictate takes. Otherwise there is nothing allowed to
/// record in the background, so it asks to continue in vocaphone, as Start
/// dictation always has.
struct ToggleDictationIntent: AppIntent, ForegroundContinuableIntent {
    static let title: LocalizedStringResource = "Toggle dictation"
    static let description = IntentDescription(
        """
        Starts a vocaphone dictation, or finishes the one that is recording. \
        Without opening vocaphone while Quick Dictation is ready. The \
        transcript is copied to the clipboard when that setting is on.
        """
    )

    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        let store = SharedStore.shared
        let standbyReady = (try? store.loadQuickDictationAvailability())?.isReady() == true
        let recent = (try? store.recent(limit: 8)) ?? []

        switch ShortcutDictation.toggleAction(recent: recent, standbyReady: standbyReady) {
        case let .finish(record):
            try finish(record, in: store)
            return .result()
        case let .cancelPending(record):
            try cancel(record, in: store)
            return .result()
        case let .replacePending(record):
            try? cancel(record, in: store)
            try await start(in: store, standbyReady: standbyReady)
            return .result()
        case .start:
            try await start(in: store, standbyReady: standbyReady)
            return .result()
        case let .busy(state):
            throw ShortcutDictationError.busy(state)
        }
    }

    @MainActor
    private func start(in store: SharedStore, standbyReady: Bool) async throws {
        if standbyReady {
            let record = try makeRequest()
            try store.save(record)
            DiagnosticLog.record(.shortcutDictationRequested)
            // Standby can end between the check above and the claim: a lease
            // running out, a call taking the audio session. Then nothing
            // starts the request, and a press that reported success would
            // have recorded nothing. The claim is written before anything
            // slow, so a short wait tells the two apart.
            if await waitForClaim(of: record.sessionID, in: store) { return }
            // Retired, so no later activation of vocaphone starts it behind the
            // user's back; the foreground request below replaces it.
            if var stranded = try? store.load(record.sessionID),
               !ShortcutDictation.isClaimed(stranded)
            {
                try? stranded.transition(to: .canceled)
                _ = try? store.save(stranded)
            }
        }
        try continueInVocaPhone()
    }

    /// Nothing may record in the background without a standing-by session, so
    /// the request is made only once the user accepts opening vocaphone. One
    /// saved before the prompt would survive a dismissed prompt, and the next
    /// time vocaphone opened it would start recording. The deep link starts
    /// it even when vocaphone was already on screen, where no activation would.
    @MainActor
    private func continueInVocaPhone() throws -> Never {
        let language = KeyboardPreferences.effectiveTranscriptionLanguage.rawValue
        let style = KeyboardPreferences.writingStyle.rawValue
        throw needsToContinueInForegroundError(
            "Quick Dictation isn't ready, so vocaphone needs to open to record."
        ) {
            guard let record = try? ShortcutDictation.makeRequest(language: language, style: style),
                  (try? SharedStore.shared.save(record)) != nil,
                  let url = URL(
                      string: "\(AppConfiguration.urlScheme)://dictate?session=\(record.sessionID.uuidString)"
                  )
            else { return }
            DiagnosticLog.record(.shortcutDictationRequested)
            UIApplication.shared.open(url)
        }
    }

    private func makeRequest() throws -> SessionRecord {
        try ShortcutDictation.makeRequest(
            language: KeyboardPreferences.effectiveTranscriptionLanguage.rawValue,
            style: KeyboardPreferences.writingStyle.rawValue
        )
    }

    /// The app claims a request within a Darwin round trip; the watcher's
    /// two-second poll is the fallback if that signal is dropped.
    private func waitForClaim(of id: UUID, in store: SharedStore) async -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let record = try? store.load(id), ShortcutDictation.isClaimed(record) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func finish(_ record: SessionRecord, in store: SharedStore) throws {
        var record = record
        DiagnosticLog.record(.finishRequested)
        try record.transition(to: .finalizing)
        try store.save(record)
    }
}

/// Discards the dictation a Toggle started (or any vocaphone recording the
/// app owns), for a second key combination.
struct CancelDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Cancel dictation"
    static let description = IntentDescription(
        "Stops the vocaphone recording in progress and discards it."
    )

    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        let store = SharedStore.shared
        let recent = (try? store.recent(limit: 8)) ?? []
        if let record = ShortcutDictation.cancellable(recent: recent) {
            try cancel(record, in: store)
        }
        return .result()
    }
}

private func cancel(_ record: SessionRecord, in store: SharedStore) throws {
    var record = record
    try record.transition(to: .canceled)
    try store.save(record)
}

enum ShortcutDictationError: Error, CustomLocalizedStringResourceConvertible {
    case busy(SessionState)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case let .busy(state) where [.finalizing, .uploading, .transcribing].contains(state):
            "vocaphone is still transcribing your last dictation."
        case .busy:
            "A dictation started from the keyboard is in progress. Finish it there."
        }
    }
}
