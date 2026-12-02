import Testing

struct EngineWarmPolicyTests {
    private let megabyte: Int64 = 1024 * 1024

    @Test func warmsWithRoomForTheModelAndHeadroom() {
        #expect(EngineWarmPolicy.hasRoom(
            availableBytes: UInt64(2048 * megabyte),
            modelBytes: 670 * megabyte
        ))
    }

    @Test func declinesWhenTheModelWouldEatTheHeadroom() {
        // 1 GB free, 670 MB model: loads, but leaves the keyboard next to
        // nothing. A dictation would still load it; a guess must not.
        #expect(!EngineWarmPolicy.hasRoom(
            availableBytes: UInt64(1024 * megabyte),
            modelBytes: 670 * megabyte
        ))
    }

    @Test func countsTheEngineItWouldReplace() {
        // The resident model is released before the next one is built.
        #expect(EngineWarmPolicy.hasRoom(
            availableBytes: UInt64(700 * megabyte),
            modelBytes: 670 * megabyte,
            residentBytes: 600 * megabyte
        ))
    }

    @Test func unknownMemoryIsNotAReasonToRefuse() {
        // `os_proc_available_memory` reports zero where it has no answer, the
        // simulator among them.
        #expect(EngineWarmPolicy.hasRoom(availableBytes: 0, modelBytes: 1600 * megabyte))
    }

    @Test func warmsOnlyOnThePagesThatLeadToTryDictating() {
        let warmed = OnboardingStage.allCases.filter(OnboardingPresentation.warmsSelectedModel(on:))
        #expect(warmed == [.microphone, .keyboard, .keyboardSwitch, .practice])
    }

    // MARK: - Warming when Quick Dictation arms

    @Test func standbyLoadsTheSelectedDownloadedModel() {
        #expect(EngineWarmPolicy.standbyTarget(
            onDeviceRoute: true, selectedModelID: "parakeet", isDownloaded: { $0 == "parakeet" },
            dictationInProgress: false
        ) == "parakeet")
    }

    @Test func standbyLoadsNothingOnTheGatewayRoute() {
        // The gateway transcribes; a local model here is memory for nothing.
        #expect(EngineWarmPolicy.standbyTarget(
            onDeviceRoute: false, selectedModelID: "parakeet", isDownloaded: { _ in true },
            dictationInProgress: false
        ) == nil)
    }

    @Test func standbyLoadsNothingWithoutAModelOnDisk() {
        #expect(EngineWarmPolicy.standbyTarget(
            onDeviceRoute: true, selectedModelID: nil, isDownloaded: { _ in true },
            dictationInProgress: false
        ) == nil)
        #expect(EngineWarmPolicy.standbyTarget(
            onDeviceRoute: true, selectedModelID: "", isDownloaded: { _ in true },
            dictationInProgress: false
        ) == nil)
        #expect(EngineWarmPolicy.standbyTarget(
            onDeviceRoute: true, selectedModelID: "parakeet", isDownloaded: { _ in false },
            dictationInProgress: false
        ) == nil)
    }

    @Test func standbyLeavesADictationToLoadItsOwnModel() {
        // A dictation builds the engine beside the recording; a second load
        // racing it would only cost memory.
        #expect(EngineWarmPolicy.standbyTarget(
            onDeviceRoute: true, selectedModelID: "parakeet", isDownloaded: { _ in true },
            dictationInProgress: true
        ) == nil)
    }

    @Test func aStandbyWarmUpIsHeldForMinutesNotTheWholeWindow() {
        // Quick Dictation windows run for hours; holding the model for one of
        // them is what took the app to its memory limit before.
        #expect(EngineWarmPolicy.standbyHold >= .seconds(60))
        #expect(EngineWarmPolicy.standbyHold <= .seconds(5 * 60))
    }

    // MARK: - Who releases a standby load

    @Test func aStandbyLoadIsHeldThenReleased() {
        var warmUp = StandbyWarmUp()
        let r1 = warmUp.begin()
        #expect(r1)
        let r2 = warmUp.finish(loaded: true, dictationOwnsModel: false)
        #expect(r2 == .hold)
    }

    @Test func reArmingMidLoadKeepsTheFirstLoadAsOwner() {
        // A duration change re-arms while the model is still building. The
        // second arm must not start (or cancel) anything: the first load is
        // the one that installs the model and must schedule its release.
        var warmUp = StandbyWarmUp()
        let r3 = warmUp.begin()
        #expect(r3)
        let r4 = warmUp.begin()
        #expect(!r4)
        let r5 = warmUp.finish(loaded: true, dictationOwnsModel: false)
        #expect(r5 == .hold)
        // And once it has finished, the next window may warm again.
        let r6 = warmUp.begin()
        #expect(r6)
    }

    @Test func aReleaseAskedForMidLoadIsAppliedWhenTheLoadLands() {
        // Memory pressure or the window ending finds no engine yet; the load
        // must not then keep the model for another three minutes.
        var warmUp = StandbyWarmUp()
        let r7 = warmUp.begin()
        #expect(r7)
        warmUp.noteReleaseRequest()
        let r8 = warmUp.finish(loaded: true, dictationOwnsModel: false)
        #expect(r8 == .releaseNow)
    }

    @Test func aReleaseOutsideALoadIsNotCarriedIntoTheNextOne() {
        var warmUp = StandbyWarmUp()
        warmUp.noteReleaseRequest()
        let r9 = warmUp.begin()
        #expect(r9)
        let r10 = warmUp.finish(loaded: true, dictationOwnsModel: false)
        #expect(r10 == .hold)
    }

    @Test func aDictationThatTookTheModelOwnsItsRelease() {
        var warmUp = StandbyWarmUp()
        let r11 = warmUp.begin()
        #expect(r11)
        warmUp.noteReleaseRequest()
        let r12 = warmUp.finish(loaded: true, dictationOwnsModel: true)
        #expect(r12 == .nothingToRelease)
    }

    @Test func aLoadThatLoadedNothingHasNothingToRelease() {
        var warmUp = StandbyWarmUp()
        let r13 = warmUp.begin()
        #expect(r13)
        let r14 = warmUp.finish(loaded: false, dictationOwnsModel: false)
        #expect(r14 == .nothingToRelease)
    }

    // MARK: - Every way a dictation ends releases the model

    @Test func everyWayADictationEndsSchedulesARelease() {
        // Starting a dictation cancels any pending release. A cancelled or
        // abandoned one used to schedule nothing, so a model warmed for
        // standby stayed for the rest of the window.
        for end in EngineWarmPolicy.SessionEnd.allCases {
            let delay = EngineWarmPolicy.release(after: end)
            #expect(delay > .zero, "\(end)")
            #expect(delay <= EngineWarmPolicy.idleRelease, "\(end)")
        }
    }

    @Test func aCancelledDictationKeepsTheModelNoLongerThanAFinishedOne() {
        #expect(
            EngineWarmPolicy.release(after: .canceled)
                == EngineWarmPolicy.release(after: .pipelineFinished)
        )
    }

    @Test func aDictationTheKeyboardEndsKeepsTheModelNoLongerThanAFinishedOne() {
        // A keyboard cancel or expiry cancels the pipeline before its end can
        // schedule the release; the teardown schedules it instead.
        #expect(
            EngineWarmPolicy.release(after: .endedByKeyboard)
                == EngineWarmPolicy.release(after: .pipelineFinished)
        )
    }

    @Test func aWaitingRecordDoesNotHoldTheEngines() {
        // Nothing running: a record left ready to insert or failed-recoverable
        // after a relaunch is no reason to keep a standby-warmed model.
        #expect(EngineWarmPolicy.enginesIdle(pipelineRunning: false, recording: false, starting: false))
    }

    @Test func workInFlightHoldsTheEngines() {
        #expect(!EngineWarmPolicy.enginesIdle(pipelineRunning: true, recording: false, starting: false))
        #expect(!EngineWarmPolicy.enginesIdle(pipelineRunning: false, recording: true, starting: false))
        #expect(!EngineWarmPolicy.enginesIdle(pipelineRunning: false, recording: false, starting: true))
    }
}
