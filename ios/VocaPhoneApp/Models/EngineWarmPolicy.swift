import Foundation

/// Whether loading a speech model *ahead* of a dictation is worth the memory.
///
/// A warm-up is a guess: nobody has asked for the model yet, and loading it
/// costs as much memory as the dictation would. Guessing wrong on a phone that
/// is already short is an out-of-memory kill in the middle of setup, which is
/// far worse than the few seconds the guess was meant to save — so a warm-up
/// only happens with room to spare. A dictation never asks this; it loads
/// regardless, because then the model is needed.
enum EngineWarmPolicy {
    /// Left over after the model is in: the recorder, the interface, and the
    /// keyboard extension that is about to be opened on the same phone.
    static let headroomBytes: Int64 = 512 * 1024 * 1024

    /// - Parameters:
    ///   - availableBytes: `os_proc_available_memory()`. Zero means the
    ///     platform would not say — the simulator, for one — and is treated as
    ///     room, since refusing every warm-up there helps nobody.
    ///   - modelBytes: the model's download size, which is close to what its
    ///     weights occupy once loaded.
    ///   - residentBytes: a model already loaded that this load would replace.
    ///     Engines are released before the next is built, so its memory counts
    ///     as available.
    static func hasRoom(
        availableBytes: UInt64,
        modelBytes: Int64,
        residentBytes: Int64 = 0
    ) -> Bool {
        guard availableBytes > 0 else { return true }
        let usable = Int64(clamping: availableBytes) + max(residentBytes, 0)
        return usable >= max(modelBytes, 0) + headroomBytes
    }

    /// How long a model loaded for a standby window is kept if no dictation
    /// comes to use it. The keyboard asked the app to stand by because someone
    /// is about to dictate; a few minutes covers that and no more. A dictation
    /// that does come replaces this with the usual idle release, and memory
    /// pressure, the keyboard running short, or the window ending release it
    /// sooner.
    static let standbyHold: Duration = .seconds(3 * 60)

    /// The long stop for a model a dictation used: see
    /// `RecordingCoordinator.scheduleLocalEngineRelease`.
    static let idleRelease: Duration = .seconds(10 * 60)

    /// How a dictation stopped owning the model.
    enum SessionEnd: CaseIterable {
        /// Its transcript was produced, or it failed, through the pipeline.
        case pipelineFinished
        /// The user cancelled it in the app.
        case canceled
        /// The keyboard cancelled it, or expired it as a watchdog. That
        /// teardown cancels the pipeline before the pipeline's own end can
        /// schedule anything.
        case endedByKeyboard
        /// It ended before recording properly began: expired, refused,
        /// or the request was withdrawn.
        case abandoned
    }

    /// When the model goes after a dictation ends. Starting a dictation cancels
    /// any pending release (the model must not be dropped under it), so every
    /// way of ending one has to schedule a release again, or a model that was
    /// warmed for standby stays for the rest of the window. Exhaustive on
    /// purpose: a new way to end a session has to choose.
    static func release(after end: SessionEnd) -> Duration {
        switch end {
        case .pipelineFinished, .canceled, .endedByKeyboard, .abandoned:
            idleRelease
        }
    }

    /// Whether the loaded engines may be dropped now. Only work in flight
    /// holds them: a recording, a start being set up, or a pipeline decoding.
    /// A record merely waiting for the user (ready to insert, a recoverable
    /// failure kept for Retry) does not: Retry starts a pipeline, which loads
    /// the model again if it has to. Holding a model for such a record would
    /// keep a standby-warmed one for as long as the record waits.
    static func enginesIdle(pipelineRunning: Bool, recording: Bool, starting: Bool) -> Bool {
        !pipelineRunning && !recording && !starting
    }

    /// The model to load when Quick Dictation arms, or nil for none: on-device
    /// transcription is the route, a model is chosen and on disk, and no
    /// dictation is already loading it its own way.
    static func standbyTarget(
        onDeviceRoute: Bool,
        selectedModelID: String?,
        isDownloaded: (String) -> Bool,
        dictationInProgress: Bool
    ) -> String? {
        guard onDeviceRoute, !dictationInProgress,
              let id = selectedModelID, !id.isEmpty, isDownloaded(id)
        else { return nil }
        return id
    }
}

/// Who owns a model loaded for a standby window while, and after, it loads.
///
/// Two things go wrong without it. Re-arming during the load (a duration
/// change, the keyboard's switch twice) must not orphan the first load: that
/// one still finishes and installs the model, and its release timer has to
/// come from somewhere. And a release asked for mid-load — memory pressure, the
/// keyboard short of memory, the window ending — finds no engine to drop yet,
/// so it has to be remembered and applied the moment the load lands.
struct StandbyWarmUp: Equatable {
    enum Outcome: Equatable {
        /// Nothing of the warm-up's own is resident: it loaded nothing, or a
        /// dictation now owns the model and schedules its own release.
        case nothingToRelease
        /// A release was asked for while loading: drop it now.
        case releaseNow
        /// Keep it for `EngineWarmPolicy.standbyHold`, then drop it.
        case hold
    }

    private(set) var inFlight = false
    private(set) var releaseRequested = false

    /// Whether to start a load. False while one is already in flight: it stays
    /// the owner rather than being replaced by a caller that would find the
    /// model "already loading" and walk away.
    mutating func begin() -> Bool {
        guard !inFlight else { return false }
        inFlight = true
        releaseRequested = false
        return true
    }

    /// A release was asked for. Only remembered while a load is in flight;
    /// otherwise the release itself already did the work.
    mutating func noteReleaseRequest() {
        if inFlight { releaseRequested = true }
    }

    mutating func finish(loaded: Bool, dictationOwnsModel: Bool) -> Outcome {
        defer {
            inFlight = false
            releaseRequested = false
        }
        guard loaded, !dictationOwnsModel else { return .nothingToRelease }
        return releaseRequested ? .releaseNow : .hold
    }
}
