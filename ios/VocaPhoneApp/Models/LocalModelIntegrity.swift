import CryptoKit
import Foundation

struct LocalModelIntegrityError: LocalizedError, Equatable {
    let model: String
    let path: String
    let expected: String
    let actual: String

    var errorDescription: String? {
        "The downloaded model failed its SHA-256 check. It was discarded; try again."
    }
}

/// Verifies a model directory before any Core ML model is initialized.
///
/// Two levels exist deliberately. `verifyDigests` hashes every pinned file and
/// is what a download must pass. `verifySizes` only stats them, and is what a
/// launch or a model load uses: hashing 1.6 GB on every launch stalled the app
/// for seconds, and a file inside the app container cannot change size-for-size
/// without the app itself rewriting it. A directory that has passed
/// `verifyDigests` records a marker so the cheap path knows the expensive one
/// already ran against these exact pins.
enum LocalModelIntegrity {
    struct Manifest: Decodable, Sendable {
        let repository: String
        let revision: String
        let models: [String: ModelManifest]
        let tokenizers: [String: TokenizerManifest]
    }

    struct SherpaManifest: Decodable, Sendable {
        let models: [String: SherpaModelManifest]
    }

    struct SherpaModelManifest: Decodable, Sendable {
        var pathPrefix: String? = nil
        let repository: String
        let revision: String
        let files: [ManifestFile]
    }

    /// A WhisperKit model. Most come from the manifest's own repository, in a
    /// folder named after the model; one published elsewhere names its own
    /// repository and revision, and keeps its files at that repository's root
    /// unless `pathPrefix` says otherwise.
    struct ModelManifest: Decodable, Sendable {
        var repository: String? = nil
        var revision: String? = nil
        var pathPrefix: String? = nil
        let files: [ManifestFile]
    }

    /// Where a WhisperKit model's files are fetched from.
    struct WhisperSource: Equatable, Sendable {
        let repository: String
        let revision: String
        let pathPrefix: String?
    }

    /// WhisperKit resolves the tokenizer separately from the Core ML weights, so
    /// the tokenizer repository carries its own revision.
    struct TokenizerManifest: Decodable, Sendable {
        let revision: String
        let files: [ManifestFile]
    }

    struct ManifestFile: Decodable, Sendable {
        let path: String
        let size: Int64
        let sha256: String?
        let remotePath: String?
        /// What the file holds once unpacked, for a download that is a gzip of
        /// it. `size` and `sha256` are always the download's own.
        let unpacked: Unpacked?

        struct Unpacked: Decodable, Sendable {
            let size: Int64
            let sha256: String
        }

        init(
            path: String, size: Int64, sha256: String?, remotePath: String? = nil,
            unpacked: Unpacked? = nil
        ) {
            self.path = path
            self.size = size
            self.sha256 = sha256
            self.remotePath = remotePath
            self.unpacked = unpacked
        }

        /// The file as it is on the phone once the model is installed.
        var installed: ManifestFile {
            guard let unpacked else { return self }
            return ManifestFile(path: path, size: unpacked.size, sha256: unpacked.sha256)
        }
    }

    /// Repository-relative path to fetch for `file`, honoring `remotePath`
    /// when a file lives outside the model's `pathPrefix` (for example a
    /// repository-root `config.json`).
    static func remotePath(for file: ManifestFile, pathPrefix: String?) -> String {
        if let remotePath = file.remotePath {
            return remotePath
        }
        return [pathPrefix, file.path].compactMap { $0 }.joined(separator: "/")
    }

    /// Splits a model's files into download phases: parallel small files,
    /// sequential large weights, and repository-root `config.json` strictly
    /// last so cancelled transfers do not inflate Hugging Face download counts.
    static func downloadPhases(
        for files: [ManifestFile],
        pathPrefix: String?,
        largeFileThreshold: Int64
    ) -> (small: [ManifestFile], large: [ManifestFile], final: [ManifestFile]) {
        var small: [ManifestFile] = []
        var large: [ManifestFile] = []
        var final: [ManifestFile] = []
        for file in files {
            if remotePath(for: file, pathPrefix: pathPrefix) == "config.json" {
                final.append(file)
            } else if file.size >= largeFileThreshold {
                large.append(file)
            } else {
                small.append(file)
            }
        }
        return (small: small, large: large, final: final)
    }

    /// Written inside a directory whose digests have all been checked.
    static let markerFileName = ".vocaphone-verified"

    private static let manifest: Manifest? = {
        guard let url = Bundle.main.url(forResource: "local_model_pins", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }()

    private static let sherpaManifest: SherpaManifest? = {
        guard let url = Bundle.main.url(forResource: "sherpa_model_pins", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(SherpaManifest.self, from: data)
    }()

    /// The grammar model's pins share the sherpa manifest's shape: one
    /// repository, one revision, a list of files.
    typealias PinnedModelManifest = SherpaModelManifest

    private static let grammarManifest: SherpaManifest? = {
        guard let url = Bundle.main.url(forResource: "grammar_model_pins", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(SherpaManifest.self, from: data)
    }()

    static func grammarModel(for modelIdentifier: String) throws -> PinnedModelManifest {
        guard let model = grammarManifest?.models[modelIdentifier] else {
            throw LocalModelManagerError.integrityManifestMissing(modelIdentifier)
        }
        return model
    }

    static var repository: String? { manifest?.repository }
    static var revision: String? { manifest?.revision }

    static func whisperSource(for modelIdentifier: String) throws -> WhisperSource {
        guard let manifest, let model = manifest.models[modelIdentifier] else {
            throw LocalModelManagerError.integrityManifestMissing(modelIdentifier)
        }
        return whisperSource(for: modelIdentifier, model: model, manifest: manifest)
    }

    static func whisperSource(
        for modelIdentifier: String, model: ModelManifest, manifest: Manifest
    ) -> WhisperSource {
        if let repository = model.repository, let revision = model.revision {
            return WhisperSource(repository: repository, revision: revision, pathPrefix: model.pathPrefix)
        }
        return WhisperSource(
            repository: manifest.repository, revision: manifest.revision, pathPrefix: modelIdentifier
        )
    }

    static func files(for modelIdentifier: String) throws -> [ManifestFile] {
        guard let files = manifest?.models[modelIdentifier]?.files else {
            throw LocalModelManagerError.integrityManifestMissing(modelIdentifier)
        }
        return files
    }

    static func sherpaModel(for modelIdentifier: String) throws -> SherpaModelManifest {
        guard let model = sherpaManifest?.models[modelIdentifier] else {
            throw LocalModelManagerError.integrityManifestMissing(modelIdentifier)
        }
        return model
    }

    static func tokenizer(for repository: String) throws -> TokenizerManifest {
        guard let tokenizer = manifest?.tokenizers[repository] else {
            throw LocalModelManagerError.tokenizerManifestMissing(repository)
        }
        return tokenizer
    }

    // MARK: - Verification

    /// Stats every pinned file and confirms the marker matches these pins.
    static func verifySizes(
        in directory: URL,
        files: [ManifestFile],
        requiringMarker: Bool = true
    ) throws {
        for file in files.map(\.installed) {
            let url = directory.appendingPathComponent(file.path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw LocalModelManagerError.integrityFileMissing(file.path)
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let actualSize = (attributes[.size] as? NSNumber)?.int64Value ?? -1
            guard actualSize == file.size else {
                throw LocalModelManagerError.integritySizeMismatch(file.path)
            }
        }
        if requiringMarker, !markerMatches(fingerprint(of: files), in: directory) {
            throw LocalModelManagerError.integrityUnverified(directory.lastPathComponent)
        }
    }

    /// Hashes every pinned file that carries a digest, then records the marker.
    static func verifyDigests(
        in directory: URL,
        files: [ManifestFile],
        modelIdentifier: String? = nil
    ) throws {
        try verifySizes(in: directory, files: files, requiringMarker: false)
        for file in files {
            let url = directory.appendingPathComponent(file.path)
            try verify(file: url, against: file.installed, modelIdentifier: modelIdentifier)
        }
        try writeMarker(fingerprint(of: files), in: directory)
    }

    static func verify(
        file url: URL,
        against expectedFile: ManifestFile,
        modelIdentifier: String? = nil
    ) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let actualSize = (attributes[.size] as? NSNumber)?.int64Value ?? -1
        guard actualSize == expectedFile.size else {
            throw LocalModelManagerError.integritySizeMismatch(expectedFile.path)
        }
        if let expected = expectedFile.sha256 {
            let actual = try sha256(of: url)
            guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
                throw LocalModelIntegrityError(
                    model: modelIdentifier ?? "unknown", path: expectedFile.path,
                    expected: expected, actual: actual
                )
            }
        }
    }

    /// Writes the contents of `archive` to `destination`, or nothing at all
    /// when they are not the pinned ones.
    static func unpack(
        _ archive: URL, to destination: URL, as file: ManifestFile, modelIdentifier: String? = nil
    ) throws {
        do {
            switch VocaPhoneUnpackGzip(archive.path, destination.path, file.installed.size) {
            case VocaPhoneUnpackOK: break
            case VocaPhoneUnpackWriteFailed: throw CocoaError(.fileWriteOutOfSpace)
            default: throw LocalModelManagerError.integritySizeMismatch(file.path)
            }
            try verify(file: destination, against: file.installed, modelIdentifier: modelIdentifier)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    static func sha256(of url: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hasher = SHA256()
        while true {
            let data = input.readData(ofLength: 1_048_576)
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Marker

    /// Identifies the exact pin set a directory was verified against, so a build
    /// that changes a pin invalidates the marker instead of trusting stale bytes.
    static func fingerprint(of files: [ManifestFile]) -> String {
        var hasher = SHA256()
        for file in files.map(\.installed).sorted(by: { $0.path < $1.path }) {
            hasher.update(data: Data("\(file.path)|\(file.size)|\(file.sha256 ?? "")\n".utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func markerMatches(_ fingerprint: String, in directory: URL) -> Bool {
        let url = directory.appendingPathComponent(markerFileName)
        guard let recorded = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return recorded.trimmingCharacters(in: .whitespacesAndNewlines) == fingerprint
    }

    static func writeMarker(_ fingerprint: String, in directory: URL) throws {
        try Data(fingerprint.utf8).write(
            to: directory.appendingPathComponent(markerFileName), options: .atomic
        )
    }
}

enum LocalModelManagerError: LocalizedError, Equatable {
    case unsupportedModel(String)
    case integrityManifestMissing(String)
    case tokenizerManifestMissing(String)
    case integrityFileMissing(String)
    case integritySizeMismatch(String)
    case integrityUnverified(String)
    case modelNotDownloaded(String)
    case noModelContainer
    case insufficientMemory(requiredGB: Int)
    case insufficientStorage(freeBytes: Int64, requiredBytes: Int64)
    case engineLoadFailed(String)
    /// The native engine failed to answer at all — see `SherpaNativeFailure`.
    /// Separate from `emptyTranscript` because the two need different fixes and
    /// a device report that cannot tell them apart cannot say which one landed.
    case engineDecodeFailed(String)
    /// The model was asked and returned no tokens, after the recovery ladder.
    case emptyTranscript
    case downloadFailed(path: String, statusCode: Int?)

    var errorDescription: String? {
        switch self {
        case let .unsupportedModel(id): "This on-device model is not supported: \(id)."
        case .integrityManifestMissing: "The bundled model integrity manifest is missing."
        case let .tokenizerManifestMissing(repository):
            "No pinned tokenizer is bundled for \(repository)."
        case let .integrityFileMissing(path): "The model is incomplete: \(path)."
        case let .integritySizeMismatch(path): "The model file has an unexpected size: \(path)."
        case let .integrityUnverified(name):
            "\(name) has not been verified on this device. Download it again."
        // Named the way the picker names it. An internal id such as
        // `openai_whisper-large-v3-v20240930_626MB` tells nobody which row to tap.
        case let .modelNotDownloaded(id):
            if let model = LocalModelCatalog.descriptor(for: id) {
                "Download the “\(model.plain.title)” voice model (\(model.sizeLabel)) in "
                    + "vocaphone before dictating on this iPhone."
            } else {
                "Choose and download a voice model in vocaphone before dictating on this iPhone."
            }
        case .engineDecodeFailed:
            "The on-device model could not run. The recording is preserved; try again."
        case .emptyTranscript:
            "The on-device model found no speech in this recording."
        case .noModelContainer: "The app's model directory is unavailable."
        case let .insufficientMemory(requiredGB):
            "This model needs a device with at least \(requiredGB) GB of memory."
        // Says what to do, not only what is wrong: the two figures together are
        // what tells someone how much they have to clear.
        case let .insufficientStorage(freeBytes, requiredBytes):
            "This model needs \(DownloadReadiness.byteLabel(requiredBytes)) free and this "
                + "iPhone has \(DownloadReadiness.byteLabel(freeBytes)). "
                + "Free up some space and try again."
        case let .engineLoadFailed(id):
            "Could not load the on-device model "
                + "\(LocalModelCatalog.descriptor(for: id)?.plain.title ?? id)."
        case let .downloadFailed(path, statusCode):
            if let statusCode {
                "Could not download \(path) (HTTP \(statusCode)). Check your internet connection and try again."
            } else {
                "Could not download \(path). Check your internet connection and try again."
            }
        }
    }
}

/// Why a model download stopped, in the words Home and the picker show.
///
/// The picker used to print `localizedDescription` — a URL, a path inside the
/// container, an HTTP status — and Home showed nothing at all once the
/// transfer stopped. These are the few things that actually go wrong, each
/// with the one thing to do about it.
enum ModelDownloadFailureReason: Equatable, Sendable {
    case offline
    case notEnoughStorage
    case serverError
    /// The files arrived but did not match their pinned SHA-256, so they were
    /// not used.
    case damaged
    case other

    init(error: Error) {
        switch error {
        case LocalModelManagerError.insufficientStorage:
            self = .notEnoughStorage
        case LocalModelManagerError.downloadFailed:
            self = .serverError
        case LocalModelManagerError.integrityFileMissing,
             LocalModelManagerError.integritySizeMismatch,
             LocalModelManagerError.integrityUnverified,
             LocalModelManagerError.integrityManifestMissing:
            self = .damaged
        case let url as URLError:
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut,
                 .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                 .dataNotAllowed, .internationalRoamingOff:
                self = .offline
            case .badServerResponse, .resourceUnavailable, .zeroByteResource:
                self = .serverError
            default:
                self = .other
            }
        default:
            let ns = error as NSError
            if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError)
                || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC))
            {
                self = .notEnoughStorage
            } else {
                self = .other
            }
        }
    }

    var plainText: String {
        switch self {
        case .offline:
            "This iPhone looks offline. Connect to the internet and try again."
        case .notEnoughStorage:
            "Not enough free storage on this iPhone. Free up some space and try again."
        case .serverError:
            "The download server had a problem. Try again in a little while."
        case .damaged:
            "The files didn't match their checksum, so they weren't used. Try again."
        case .other:
            "The download stopped before it finished. Try again."
        }
    }
}

/// The last model download that failed, kept until it is retried, replaced
/// or dismissed — so Home can say so rather than forget the download began.
struct FailedModelDownload: Equatable, Sendable {
    let modelID: String
    let reason: ModelDownloadFailureReason
}
