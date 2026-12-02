import Foundation

/// The transcript-finishing fixtures under `assets/dictation/`, read from the
/// repository. The same files back the Kotlin tests (`FinishingFixtures.kt`),
/// so both apps finish a dictation the same way.
enum FinishingFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("assets/dictation")

    /// The cases in section `name` of `assets/dictation/<file>`.
    static func cases(_ file: String, _ name: String) -> [[String: Any]] {
        let url = root.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url),
              let document = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        return document[name] as? [[String: Any]] ?? []
    }

    /// The strings in section `name` of `assets/dictation/<file>`.
    static func strings(_ file: String, _ name: String) -> [String] {
        let url = root.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url),
              let document = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        return document[name] as? [String] ?? []
    }
}
