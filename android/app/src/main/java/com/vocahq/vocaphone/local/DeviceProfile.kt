package com.vocahq.vocaphone.local

import android.os.Build
import android.os.LocaleList
import java.io.File
import java.io.IOException
import java.util.Locale
import kotlin.math.abs

/**
 * A coarse phone class for picking an on-device model.
 *
 * This is not a benchmark. It only combines RAM, CPU cores, the optional
 * Android media performance class, and the max CPU frequency when sysfs
 * exposes it, so a 4 GB phone and a 20 GB phone are not given the same
 * default.
 */
enum class DeviceTier(val displayName: String) {
    CONSTRAINED("Constrained"),
    STANDARD("Standard"),
    FAST("Fast"),
    FLAGSHIP("Flagship"),
}

data class DeviceProfile(
    val totalRamGB: Long,
    val cpuCores: Int = 0,
    val performanceClass: Int = 0,
    val abi: String = "",
    val maxCpuKHz: Int = 0,
    val sherpaAvailable: Boolean = false,
    /** BCP-47 language subtag from the phone, used to pick a first-run model. */
    val language: String = "en",
    val languages: List<String> = listOf(language),
) {

    val englishOnly: Boolean get() = language == "en" && languages.all { it == "en" }

    fun withExplicitLanguage(chosen: String): DeviceProfile {
        val lang = chosen.trim().lowercase(Locale.ROOT)
        return copy(language = lang, languages = listOf(lang))
    }

    val arm64: Boolean get() = abi == "arm64-v8a"

    val tier: DeviceTier
        get() {
            if (!arm64 || totalRamGB < 4) return DeviceTier.CONSTRAINED
            val fastClock = maxCpuKHz >= 2_500_000
            val flagshipClock = maxCpuKHz >= 3_000_000
            return when {
                totalRamGB >= 16 ||
                    performanceClass >= 35 ||
                    (totalRamGB >= 12 && performanceClass >= 34) ||
                    (totalRamGB >= 12 && flagshipClock && cpuCores >= 8) ->
                    DeviceTier.FLAGSHIP
                totalRamGB >= 8 ||
                    performanceClass >= 31 ||
                    (totalRamGB >= 6 && fastClock && cpuCores >= 6) ->
                    DeviceTier.FAST
                else -> DeviceTier.STANDARD
            }
        }

    /**
     * How much RAM a recommendation may claim. The OS and keyboard keep the
     * rest. A model still has to fit in [totalRamGB] as well.
     */
    val modelRamBudgetGB: Int
        get() = when (tier) {
            DeviceTier.CONSTRAINED -> totalRamGB.toInt().coerceIn(1, 3)
            // A 4 GB arm64 phone does run the int8 0.6B Parakeet encoder: it is
            // memory-mapped and quantized, not resident at full precision, and
            // holding a gigabyte back here was the only reason that tier was
            // pushed down to a tiny model it does not need.
            DeviceTier.STANDARD -> totalRamGB.toInt().coerceIn(3, 6)
            DeviceTier.FAST -> (totalRamGB.toInt() - 1).coerceIn(4, 8)
            DeviceTier.FLAGSHIP -> (totalRamGB.toInt() - 2).coerceAtLeast(8)
        }

    fun summary(): String = buildString {
        append(tier.displayName)
        append(" class · ")
        append("$totalRamGB GB RAM")
        if (cpuCores > 0) append(" · $cpuCores cores")
        if (maxCpuKHz > 0) {
            append(" · ${"%.1f".format(Locale.US, maxCpuKHz / 1_000_000.0)} GHz")
        }
        append(" · ${modelRamBudgetGB} GB model budget")
    }

    companion object {
        fun current(
            totalRamGB: Long,
            sherpaAvailable: Boolean = LocalModelCatalog.sherpaAvailable,
            languages: List<String> = phoneLanguages(),
        ): DeviceProfile {
            val primary = Locale.getDefault().language
            return DeviceProfile(
                totalRamGB = totalRamGB,
                cpuCores = Runtime.getRuntime().availableProcessors(),
                performanceClass = Build.VERSION.MEDIA_PERFORMANCE_CLASS,
                abi = Build.SUPPORTED_ABIS?.firstOrNull().orEmpty(),
                maxCpuKHz = readMaxCpuKHz(),
                sherpaAvailable = sherpaAvailable,
                language = primary,
                languages = normalizeLanguages(primary, languages),
            )
        }

        fun phoneLanguages(): List<String> {
            val list = LocaleList.getDefault()
            return (0 until list.size()).map { list[it].language }
        }

        fun normalizeLanguages(primary: String, others: List<String>): List<String> {
            val lead = catalogLanguageCode(primary)
                ?: primary.trim().lowercase(Locale.ROOT).substringBefore('-').substringBefore('_')
            val rest = others.mapNotNull(::catalogLanguageCode)
            return (listOf(lead) + rest).filter { it.isNotBlank() }.distinct()
        }
    }
}

/**
 * Best-effort peak CPU clock. Many phones publish this in sysfs; some do not,
 * and then the tier falls back to RAM, cores, and the performance class.
 */
fun readMaxCpuKHz(cpuRoot: File = File("/sys/devices/system/cpu")): Int =
    readCoreMaxKHz(cpuRoot).maxOrNull() ?: 0

/**
 * Each core's peak clock, in kHz, with zero for a core that does not publish
 * one. Empty when the CPU directory cannot be listed at all.
 *
 * Never throws. This is a hint, read on the way into a dictation's decode as
 * well as into the device tier, and sysfs is the vendor's: a node can pass
 * `canRead()` and still fail the read, or be denied by SELinux. Any of that
 * reads as an unpublished clock, which every caller already falls back on.
 */
internal fun readCoreMaxKHz(cpuRoot: File = File("/sys/devices/system/cpu")): List<Int> {
    val cpus = try {
        cpuRoot.listFiles { file ->
            file.isDirectory && file.name.startsWith("cpu") &&
                file.name.drop(3).all { it.isDigit() }
        }
    } catch (_: SecurityException) {
        null
    } ?: return emptyList()
    return cpus.map { cpu -> readKHz(File(cpu, "cpufreq/cpuinfo_max_freq")) }
}

private fun readKHz(file: File): Int = try {
    if (!file.canRead()) 0 else file.readText().trim().toIntOrNull() ?: 0
} catch (_: IOException) {
    0
} catch (_: SecurityException) {
    0
}

fun DeviceProfile.fits(model: LocalModelDescriptor): Boolean {
    if (totalRamGB < model.minimumRamGB) return false
    if (model.minimumRamGB > modelRamBudgetGB) return false
    if (model.engine == LocalModelEngine.SHERPA_ONNX && !sherpaAvailable) return false
    return true
}

/**
 * Higher is better. Language match beats family, and a 670 MB transducer is
 * never the automatic default: first-run has to finish on a phone radio.
 *
 * Whisper entries are scored by distance from the class this tier wants.
 * RAM alone never promotes an old phone to a large encoder: devices without a
 * declared Android media performance class stay on base, including the
 * Snapdragon 845 generation. Adding a catalog row does not need a new branch
 * here.
 */
fun scoreModel(model: LocalModelDescriptor, profile: DeviceProfile): Int {
    if (!profile.fits(model)) return Int.MIN_VALUE
    var score = 0
    when (model.sherpaFamily) {
        SherpaFamily.MOONSHINE, SherpaFamily.MOONSHINE_V2 -> score += 80
        SherpaFamily.SENSE_VOICE, SherpaFamily.CANARY, SherpaFamily.PARAFORMER -> score += 50
        SherpaFamily.DOLPHIN_CTC, SherpaFamily.NEMO_CTC,
        SherpaFamily.ZIPFORMER_TRANSDUCER, SherpaFamily.TINY_ASR -> score += 40
        SherpaFamily.NEMO_TRANSDUCER -> score += 20
        SherpaFamily.OMNILINGUAL_CTC, SherpaFamily.QWEN3_ASR -> score += 10
        null -> Unit
    }
    if (model.engine == LocalModelEngine.WHISPER) {
        score += whisperClassScore(model.id, profile)
    }
    if (!model.coversLanguage(profile.language)) score -= 100
    if (model.sizeBytes > 500_000_000L) score -= 50
    if (!model.englishOnly) score += 10
    return score
}

internal fun whisperClass(id: String): Int = when {
    "large-v3-turbo" in id -> 5
    "large" in id -> 6
    "medium" in id -> 4
    "small" in id -> 3
    "base" in id -> 2
    else -> 1
}

private fun whisperTarget(profile: DeviceProfile): Int = when (profile.tier) {
    DeviceTier.CONSTRAINED -> 1
    DeviceTier.STANDARD -> 2
    DeviceTier.FAST -> if (profile.performanceClass >= 31) 3 else 2
    DeviceTier.FLAGSHIP -> when {
        profile.performanceClass >= 34 -> 5
        else -> 3
    }
}

/**
 * Distance from the whisper class this tier wants, and nothing else.
 *
 * This used to carry a quantization term as well, preferring q5 on ordinary
 * phones and penalising it on flagships. Both halves were wrong. ggml has no
 * ARM repack kernel for q5 at all, so a q5 model runs the generic path on every
 * arm64 device while q8 gets `MATMUL_INT8`/`DOTPROD` -- q5 was the slower build
 * everywhere, not just on flagships, and slightly the less accurate one. The
 * catalog now ships one quantization per size, so there is no quantization
 * choice left to score; see the `whisper` list in `LocalModelCatalog`.
 */
private fun whisperClassScore(id: String, profile: DeviceProfile): Int {
    val distance = abs(whisperClass(id) - whisperTarget(profile))
    return 50 - distance * 12
}

/** Turns what the kernel reports into the memory size the phone was sold with. */
internal object DeviceMemory {
    private const val GIB = 1024L * 1024L * 1024L

    /**
     * `ActivityManager.MemoryInfo.totalMem` is the RAM left after the kernel,
     * modem and GPU carve-outs, so a 6 GB phone reports roughly 5.4-5.7 GiB and
     * an 8 GB one about 7.3. Every `minimumRamGB` in the catalog is written in
     * advertised gigabytes -- the same unit the iOS catalog compares against --
     * so flooring the reported figure put every model one tier too high: a
     * 6 GB phone could not see a 6 GB model, and a 4 GB phone not Parakeet.
     * Rounding up to the whole gigabyte restores the advertised size.
     */
    fun advertisedGB(totalMemBytes: Long): Long =
        if (totalMemBytes <= 0) 0 else (totalMemBytes + GIB - 1) / GIB
}
