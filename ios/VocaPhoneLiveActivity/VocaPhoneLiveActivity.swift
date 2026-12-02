import ActivityKit
import SwiftUI
import WidgetKit

@main
struct VocaPhoneWidgetBundle: WidgetBundle {
    var body: some Widget {
        VocaPhoneRecordingActivity()
    }
}

/// The Lock Screen and Dynamic Island presentations.
///
/// The one thing this surface must never do is imply that vocaphone is
/// recording when it is not. Quick Dictation's standby lights the same iOS
/// microphone indicator as a real capture, so standby is drawn in the neutral
/// brand treatment with the word "standby", and only an actual capture is red.
/// Recording also stops looking like recording the moment capture ends, even
/// though uploading and transcribing continue after it.
struct VocaPhoneRecordingActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VocaPhoneActivityAttributes.self) { context in
            HStack(spacing: 14) {
                VocaPhoneLogo(size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text("vocaphone")
                        .font(.headline)
                    HStack(spacing: 5) {
                        Image(systemName: symbolName(for: context.state.effectivePhase))
                            .font(.caption)
                            .foregroundStyle(tint(for: context.state.effectivePhase))
                            .accessibilityHidden(true)
                        Text(context.state.status)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if context.state.canFinish {
                        ElapsedTimer(since: recordingStart(context))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                actionButton(
                    for: context.state,
                    fallbackSessionID: context.attributes.sessionID
                )
            }
            .padding()
            .activityBackgroundTint(Color(uiColor: .secondarySystemBackground))
            .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VocaPhoneLogo(size: 28)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.status)
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.canFinish {
                        ElapsedTimer(since: recordingStart(context))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.vocaRecording)
                            .multilineTextAlignment(.trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    expandedAction(
                        for: context.state,
                        fallbackSessionID: context.attributes.sessionID
                    )
                }
            } compactLeading: {
                VocaPhoneLogo(size: 18)
            } compactTrailing: {
                // While recording, the island's always-visible half carries the
                // elapsed time instead of "REC": the red tint already says
                // recording, and the time is what the speaker glances for.
                if context.state.effectivePhase == .recording {
                    ElapsedTimer(since: recordingStart(context))
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(tint(for: .recording))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 44)
                        .accessibilityLabel(compactAccessibilityLabel(for: context.state))
                } else {
                    Text(compactLabel(for: context.state.effectivePhase))
                        .font(.caption2.bold())
                        .foregroundStyle(tint(for: context.state.effectivePhase))
                        .accessibilityLabel(compactAccessibilityLabel(for: context.state))
                }
            } minimal: {
                VocaPhoneLogo(size: 18)
            }
        }
    }

    /// When this capture began. Standby has its own start; a recording carries
    /// the moment it left standby in the content state.
    private func recordingStart(
        _ context: ActivityViewContext<VocaPhoneActivityAttributes>
    ) -> Date {
        context.state.startedAt ?? context.attributes.startedAt
    }

    @ViewBuilder
    private func actionButton(
        for state: VocaPhoneActivityAttributes.ContentState,
        fallbackSessionID: String
    ) -> some View {
        if state.canFinish {
            let sessionID = state.sessionID ?? fallbackSessionID
            HStack(spacing: 8) {
                Button(intent: CancelRecordingIntent(sessionID: sessionID)) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
                .accessibilityLabel("Cancel recording")
                Button(intent: FinishRecordingIntent(sessionID: sessionID)) {
                    Label("Finish", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.vocaRecording)
            }
        } else if state.effectivePhase == .standby {
            Button(intent: StopQuickDictationIntent()) {
                Label("Pause", systemImage: "mic.slash.fill")
            }
            .buttonStyle(.bordered)
            .tint(.brand)
        }
    }

    @ViewBuilder
    private func expandedAction(
        for state: VocaPhoneActivityAttributes.ContentState,
        fallbackSessionID: String
    ) -> some View {
        if state.canFinish {
            let sessionID = state.sessionID ?? fallbackSessionID
            HStack(spacing: 8) {
                Button(intent: CancelRecordingIntent(sessionID: sessionID)) {
                    Label("Cancel", systemImage: "xmark")
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
                Button(intent: FinishRecordingIntent(sessionID: sessionID)) {
                    Label("Finish recording", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.vocaRecording)
            }
        } else if state.effectivePhase == .standby {
            // "Pause", not "Turn off": this button ends the current window and
            // nothing else. Reopening vocaphone arms a new one.
            Button(intent: StopQuickDictationIntent()) {
                Label("Pause Quick Dictation", systemImage: "mic.slash.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.brand)
        }
    }

    /// The same semantic roles the keyboard and the app use. Standby is
    /// deliberately *not* red.
    private func tint(
        for phase: VocaPhoneActivityAttributes.ContentState.Phase
    ) -> Color {
        switch phase {
        case .standby: .brand
        case .recording: .vocaRecording
        case .processing: .vocaWarning
        case .finished: .brand
        }
    }

    private func symbolName(
        for phase: VocaPhoneActivityAttributes.ContentState.Phase
    ) -> String {
        switch phase {
        case .standby: "mic.badge.plus"
        case .recording: "record.circle"
        case .processing: "clock"
        case .finished: "checkmark.circle.fill"
        }
    }

    /// What the compact trailing region means, in words. "•••" has no name,
    /// so VoiceOver read three bullets; the status is the honest answer.
    private func compactAccessibilityLabel(
        for state: VocaPhoneActivityAttributes.ContentState
    ) -> String {
        switch state.effectivePhase {
        case .standby: "Quick Dictation on standby"
        case .recording: "Recording"
        case .processing, .finished: state.status
        }
    }

    private func compactLabel(
        for phase: VocaPhoneActivityAttributes.ContentState.Phase
    ) -> String {
        switch phase {
        case .standby: "READY"
        case .recording: "REC"
        case .processing: "•••"
        case .finished: "DONE"
        }
    }
}

/// A count-up clock the system ticks by itself, so the activity is never
/// updated once a second to move it.
private struct ElapsedTimer: View {
    let since: Date

    var body: some View {
        Text(timerInterval: since...Date.distantFuture, countsDown: false)
    }
}

private struct VocaPhoneLogo: View {
    let size: CGFloat

    var body: some View {
        Image("VocaPhoneLogo")
            .resizable()
            .renderingMode(.template)
            .foregroundStyle(Color.brand)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityLabel("vocaphone")
    }
}

#if DEBUG

// MARK: - Previews

// The Lock Screen and the Dynamic Island are the two surfaces that cannot be
// reached from the app at all: seeing one meant starting a real dictation and
// locking the phone. All four phases are here, plus the two end states —
// including a failed one, which names its reason.

private let previewAttributes = VocaPhoneActivityAttributes(
    sessionID: "preview-session",
    startedAt: Date(timeIntervalSinceNow: -42)
)

private extension VocaPhoneActivityAttributes.ContentState {
    /// Armed, not recording. iOS lights the same microphone indicator either
    /// way, so this is the state that must never read as a capture.
    static let standby = VocaPhoneActivityAttributes.ContentState(
        status: "Quick Dictation on standby",
        canFinish: false,
        phase: .standby
    )

    static let recording = VocaPhoneActivityAttributes.ContentState(
        status: "Recording",
        canFinish: true,
        phase: .recording,
        sessionID: "preview-session",
        startedAt: Date(timeIntervalSinceNow: -42)
    )

    static let processing = VocaPhoneActivityAttributes.ContentState(
        status: "Transcribing on your gateway",
        canFinish: false,
        phase: .processing
    )

    static let finished = VocaPhoneActivityAttributes.ContentState(
        status: "Transcript ready",
        canFinish: false,
        phase: .finished
    )

    static let failed = VocaPhoneActivityAttributes.ContentState(
        status: "Gateway unreachable · recording kept",
        canFinish: false,
        phase: .processing
    )

    /// The longest status the app produces, against the tightest budget on the
    /// Lock Screen.
    static let longStatus = VocaPhoneActivityAttributes.ContentState(
        status: "Transcribing on this iPhone — no audio leaves the device",
        canFinish: false,
        phase: .processing
    )
}

#Preview("Live Activity — Lock Screen", as: .content, using: previewAttributes) {
    VocaPhoneRecordingActivity()
} contentStates: {
    VocaPhoneActivityAttributes.ContentState.standby
    VocaPhoneActivityAttributes.ContentState.recording
    VocaPhoneActivityAttributes.ContentState.processing
    VocaPhoneActivityAttributes.ContentState.finished
    VocaPhoneActivityAttributes.ContentState.failed
    VocaPhoneActivityAttributes.ContentState.longStatus
}

#Preview(
    "Live Activity — expanded",
    as: .dynamicIsland(.expanded),
    using: previewAttributes
) {
    VocaPhoneRecordingActivity()
} contentStates: {
    VocaPhoneActivityAttributes.ContentState.standby
    VocaPhoneActivityAttributes.ContentState.recording
    VocaPhoneActivityAttributes.ContentState.processing
    VocaPhoneActivityAttributes.ContentState.finished
}

/// The compact trailing region is where `"•••"` lives; it is read out as the status.
#Preview(
    "Live Activity — compact",
    as: .dynamicIsland(.compact),
    using: previewAttributes
) {
    VocaPhoneRecordingActivity()
} contentStates: {
    VocaPhoneActivityAttributes.ContentState.standby
    VocaPhoneActivityAttributes.ContentState.recording
    VocaPhoneActivityAttributes.ContentState.processing
    VocaPhoneActivityAttributes.ContentState.finished
}

#Preview(
    "Live Activity — minimal",
    as: .dynamicIsland(.minimal),
    using: previewAttributes
) {
    VocaPhoneRecordingActivity()
} contentStates: {
    VocaPhoneActivityAttributes.ContentState.recording
    VocaPhoneActivityAttributes.ContentState.processing
}
#endif
