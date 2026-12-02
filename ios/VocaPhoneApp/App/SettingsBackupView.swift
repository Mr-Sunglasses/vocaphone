import SwiftUI
import UniformTypeIdentifiers

/// "Export settings" and "Import settings". The person picks where the file
/// is saved and which file is opened, through the system's own file browser:
/// nothing is written anywhere they did not choose, and nothing goes over the
/// network. See ``SettingsBackup`` for what the file holds and never holds.
struct SettingsBackupView: View {
    @Environment(RecordingCoordinator.self) private var coordinator
    @State private var exportDocument: SettingsBackupDocument?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var outcome: Outcome?
    @State private var isWorking = false

    private enum Outcome {
        case exported
        case imported(SettingsRestore.Report)
        case failed(String)
    }

    var body: some View {
        List {
            Section {
                Button("Export Settings") { export() }
                    .disabled(isWorking)
                Button("Import Settings") { isImporting = true }
                    .disabled(isWorking)
            } footer: {
                Text(
                    "One file with your custom words, learned words, replacements, snippets and "
                        + "settings. It never holds your gateway address or token, transcripts or "
                        + "recordings, and voice models are downloaded again. Import adds to what this "
                        + "iPhone has and replaces the settings the file names. The file also opens in "
                        + "vocaphone for Android."
                )
            }

            switch outcome {
            case nil:
                EmptyView()
            case .exported:
                Section { Text("Settings exported.") }
            case .failed(let message):
                Section { Text(message).foregroundStyle(.red) }
            case .imported(let report):
                importedSection(report)
            }
        }
        .navigationTitle("Export and Import")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .json,
            defaultFilename: Self.defaultFilename()
        ) { result in
            switch result {
            case .success: outcome = .exported
            case .failure(let error as CocoaError) where error.code == .userCancelled: break
            case .failure: outcome = .failed("The settings file could not be saved there. Try another place.")
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json, .plainText, .data]
        ) { result in
            guard case .success(let url) = result else { return }
            importFile(at: url)
        }
    }

    @ViewBuilder
    private func importedSection(_ report: SettingsRestore.Report) -> some View {
        Section("Imported") {
            Text(report.summary)
            switch report.model {
            case .selected(let id) where !coordinator.localModels.isDownloaded(id):
                NavigationLink {
                    TranscriptionSettingsView()
                } label: {
                    LabeledContent(
                        "Download \(LocalModelCatalog.descriptor(for: id)?.plain.title ?? id)",
                        value: "Not on this iPhone yet"
                    )
                }
            case .unavailable:
                NavigationLink {
                    TranscriptionSettingsView()
                } label: {
                    LabeledContent("Choose a voice model", value: "The file's model is not offered here")
                }
            case .gateway:
                Text("Voice model unchanged: the file came from a phone that used a gateway. Set yours up in Voice model.")
                    .foregroundStyle(.secondary)
            case .selected, .none:
                EmptyView()
            }
        }
    }

    private func export() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard let defaults = KeyboardPreferences.defaults else {
            outcome = .failed("Settings could not be read.")
            return
        }
        let backup = SettingsRestore.export(
            defaults: defaults,
            learned: LearnedWordStore().snapshot(),
            appVersion: version
        )
        do {
            exportDocument = SettingsBackupDocument(data: try backup.encodedForExport())
            isExporting = true
        } catch {
            outcome = .failed(SettingsBackup.Failure.tooLargeToExport.errorDescription ?? "")
        }
    }

    /// Reading the file (a cloud provider may download it first), decoding it
    /// and merging the learned words all happen off the main thread; only the
    /// result comes back to the page.
    private func importFile(at url: URL) {
        isWorking = true
        let standbyBefore = SettingsRestore.Standby.stored
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Self.restore(from: url)
            }.value
            isWorking = false
            switch result {
            case .success(let report):
                applyImportedSettings(standbyBefore: standbyBefore)
                outcome = .imported(report)
            case .failure(let failure as SettingsBackup.Failure):
                // A failed learned-word save comes after the settings were
                // written: what they switch off (Quick Dictation's microphone,
                // clipboard history) must still be switched off now.
                if failure.settingsWereWritten { applyImportedSettings(standbyBefore: standbyBefore) }
                outcome = .failed(failure.errorDescription ?? "That file could not be read.")
            case .failure:
                outcome = .failed("That file could not be read.")
            }
        }
    }

    /// What changing these settings in Settings would also have done, for the
    /// settings the import wrote.
    private func applyImportedSettings(standbyBefore: SettingsRestore.Standby) {
        NotificationCenter.default.post(name: CorrectionLearningPreferences.didChange, object: nil)
        applyStandby(from: standbyBefore)
        coordinator.enforceClipboardHistory()
        coordinator.refreshSetupStatus()
    }

    /// Hands a Quick Dictation change the file made to the coordinator, the
    /// same calls the Settings switch and picker make.
    private func applyStandby(from before: SettingsRestore.Standby) {
        switch SettingsRestore.Standby.change(from: before, to: .stored) {
        case .none: break
        case .enable: coordinator.setQuickDictationEnabled(true)
        case .disable: coordinator.setQuickDictationEnabled(false)
        case .duration(let duration): coordinator.setQuickDictationDuration(duration)
        }
    }

    private nonisolated static func restore(from url: URL) -> Result<SettingsRestore.Report, Error> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= SettingsBackup.maximumBytes else { throw SettingsBackup.Failure.tooLarge }
            let backup = try SettingsBackup.decode(Data(contentsOf: url))
            guard let defaults = KeyboardPreferences.defaults else { throw SettingsBackup.Failure.notSettingsFile }
            var report = SettingsRestore.Report()
            let saved = LearnedWordStore().restore { learned in
                report = SettingsRestore.restore(backup, defaults: defaults, learned: &learned)
            }
            // The settings are already written by then; importing the same
            // file again merges, so a retry after freeing space is safe.
            guard saved else { throw SettingsBackup.Failure.couldNotSave }
            return .success(report)
        } catch {
            return .failure(error)
        }
    }

    private static func defaultFilename() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "vocaphone-settings-\(formatter.string(from: Date())).json"
    }
}

/// The exported file, handed to `fileExporter`.
struct SettingsBackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
