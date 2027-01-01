import Foundation
import Testing

/// A model file that is downloaded as a gzip and installed unpacked.
@Suite struct LocalModelUnpackTests {
    /// `printf 'weights, unpacked' | gzip -n9`
    private static let archive = Data(
        base64Encoded: "H4sIAAAAAAACAytPzUzPKCnWUSjNK0hMzk5NAQA5P2x/EQAAAA=="
    )!
    private static let contents = "weights, unpacked"
    private static let digest = "ca5be8d0454cb6383d2dccb6b3032d69c3d63c567e2a11bb97f5d6e9c6d5cc58"

    private func inDirectory(_ body: (URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let packed = root.appendingPathComponent("weights.bin.partial")
        try Self.archive.write(to: packed)
        try body(packed, root)
    }

    private func pin(size: Int64 = 17, sha256: String = digest) -> LocalModelIntegrity.ManifestFile {
        .init(
            path: "weights.bin", size: Int64(Self.archive.count), sha256: nil,
            remotePath: "models/weights.bin.gz", unpacked: .init(size: size, sha256: sha256)
        )
    }

    @Test func theInstalledFileIsWhatTheDownloadUnpacksTo() throws {
        try inDirectory { packed, root in
            let file = pin()
            let installed = root.appendingPathComponent(file.path)
            try LocalModelIntegrity.verify(file: packed, against: file)
            try LocalModelIntegrity.unpack(packed, to: installed, as: file)
            #expect(try String(contentsOf: installed, encoding: .utf8) == Self.contents)
            // Launch and load check the installed file, never the download's pin.
            try LocalModelIntegrity.verifyDigests(in: root, files: [file])
            try LocalModelIntegrity.verifySizes(in: root, files: [file])
        }
    }

    @Test func contentsThatAreNotThePinnedOnesLeaveNothingBehind() throws {
        let wrong = [
            pin(size: 16), pin(size: 18), pin(sha256: String(repeating: "0", count: 64)),
        ]
        for file in wrong {
            try inDirectory { packed, root in
                let installed = root.appendingPathComponent(file.path)
                #expect(throws: (any Error).self) {
                    try LocalModelIntegrity.unpack(packed, to: installed, as: file)
                }
                #expect(!FileManager.default.fileExists(atPath: installed.path))
            }
        }
    }

    @Test func aPinWithoutAnArchiveIsItsOwnInstalledFile() {
        let plain = LocalModelIntegrity.ManifestFile(path: "tokens.txt", size: 3, sha256: "abc")
        #expect(plain.installed.size == 3)
        #expect(plain.installed.sha256 == "abc")
        #expect(pin().installed.size == 17)
    }
}
