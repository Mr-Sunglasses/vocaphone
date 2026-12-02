import SwiftUI

/// Voice model's "Keyboard languages": the two or three languages the
/// keyboard's language button cycles through, each with the model that hears
/// it. A favourite whose model is not on this iPhone offers the download
/// here, which is also where the keyboard sends a tap on it.
struct FavouriteLanguagesSection: View {
    let manager: LocalModelManager
    var onChange: () -> Void = {}

    @AppStorage(FavouriteLanguages.storageKey, store: KeyboardPreferences.defaults)
    private var storedFavourites = ""
    @State private var isAdding = false

    private var favourites: [FavouriteLanguage] { FavouriteLanguages.decode(storedFavourites) }

    private func save(_ favourites: [FavouriteLanguage]) {
        storedFavourites = FavouriteLanguages.encode(favourites)
    }

    private func ranking(for language: String) -> [String] {
        FavouriteLanguages.ranking(for: language, deviceMemoryGB: LocalModelCatalog.deviceMemoryGB)
    }

    var body: some View {
        Section {
            ForEach(favourites, id: \.language) { favourite in
                row(favourite)
            }
            if favourites.count < FavouriteLanguages.maximum {
                Button("Add a language") { isAdding = true }
            }
        } header: {
            Text("Keyboard languages")
        } footer: {
            Text(
                favourites.count < FavouriteLanguages.minimumShown
                    ? "Add two or three languages you dictate in. The keyboard then shows the language beside the microphone, and a tap switches to the next one and its model."
                    : "Tap the language beside the keyboard's microphone to switch. Each language uses the model shown here."
            )
        }
        .sheet(isPresented: $isAdding) {
            NavigationStack {
                FavouriteLanguagePicker(
                    excluded: Set(favourites.map(\.language)),
                    addable: FavouriteLanguages.addableLanguages(
                        deviceMemoryGB: LocalModelCatalog.deviceMemoryGB,
                        downloaded: manager.downloadedModelIDs
                    )
                ) { language in
                    let code = language.rawValue
                    guard let model = FavouriteLanguages.defaultModel(
                        for: code,
                        downloaded: manager.downloadedModelIDs,
                        ranking: ranking(for: code)
                    ) else { return }
                    save(FavouriteLanguages.put(
                        FavouriteLanguage(language: code, modelID: model),
                        into: favourites
                    ))
                }
            }
            .tint(.brand)
        }
    }

    @ViewBuilder
    private func row(_ favourite: FavouriteLanguage) -> some View {
        let language = TranscriptionLanguage(rawValue: favourite.language)?.displayName ?? favourite.language
        let title = "\(language) (\(FavouriteLanguages.label(favourite.language)))"
        let model = LocalModelCatalog.descriptor(for: favourite.modelID)
        let options = FavouriteLanguages.models(
            for: favourite.language,
            downloaded: manager.downloadedModelIDs,
            ranking: ranking(for: favourite.language)
        )
        VStack(alignment: .leading, spacing: 6) {
            if let model, manager.isDownloaded(model.id), options.count > 1 {
                Picker(title, selection: Binding(
                    get: { favourite.modelID },
                    set: { id in
                        save(FavouriteLanguages.put(
                            FavouriteLanguage(language: favourite.language, modelID: id),
                            into: favourites
                        ))
                    }
                )) {
                    ForEach(options, id: \.id) { option in
                        Text(option.displayName).tag(option.id)
                    }
                }
            } else {
                LabeledContent(title) {
                    Text(status(model))
                        .foregroundStyle(.secondary)
                }
            }
            if let model, !manager.isDownloaded(model.id) {
                if manager.isDownloading(model.id) || manager.isQueued(model.id) {
                    ProgressView(value: manager.progress(for: model.id))
                } else {
                    Button("Download \(model.displayName) (\(model.sizeLabel))") {
                        manager.startDownload(model) { onChange() }
                        onChange()
                    }
                }
            }
        }
        .swipeActions {
            Button("Remove", role: .destructive) {
                save(FavouriteLanguages.remove(favourite.language, from: favourites))
            }
        }
        .contextMenu {
            Button("Remove", role: .destructive) {
                save(FavouriteLanguages.remove(favourite.language, from: favourites))
            }
        }
    }

    private func status(_ model: LocalModelDescriptor?) -> String {
        guard let model else { return "Model no longer offered" }
        return manager.isDownloaded(model.id) ? model.displayName : "Not downloaded"
    }
}

/// Every language a favourite can be: not Automatic, which names nothing to
/// switch to, and not one already chosen.
private struct FavouriteLanguagePicker: View {
    let excluded: Set<String>
    /// Languages some model this iPhone can run hears; the rest are greyed
    /// rather than offered and silently ignored.
    let addable: Set<String>
    let onPick: (TranscriptionLanguage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var languages: [TranscriptionLanguage] {
        TranscriptionLanguage.allCases.filter { language in
            language != .automatic && !excluded.contains(language.rawValue)
                && (query.isEmpty || language.displayName.localizedCaseInsensitiveContains(query))
        }
        .sorted { $0.displayName < $1.displayName }
    }

    var body: some View {
        List {
            Section {
                ForEach(languages.filter { addable.contains($0.rawValue) }) { language in
                    Button(language.displayName) {
                        onPick(language)
                        dismiss()
                    }
                    .foregroundStyle(.primary)
                }
            } footer: {
                Text("Paired with the best model on this iPhone that hears it, or offered as a download when none does.")
            }
            let unavailable = languages.filter { !addable.contains($0.rawValue) }
            if !unavailable.isEmpty {
                Section("No model this iPhone can run hears these") {
                    ForEach(unavailable) { language in
                        Text(language.displayName).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("Add a keyboard language")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }
}
