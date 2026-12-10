import Foundation
import Observation

/// Gets Apple's speech model onto the iPhone when Apple is the speech-to-text
/// route (``AppleSpeechRoute``). Downloading is done here, by the system,
/// when vocaphone is open; the keyboard dictates in a language only once this
/// has marked it ready, and then only registers the model already here.
@MainActor
@Observable
final class AppleSpeechModels {
    enum Status: Equatable {
        /// Before iOS 26.
        case notSupported
        /// Apple is not the route.
        case idle
        case checking
        case downloading(language: String)
        case ready(language: String)
        /// Apple has no model for the dictation language on this iPhone.
        case unavailable
        case failed
    }

    static let shared = AppleSpeechModels()

    private(set) var status: Status = AppleSpeechRoute.isSupported ? .idle : .notSupported
    private var preparing: Task<Void, Never>?
    private var preparedFor: String?

    static var isNeeded: Bool { AppleSpeechRoute.isActive }

    var isReady: Bool {
        if case .ready = status { true } else { false }
    }

    /// The language name once known, for the readiness line.
    var languageName: String? {
        switch status {
        case let .ready(language), let .downloading(language): language
        default: nil
        }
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
        // A ready answer stands only while the keyboard still sees it: a
        // released reservation clears it there, and this checks again.
        let stillShared = !isReady || AppleSpeechRoute.isReady(language)
        if preparedFor == language, preparing != nil || (status.isSettled && stillShared) { return }
        preparing?.cancel()
        preparedFor = language
        status = .checking
        preparing = Task { [weak self] in
            await self?.run(language: language)
        }
    }

    @available(iOS 26, *)
    private func run(language requested: String) async {
        var language = requested
        defer { if preparedFor == language { preparing = nil } }
        // The language list Settings and the keyboard offer under Apple.
        let supported = await AppleSpeechLanguage.supportedLanguages()
        if !supported.isEmpty { AppleSpeechRoute.languages = supported }
        // Apple's list can rule out the stored language, which then falls
        // back to Automatic: prepare the one dictation will actually use.
        let effective = KeyboardPreferences.effectiveTranscriptionLanguage.rawValue
        if effective != language, !Task.isCancelled {
            language = effective
            preparedFor = effective
        }
        guard let resolved = await AppleSpeechLanguage.resolve(language) else {
            if !Task.isCancelled { settle(.unavailable, language: language, locale: nil) }
            return
        }
        let name = Locale.current.localizedString(forIdentifier: resolved.identifier) ?? resolved.identifier
        if await resolved.isInstalled() {
            if !Task.isCancelled { settle(.ready(language: name), language: language, locale: resolved.identifier) }
            return
        }
        guard !Task.isCancelled else { return }
        status = .downloading(language: name)
        do {
            try await resolved.install()
            guard !Task.isCancelled else { return }
            settle(await resolved.isInstalled() ? .ready(language: name) : .failed, language: language, locale: resolved.identifier)
        } catch AppleSpeechError.unsupported {
            if !Task.isCancelled { settle(.unavailable, language: language, locale: nil) }
        } catch {
            if !Task.isCancelled { settle(.failed, language: language, locale: nil) }
        }
    }

    /// Shows `status` and tells the keyboard whether it may dictate in
    /// `language` (``AppleSpeechRoute/isReady(_:)``).
    private func settle(_ status: Status, language: String, locale: String?) {
        self.status = status
        AppleSpeechRoute.setReady(language, locale: self.isReady ? locale : nil)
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
