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
            id = "parakeet-tdt-ctc-ja",
            languageCodes = setOf("ja"),
            displayName = "Parakeet TDT CTC Japanese",
            repository = "csukuangfj/sherpa-onnx-nemo-parakeet-tdt_ctc-0.6b-ja-35000-int8",
            revision = "bef18eb066808c90bd0f5df5be685767b0732de8",
            family = SherpaFamily.NEMO_CTC,
            sizeBytes = 655_571_161L,
            minimumRamGB = 4,
            languages = "Japanese",
            files = listOf(
                PinnedFile("model.int8.onnx", 655_542_604L,
                    "3addd00ef5bd1742078389e540b77394e4a508bdf2f4c9ad1b4a76d93e76598e"),
                PinnedFile("tokens.txt", 28_557L,
                    "732f64c53909f2620c713f4106b487d92e6f54a6915b3cd3d1dbd32f9f4f392a"),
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
            id = "qwen3-asr-0.6b",
            languageCodes = QWEN3_LANGUAGES,
            detectsLanguage = true,
            displayName = "Qwen3-ASR 0.6B",
            // Offered, but not ranked first for any language: Qwen's own table
            // puts this 0.6B build behind Whisper large-v3 on every
            // multilingual set (Fleurs hi/id/ms/th/tr/vi... 10.37 against 6.85
            // WER), and with no language field in its config it can mistake a
            // short Thai phrase for Vietnamese. Its strength is Chinese,
            // including the dialects, and a single model for 30 languages.
            // About 2.2 GB peak RSS on macOS arm64, hence 6 GB.
            // See docs/local-model-review.md.
            repository = "csukuangfj2/sherpa-onnx-qwen3-asr-0.6B-int8-2026-03-25",
            revision = "68818b2313fe77bd06f6a7c5068ff3ef59d02b8a",
            family = SherpaFamily.QWEN3_ASR,
            sizeBytes = 987_015_347L,
            minimumRamGB = 6,
            languages = "30 languages · auto-detect",
            files = listOf(
                PinnedFile("conv_frontend.onnx", 44_148_281L,
                    "d22dc4423e0940e49884e903d2ea2f7e5567c14fc1aed97e4e26d6b8f208ef9e"),
                PinnedFile("decoder.int8.onnx", 755_914_231L,
                    "4f6885be5959ae26af3089d38ee7972c5fafbeeb1cf8d5e76eab6d8b61ca5771"),
                PinnedFile("encoder.int8.onnx", 182_491_662L,
                    "60748d3e6744a57c9c91e1b17424a6c2990567e8adceb0783940c03ed98fa9d9"),
                PinnedFile("tokenizer/merges.txt", 1_671_853L,
                    "8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5"),
                PinnedFile("tokenizer/tokenizer_config.json", 12_487L,
                    "4942d005604266809309cabc9f4e9cb89ce855d59b14681fdc0e1cc62ea26c4c"),
                PinnedFile("tokenizer/vocab.json", 2_776_833L,
                    "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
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
