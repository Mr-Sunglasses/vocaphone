import SwiftUI

/// A voice message or audio file opened in vocaphone, as text: progress while
/// it is read and transcribed, then the transcript with Copy, Share and Save.
struct SharedAudioView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var transcription: SharedAudioTranscription

    init(request: SharedAudioRequest, coordinator: RecordingCoordinator) {
        _transcription = State(initialValue: SharedAudioTranscription(request: request, coordinator: coordinator))
    }

    var body: some View {
        List {
            switch transcription.phase {
            case let .reading(fraction):
                progress("Reading the recording…", fraction: fraction)
            case let .transcribing(onGateway):
                progress(
                    transcription.loadingMessage
                        ?? (onGateway ? "Transcribing on your gateway…" : "Transcribing on this iPhone…"),
                    fraction: nil
                )
            case let .failed(message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.vocaError)
                }
            case .done:
                Section {
                    Text(transcription.transcript)
                        .textSelection(.enabled)
                } footer: {
                    Text(
                        transcription.onGateway
                            ? "Transcribed by your gateway. vocaphone kept no copy of the audio."
                            : "Transcribed on this iPhone. vocaphone kept no copy of the audio."
                    )
                }
                Section {
                    VocaCopyButton(title: "Copy", value: transcription.transcript)
                    ShareLink(item: transcription.transcript) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        transcription.save()
                    } label: {
                        Label(
                            transcription.saved ? "Saved to History" : "Save to History",
                            systemImage: transcription.saved ? "checkmark" : "clock.arrow.circlepath"
                        )
                    }
                    .disabled(transcription.saved)
                }
            }
        }
        .navigationTitle("Transcribe audio")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .task { transcription.start() }
        .onDisappear { transcription.cancel() }
    }

    private func progress(_ title: String, fraction: Double?) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                if let fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                }
            }
            .padding(.vertical, 4)
        } footer: {
            Text("Long recordings take a while. Keep this screen open until the text appears.")
        }
    }
}
