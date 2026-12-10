import Foundation
import Observation

/// Gets Apple's speech model onto the iPhone for the keyboard
/// (``KeyboardAppleSpeech``). The keyboard only checks whether the model is
/// there; downloading is done here, by the system, when vocaphone is open.
@MainActor
@Observable
final class AppleSpeechModels {
    enum Status: Equatable {
        /// Before iOS 26.
        case notSupported
        /// Turned off, or not needed: the keyboard records for the gateway.
        case idle
        case checking
        case downloading(language: String)
        case ready(language: String)
        /// Apple has no model for the dictation language on this iPhone.
        case unavailable
        case failed
    }

    static let shared = AppleSpeechModels()

    private(set) var status: Status = KeyboardAppleSpeech.isSupported ? .idle : .notSupported
    private var preparing: Task<Void, Never>?
    private var preparedFor: String?

    /// Whether the keyboard would use Apple's model: on, and no gateway the
    /// keyboard can record for. Mirrors `KeyboardDictation.appleSpeech`.
    static var isNeeded: Bool {
        KeyboardAppleSpeech.enabled
            && (LocalTranscriptionPreferences.enabled || KeyboardGatewayAccess.baseURL == nil)
    }

    /// Checks the model for the current dictation language and downloads it
    /// if it is missing. Cheap when it is already there; safe to call on
    /// every return to the foreground.
    func prepare() {
        guard #available(iOS 26, *) else { return }
        guard Self.isNeeded else {
            preparing?.cancel()
            preparing = nil
            preparedFor = nil
            status = .idle
            return
        }
        let language = KeyboardPreferences.effectiveTranscriptionLanguage.rawValue
        if preparedFor == language, preparing != nil || status.isSettled { return }
        preparing?.cancel()
        preparedFor = language
        status = .checking
        preparing = Task { [weak self] in
            await self?.run(language: language)
        }
    }

    @available(iOS 26, *)
    private func run(language: String) async {
        defer { if preparedFor == language { preparing = nil } }
        guard let resolved = await AppleSpeechLanguage.resolve(language) else {
            if !Task.isCancelled { status = .unavailable }
            return
        }
        let name = Locale.current.localizedString(forIdentifier: resolved.identifier) ?? resolved.identifier
        if await resolved.isInstalled() {
            if !Task.isCancelled { status = .ready(language: name) }
            return
        }
        guard !Task.isCancelled else { return }
        status = .downloading(language: name)
        do {
            try await resolved.install()
            guard !Task.isCancelled else { return }
            status = await resolved.isInstalled() ? .ready(language: name) : .failed
        } catch AppleSpeechError.unsupported {
            if !Task.isCancelled { status = .unavailable }
        } catch {
            if !Task.isCancelled { status = .failed }
        }
    }
}

extension AppleSpeechModels.Status {
    /// An answer that stays true until the language or the setting changes.
    fileprivate var isSettled: Bool {
        switch self {
        case .ready, .unavailable: true
        case .notSupported, .idle, .checking, .downloading, .failed: false
        }
    }

    /// One line under the setting.
    var summary: String? {
        switch self {
        case .notSupported: "Needs iOS 26 or later."
        case .idle: nil
        case .checking: "Checking Apple's speech model…"
        case let .downloading(language): "Downloading Apple's \(language) speech model…"
        case let .ready(language): "Apple's \(language) speech model is ready."
        case .unavailable: "Apple has no speech model for your dictation language on this iPhone."
        case .failed: "Apple's speech model couldn't be downloaded. vocaphone will try again next time it opens."
        }
    }
}
