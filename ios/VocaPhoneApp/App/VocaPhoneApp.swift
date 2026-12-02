import SwiftUI
import UIKit

/// UIKit delivers the completion handler for a background `URLSession` here.
/// The session delegate calls it only after all queued download events have
/// been handed back to the app.
final class ModelDownloadBackgroundEvents: @unchecked Sendable {
    static let shared = ModelDownloadBackgroundEvents()

    private final class HandlerBox: @unchecked Sendable {
        let handler: () -> Void

        init(_ handler: @escaping () -> Void) {
            self.handler = handler
        }
    }

    private let lock = NSLock()
    private var handlers: [String: HandlerBox] = [:]

    private init() {}

    func register(identifier: String, completion: @escaping () -> Void) {
        lock.lock()
        handlers[identifier] = HandlerBox(completion)
        lock.unlock()
    }

    func finish(identifier: String) {
        lock.lock()
        let handler = handlers.removeValue(forKey: identifier)
        lock.unlock()
        guard let handler else { return }
        DispatchQueue.main.async {
            handler.handler()
        }
    }
}

final class VocaPhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == LocalModelManager.backgroundDownloadSessionIdentifier else {
            completionHandler()
            return
        }
        ModelDownloadBackgroundEvents.shared.register(
            identifier: identifier,
            completion: completionHandler
        )
    }
}

@main
struct VocaPhoneApp: App {
    @UIApplicationDelegateAdaptor(VocaPhoneAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var coordinator = RecordingCoordinator()
    @State private var isShowingSettings = false
    @State private var isShowingQuickDictationReturnGuide = false

    var body: some Scene {
        WindowGroup {
            ContentView(
                isShowingSettings: $isShowingSettings,
                isShowingQuickDictationReturnGuide: $isShowingQuickDictationReturnGuide
            )
                .environment(coordinator)
                .tint(.brand)
                // The screen sleeping mid-dictation in the app ended it
                // (#403). Off again the moment the session is not busy.
                .onChange(of: coordinator.activeRecord?.state.keepsScreenOn == true, initial: true) { _, keep in
                    UIApplication.shared.isIdleTimerDisabled = keep
                }
                .onOpenURL { url in
                    // A voice message or audio file shared or opened with
                    // vocaphone: transcribe it with the user's own route.
                    if url.isFileURL {
                        isShowingQuickDictationReturnGuide = false
                        isShowingSettings = false
                        coordinator.writingCheckRequest = nil
                        coordinator.openSharedAudio(url)
                        return
                    }
                    guard url.scheme == AppConfiguration.urlScheme else {
                        coordinator.handleDeepLink(url)
                        return
                    }
                    switch url.host {
                    case "settings":
                        isShowingQuickDictationReturnGuide = false
                        isShowingSettings = true
                    case "writing":
                        // The keyboard's "Open app": its text, handed over
                        // through the App Group, in the Writing check screen.
                        isShowingQuickDictationReturnGuide = false
                        isShowingSettings = false
                        coordinator.openWritingCheck(text: SharedStore.shared.takeWritingDraft())
                    case "voice-model":
                        // The keyboard's language switch reached a favourite
                        // whose model is missing: Voice model lists the
                        // favourites with that download.
                        isShowingQuickDictationReturnGuide = false
                        isShowingSettings = false
                        coordinator.voiceModelRequested = true
                    case "home":
                        // The keyboard's "Voice model needed": Home is where
                        // the missing model is offered for download, so
                        // nothing may be left covering it.
                        isShowingQuickDictationReturnGuide = false
                        isShowingSettings = false
                    case "ready":
                        isShowingSettings = false
                        isShowingQuickDictationReturnGuide = true
                        // Foregrounding the app is the only supported way for
                        // its process to own the microphone. If permission has
                        // not been granted yet, this presents the real system
                        // request here rather than pretending the keyboard can
                        // record by itself.
                        // The keyboard's VocaPhone switch turned on: a launch,
                        // arming the usual window with the saved duration. It
                        // also has to leave Quick Dictation enabled — a window
                        // armed around a disabled setting works once, then every
                        // later launch from Start comes up with no window at all.
                        coordinator.setQuickDictationEnabled(true)
                    default:
                        coordinator.handleDeepLink(url)
                    }
                }
                .onAppear {
#if DEBUG
                    DiagnosticLog.mirrorForDeviceTransfer()
                    DiagnosticLog.mirrorKeyboardTraceForDeviceTransfer()
#endif
                    // What is true, not what is hoped. `onAppear` also runs
                    // for a launch iOS makes in the background, and a flag
                    // written "on screen" there stays that way until the next
                    // activation — marking every dictation from another app as
                    // vocaphone's own, which skips the swipe-back screen.
                    KeyboardPreferences.containingAppIsForeground =
                        UIApplication.shared.applicationState == .active
                    KeyboardPreferences.migrateTypingHapticsIfNeeded()
                    KeyboardPreferences.removeRetiredEmojiRecents()
                    KeyboardPreferences.markQuickDictationRecoveryOfferIfNeeded()
                    // Text the keyboard's "Open app" left behind and nobody
                    // took. A fresh one is this launch's, and is left for it.
                    SharedStore.shared.removeExpiredWritingDraft()
                    // Spellings the keyboard learned from the user's fixes
                    // while the app was away: pairs only.
                    CorrectionLearningPreferences.collectFromKeyboard()
                    Telemetry.shared.appFirstOpen()
                    // Started once here rather than lazily from the setup card:
                    // the first path update has to have landed by the time that
                    // card decides whether to warn about a 670 MB download.
                    NetworkConditions.shared.start()
                    // Off the main thread, because parsing 3,477 rows is not
                    // worth a frame at launch — and off the first transcript,
                    // which is where the cost sat otherwise. The keyboard needs
                    // no equivalent: its typing strip reads the same table
                    // long before anyone dictates.
                    Task.detached(priority: .utility) { EmojiTable.warmUp() }
                    // The same reasoning, for the megabyte of Chinese tables,
                    // and only for someone who will use them.
                    if KeyboardPreferences.chineseScript != .unchanged {
                        TraditionalChinese.warm()
                    }
                }
                // The heartbeat behind `containingAppIsForeground`. See
                // `containingAppIsVerifiablyForeground`.
                .task(id: scenePhase == .active) {
                    while scenePhase == .active, !Task.isCancelled {
                        KeyboardPreferences.stampContainingAppForeground()
                        try? await Task.sleep(for: .seconds(2))
                    }
                }
                .onChange(of: scenePhase) { _, phase in
#if DEBUG
                    DiagnosticLog.mirrorForDeviceTransfer()
                    DiagnosticLog.mirrorKeyboardTraceForDeviceTransfer()
#endif
                    KeyboardPreferences.containingAppIsForeground = phase == .active
                    // A Full Access deep link usually lands mid-launch, when
                    // iOS ignores the Settings URL. This is the first moment it
                    // will not.
                    if phase == .active {
                        coordinator.openSystemSettingsIfPossible()
                        // Keyboards can only be added or removed in Settings,
                        // so coming back is the one moment the model
                        // recommendations can legitimately change.
                        KeyboardInputLanguages.refresh()
                        CorrectionLearningPreferences.collectFromKeyboard()
                    }
                    guard phase == .active else {
                        // The queue is in memory and does not survive the
                        // process, so backgrounding is the only moment a flush
                        // reliably has something to send. A deferred background
                        // task would usually wake to an empty queue.
                        Task { await Telemetry.shared.flush() }
                        if phase == .background {
                            // Hands any in-flight model download to the
                            // background session, which is the only one the
                            // system keeps running once we are suspended.
                            LocalModelManager.enterBackground()
                        }
                        return
                    }
                    // A pause taken from the Live Activity ends here: coming
                    // back to vocaphone is the "turn it back on" gesture, and
                    // the alternative is a user hunting through Settings for a
                    // switch they never knowingly flipped.
                    coordinator.endQuickDictationPause()
                    Task {
                        await coordinator.recoverRecentSession()
                        coordinator.prepareQuickDictationIfEnabled()
                    }
                }
        }
    }
}
