import Foundation
import Testing

/// The parts of in-keyboard Apple dictation that run without Apple's models,
/// which the simulator does not have.
struct AppleSpeechTests {
    /// Apple's models are regional: the iPhone's own regions are tried
    /// before a bare language code.
    @Test func aLanguageIsTriedInTheIPhonesRegionsFirst() {
        #expect(AppleSpeechCandidates.locales(
            for: "en", preferred: ["en-IN", "hi-IN"], current: Locale(identifier: "en_IN")
        ) == ["en-IN", "en"])
        #expect(AppleSpeechCandidates.locales(
            for: "en", preferred: ["fr-FR"], current: Locale(identifier: "en_US")
        ) == ["en-US", "en"])
        #expect(AppleSpeechCandidates.locales(
            for: "hi", preferred: ["en-IN", "hi-IN"], current: Locale(identifier: "en_IN")
        ) == ["hi-IN", "hi"])
    }

    @Test func automaticFollowsTheIPhonesLanguagesInOrder() {
        #expect(AppleSpeechCandidates.locales(
            for: "auto", preferred: ["de-DE", "en-GB"], current: Locale(identifier: "de_DE")
        ) == ["de-DE", "en-GB"])
    }

    @Test func resultsAreJoinedAsApplesWritesThem() {
        #expect(AppleSpeechSegments.joined(["Hello there.", " How are you?"]) == "Hello there. How are you?")
        #expect(AppleSpeechSegments.joined([]) == "")
        #expect(AppleSpeechSegments.joined(["  "]) == "")
    }

    /// Apple cuts Chinese at a pause and leaves the cut unpunctuated.
    @Test func aCutInChineseGetsAComma() {
        #expect(AppleSpeechSegments.joined(["其实我一直在想", "要不要换一份工作"]) == "其实我一直在想，要不要换一份工作")
        #expect(AppleSpeechSegments.joined(["今日はいい天気", "ですね"]) == "今日はいい天気、ですね")
        // A mark already there is left alone.
        #expect(AppleSpeechSegments.joined(["你好。", "再见"]) == "你好。再见")
    }

    @Test func appleSpeechTranscribesOnThisIPhone() {
        let apple = KeyboardDictation.AppleSpeech(language: "en") { _, _ in "" }
        #expect(KeyboardDictation.Engine.appleSpeech(apple).location == .onDevice)
    }
}

/// Apple as the third speech-to-text source, as the readiness card says it.
struct AppleSpeechSourceStatusTests {
    @Test func appleIsReadyOnlyWithItsModel() {
        var status = TranscriptionSourceStatus(
            selected: .onDevice, isOnDeviceReady: false,
            usesAppleSpeech: true, isAppleSpeechReady: true, appleSpeechLanguage: "English (India)"
        )
        // vocaphone's own model is irrelevant to it.
        #expect(status.isReady)
        #expect(status.title == "Apple speech recognition")
        #expect(status.readinessDetail == "Apple's English (India) model is on this iPhone.")
        #expect(status.attentionHeadline == nil)

        status.isAppleSpeechReady = false
        status.appleSpeechMessage = "Downloading Apple's English (India) speech model…"
        #expect(!status.isReady)
        #expect(status.readinessDetail == "Downloading Apple's English (India) speech model…")
        #expect(status.attentionHeadline == "Apple's speech model is not ready")
    }

    @Test func theOtherSourcesAreUnchanged() {
        let gateway = TranscriptionSourceStatus(selected: .gateway, isGatewayReady: true)
        #expect(gateway.isReady)
        #expect(gateway.title == "Your gateway")
    }
}
