package com.vocahq.vocaphone.local

import java.io.File
import java.security.MessageDigest
import java.nio.file.Files
import java.util.zip.GZIPOutputStream
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class LocalModelIntegrityTest {
    private fun sha256(text: String) = MessageDigest.getInstance("SHA-256")
        .digest(text.toByteArray())
        .joinToString("") { "%02x".format(it) }

    private fun descriptor(vararg files: PinnedFile) = LocalModelDescriptor(
        id = "test",
        displayName = "Test",
        engine = LocalModelEngine.WHISPER,
        repository = "example/repo",
        revision = "0".repeat(40),
        files = files.toList(),
        sizeBytes = files.sumOf { it.sizeBytes },
        minimumRamGB = 1,
        languages = "English",
    )

    private fun directory(vararg contents: Pair<String, String>): File {
        val root = File.createTempFile("vocaphone-model", "").also {
            it.delete()
            it.mkdirs()
        }
        contents.forEach { (name, text) -> File(root, name).writeText(text) }
        return root
    }

    @Test
    fun sha256IsStableForDownloadedBytes() {
        val root = directory("weights.bin" to "verified model bytes")
        try {
            assertEquals(
                sha256("verified model bytes"),
                LocalModelIntegrity.sha256(File(root, "weights.bin")),
            )
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun mismatchedShaIsRejected() {
        val root = directory("weights.bin" to "tampered bytes")
        val model = descriptor(
            PinnedFile("weights.bin", "tampered bytes".length.toLong(), "0".repeat(64)),
        )
        try {
            assertThrows(LocalModelIntegrityException::class.java) {
                LocalModelIntegrity.verifyDigests(model, root)
            }
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun everyPinnedFileMustBePresent() {
        val root = directory("encoder.onnx" to "encoder")
        val model = descriptor(
            PinnedFile("encoder.onnx", 7, sha256("encoder")),
            PinnedFile("decoder.onnx", 7, sha256("decoder")),
        )
        try {
            assertThrows(IllegalStateException::class.java) {
                LocalModelIntegrity.verifyDigests(model, root)
            }
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun digestPassWritesMarkerThatTheCheapPassAccepts() {
        val root = directory("weights.bin" to "good bytes")
        val model = descriptor(PinnedFile("weights.bin", 10, sha256("good bytes")))
        try {
            assertFalse(LocalModelIntegrity.markerMatches(model, root))
            LocalModelIntegrity.verifyDigests(model, root)
            assertTrue(LocalModelIntegrity.markerMatches(model, root))
            LocalModelIntegrity.verifySizes(model, root)
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun cheapPassRejectsADirectoryThatWasNeverDigestChecked() {
        val root = directory("weights.bin" to "good bytes")
        val model = descriptor(PinnedFile("weights.bin", 10, sha256("good bytes")))
        try {
            LocalModelIntegrity.verifySizes(model, root, requireMarker = false)
            assertThrows(IllegalStateException::class.java) {
                LocalModelIntegrity.verifySizes(model, root)
            }
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun changingAPinInvalidatesTheMarker() {
        val root = directory("weights.bin" to "good bytes")
        val model = descriptor(PinnedFile("weights.bin", 10, sha256("good bytes")))
        try {
            LocalModelIntegrity.verifyDigests(model, root)
            val repinned = descriptor(PinnedFile("weights.bin", 10, "1".repeat(64)))
            assertNotEquals(
                LocalModelIntegrity.fingerprint(model),
                LocalModelIntegrity.fingerprint(repinned),
            )
            assertFalse(LocalModelIntegrity.markerMatches(repinned, root))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun fourierFetchesTheExternalGraphsFromTheOriginalRepository() {
        val model = requireNotNull(LocalModelCatalog.find("oruk-fourier-2b"))
        assertTrue(model.englishOnly)
        assertTrue(model.translationTargets.isEmpty())
        assertEquals(11, model.files.size)
        for (path in listOf("decoder.int8.onnx.data", "encoder.int8.onnx.data", "tokenizer/vocab.json")) {
            val pinned = model.files.single { it.path == path }
            assertEquals(
                "https://huggingface.co/oruk/oruk-fourier-2b/resolve/${model.revision}/onnx/sherpa-int8/$path",
                LocalModelCatalog.downloadUrl(model, pinned),
            )
        }
        val config = model.files.last()
        assertEquals("config.json", config.path)
        assertEquals("config.json", config.remotePath)
        assertEquals(
            "https://huggingface.co/oruk/oruk-fourier-2b/resolve/${model.revision}/config.json",
            LocalModelCatalog.downloadUrl(model, config),
        )
    }

    @Test
    fun catalogPinsAreWellFormedAndUnique() {
        val ids = LocalModelCatalog.all.map { it.id }
        assertEquals(ids.size, ids.toSet().size)
        LocalModelCatalog.all.forEach { model ->
            assertTrue("${model.id} has no files", model.files.isNotEmpty())
            assertEquals(
                "${model.id} advertises the wrong size",
                model.files.sumOf { it.sizeBytes },
                model.sizeBytes,
            )
            model.files.forEach { pinned ->
                assertEquals("${model.id}/${pinned.path} sha", 64, pinned.sha256.length)
                assertTrue("${model.id}/${pinned.path} bytes", pinned.sizeBytes > 0)
            }
            if (model.engine == LocalModelEngine.SHERPA_ONNX) {
                assertTrue("${model.id} needs a family", model.sherpaFamily != null)
                // Qwen3-ASR's LLM decoder reads a tokenizer directory instead, and
                // a TinyASR model file carries its own tokens.
                val tokenTable = when (model.sherpaFamily) {
                    SherpaFamily.QWEN3_ASR -> "tokenizer/vocab.json"
                    SherpaFamily.TINY_ASR -> ".tzf"
                    else -> "tokens.txt"
                }
                assertTrue(
                    "${model.id} needs $tokenTable",
                    model.files.any { it.path.endsWith(tokenTable) },
                )
            }
        }
    }

    @Test
    fun aPackedFileIsVerifiedByWhatItUnpacksTo() = runTest {
        val contents = "weights, unpacked".repeat(100)
        val root = directory()
        try {
            val packed = File(root, "weights.bin.gz")
            GZIPOutputStream(packed.outputStream()).use { it.write(contents.toByteArray()) }
            val pinned = PinnedFile(
                "weights.bin",
                packed.length(),
                LocalModelIntegrity.sha256(packed),
                unpacked = UnpackedFile(contents.length.toLong(), sha256(contents)),
            )
            unpackGzip(packed, File(root, pinned.path), pinned.installed.sizeBytes)
            LocalModelIntegrity.verifyDigests(descriptor(pinned), root)
            assertEquals(contents, File(root, "weights.bin").readText())
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun aFileThatUnpacksToAnotherSizeLeavesNothingBehind() = runTest {
        val root = directory()
        try {
            val packed = File(root, "weights.bin.gz")
            GZIPOutputStream(packed.outputStream()).use { it.write(ByteArray(1_000)) }
            for (expected in listOf(999L, 1_001L)) {
                val failure = runCatching { unpackGzip(packed, File(root, "weights.bin"), expected) }
                assertTrue(failure.exceptionOrNull() is ModelDownloadSizeException)
                assertEquals(listOf("weights.bin.gz"), root.list()?.toList())
            }
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun aFullPhoneIsNotReportedAsADroppedConnection() = runTest {
        // Linux only: a device every write to fails for want of room.
        assumeTrue(File("/dev/full").exists())
        val root = directory()
        try {
            val packed = File(root, "weights.bin.gz")
            GZIPOutputStream(packed.outputStream()).use { it.write(ByteArray(1_000)) }
            Files.createSymbolicLink(File(root, "weights.bin.unpacking").toPath(), File("/dev/full").toPath())
            val failure = runCatching { unpackGzip(packed, File(root, "weights.bin"), 1_000) }.exceptionOrNull()
            assertTrue(failure is LocalModelStorageException)
            assertTrue("free space" in downloadFailureMessage("TinyASR", requireNotNull(failure)))
            assertEquals(listOf("weights.bin.gz"), root.list()?.toList())
        } finally {
            root.deleteRecursively()
        }
    }
}
