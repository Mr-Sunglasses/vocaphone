import Foundation
import Testing

/// `assets/dictation/hallucinations.json`, which Android's
/// `HallucinationGuardTest` reads too.
struct HallucinationGuardTests {
    @Test func fixtures() {
        let cases = FinishingFixtures.cases("hallucinations.json", "filter")
        #expect(cases.count > 20)
        for c in cases {
            let text = c["text"] as! String
            let speech = HallucinationGuard.Speech(rawValue: c["speech"] as! String)!
            let language = c["language"] as? String ?? "auto"
            #expect(
                HallucinationGuard.filter(text, speech: speech, language: language) == c["expected"] as! String,
                "\(text) · \(speech) · \(language)"
            )
        }
    }

    @Test func keys() {
        let cases = FinishingFixtures.cases("hallucinations.json", "keys")
        #expect(!cases.isEmpty)
        for c in cases {
            #expect(HallucinationGuard.key(c["text"] as! String) == c["expected"] as! String)
        }
    }

    /// A stock phrase over a recording the detector found no speech in never
    /// reaches the field, whatever the style; one it found speech in always does.
    @Test func theFunnelDropsAStockPhraseOnlyOverUnconfirmedSpeech() {
        func finished(_ speech: HallucinationGuard.Speech, style: WritingStyle = .formal) -> String {
            DictatedTranscript.finished(
                "Thank you.", style: style, speech: speech, repairSpeech: true,
                numbersAsDigits: false, spokenEmoji: false, snippets: [], vocabulary: [], replacements: []
            )
        }
        #expect(finished(.unconfirmed) == "")
        #expect(finished(.unconfirmed, style: .raw) == "")
        #expect(finished(.confirmed) == "Thank you.")
        #expect(finished(.unchecked) == "Thank you.")
    }

    /// What the voice activity detector's answer means for the guard.
    @Test func detectorVerdicts() {
        #expect(HallucinationGuard.Speech(detectorRan: false, heardSpeech: false) == .unchecked)
        #expect(HallucinationGuard.Speech(detectorRan: true, heardSpeech: false) == .unconfirmed)
        #expect(HallucinationGuard.Speech(detectorRan: true, heardSpeech: true) == .confirmed)
    }

    /// Room tone alone, for a second or more, is positive evidence of
    /// silence; a short or quiet word in it is not, although it is under
    /// 250 ms and far below the detector's threshold.
    @Test func onlyNearSilenceIsUnconfirmed() {
        let rate = 16_000
        var room: [Float] = []
        for index in 0..<(rate * 2) { room.append(index % 2 == 0 ? 0.0005 : -0.0005) }
        #expect(SpeechActivity.isNearSilence(room))
        // 200 ms at about -46 dBFS: a whispered "bye".
        var word = room
        for index in rate..<(rate + rate / 5) {
            word[index] = 0.005 * sin(Float(index) * 2 * .pi * 220 / Float(rate))
        }
        #expect(!SpeechActivity.isNearSilence(word))
        // A reply said so softly it stays near the floor still reads as more
        // than the room: 400 ms, three times the room's level.
        var soft = room
        for index in rate..<(rate + rate * 2 / 5) { soft[index] = index % 2 == 0 ? 0.0015 : -0.0015 }
        #expect(!SpeechActivity.isNearSilence(soft))
        // A recording too short to tell: a tap that caught half a second.
        #expect(!SpeechActivity.isNearSilence(Array(room.prefix(rate / 2))))
        // A loud recording with nothing standing out is not silence either:
        // a fan, a car, a crowd.
        var noise: [Float] = []
        for index in 0..<(rate * 2) { noise.append(index % 2 == 0 ? 0.01 : -0.01) }
        #expect(!SpeechActivity.isNearSilence(noise))
        // A click (20 ms) is not a word.
        var click = room
        for index in rate..<(rate + rate / 50) { click[index] = index % 2 == 0 ? 0.0015 : -0.0015 }
        #expect(SpeechActivity.isNearSilence(click))
    }
}
