package com.vocahq.vocaphone.local

import android.os.Build
import com.vocahq.vocaphone.core.TranscriptionLanguage
import com.vocahq.vocaphone.core.TranscriptionQuality
import com.vocahq.vocaphone.BuildConfig
import java.util.Locale

/** Native engines that can run without the gateway. */
enum class LocalModelEngine { WHISPER, SHERPA_ONNX }

/**
 * How a sherpa-onnx model's files are assembled into an `OfflineModelConfig`.
 *
 * `sherpaModelType` is only set where the populated config field is ambiguous on
 * its own: a transducer config could be zipformer or NeMo, and a NeMo TDT model
 * needs the NeMo path. Everywhere else it stays empty so sherpa-onnx dispatches
 * on which field was filled in and reads the type from the ONNX metadata, rather
 * than logging "Invalid model_type" against a value it does not recognize.
 */
enum class SherpaFamily(
    val sherpaModelType: String = "",
    /** Tiny feature noise used only where zero dither can collapse valid speech. */
    val featureDither: Float = 0f,
    /**
     * Whether this family can safely use `modified_beam_search`.
     *
     * This is not a preference. sherpa-onnx validates the decoding method when
     * the recognizer is built, and unsupported families answer with `exit(-1)`
     * — not an exception, but the process gone. NeMo TDT accepts the value, but
     * the implementation before sherpa-onnx v2.0.2 could intermittently emit
     * empty or hallucinated text (upstream #3267, fixed by #4084). The bundled
     * v2.0.3 carries the fix, but beam search as an accuracy setting has not
     * been measured or exercised on a phone, so it stays false.
     */
    val supportsBeamSearch: Boolean = false,
    /**
     * Whether the recognizer config for this family has a language field at all.
     *
     * The transducer and CTC families do not: sherpa-onnx exposes no language on
     * `OfflineTransducerModelConfig`, `OfflineDolphinModelConfig` or the NeMo CTC
     * config, so those models decide the language from the audio whatever the
     * user picked. The picker still offers the languages they cover, because the
     * choice governs how the transcript is punctuated, but nothing here can pin
     * the decoder and this flag is what keeps the two facts apart.
     */
    val acceptsLanguage: Boolean = false,
) {

    // Kaldi's dither=1 on int16 audio is approximately 1 / 32768 here. It is
    // the upstream workaround for Parakeet returning no tokens on valid audio
    // with an all-zero dither setting (sherpa-onnx #2258).
    NEMO_TRANSDUCER("nemo_transducer", featureDither = 0.00003f),
    SENSE_VOICE(acceptsLanguage = true),
    MOONSHINE,
    DOLPHIN_CTC,
    CANARY(acceptsLanguage = true),
    NEMO_CTC,
    PARAFORMER,

    /**
     * Moonshine v2: two `.ort` graphs instead of v1's four `.onnx` files. The
     * preprocessor is folded into the encoder and the cached and uncached
     * decoders are one merged graph. A separate constant rather than a flag,
     * because the file names and the sherpa-onnx config fields both differ.
     */
    MOONSHINE_V2,
    OMNILINGUAL_CTC,

    /**
     * An icefall Zipformer transducer. The same three graphs as NeMo's
     * transducer, under sherpa-onnx's plain "transducer" type. The type is
     * always named: left empty, sherpa-onnx looks for one in the encoder's
     * metadata and ends the process when there is none, as in Kanaria's. Its
     * transcript is rebuilt from the tokens and may need lower-casing; see
     * [joinsTokens] and [transcribesInCapitals].
     */
    ZIPFORMER_TRANSDUCER("transducer"),

    /**
     * Qwen3-ASR: an audio encoder feeding a Qwen3 LLM decoder, which reads a
     * Hugging Face tokenizer directory instead of a `tokens.txt`. Its config
     * has no language field, so it always detects.
     */
    QWEN3_ASR,

    /**
     * Telegram's TinyASR, on its own engine ([TinyAsrEngine]) instead of
     * sherpa-onnx: sherpa's exports hold one language each, and its 2.0.4
     * decodes four of them. Everything around the decode -- windows, pauses,
     * overlaps, recovery -- is shared with the sherpa families, which is why it
     * is one of them.
     */
    TINY_ASR,
    ;

    /**
     * Whether this family is told, per decode, which languages the speaker may
     * be using; see [candidateLanguages]. Unlike [acceptsLanguage], nothing is
     * rebuilt when the choice changes.
     */
    val choosesAmongLanguages: Boolean get() = this == TINY_ASR

    /**
     * Whether the transcript has to be rebuilt from the decoded tokens.
     *
     * sherpa-onnx drops the word-boundary spaces when it joins tokens in a
     * non-Latin script, so the Korean Zipformer answers
     * "지하철에서다리를벌리고앉지마라." although every token it emitted carries its
     * own leading space. Concatenating the tokens is the text the model made.
     *
     * The NeMo transducers for a narrower reason. The same joining step in
     * sherpa-onnx 1.13.8 deletes the space before *every* ASCII punctuation
     * mark, opening ones included, so Parakeet Unified's "to $1,200" arrives
     * as "to$1,200", and v2 does the same with its "$". Their tokens still
     * carry the space; see [joinTokens] for the marks it is rightly removed
     * before.
     */
    val joinsTokens: Boolean
        get() = this == ZIPFORMER_TRANSDUCER || this == NEMO_TRANSDUCER

    /** [tokens] as the model spelled them; see [joinsTokens] and [joinTokens]. */
    fun joinedText(tokens: Array<String>): String =
        joinTokens(tokens, closingUpPunctuation = this == NEMO_TRANSDUCER)

    /**
     * Whether this family was trained on upper-cased transcripts.
     *
     * The icefall recipes normalise their training text to capitals, so the
     * Vietnamese Zipformer answers "ÂM LƯỢNG TIVI GIẢM". The styler cannot undo
     * that alone: it keeps two-to-four letter capitals as acronyms, and most
     * Vietnamese syllables are exactly that long.
     */
    val transcribesInCapitals: Boolean get() = this == ZIPFORMER_TRANSDUCER

    /**
     * Whether the accuracy setting changes the recognizer this family builds.
     *
     * It reaches exactly two config fields, and greedy search reads neither:
     * `decodingMethod` is pinned, and `maxActivePaths` is the beam width a beam
     * search would have used. So while [supportsBeamSearch] is false the three
     * accuracy settings produce an identical recognizer -- and treating quality
     * as part of this family's loaded identity rebuilds a several-hundred-
     * megabyte ONNX graph to arrive at the one already in memory.
     */
    val nativeConfigVariesWithQuality: Boolean get() = supportsBeamSearch

    /**
     * The quality this family's recognizer is actually built at, so a reload
     * decision cannot turn on a distinction the native config does not have.
     */
    fun effectiveQuality(quality: TranscriptionQuality): TranscriptionQuality =
        if (nativeConfigVariesWithQuality) quality else TranscriptionQuality.DEFAULT

    /** The only safe way to turn a quality setting into a decoding method. */
    fun decodingMethod(quality: TranscriptionQuality): String =
        if (supportsBeamSearch) quality.sherpaDecodingMethod else GREEDY_SEARCH

    companion object {
        const val GREEDY_SEARCH = "greedy_search"

        /**
         * Marks no word-boundary space belongs in front of, which is the part
         * of sherpa-onnx's own joining worth keeping: a NeMo model that emits a
         * bare word boundary before a comma would otherwise type "word ,".
         */
        private const val CLOSING_PUNCTUATION = ",.!?;:%)]}"

        /**
         * [tokens] as the model spelled them, without the first word's leading
         * space -- and, with [closingUpPunctuation], without a space in front
         * of a closing mark either. Opening marks keep theirs: "$", "&", "(".
         */
        fun joinTokens(tokens: Array<String>, closingUpPunctuation: Boolean = false): String {
            if (!closingUpPunctuation) return tokens.joinToString("").trim(' ')
            val text = StringBuilder()
            for (token in tokens) {
                if (token.isNotEmpty() && token[0] in CLOSING_PUNCTUATION) {
                    while (text.endsWith(' ')) text.setLength(text.length - 1)
                }
                text.append(token)
            }
            return text.toString().trim(' ')
        }

        /**
         * [text] in lower case when it has no lower-case letter at all, which is
         * what a capitals-trained model looks like; anything mixed is left alone.
         * Scripts without case -- the Korean Zipformer's -- pass through.
         */
        fun lowercasingCapitals(text: String): String {
            val letters = text.filter(Char::isLetter)
            val shouted = letters.any(Char::isUpperCase) && letters.none(Char::isLowerCase)
            return if (shouted) text.lowercase() else text
        }
    }
}

/** One file of a model, pinned by exact byte length and SHA-256 as it is downloaded. */
data class PinnedFile(
    val path: String,
    val sizeBytes: Long,
    val sha256: String,
    /** Optional repository-relative path that overrides [LocalModelDescriptor.pathPrefix]. */
    val remotePath: String? = null,
    /** What the file holds once unpacked, for a download that is a gzip of it. */
    val unpacked: UnpackedFile? = null,
) {
    /** What is on the phone at [path] once the model is installed. */
    val installed: UnpackedFile get() = unpacked ?: UnpackedFile(sizeBytes, sha256)
}

data class UnpackedFile(val sizeBytes: Long, val sha256: String)

/** The models with a [LocalModelDescriptor.hotwordVocabularyFile]. */
internal val MODELS_WITH_HOTWORD_VOCABULARY = setOf(
    "parakeet-unified-0.6b-en",
)

data class LocalModelDescriptor(
    val id: String,
    val displayName: String,
    val engine: LocalModelEngine,
    /** Hugging Face repository the files are fetched from. */
    val repository: String,
    /** Immutable commit the files are fetched at. */
    val revision: String,
    val files: List<PinnedFile>,
    val sizeBytes: Long,
    val minimumRamGB: Int,
    val languages: String,
    val englishOnly: Boolean = false,
    val sherpaFamily: SherpaFamily? = null,
    /**
     * Which language codes this model can be asked for. Empty means no
     * restriction, which is the honest answer for whisper's multilingual builds:
     * they cover every language the picker offers.
     */
    val languageCodes: Set<String> = emptySet(),
    /**
     * True when the decoder picks the language from the audio and no request can
     * pin it. The languages in [languageCodes] are still offered, because the
     * choice decides how the transcript is punctuated, but the picker says
     * plainly that it does not steer the decoder.
     */
    val detectsLanguage: Boolean = false,
    /** Whether short recordings may use a cropped whisper encoder window. */
    val cropsAudioContext: Boolean = false,
    /** Optional remote directory stripped from the installed model paths. */
    val pathPrefix: String? = null,
) {
    /**
     * Which languages this model can translate speech *into*.
     *
     * Derived rather than declared, because only two things in the catalog can
     * translate at all and both derive it from something already written down.
     * Canary is a speech-translation model across exactly the languages it
     * lists; a multilingual whisper build has the `<|translate|>` task, whose
     * only trained target is English. Everything else transcribes the language
     * it heard, so an empty set here is the ordinary answer and the one the
     * translate row reports as unsupported. See
     * [com.vocahq.vocaphone.core.ModelTranslationSupport].
     */
    val translationTargets: Set<String>
        get() = when {
            sherpaFamily == SherpaFamily.CANARY -> languageCodes
            // The `distil` special case is gone with the models it was written
            // for. Distil-Whisper is an English-only distillation that the iOS
            // catalog listed as "100 languages", so its rows needed excluding
            // by id from a rule that reads `englishOnly`; nothing in either
            // catalog is mislabelled that way any more.
            englishOnly -> emptySet()
            engine == LocalModelEngine.WHISPER -> setOf("en")
            else -> emptySet()
        }

    /**
     * Whether translating needs the spoken language named explicitly.
     *
     * Canary has no detection mode: its config carries a source language and
     * takes whatever it is given, so "auto" has to be resolved to a real code
     * before the recognizer is built and English is the only defensible guess.
     * That is harmless while source and target match — the model was going to
     * assume something either way — but once the two differ it decides what the
     * audio is being translated *from*, and a German speaker left on Automatic
     * gets German translated as though it were English. Whisper is the opposite:
     * it detects the language and then translates, so it needs nothing here.
     */
    val translationNeedsExplicitSource: Boolean
        get() = sherpaFamily == SherpaFamily.CANARY

    val sizeLabel: String
        get() = if (sizeBytes >= 1_000_000_000) {
            "%.1f GB".format(sizeBytes / 1_000_000_000.0)
        } else {
            "${sizeBytes / 1_000_000} MB"
        }

    /** The single file a whisper.cpp context is initialized from. */
    val primaryFile: PinnedFile get() = files.first()

    /**
     * Whether a custom word list can reach this model while it decodes.
     *
     * Whisper's decoder reads previous text tokens, which is the slot a
     * vocabulary prompt goes into, Qwen3-ASR is a language model whose chat
     * prompt takes hotwords, and Parakeet Unified's transducer boosts them
     * in its beam search (see
     * [com.vocahq.vocaphone.core.RecognitionHints]). The other sherpa families
     * have no equivalent: the CTC and non-autoregressive ones condition on
     * audio alone, and the other transducers are left out for the reasons
     * under [hotwordVocabularyFile].
     */
    val supportsCustomVocabulary: Boolean
        get() = engine == LocalModelEngine.WHISPER ||
            sherpaFamily == SherpaFamily.QWEN3_ASR ||
            hotwordVocabularyFile != null

    /**
     * The app-bundled BPE vocabulary that lets this model's transducer take
     * the user's words as hotwords, or null for a model that does not.
     *
     * sherpa-onnx biases a NeMo transducer only in `modified_beam_search`, and
     * only with a vocabulary to split each hotword into the model's word
     * pieces. The pinned exports carry the token table but not the vocabulary,
     * so the app ships one per model, derived from NVIDIA's checkpoint by
     * `tools/model-pins/bpe_vocab.py` and checked against the pinned
     * `tokens.txt` by `check_catalogs.py`.
     *
     * Parakeet Unified, an RNN-T. Parakeet v2, a TDT model, had one too from
     * sherpa-onnx 2.0.2 (which fixed TDT beam search, #3267 / #4084) until it
     * retired onto Unified (docs/local-model-review.md). Parakeet v3 dropped
     * clauses from long dictations when its beam search boosted a long list, so
     * Ultra, its successor on the same tokenizer, stays greedy until it is
     * measured. No other transducer has been measured with hotwords. Opting one in is a vocabulary file and an entry
     * in [MODELS_WITH_HOTWORD_VOCABULARY]. The file is named
     * `<model id>.bpe.vocab`, the same on both platforms; it is an asset here.
     */
    val hotwordVocabularyFile: String?
        get() = if (id in MODELS_WITH_HOTWORD_VOCABULARY) "$id.bpe.vocab" else null

    /**
     * What the language picker may offer for this model.
     *
     * Almost always [languageCodes], and empty still means "no restriction".
     * The exception is the pre-large-v3 Whisper builds: they cover every
     * language the picker knows except Cantonese, which is a claim that can only
     * be made by listing the rest. See [LARGE_V3_ONLY_LANGUAGES].
     */
    val selectableLanguageCodes: Set<String>
        get() = when {
            languageCodes.isNotEmpty() -> languageCodes
            engine != LocalModelEngine.WHISPER -> emptySet()
            "large-v3" in id -> emptySet()
            else -> PICKER_LANGUAGES - LARGE_V3_ONLY_LANGUAGES
        }
}


fun catalogLanguageCode(raw: String?): String? {
    if (raw.isNullOrBlank()) return null
    val lowered = raw.trim().lowercase(Locale.ROOT)
    if ("emoji" in lowered || "dictation" in lowered || "vocaphone" in lowered) return null
    val localePart = lowered.substringBefore('@')
    if ('.' in localePart) return null
    val bcp47 = localePart.replace('_', '-')
    var code = Locale.forLanguageTag(bcp47).language.lowercase(Locale.ROOT).ifBlank {
        localePart.split('-').firstOrNull().orEmpty()
    }
    if (code.startsWith("zh")) code = "zh"
    if (code == "fil") code = TranscriptionLanguage.FILIPINO.wireValue
    // What a phone or keyboard set to Norwegian says it is.
    if (code == "nb" || code == "nn") code = TranscriptionLanguage.NORWEGIAN.wireValue
    if (code == TranscriptionLanguage.AUTOMATIC.wireValue || code == "und" || code == "mul") return null
    if (code !in PICKER_LANGUAGES) return null
    return code
}

/** Every code the picker can show, which is the ceiling on any coverage claim. */
private val PICKER_LANGUAGES: Set<String> by lazy {
    TranscriptionLanguage.entries
        .filter { it != TranscriptionLanguage.AUTOMATIC }
        .map { it.wireValue }
        .toSet()
}

/**
 * Everything the phone can run without the gateway.
 *
 * whisper.cpp models come from `ggerganov/whisper.cpp` and sherpa-onnx models
 * from the Hugging Face mirrors of the k2-fsa release assets. Both are pinned
 * per file by SHA-256 at an immutable revision: the GitHub release tarballs
 * publish no checksums, and the mirrors expose one for every weight file.
 */
object LocalModelCatalog {
    private const val WHISPER_REPOSITORY = "ggerganov/whisper.cpp"
    private const val WHISPER_REVISION = "5359861c739e955e79d9a303bcbc70fb988958b1"

    /**
     * The Q8_0 build of each size, multilingual only.
     *
     * whisper.cpp is the fallback engine here, not the recommended one: it is
     * the only engine in the `fdroid` flavor and on x86_64, and the only one a
     * custom word list can reach. What it has to be is four rungs across the
     * RAM range that all cover the hundred languages sherpa does not.
     *
     * **Q8_0 rather than Q5.** The pinned ggml ARM repack implementation
     * supports Q8 but not Q5. This favors Q8 on supported CPUs, but the
     * desktop matrix benchmark does not establish phone transcription speed
     * or WER. Q5 saves download and resident weight memory; revisit that trade
     * with device measurements rather than treating Q8 as universally faster.
     *
     * **No F16 builds.** Roughly twice the weight storage of Q8_0.
     *
     * **No `.en` builds.** English-only whisper is dominated by the Parakeet
     * builds, the 110M one at a fraction of the size, so the only thing whisper is kept
     * for here is the language coverage the `.en` builds do not have.
     */
    private val whisper: List<LocalModelDescriptor> = listOf(
        model("tiny-q8_0", "Whisper Tiny", 43_537_433L,
            "c2085835d3f50733e2ff6e4b41ae8a2b8d8110461e18821b09a15c40c42d1cca", 2, "100 languages"),
        model("base-q8_0", "Whisper Base", 81_768_585L,
            "c577b9a86e7e048a0b7eada054f4dd79a56bbfa911fbdacf900ac5b567cbb7d9", 2, "100 languages"),
        model("small-q8_0", "Whisper Small", 264_464_607L,
            "49c8fb02b65e6049d5fa6c04f81f53b867b5ec9540406812c643f177317f779f", 3, "100 languages"),
        model("large-v3-turbo-q8_0", "Whisper Large v3 Turbo", 874_188_075L,
            "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1", 6, "100 languages"),
        // TheStage AI's TheWhisper: Whisper Large v3 Turbo fine-tuned (CC-BY-4.0),
        // with the same architecture and weight shapes, so the same speed and
        // memory as the row above. Its card reports Open ASR English 5.65
        // against 8.75 for stock Turbo, and FLEURS Hindi 8.69 against 40.79.
        // The Q8_0 GGML build is a community conversion of the standard
        // checkpoint (cstr/thewhisper-large-v3-turbo-GGML), pinned by
        // revision. A row beside stock Turbo, not a replacement, until it is
        // measured here: its card covers 39 languages and is silent on the rest.
        model("thewhisper-large-v3-turbo-q8_0", "TheWhisper Large v3 Turbo", 874_207_906L,
            "7607eb47d5fe50ff9a5994cbbb3e585649ff77536471df29314a46cbac6aef2e", 6, "100 languages",
            repository = "cstr/thewhisper-large-v3-turbo-GGML",
            revision = "6ca65424f45f7b73365e2808cfa74d7d62cc3be8",
            fileName = "thewhisper-large-v3-turbo-q8_0.bin"),
    )

    val all: List<LocalModelDescriptor> = whisper + SherpaModelCatalog.all

    /**
     * sherpa-onnx ships as a prebuilt JNI library, so it is absent from builds
     * that compile everything from source (the `fdroid` flavor), and the tree
     * only carries the two Arm ABIs for the flavors that do include it. An
     * x86_64 emulator still runs every whisper.cpp model because that one is
     * built from source for whatever ABI Gradle asks for. Only the first ABI
     * counts: an x86_64 device that translates Arm lists both, and runs the
     * whole app as x86_64.
     */
    val sherpaAvailable: Boolean by lazy {
        BuildConfig.SHERPA_ONNX &&
            Build.SUPPORTED_ABIS?.firstOrNull().let { it == "arm64-v8a" || it == "armeabi-v7a" }
    }

    fun find(id: String): LocalModelDescriptor? = all.firstOrNull { it.id == id }

    fun recommended(
        totalRamGB: Long,
        mediaPerformanceClass: Int = Build.VERSION.MEDIA_PERFORMANCE_CLASS,
        abi: String = Build.SUPPORTED_ABIS?.firstOrNull().orEmpty(),
        sherpaAvailable: Boolean = LocalModelCatalog.sherpaAvailable,
        cpuCores: Int = Runtime.getRuntime().availableProcessors(),
        maxCpuKHz: Int = 0,
        language: String = Locale.getDefault().language,
    ): LocalModelDescriptor = recommended(
        DeviceProfile(
            totalRamGB = totalRamGB,
            cpuCores = cpuCores,
            performanceClass = mediaPerformanceClass,
            abi = abi,
            maxCpuKHz = maxCpuKHz,
            sherpaAvailable = sherpaAvailable,
            language = language,
        ),
    )

    /**
     * The default pick: the first of [recommendations], which is the one that
     * covers this phone's language best.
     */
    fun recommended(profile: DeviceProfile): LocalModelDescriptor =
        recommendations(profile).firstOrNull()?.model ?: lastResort(profile)

    /**
     * Three or four models worth offering on this phone, best first.
     *
     * One recommendation cannot answer the question people actually have. A
     * phone that can run the 0.6B Parakeet encoder should be told so, but the
     * person holding it may want their own language instead of English, or a
     * 100 MB download instead of a 670 MB one on mobile data. So the picker
     * offers the accurate English model, the widest multilingual model, the
     * specialist for the phone's own language, and the smallest thing that
     * still covers that language, deduplicated and capped at four.
     *
     * The first entry leads: the phone's own language decides which of the
     * roles that is.
     */
    fun recommendations(profile: DeviceProfile): List<ModelPick> {
        val english = bestEnglish(profile)
        val multilingual = bestMultilingual(profile)
        val regionalLanguage = profile.languages.firstOrNull { it != "en" } ?: profile.language
        val regional = starterForLanguage(regionalLanguage)?.takeIf { profile.fits(it) }
            ?: smallPhoneStarter(regionalLanguage)?.takeIf { profile.fits(it) }?.takeUnless {
                multilingual?.engine == LocalModelEngine.SHERPA_ONNX &&
                    multilingual.coversLanguage(regionalLanguage)
            }
        val compact = smallestCovering(profile)

        // First role wins when two roles land on the same model, which is why
        // the order these are added in is the order the picker shows.
        val picks = LinkedHashMap<String, ModelPick>()
        fun add(role: ModelPickRole, model: LocalModelDescriptor?) {
            if (model == null) return
            picks.putIfAbsent(model.id, ModelPick(role, model))
        }
        val coversEverything = multilingual?.coversAll(profile.languages) == true
        when {
            profile.englishOnly -> {
                add(ModelPickRole.ENGLISH, english)
                add(ModelPickRole.MULTILINGUAL, multilingual)
            }
            profile.languages.size > 1 && coversEverything -> {
                add(ModelPickRole.MULTILINGUAL, multilingual)
                add(ModelPickRole.REGIONAL, regional)
                add(ModelPickRole.ENGLISH, english)
            }
            else -> {
                add(ModelPickRole.REGIONAL, regional)
                add(ModelPickRole.MULTILINGUAL, multilingual)
                add(ModelPickRole.ENGLISH, english)
            }
        }
        add(ModelPickRole.COMPACT, compact)

        val ordered = picks.values.toList().take(4)
        return ordered.ifEmpty {
            listOf(ModelPick(ModelPickRole.COMPACT, lastResort(profile)))
        }
    }

    /**
     * The most accurate English model this phone can hold. Parakeet first: on
     * anything with a 4 GB budget it is both faster and more accurate than the
     * Whisper of the same size, and it is the reason this list is not one line.
     */
    private fun bestEnglish(profile: DeviceProfile): LocalModelDescriptor? =
        firstFitting(profile, ENGLISH_PREFERENCE)
            ?: whisper.filter { profile.fits(it) && it.englishOnly }
                .maxByOrNull { scoreModel(it, profile) }
            ?: recommendedWhisper(profile)

    internal fun bestMultilingual(profile: DeviceProfile): LocalModelDescriptor? =
        MULTILINGUAL_PREFERENCE.firstNotNullOfOrNull { id ->
            find(id)?.takeIf { profile.fits(it) && it.coversAll(profile.languages) }
        } ?: whisper.filter { profile.fits(it) && !it.englishOnly && it.coversAll(profile.languages) }
            // Before settling for a model that covers the first language only:
            // Whisper is what covers English and Hindi together.
            .maxByOrNull { scoreModel(it, profile) }
            ?: MULTILINGUAL_PREFERENCE.firstNotNullOfOrNull { id ->
            find(id)?.takeIf { profile.fits(it) && it.coversLanguage(profile.language) }
        } ?: whisper.filter { profile.fits(it) && !it.englishOnly }
            .maxByOrNull { scoreModel(it, profile) }

    private fun smallestCovering(profile: DeviceProfile): LocalModelDescriptor? =
        smallest(all.filter { profile.fits(it) && it.coversAll(profile.languages) })
            ?: smallest(all.filter { profile.fits(it) && it.coversLanguage(profile.language) })

    /**
     * The smallest download of [models]. A TinyASR row goes before Whisper Tiny,
     * which is half a megabyte less than some of them and far less accurate.
     */
    internal fun smallest(models: List<LocalModelDescriptor>): LocalModelDescriptor? =
        models.filter { it.sherpaFamily == SherpaFamily.TINY_ASR }.ifEmpty { models }
            .minWithOrNull(
                compareBy<LocalModelDescriptor> { it.sizeBytes }.thenBy { it.minimumRamGB }.thenBy { it.id },
            )

    private fun firstFitting(
        profile: DeviceProfile,
        ids: List<String>,
    ): LocalModelDescriptor? = ids.firstNotNullOfOrNull { id ->
        find(id)?.takeIf { profile.fits(it) }
    }

    /** Nothing fit the budget, so fall back to whatever the phone can hold. */
    private fun lastResort(profile: DeviceProfile): LocalModelDescriptor =
        all.filter { isUsableOnDevice(it, profile.totalRamGB, profile.sherpaAvailable) }
            .minByOrNull { it.minimumRamGB }
            ?: all.first()

    /**
     * The fastest sensible Whisper fallback for this CPU class.
     *
     * Never leads with a model [isSlowOnMobile] marks, even where the hardware
     * could hold it. This used to be true by accident: first run picks the
     * English build where it can, and the `.en` builds stopped at medium, so a
     * flagship without sherpa was offered a 539 MB download rather than a large
     * one. Dropping the `.en` builds removed that ceiling and left a first run
     * that opens by asking for 874 MB on a phone radio. The large build stays in
     * the catalog and stays selectable -- what it must not be is the automatic
     * answer, which is the same rule the picker's own "heavier" mark encodes.
     */
    fun recommendedWhisper(profile: DeviceProfile): LocalModelDescriptor {
        val fitting = whisper.filter { profile.fits(it) }
        val firstRun = fitting.filterNot { isSlowOnMobile(it) }.ifEmpty { fitting }
        return firstRun.maxByOrNull { scoreModel(it, profile) }
            ?: whisper.filter { isUsableOnDevice(it, profile.totalRamGB, sherpaAvailable = false) }
                .minByOrNull { it.sizeBytes }
            ?: whisper.first()
    }

    /**
     * Whisper medium and larger are too heavy for live dictation on a phone.
     * Medium is a full decoder; it is often slower than large-v3-turbo at the
     * same quant. The catalog still offers them; the tile is marked so the
     * download is an informed choice.
     */
    fun isSlowOnMobile(model: LocalModelDescriptor): Boolean {
        if (model.engine != LocalModelEngine.WHISPER) return false
        return whisperClass(model.id) >= 4
    }

    /**
     * Warn only when a slower Whisper class or full-precision variant is
     * selected. Sherpa file size is not a speed signal, so a working Parakeet
     * must not look "too big".
     */
    fun needsHeavierWarning(
        selected: LocalModelDescriptor,
        profile: DeviceProfile,
    ): Boolean {
        if (selected.engine != LocalModelEngine.WHISPER) return false
        val recommended = recommendedWhisper(profile)
        return whisperClass(selected.id) > whisperClass(recommended.id) ||
            (whisperClass(selected.id) == whisperClass(recommended.id) &&
                selected.sizeBytes > recommended.sizeBytes * 2)
    }

    fun isUsableOnDevice(
        model: LocalModelDescriptor,
        totalRamGB: Long,
        sherpaAvailable: Boolean = LocalModelCatalog.sherpaAvailable,
    ): Boolean =
        totalRamGB >= model.minimumRamGB &&
            (model.engine != LocalModelEngine.SHERPA_ONNX || sherpaAvailable)

    /** Everything this device can actually run, smallest first. */
    fun usableOnDevice(totalRamGB: Long): List<LocalModelDescriptor> =
        all.filter { isUsableOnDevice(it, totalRamGB) }

    private fun model(
        name: String,
        displayName: String,
        sizeBytes: Long,
        sha256: String,
        minimumRamGB: Int,
        languages: String,
        englishOnly: Boolean = false,
        repository: String = WHISPER_REPOSITORY,
        revision: String = WHISPER_REVISION,
        fileName: String = "ggml-$name.bin",
    ) = LocalModelDescriptor(
        id = name,
        displayName = displayName,
        engine = LocalModelEngine.WHISPER,
        repository = repository,
        revision = revision,
        files = listOf(PinnedFile(fileName, sizeBytes, sha256)),
        sizeBytes = sizeBytes,
        minimumRamGB = minimumRamGB,
        languages = languages,
        englishOnly = englishOnly,
        languageCodes = if (englishOnly) setOf("en") else emptySet(),
        // The larger encoders are much more sensitive to an off-distribution
        // cropped window. Tiny through small retain the short-dictation speedup;
        // medium and large keep Whisper's trained thirty-second context.
        cropsAudioContext = "medium" !in name && "large" !in name,
    )

    fun downloadUrl(model: LocalModelDescriptor, file: PinnedFile): String {
        val path = file.remotePath ?: listOfNotNull(model.pathPrefix, file.path).joinToString("/")
        return "https://huggingface.co/${model.repository}/resolve/${model.revision}/$path"
    }

    /**
     * The first-run pick for [language], or null when the catalog has no
     * specialist and scoring should choose a small Whisper instead.
     *
     * English gets the 132 MB Parakeet 110M rather than the 661 MB 0.6B, and
     * other languages get a compact specialist.
     *
     * This is the first transcription most people ever see, so "compact" is a
     * tie-breaker here and never the whole argument. Hindi has IndicConformer.
     * The rest of the Indic and South East Asian range has no specialist good
     * enough to lead any more -- Dolphin Small was retired for how often it got
     * those languages wrong -- so they fall through to Whisper scoring, which also keeps the 874 MB large build
     * off first run.
     */
    internal fun starterForLanguage(language: String): LocalModelDescriptor? {
        val id = when (language.lowercase(Locale.ROOT)) {
            "en" -> "parakeet-tdt-ctc-110m-en"
            "de", "es", "fr" -> "canary-180m-flash"
            "zh", "yue" -> "sense-voice"
            // Kanaria: fewer errors than SenseVoice's Japanese and the retired
            // Parakeet's, in 287 MB.
            "ja" -> "kanaria-ja"
            "ru" -> "giga-am-v4-ru"
            // A Vietnamese specialist trained on 70,000 hours, in 77 MB.
            "vi" -> "zipformer-vi"
            // IndicConformer: about a quarter of Whisper Small's errors on
            // FLEURS Hindi. A phone without sherpa, or without the memory,
            // still falls through to Whisper scoring.
            "hi" -> "indic-conformer-hi"
            in TINY_ASR_LEADS -> return tinyAsr(language)
            else -> null
        }
        return id?.let { find(it) }
    }

    /**
     * The start for a language whose only other answer is Whisper: the
     * multilingual Parakeet does not cover it, or the phone is too small for it.
     * Without TinyASR, such a phone started on Whisper Tiny to Small.
     */
    private fun smallPhoneStarter(language: String): LocalModelDescriptor? = tinyAsr(language)

    /** TinyASR's row for [language], or null. */
    private fun tinyAsr(language: String): LocalModelDescriptor? = language.lowercase(Locale.ROOT).let { code ->
        all.firstOrNull { it.sherpaFamily == SherpaFamily.TINY_ASR && it.coversLanguage(code) }
    }
}

/**
 * Why a model is being offered. The picker shows this next to each alternate,
 * so the four picks read as four different answers rather than a ranking.
 */
enum class ModelPickRole(val label: String) {
    ENGLISH("Best for English"),
    MULTILINGUAL("Multilingual"),
    REGIONAL("Your language"),
    COMPACT("Small download"),
}

data class ModelPick(val role: ModelPickRole, val model: LocalModelDescriptor)

/**
 * English models best first. Parakeet leads wherever the budget allows it.
 *
 * Parakeet Unified is the 0.6B English model, in place of v2: the same download
 * and memory, with fewer errors on every LibriSpeech set. See the note on it in
 * `SherpaModelCatalog`. v2 has retired onto it.
 *
 * The 110M Parakeet is the small English model: a fifth of the 0.6B's download,
 * about three times as fast on the same CPU, at 3.00 against 1.75 WER for v2 on
 * LibriSpeech test-clean. See the note on it in `SherpaModelCatalog`.
 */
private val ENGLISH_PREFERENCE = listOf(
    "parakeet-unified-0.6b-en",
    "parakeet-tdt-ctc-110m-en",
)

/**
 * Multilingual models by breadth of coverage, widest first.
 *
 * Rumble-2-Flash is deliberately absent. It is wider than any of these, but it
 * is a Qwen3-ASR 0.6B fine-tune, which Whisper large-v3 beats on every
 * multilingual benchmark Qwen publishes, and a 651 MB first-run download is the
 * thing [recommendedWhisper] already refuses to lead with. It stays one tap away
 * in the full list.
 */
private val MULTILINGUAL_PREFERENCE = listOf(
    "parakeet-tdt-0.6b-ultra",
    "canary-180m-flash",
    "sense-voice",
)

/**
 * Languages TinyASR leads in: at least 30% fewer errors on FLEURS than the
 * multilingual Parakeet, for Thai than Omnilingual and for Korean than SenseVoice.
 * See docs/local-model-review.md.
 */
private val TINY_ASR_LEADS =
    setOf("bg", "cs", "el", "et", "fi", "hr", "hu", "ko", "lt", "lv", "ro", "sk", "sl", "th")

internal val SENSE_VOICE_LANGUAGES = setOf("zh", "en", "ja", "ko", "yue")

/**
 * Rumble-2-Flash's 45 languages, less the ones the picker does not offer
 * (Afrikaans, Bosnian, Cebuano, Basque, Icelandic, Macedonian, Albanian).
 * Filipino is the picker's `tl` and Norwegian Bokmål its `no`. Every one of
 * Qwen3-ASR's languages, which it replaced, is here.
 */
internal val RUMBLE_LANGUAGES = setOf(
    "zh", "en", "yue", "ar", "de", "fr", "es", "pt", "id", "it", "ko", "ru", "th",
    "vi", "ja", "tr", "hi", "ms", "nl", "sv", "da", "fi", "pl", "cs", "tl", "fa",
    "el", "hu", "ro", "bn", "ca", "hr", "lt", "lv", "mt", "no", "sr", "uk",
)

/** NVIDIA Parakeet TDT 0.6B v3: 25 European languages. */
internal val PARAKEET_V3_LANGUAGES = setOf(
    "bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it",
    "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk",
)

/**
 * Cantonese is the one language OpenAI added after Whisper v2.
 *
 * Every multilingual build before large-v3 stops at 99 language tokens, and the
 * hundredth id lands on the token those models use for something else: the
 * decode does not fail, it just comes back wrong. whisper.cpp will happily
 * accept the string, so the catalog is where this has to be caught.
 */
private val LARGE_V3_ONLY_LANGUAGES = setOf("yue")

/**
 * Whether this model transcribes [language] at all.
 *
 * Every model that covers a fixed list declares it in [languageCodes],
 * including the ones that detect the language themselves: a model that decides
 * for itself still only knows 25 languages, and the picker has to be able to say
 * which. Empty means no restriction, which is the honest answer for whisper's
 * multilingual builds apart from [LARGE_V3_ONLY_LANGUAGES].
 */
fun LocalModelDescriptor.coversAll(languages: List<String>): Boolean =
    languages.all { coversLanguage(it) }

fun LocalModelDescriptor.coversLanguage(language: String): Boolean {
    val lang = language.lowercase(Locale.ROOT)
    if (lang.isBlank()) return true
    if (englishOnly) return lang == "en"
    if (languageCodes.isNotEmpty()) return lang in languageCodes
    if (engine == LocalModelEngine.WHISPER && lang in LARGE_V3_ONLY_LANGUAGES) {
        return "large-v3" in id
    }
    return true
}
