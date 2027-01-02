package com.vocahq.vocaphone.local

/**
 * sherpa-onnx models, pinned per file against the Hugging Face mirrors of the
 * k2-fsa release assets.
 *
 * These cover the ground whisper.cpp does not: transducer and CTC models that
 * are far faster than whisper at the same accuracy on the languages they were
 * trained for, and East Asian coverage whisper handles poorly at small sizes.
 * `SherpaFamily` decides how the files below become an `OfflineModelConfig`.
 */
internal object SherpaModelCatalog {
    val all: List<LocalModelDescriptor> = listOf(
        sherpa(
            id = "omnilingual-300m-ctc",
            languageCodes = setOf(
                "en", "de", "es", "fr", "hi", "bn", "ta", "te", "gu", "pa", "mr", "as",
                "ne", "ur", "th", "vi", "id", "ms", "ar", "sw",
            ),
            detectsLanguage = true,
            displayName = "Omnilingual ASR 300M",
            repository = "csukuangfj2/sherpa-onnx-omnilingual-asr-1600-languages-300M-ctc-int8-2025-11-12",
            revision = "6fc542a3b0661c8278cca1230c34deb989f31202",
            family = SherpaFamily.OMNILINGUAL_CTC,
            sizeBytes = 365_438_543L,
            minimumRamGB = 6,
            languages = "Multilingual · auto-detect",
            files = listOf(
                PinnedFile("model.int8.onnx", 365_352_120L,
                    "e7c4e54ee4c4c47829cc6667d5d00ed8ea7bef1dcfeef0fce766f77752a2726c"),
                PinnedFile("tokens.txt", 86_423L,
                    "a7a044c52cb29cbe8b0dc1953e92cefd4ca16b0ed968177b6beab21f9a7d0b31"),
            ),
        ),
        sherpa(
            id = "parakeet-tdt-ctc-110m-en",
            languageCodes = setOf("en"),
            displayName = "Parakeet TDT-CTC 110M English",
            // The small English model, in place of both Moonshine v2 builds.
            // Upstream publishes this one only as a 458 MB FP32 graph, so the
            // int8 build is VocaHQ's own: dynamic weight quantization of the
            // pinned sherpa-onnx export, reproducible from `quantize.py` in the
            // repository. LibriSpeech, sherpa-onnx 1.13.8, greedy CTC:
            //   test-clean  3.00 WER (FP32 2.93)   test-other  6.20
            // against Moonshine v2 Base's 3.68 / 9.16 on the clips it could
            // decode at all -- Moonshine v2 returns nothing for any window of
            // 9.4 s or more. Cased and punctuated by the model itself.
            repository = "VocaHQ/sherpa-onnx-nemo-parakeet-tdt-ctc-110m-en-int8",
            revision = "548291ccad79f80d9fb75b2de04cc8f6e4f45342",
            family = SherpaFamily.NEMO_CTC,
            sizeBytes = 131_662_124L,
            minimumRamGB = 2,
            languages = "English",
            englishOnly = true,
            files = listOf(
                PinnedFile("model.int8.onnx", 131_652_171L,
                    "9177a9146cf32ee0cc8152276ef95116f312018d316be37ccf57f7efea81fc1a"),
                PinnedFile("tokens.txt", 9_953L,
                    "450e56bd2f036fe5b6aa821865838cc5aa9d8b0106134ce9a9ba0664abe6cd10"),
            ),
        ),
        sherpa(
            id = "parakeet-unified-0.6b-en",
            languageCodes = setOf("en"),
            displayName = "Parakeet Unified 0.6B English",
            // NVIDIA's newest English Parakeet, and the English pick in place of
            // v2: a FastConformer RNN-T (not TDT) with the same int8 encoder size
            // and working memory, and fewer errors on every set measured.
            // tools/asr-bench through the iOS decode path, sherpa-onnx 1.13.8,
            // greedy, WER on the model's own text:
            //   LibriSpeech clean 1.46 (v2 1.74)   other 3.54 (v2 4.11)
            //   45-90 s long-form 1.98 (v2 2.12)
            // The export carries only the offline half of the model. It writes its
            // own punctuation and capitals and, in conversational speech, numbers
            // as digits -- "35.3%", "$1,200", "6 p.m." -- which finishing leaves
            // alone. NVIDIA Open Model License, where v2 and Ultra are CC-BY-4.0. See
            // docs/local-model-review.md.
            repository = "csukuangfj2/sherpa-onnx-nemo-parakeet-unified-en-0.6b-int8-non-streaming",
            revision = "8c3a10fb13408c7a7054f6898958bf1c64a8d6c7",
            family = SherpaFamily.NEMO_TRANSDUCER,
            sizeBytes = 663_043_117L,
            minimumRamGB = 4,
            languages = "English",
            englishOnly = true,
            files = listOf(
                PinnedFile("encoder.int8.onnx", 654_040_552L,
                    "6716910b7a0833997fec7a410494c995d70124001a0e9b66d6370d6aced577e0"),
                PinnedFile("decoder.int8.onnx", 7_257_753L,
                    "a5e223392c90e75f8144cdb5eb95af7625db389e39edef2bd1a9c872b3298fe6"),
                PinnedFile("joiner.int8.onnx", 1_735_860L,
                    "869f43f7d24595c55581ad3bf249a935fb8a71389fbdaa7504b9f46f93140f8a"),
                PinnedFile("tokens.txt", 8_952L,
                    "dc0b4584ab2e4ddbf888425c076c61b736e7356a015250db7d307e6f1a8188ff"),
            ),
        ),
        sherpa(
            id = "parakeet-tdt-0.6b-ultra",
            languageCodes = PARAKEET_V3_LANGUAGES,
            detectsLanguage = true,
            displayName = "Parakeet Ultra 0.6B",
            // Moondream's Parakeet Ultra: NVIDIA's Parakeet TDT 0.6B v3 post-trained,
            // with the same architecture, tokenizer (tokens.txt is byte for byte
            // v3's), 25 languages, size and CC-BY-4.0 license. It replaces v3
            // under a new id so a downloaded v3 is swept as retired rather than
            // failing its SHA-256 check. Moondream reports fewer errors on all 25
            // FLEURS languages (average 11.62 to 9.55). Through sherpa-onnx 2.0.3
            // on the Mac, 14 s windows, greedy, WER (v3 in brackets):
            //   LibriSpeech clean 2.12 (3.22)   other 4.85 (5.77)
            //   45-90 s long-form 10.31 (21.13)
            // See docs/local-model-review.md for FLEURS German, Spanish, French
            // and Russian. Greedy only, as v3 was: its beam search with hotwords
            // has not been measured.
            repository = "csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-ultra-int8",
            revision = "402e1190ce85b9793118ee223db21fb0d12f52db",
            family = SherpaFamily.NEMO_TRANSDUCER,
            sizeBytes = 670_576_835L,
            minimumRamGB = 4,
            languages = "25 languages · auto-detect",
            files = listOf(
                PinnedFile("encoder.int8.onnx", 652_282_345L,
                    "b43072e1b721f18a3df03fcfeb763ff7c4debdf29843598a3aba2f703e2780a3"),
                PinnedFile("decoder.int8.onnx", 11_845_274L,
                    "1fab98fe6c12aded87d2da66272cc9e148d0a0044ce3850a12fe56302ec4a922"),
                PinnedFile("joiner.int8.onnx", 6_355_277L,
                    "8a71aaccfdba3d451775507a889afd2257d2e754463fd81095a8c8f290f924c2"),
                PinnedFile("tokens.txt", 93_939L,
                    "d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"),
            ),
        ),
        sherpa(
            id = "sense-voice",
            languageCodes = SENSE_VOICE_LANGUAGES,
            // sherpa-onnx exposes a language on the SenseVoice config, so a pick
            // here really does pin the decoder rather than only the punctuation.
            detectsLanguage = false,
            displayName = "SenseVoice Small",
            // Pinned to the 2024-07-17 export. The newer 2025-09-09 build
            // decodes badly against both runtimes this repository ships, and it
            // was the one in the catalog. Measured on macOS arm64 with the same
            // sherpa-onnx versions -- v1.12.34 (iOS) and v1.13.6 (Android) --
            // against the model's own `test_wavs`:
            //
            //   ja  2025-09-09  "家中学便当制持合五十円学校贩売交"
            //       2024-07-17  "うちの中学は弁当制で持っていけない場合は..."
            //   ko  2025-09-09  "如万性 하면서面 훨씬过呀"
            //       2024-07-17  "조금만 생각을 하면서 살면 훨씬 편할 거야"
            //   en  2025-09-09  "THE TRIVAL CHIEFTHIN CALLED FOR THE BOY..."
            //       2024-07-17  "the tribal chieftain called for the boy..."
            //   zh  2025-09-09  "开放时间早上九点至下午五点"
            //       2024-07-17  "开饭时间早上九点至下午五点"
            //
            // Japanese and Korean come back as Chinese characters, English
            // loses its casing and its words, and Chinese picks the wrong one.
            // Cantonese is identical on both, so nothing is lost by the older
            // export. Both runtimes fail the same way, so this is the export
            // and not a version range: re-measure before moving the pin.
            repository = "csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17",
            revision = "2365baeacb507f821a0c8120fcee3d484dba7a07",
            family = SherpaFamily.SENSE_VOICE,
            sizeBytes = 239_549_735L,
            minimumRamGB = 2,
            languages = "Mandarin · Cantonese · English · Japanese · Korean",
            files = listOf(
                PinnedFile("model.int8.onnx", 239_233_841L,
                    "c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51"),
                PinnedFile("tokens.txt", 315_894L,
                    "f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc"),
            ),
        ),
        sherpa(
            id = "canary-180m-flash",
            languageCodes = setOf("en", "de", "es", "fr"),
            displayName = "Canary 180M Flash",
            repository = "csukuangfj/sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8",
            revision = "9077164e0d3dd1d5353743e89ceaa1d3a770838c",
            family = SherpaFamily.CANARY,
            sizeBytes = 207_170_046L,
            minimumRamGB = 2,
            languages = "English · German · Spanish · French",
            files = listOf(
                PinnedFile("encoder.int8.onnx", 132_678_643L,
                    "7a75b4e2a5857a6dcc0819503bbe3fad66943db4a3ccf21d3f27c633667d303f"),
                PinnedFile("decoder.int8.onnx", 74_437_848L,
                    "e41a2ab9c0c2fe81a1e8ade5a45fb02a74bc4db7d1f91b89a54a25e2cf79cba2"),
                PinnedFile("tokens.txt", 53_555L,
                    "2dae6fc7815f9640645e0c765522b278ee0cef49b482d91f6913e334628d3e77"),
            ),
        ),
        sherpa(
            id = "giga-am-v4-ru",
            languageCodes = setOf("ru"),
            displayName = "GigaAM v4 Russian",
            // GigaAM v4, in place of v3 under a new id so an already-downloaded
            // v3 directory is swept as retired rather than failing its SHA-256
            // check. Same file layout and memory, MIT. Sber's own average over
            // nine Russian sets drops from 9.51 to 5.99 WER; FLEURS Russian
            // through sherpa-onnx 2.0.3 on the Mac, 200 clips, greedy:
            //   v4 4.71 WER / 1.78 CER   v3 5.26 / 1.51
            // v4 was also trained on English, so English words and phrases
            // inside Russian dictation come out in Latin script; the picker
            // still lists it as Russian only, because nothing here has
            // measured it as an English model.
            //
            // The RNN-T export, not the CTC one. GigaAM publishes both and its
            // own evaluation puts the transducer ahead on every set it reports
            // -- 8.4 average WER against the CTC's 9.2, and Whisper's 25.1 --
            // for 7 MB more download and no measurable latency cost (362 ms
            // against 367 ms on an 11 s clip, arm64, two threads). The
            // difference shows up as punctuation on the sample: the CTC drops
            // the comma in "может быть, украдкой" and invents one after
            // "Ничьих".
            //
            // `punct` rather than the plain export for the same reason it was
            // chosen for the CTC: a bare Russian model emits an unpunctuated
            // stream, which is the one thing dictation cannot paper over.
            //
            // The decoder and joiner are full precision while the encoder is
            // int8 -- that is how upstream ships it, and `quantizedOrPlain` in
            // the recognizers resolves each graph independently because of it.
            repository = "csukuangfj/sherpa-onnx-nemo-transducer-punct-giga-am-v4-ru-en-2026-11-28",
            revision = "963201ca6ea635f0c37efa8b1d1ab62f9b47cdb1",
            family = SherpaFamily.NEMO_TRANSDUCER,
            sizeBytes = 247_400_177L,
            minimumRamGB = 2,
            languages = "Russian",
            files = listOf(
                PinnedFile("encoder.int8.onnx", 240_077_125L,
                    "fb46dc31e87e4984dae9a2505dceb2cb9bf7b45dc12992dd09425dc0a773ce9d"),
                PinnedFile("decoder.onnx", 4_600_143L,
                    "af4b2b18119edd8886f7f1707e425fdf6d33b04fecee10694946c097b75073d2"),
                PinnedFile("joiner.onnx", 2_712_927L,
                    "5dd00da87105cefba92ee239a04d6e1fdb8b22c3e8240223aa435da732828aee"),
                PinnedFile("tokens.txt", 9_982L,
                    "4af4f59269ff664ea6a55838b12fa0cb5e07bd5e019202b4d38b3fbc9275e923"),
            ),
        ),
        sherpa(
            id = "kanaria-ja",
            languageCodes = setOf("ja"),
            displayName = "Kanaria Japanese",
            // Parakeet Inc's Kanaria v1.0 (Apache-2.0): a 262M RNN-T fine-tuned
            // from ReazonSpeech k2 v2, in place of the Parakeet TDT-CTC Japanese
            // model, which retired onto it. Its card scores the five asr-ja-bench
            // sets at 6.19 strict CER against Parakeet's 7.23, at a CPU RTF of
            // 0.016 against 0.028 through sherpa-onnx, in under half the
            // download. The decoder carries sherpa-onnx's `context_size` and
            // `vocab_size` metadata, so it loads as a Zipformer-style transducer;
            // its features (80 bins, povey, no dither) are sherpa's defaults.
            // Not measured here yet; see docs/local-model-review.md.
            repository = "Parakeet-Inc/kanaria",
            revision = "3aa46a13011f357e7acb029e1ab0b4fa0986036a",
            pathPrefix = "onnx/v1_0",
            family = SherpaFamily.ZIPFORMER_TRANSDUCER,
            sizeBytes = 287_007_395L,
            minimumRamGB = 3,
            languages = "Japanese",
            files = listOf(
                PinnedFile("encoder.q8.onnx", 264_416_316L,
                    "462b7554baad4a64ec9272cfe5126904c296c5be7e6ca6ada9aa4709d33af115"),
                PinnedFile("decoder.onnx", 11_796_276L,
                    "c707b1ec5a984187731492ffe7fdcf71d07c3100d00994df95407dd0814b456b"),
                PinnedFile("joiner.onnx", 10_748_942L,
                    "d5adbd7cc44de800307c89b55dfc3f6aa7888b071c553e367618c563d5f9071e"),
                PinnedFile("tokens.txt", 45_861L,
                    "591d1ef10411dda0bda1d01c3d7f17d3e6b9bdf4127b617186fae724fd1ba254"),
            ),
        ),
        sherpa(
            id = "haas-ja-v1.5",
            languageCodes = setOf("ja"),
            displayName = "Haas Japanese v1.5",
            // Third Intelligence's Haas-ja v1.5 (Apache-2.0), a NeMo TDT model:
            // the most accurate Japanese here by its card -- asr-ja-bench strict
            // CER 5.11, against 6.19 for Kanaria and 7.23 for the retired
            // Parakeet -- with much better punctuation (F1 81.2 against v1.0's
            // 44.8). Larger than Kanaria and about as fast as Parakeet was.
            // The int8 export is a community one (int8 encoder, full-precision
            // decoder and joiner, which `quantizedOrPlain` resolves per graph),
            // pinned by revision like every other row; mirror it under VocaHQ if
            // it ever has to move. Not measured here yet.
            repository = "sakurasui/Haas-ja-v1.5-sherpa-onnx-int8",
            revision = "a37a9abef13de1d96eaf3723f791f4c03701cb9c",
            family = SherpaFamily.NEMO_TRANSDUCER,
            sizeBytes = 907_729_583L,
            minimumRamGB = 4,
            languages = "Japanese",
            files = listOf(
                PinnedFile("encoder.int8.onnx", 879_748_302L,
                    "11a61a5faa17362deddd874aeb1c14a5500ef6674d2d195c27f3d8100e420269"),
                PinnedFile("decoder.onnx", 15_793_936L,
                    "b0a2ea6c122a44ba4ebaf8eda5f166c7de3598dc81668df8f232c198fa85d717"),
                PinnedFile("joiner.onnx", 12_158_641L,
                    "2ca1343a85c5d4873fc20ce92f3a6bdfcf881ff2474916a2109f3267b532183b"),
                PinnedFile("tokens.txt", 28_704L,
                    "ec78b13c5d9f156cf0d5fdbd6b5aec5785680f319c92630c11d5d11b14b83a84"),
            ),
        ),
        sherpa(
            id = "indic-conformer-hi",
            languageCodes = setOf("hi"),
            displayName = "IndicConformer Hindi",
            // AI4Bharat's IndicConformer 600M (MIT), the CTC branch with the Hindi
            // vocabulary baked into its head, so sherpa-onnx loads it as a plain
            // NeMo CTC model. The first Hindi specialist here: FLEURS Hindi
            // through sherpa-onnx 2.0.3 on the Mac, 200 clips, greedy, 15.46 WER
            // / 6.29 CER, where Whisper Small in the app scored 67.3 / 36.5
            // (iOS) and 85.1 / 66.5 (Android) on 50 of the same clips. AI4Bharat
            // may have trained on FLEURS, so the number may flatter it; the gap
            // to Whisper is too wide for that to change the pick. It writes no
            // punctuation, like Omnilingual: the styler restores what it can.
            // The int8 export is a community one, pinned by revision like every
            // other row; mirror it under VocaHQ if it ever has to move.
            repository = "Sporer/sherpa-onnx-indic-conformer-600m-ctc-hi-int8",
            revision = "d9a1a931af5196623eb2f8bb92d126dc87752571",
            family = SherpaFamily.NEMO_CTC,
            sizeBytes = 675_724_512L,
            minimumRamGB = 4,
            languages = "Hindi",
            files = listOf(
                PinnedFile("model.int8.onnx", 675_721_504L,
                    "ac2655dc5b43db9d54dda97c39f828414cb8688c7b41b282219b23a58db86c73"),
                PinnedFile("tokens.txt", 3_008L,
                    "fab0943d8b8fb8f121771eb78172dfb7d036de2d3cfa8305c9b64fb24584efb0"),
            ),
        ),
        sherpa(
            id = "rumble-2-flash",
            languageCodes = RUMBLE_LANGUAGES,
            detectsLanguage = true,
            displayName = "Rumble-2-Flash",
            // Reson8's Rumble-2-Flash (Apache-2.0): Qwen3-ASR 0.6B fine-tuned for
            // 45 languages, in place of Qwen3-ASR 0.6B, which retired onto it.
            // Same architecture and sherpa-onnx entry point, so the same
            // hotwords path. Every language Qwen3 covered is in its list, its
            // int8 decoder is 426 MB against 756 MB, and its card reports
            // Open ASR English 6.60 against Qwen3's 7.07. sherpa-onnx 2.0.4 is
            // the first release to encode its control tokens (#4395); without
            // them automatic language detection answers "language Auto".
            // Not measured here yet; see docs/local-model-review.md.
            repository = "csukuangfj/sherpa-onnx-rumble-2-flash-int8-2026-12-04",
            revision = "aab9cec2de7fd216fe9e1ff3320b3ad6456cf345",
            family = SherpaFamily.QWEN3_ASR,
            sizeBytes = 650_781_419L,
            minimumRamGB = 6,
            languages = "45 languages · auto-detect",
            files = listOf(
                PinnedFile("conv_frontend.onnx", 44_147_300L,
                    "4d705c520fc7cd77faed8443ca62adb342378b64582d342a89d60a8b9567b0cd"),
                PinnedFile("decoder.int8.onnx", 426_401_381L,
                    "cce835bdd140e68fb1e7fdae13b54f39137c835545176418e9798cc60d7d1caa"),
                PinnedFile("encoder.int8.onnx", 177_181_270L,
                    "929b6873de1261ef9fa50a8c875fd0af44bb095d042ecb67c7d1db93c3254cae"),
                PinnedFile("tokenizer/merges.txt", 1_075_910L,
                    "ca57770275b525f8766ed68bf4b2d1d66b85adc41b06d8b5686cc3ca2b808aa9"),
                PinnedFile("tokenizer/tokenizer_config.json", 13_640L,
                    "aff598d797fad6076b5cae243cdec760d3502f20aa5754f3c7f55ae4877fc5cb"),
                PinnedFile("tokenizer/vocab.json", 1_961_918L,
                    "c5e356c0638515539c196bca5da724fcf35a91fceaf1a2204c2a7193adc21059"),
            ),
        ),
        sherpa(
            id = "oruk-fourier-2b",
            displayName = "Oruk Fourier 2B",
            repository = "oruk/oruk-fourier-2b",
            revision = "3fda023e157ce7986f137f76fcf326ed6e08fa73",
            pathPrefix = "onnx/sherpa-int8",
            family = SherpaFamily.QWEN3_ASR,
            sizeBytes = 2_409_911_288L,
            minimumRamGB = 8,
            languages = "English",
            englishOnly = true,
            languageCodes = setOf("en"),
            files = listOf(
                PinnedFile("conv_frontend.onnx", 48_080_440L,
                    "19ddcb711237bba84f7aa385ce7c63320bcb736ce8888299064036d57a774bd9"),
                PinnedFile("decoder.int8.onnx", 5_393_503L,
                    "d252adc96e55aa858876896e20783a357fda4c38e216d5be1c7b42bf73c86e8b"),
                PinnedFile("decoder.int8.onnx.data", 2_032_082_944L,
                    "4625b41d68653f974af294b6ef5539c36e32d0477d0a2262a9157e275a09433f"),
                PinnedFile("encoder.int8.onnx", 1_670_820L,
                    "61255ca9e30a52c0d1da59ade9327792f08e32849cb1570da19be9ed6760cef9"),
                PinnedFile("encoder.int8.onnx.data", 306_487_296L,
                    "a11a260308504627190fbf662478eec9ff95cb36b3387f257892f6fb8886e8a1"),
                PinnedFile("tokenizer/config.json", 2_072L,
                    "9306077f32e1989f6128d12a0e471a3bd612389dbd5bff81305b8f558fee9901"),
                PinnedFile("tokenizer/merges.txt", 1_671_853L,
                    "8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5"),
                PinnedFile("tokenizer/tokenizer.json", 11_429_377L,
                    "bd2a97b55c8f7f9c328c73ee9b9178771037e9f566dfca8e238a063d41cbac92"),
                PinnedFile("tokenizer/tokenizer_config.json", 10_386L,
                    "e8f0641c46b7c259b8d4a34097471dab636bd5d5062f480ed7c97a3d3b3981ee"),
                PinnedFile("tokenizer/vocab.json", 3_080_118L,
                    "97dfe4fe392c23cda68fe01c60babe50a57c894fc0cf44d02c4048ad283499c3"),
                // Repository-root config.json fetched last so Hugging Face attributes
                // completed VocaPhone installs to oruk/oruk-fourier-2b.
                PinnedFile("config.json", 2_479L,
                    "5bc1d99c141fc866b61efca97dcbc6412a38db25ff0934c38bf7b46fa09485a2",
                    remotePath = "config.json"),
            ),
        ),
        sherpa(
            id = "zipformer-ko",
            languageCodes = setOf("ko"),
            displayName = "Zipformer Korean",
            // icefall's KsponSpeech recipe: 10.6 CER on eval_clean with greedy
            // search, in 76 MB. The smallest Korean download by a factor of
            // three, and a specialist rather than SenseVoice's fifth language.
            repository = "k2-fsa/sherpa-onnx-zipformer-korean-2024-06-24",
            revision = "0fb4b2b5c8d3e5766121481ba911961e3649c664",
            family = SherpaFamily.ZIPFORMER_TRANSDUCER,
            sizeBytes = 76_271_087L,
            minimumRamGB = 2,
            languages = "Korean",
            files = listOf(
                PinnedFile("encoder-epoch-99-avg-1.int8.onnx", 70_784_728L,
                    "8b196d723421a0513c98ec25da2c43420c029e817f5e4a90b29ff80291c0af2b"),
                PinnedFile("decoder-epoch-99-avg-1.int8.onnx", 2_844_692L,
                    "2cc8c04ea080a657c18ebc59702e6b049cef08163eba5d68ac5bf707925cb0fb"),
                PinnedFile("joiner-epoch-99-avg-1.int8.onnx", 2_581_421L,
                    "eb654db1ea2cc9d63474855f65958b6059084692a9f2eb4f3812aceb1e416a20"),
                PinnedFile("tokens.txt", 60_246L,
                    "016bdf0965029263b7ad01b742366ee542ef0bef38261510e8176ff6f2e9e668"),
            ),
        ),
        sherpa(
            id = "zipformer-vi",
            languageCodes = setOf("vi"),
            displayName = "Zipformer Vietnamese",
            // VietASR's 68M Zipformer, trained on about 70,000 hours of
            // Vietnamese. Published comparisons put it level with PhoWhisper
            // Large -- a 1.5B Whisper fine-tuned for Vietnamese -- and ahead of
            // it on four of five VLSP sets, in 77 MB.
            repository = "csukuangfj/sherpa-onnx-zipformer-vi-int8-2025-04-20",
            revision = "b2745a435379992ad3f299635468db0c34918e1e",
            family = SherpaFamily.ZIPFORMER_TRANSDUCER,
            sizeBytes = 77_100_477L,
            minimumRamGB = 2,
            languages = "Vietnamese",
            files = listOf(
                PinnedFile("encoder-epoch-12-avg-8.int8.onnx", 70_876_129L,
                    "b3abdef7a660fea7faf5e076b3c7613b0fc98406707103784d018189bb522124"),
                PinnedFile("decoder-epoch-12-avg-8.onnx", 5_165_084L,
                    "d1d27cca84c824a8acf5ce6edf0f2c0880cfe295d2e69b95134de1707e1d9998"),
                PinnedFile("joiner-epoch-12-avg-8.int8.onnx", 1_033_417L,
                    "38ec49e1c18e4feb0cad4de13e25c83a866cf56f4a66f22e8ff579d591a69a46"),
                PinnedFile("tokens.txt", 25_847L,
                    "f536d03c2e95ebd2930cf0abec88e823bd17d3c1933da7ae6a82db3b80605e15"),
            ),
        ),
        // Telegram's TinyASR (Apache-2.0): Telegram's own files, run by its own
        // engine (native/tinyasr) rather than sherpa-onnx. A row with several
        // languages also carries tinylid, which hears which of them is spoken.
        // Measured in docs/local-model-review.md.
        sherpa(
            id = "tinyasr-en-es-it-pt",
            languageCodes = setOf("en", "es", "it", "pt"),
            displayName = "TinyASR English, Spanish, Italian, Portuguese",
            // LibriSpeech test-clean 4.87 WER, FLEURS Spanish 4.90, Italian 4.28,
            // Portuguese 5.34, with the language detected.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 38_016_698L,
            minimumRamGB = 2,
            languages = "English, Spanish, Italian, Portuguese",
            files = listOf(
                PinnedFile("en-es-it-pt.tzf", 32_201_841L,
                    "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20",
                    remotePath = "models/en-es-it-pt.tzf.gz",
                    unpacked = UnpackedFile(36_923_569L,
                        "93d31b5893148bc52012611ad0075fd84d1b51eee5b32bac8fca39fa1c8afdf3")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-lt-lv",
            languageCodes = setOf("lt", "lv"),
            displayName = "TinyASR Lithuanian, Latvian",
            // FLEURS WER: Lithuanian 7.30, Latvian 5.54.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 42_622_496L,
            minimumRamGB = 2,
            languages = "Lithuanian, Latvian",
            files = listOf(
                PinnedFile("lt-lv.tzf", 36_807_639L,
                    "908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991",
                    remotePath = "models/lt-lv.tzf.gz",
                    unpacked = UnpackedFile(41_175_992L,
                        "6b9cd898258b9e7eef85879e0b41a2af56e91ca6975aa5a570ef3e5f3b388148")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-pl-cs-sk",
            languageCodes = setOf("pl", "cs", "sk"),
            displayName = "TinyASR Polish, Czech, Slovak",
            // FLEURS WER: Polish 8.71, Czech 6.81, Slovak 4.92.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 37_628_620L,
            minimumRamGB = 2,
            languages = "Polish, Czech, Slovak",
            files = listOf(
                PinnedFile("pl-cs-sk.tzf", 31_813_763L,
                    "66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd",
                    remotePath = "models/pl-cs-sk.tzf.gz",
                    unpacked = UnpackedFile(39_697_123L,
                        "85fe86f3c4dd21c290d8e564def1b3c0b45c92590a39f17baf3205d16189ca84")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-hu-fi-et",
            languageCodes = setOf("hu", "fi", "et"),
            displayName = "TinyASR Hungarian, Finnish, Estonian",
            // FLEURS WER: Hungarian 12.20, Finnish 7.81, Estonian 9.29.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 43_589_623L,
            minimumRamGB = 2,
            languages = "Hungarian, Finnish, Estonian",
            files = listOf(
                PinnedFile("hu-fi-et.tzf", 37_774_766L,
                    "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353",
                    remotePath = "models/hu-fi-et.tzf.gz",
                    unpacked = UnpackedFile(42_240_304L,
                        "0195c174615b8ebf537631b4d7e701afccb4267fbca371d0db6b58ab89790566")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-bg-sr-hr-sl",
            languageCodes = setOf("bg", "sr", "hr", "sl"),
            displayName = "TinyASR Bulgarian, Serbian, Croatian, Slovenian",
            // FLEURS WER: Bulgarian 7.73, Serbian 5.44, Croatian 5.98,
            // Slovenian 12.09.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 42_607_767L,
            minimumRamGB = 2,
            languages = "Bulgarian, Serbian, Croatian, Slovenian",
            files = listOf(
                PinnedFile("bg-sr-hr-bs-sl-mk.tzf", 36_792_910L,
                    "5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189",
                    remotePath = "models/bg-sr-hr-bs-sl-mk.tzf.gz",
                    unpacked = UnpackedFile(41_178_617L,
                        "e368b3d48c6cf6d33f7b601eda3eed32c29240ac84ee03950daedcc41e4f9eb3")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-ro",
            languageCodes = setOf("ro"),
            displayName = "TinyASR Romanian",
            // FLEURS WER: Romanian 10.25.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 42_624_247L,
            minimumRamGB = 2,
            languages = "Romanian",
            files = listOf(
                PinnedFile("ro-sq.tzf", 36_809_390L,
                    "3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91",
                    remotePath = "models/ro-sq.tzf.gz",
                    unpacked = UnpackedFile(41_175_750L,
                        "4e87e1938a0ec5c6e709c9e8188cb206e70c85abaa02097ce4ea2d7e6da335bf")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-el",
            languageCodes = setOf("el"),
            displayName = "TinyASR Greek",
            // FLEURS WER: Greek 10.22.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 37_781_865L,
            minimumRamGB = 2,
            languages = "Greek",
            files = listOf(
                PinnedFile("el.tzf", 35_845_004L,
                    "d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361",
                    remotePath = "models/el.tzf.gz",
                    unpacked = UnpackedFile(40_113_843L,
                        "1812d4438bf59356ffc03658f2a6889b59a7dec00269f3735a0c7465e55c5c6a")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-nl-sv-no-da",
            languageCodes = setOf("nl", "sv", "no", "da"),
            displayName = "TinyASR Dutch, Swedish, Norwegian, Danish",
            // FLEURS WER: Dutch 11.89, Swedish 13.81, Norwegian 7.33, Danish
            // 15.40.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 44_093_073L,
            minimumRamGB = 2,
            languages = "Dutch, Swedish, Norwegian, Danish",
            files = listOf(
                PinnedFile("nl-sv-no-da-is-af.tzf", 38_278_216L,
                    "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234",
                    remotePath = "models/nl-sv-no-da-is-af.tzf.gz",
                    unpacked = UnpackedFile(42_774_575L,
                        "e1e95c3cee91f2c3f812ef772588260b91312858924b791976af831baa1604be")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-en-ru-uk",
            languageCodes = setOf("en", "ru", "uk"),
            displayName = "TinyASR English, Russian, Ukrainian",
            // FLEURS WER: Russian 5.58, Ukrainian 5.80.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 39_215_792L,
            minimumRamGB = 2,
            languages = "English, Russian, Ukrainian",
            files = listOf(
                PinnedFile("en-ru-uk.tzf", 33_400_935L,
                    "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53",
                    remotePath = "models/en-ru-uk.tzf.gz",
                    unpacked = UnpackedFile(38_257_705L,
                        "78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-fr-de",
            languageCodes = setOf("fr", "de"),
            displayName = "TinyASR French, German",
            // FLEURS WER: French 8.58, German 6.40.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 38_089_450L,
            minimumRamGB = 2,
            languages = "French, German",
            files = listOf(
                PinnedFile("fr-de.tzf", 32_274_593L,
                    "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226",
                    remotePath = "models/fr-de.tzf.gz",
                    unpacked = UnpackedFile(37_013_290L,
                        "18d414e8063fc51930fde88790432d1072043f8a23962c494371471d3cdbb4dc")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-tr",
            languageCodes = setOf("tr"),
            displayName = "TinyASR Turkish",
            // FLEURS WER: Turkish 5.83.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 37_128_353L,
            minimumRamGB = 2,
            languages = "Turkish",
            files = listOf(
                PinnedFile("tr-az.tzf", 31_313_496L,
                    "8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78",
                    remotePath = "models/tr-az.tzf.gz",
                    unpacked = UnpackedFile(37_020_527L,
                        "7026d94521e77c9a85daa14a24a5b255cb27fce9455de2bb4d1c92a3ff2cd3e6")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-ar",
            languageCodes = setOf("ar"),
            displayName = "TinyASR Arabic",
            // FLEURS WER: Arabic 9.56.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 33_225_041L,
            minimumRamGB = 2,
            languages = "Arabic",
            files = listOf(
                PinnedFile("ar.tzf", 31_288_180L,
                    "ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3",
                    remotePath = "models/ar.tzf.gz",
                    unpacked = UnpackedFile(47_732_701L,
                        "9d7104277ee5cb5e6e2b66ad135ea1eea841ea43b1eb4108227e1ad47bcfaf41")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-fa",
            languageCodes = setOf("fa"),
            displayName = "TinyASR Persian",
            // FLEURS WER: Persian 7.63.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 37_752_551L,
            minimumRamGB = 2,
            languages = "Persian",
            files = listOf(
                PinnedFile("fa.tzf", 35_815_690L,
                    "88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f",
                    remotePath = "models/fa.tzf.gz",
                    unpacked = UnpackedFile(40_114_515L,
                        "a80a02ad9ebf8d07b44ab748f7117a76406dab060b4db24d919095e4aab18d8e")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-he",
            languageCodes = setOf("he"),
            displayName = "TinyASR Hebrew",
            // FLEURS WER: Hebrew 19.92.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 39_736_424L,
            minimumRamGB = 2,
            languages = "Hebrew",
            files = listOf(
                PinnedFile("he.tzf", 37_799_563L,
                    "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365",
                    remotePath = "models/he.tzf.gz",
                    unpacked = UnpackedFile(42_249_722L,
                        "5e31c234cc34fa53237b0064ddf077f2d82379948b7897390817b63c9e6e02bf")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-hi-mr-ur",
            languageCodes = setOf("hi", "mr", "ur"),
            displayName = "TinyASR Hindi, Marathi, Urdu",
            // FLEURS WER: Hindi 10.30, Marathi 18.83, Urdu 14.55.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 37_660_439L,
            minimumRamGB = 2,
            languages = "Hindi, Marathi, Urdu",
            files = listOf(
                PinnedFile("hi-mr-ur.tzf", 31_845_582L,
                    "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed",
                    remotePath = "models/hi-mr-ur.tzf.gz",
                    unpacked = UnpackedFile(42_916_681L,
                        "8b936c34c4aa1857425c016e5e304db87419129d3509835fd539ade5ddd4a133")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-bn",
            languageCodes = setOf("bn"),
            displayName = "TinyASR Bengali",
            // FLEURS WER: Bengali 11.30.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 37_771_243L,
            minimumRamGB = 2,
            languages = "Bengali",
            files = listOf(
                PinnedFile("bn.tzf", 35_834_382L,
                    "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791",
                    remotePath = "models/bn.tzf.gz",
                    unpacked = UnpackedFile(40_115_488L,
                        "4ffebaba81f6b29ea4a17e36c7027469b582ef53bd813c640176db3418bb8d04")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-gu-pa",
            languageCodes = setOf("gu", "pa"),
            displayName = "TinyASR Gujarati, Punjabi",
            // FLEURS WER: Gujarati 15.62, Punjabi 16.05.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 44_105_650L,
            minimumRamGB = 2,
            languages = "Gujarati, Punjabi",
            files = listOf(
                PinnedFile("gu-bn-pa-si-or-as.tzf", 38_290_793L,
                    "5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d",
                    remotePath = "models/gu-bn-pa-si-or-as.tzf.gz",
                    unpacked = UnpackedFile(42_788_832L,
                        "51e11a0bd0b8f4d5ca1f5fd30211fb9f5f06e9de6a19a7a14af079e7c96bbab1")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-ta-te-kn-ml",
            languageCodes = setOf("ta", "te", "kn", "ml"),
            displayName = "TinyASR Tamil, Telugu, Kannada, Malayalam",
            // FLEURS WER: Tamil 32.85, Telugu 19.26, Kannada 15.18, Malayalam
            // 19.55.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 44_564_251L,
            minimumRamGB = 2,
            languages = "Tamil, Telugu, Kannada, Malayalam",
            files = listOf(
                PinnedFile("ta-te-kn-ml.tzf", 38_749_394L,
                    "650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853",
                    remotePath = "models/ta-te-kn-ml.tzf.gz",
                    unpacked = UnpackedFile(43_324_246L,
                        "f00f25e36f8c93b2fa5dc013551082da6084efc23154eab9f60aaf35500659e4")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-id-ms",
            languageCodes = setOf("id", "ms"),
            displayName = "TinyASR Indonesian, Malay",
            // FLEURS WER: Indonesian 4.92, Malay 6.32.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 37_122_593L,
            minimumRamGB = 2,
            languages = "Indonesian, Malay",
            files = listOf(
                PinnedFile("id-ms.tzf", 31_307_736L,
                    "5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac",
                    remotePath = "models/id-ms.tzf.gz",
                    unpacked = UnpackedFile(37_020_915L,
                        "6cf71c6dff66da4e56b82cba4aa1b2042674cd3da3ba599e84e9fdf9b3533b3b")),
                PinnedFile("tinylid.bin", 3_877_996L,
                    "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876",
                    remotePath = "models/tinylid.bin.gz",
                    unpacked = UnpackedFile(4_443_098L,
                        "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-th",
            languageCodes = setOf("th"),
            displayName = "TinyASR Thai",
            // FLEURS Thai 3.39 CER.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 38_741_731L,
            minimumRamGB = 2,
            languages = "Thai",
            files = listOf(
                PinnedFile("th-lo.tzf", 36_804_870L,
                    "0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8",
                    remotePath = "models/th-lo.tzf.gz",
                    unpacked = UnpackedFile(41_183_271L,
                        "2d80ed75a6ac3e7e7bf7a584f8ec3c879e82f100e5d0a5559147623e1764a42e")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-vi",
            languageCodes = setOf("vi"),
            displayName = "TinyASR Vietnamese",
            // FLEURS WER: Vietnamese 5.04.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 38_730_929L,
            minimumRamGB = 2,
            languages = "Vietnamese",
            files = listOf(
                PinnedFile("vi.tzf", 36_794_068L,
                    "57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe",
                    remotePath = "models/vi.tzf.gz",
                    unpacked = UnpackedFile(41_179_177L,
                        "6c4f2ad58ad6444bae8c636c98d0ed6ef8305f266bac5769d948dcb366ade31f")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-ko",
            languageCodes = setOf("ko"),
            displayName = "TinyASR Korean",
            // FLEURS Korean 5.15 CER.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 39_708_507L,
            minimumRamGB = 2,
            languages = "Korean",
            files = listOf(
                PinnedFile("ko.tzf", 37_771_646L,
                    "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0",
                    remotePath = "models/ko.tzf.gz",
                    unpacked = UnpackedFile(42_241_406L,
                        "e35c44fd5da9f41daed7a7a2f18ef5cf3c00946a828de698258a28dce367dc4b")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-ja",
            languageCodes = setOf("ja"),
            displayName = "TinyASR Japanese",
            // FLEURS Japanese 6.31 CER.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 40_701_013L,
            minimumRamGB = 2,
            languages = "Japanese",
            files = listOf(
                PinnedFile("ja.tzf", 38_764_152L,
                    "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7",
                    remotePath = "models/ja.tzf.gz",
                    unpacked = UnpackedFile(43_302_166L,
                        "a26b9d0a81371d26fd8bb53feff6488051496d9843da86a74f5838dc560b6da8")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-zh",
            languageCodes = setOf("zh"),
            displayName = "TinyASR Mandarin Chinese",
            // FLEURS Mandarin Chinese 7.98 CER.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 39_185_289L,
            minimumRamGB = 2,
            languages = "Mandarin Chinese",
            files = listOf(
                PinnedFile("zh.tzf", 37_248_428L,
                    "533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59",
                    remotePath = "models/zh.tzf.gz",
                    unpacked = UnpackedFile(49_852_403L,
                        "77e634e6b16298862169df056b9f279dc9d4fd13f982eccc4f690c86a35e1bdd")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
        sherpa(
            id = "tinyasr-yue",
            languageCodes = setOf("yue"),
            displayName = "TinyASR Cantonese",
            // FLEURS Cantonese 10.82 CER.
            repository = "TelegramMessenger/TinyASR",
            revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e",
            family = SherpaFamily.TINY_ASR,
            sizeBytes = 41_664_988L,
            minimumRamGB = 2,
            languages = "Cantonese",
            files = listOf(
                PinnedFile("yue.tzf", 39_728_127L,
                    "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e",
                    remotePath = "models/yue.tzf.gz",
                    unpacked = UnpackedFile(44_359_429L,
                        "a1976fee77ded43003a17bfd6c77645b264c79b3d09543e2bb07d26fa648132c")),
                PinnedFile("silero_vad.onnx", 1_936_861L,
                    "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
                    remotePath = "models/silero_vad.onnx.gz",
                    unpacked = UnpackedFile(2_204_103L,
                        "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")),
            ),
        ),
    )

    private fun sherpa(
        id: String,
        displayName: String,
        repository: String,
        revision: String,
        family: SherpaFamily,
        sizeBytes: Long,
        minimumRamGB: Int,
        languages: String,
        files: List<PinnedFile>,
        englishOnly: Boolean = false,
        languageCodes: Set<String> = emptySet(),
        detectsLanguage: Boolean = false,
        pathPrefix: String? = null,
    ) = LocalModelDescriptor(
        id = id,
        displayName = displayName,
        engine = LocalModelEngine.SHERPA_ONNX,
        repository = repository,
        revision = revision,
        files = files,
        sizeBytes = sizeBytes,
        minimumRamGB = minimumRamGB,
        languages = languages,
        englishOnly = englishOnly,
        sherpaFamily = family,
        languageCodes = languageCodes,
        detectsLanguage = detectsLanguage,
        pathPrefix = pathPrefix,
    )
}
