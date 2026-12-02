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
}
