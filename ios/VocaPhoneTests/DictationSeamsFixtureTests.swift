import Foundation
import Testing

/// `assets/dictation/seams.json`, which DictationSeamsFixtureTest.kt reads too,
/// so both apps join the windows of a long recording the same way.
struct DictationSeamsFixtureTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("assets/dictation")

    nonisolated(unsafe) static let document: [String: Any] = try! JSONSerialization.jsonObject(
        with: Data(contentsOf: root.appendingPathComponent("seams.json"))
    ) as! [String: Any]

    static func cases(_ name: String) -> [[String: Any]] { document[name] as? [[String: Any]] ?? [] }

    @Test func merge() {
        #expect(!Self.cases("merge").isEmpty)
        for c in Self.cases("merge") {
            let cut = c["cut"] as! String
            #expect(cut == "speech" || cut == "silence")
            let merged = SherpaTranscriptMerger.append(
                existing: c["existing"] as! String,
                next: c["next"] as! String,
                deduplicateOverlap: c["deduplicate"] as? Bool ?? true,
                cutInSpeech: cut == "speech",
                language: c["language"] as? String ?? ""
            )
            #expect(merged == c["expected"] as! String, "\(c["name"] as! String)")
        }
    }

    @Test func pause() {
        #expect(!Self.cases("pause").isEmpty)
        for c in Self.cases("pause") {
            let samples = Self.samples(c["segments"] as! [[Double]])
            let index = Int((c["at"] as! Double) * Double(SherpaLongAudio.sampleRate))
            #expect(
                SeamRepair.isPause(at: index, in: samples) == (c["expected"] as! Bool),
                "\(c["name"] as! String)"
            )
        }
    }

    /// Each `[seconds, amplitude]` segment as `amplitude * sin(n * 0.3)`, `n` counted from the start.
    static func samples(_ segments: [[Double]]) -> [Float] {
        var result: [Float] = []
        for segment in segments {
            let count = Int(segment[0] * Double(SherpaLongAudio.sampleRate))
            for _ in 0..<count {
                result.append(Float(segment[1] * sin(Double(result.count) * 0.3)))
            }
        }
        return result
    }
}
