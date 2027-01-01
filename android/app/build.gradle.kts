plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.ksp)
    alias(libs.plugins.room)
}

import java.util.Properties

android {
    namespace = "com.vocahq.vocaphone"
    // Current AndroidX releases require compiling against API 37. targetSdk
    // stays at 36, which is what Play requires from 31 August 2026.
    compileSdk = 37
    compileSdkMinor = 0

    defaultConfig {
        applicationId = "com.vocahq.vocaphone"
        minSdk = 33
        targetSdk = 36
        versionCode = 41
        versionName = "0.2.13"

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"

        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    // The keyboard's word list and bigram table are one file each, shared with
    // the iOS keyboard from the repository root. Two hand-maintained copies of
    // a 10 000-word list drift, and nothing would notice until the two
    // platforms started suggesting different words.
    //
    // assets/speech holds what the speech models need beside their downloads:
    // the BPE vocabularies of Parakeet Unified and v2, so they can take custom
    // words as hotwords. One copy, shared with iOS; see
    // tools/model-pins/bpe_vocab.py.
    sourceSets {
        getByName("main") {
            assets.srcDir("${rootDir}/../assets/keyboard")
            assets.srcDir("${rootDir}/../assets/speech")
        }
        // The typing layouts (assets/keyboard/layouts/layouts.json) on the JVM
        // test classpath, so unit tests read the file the APK ships rather
        // than a copy. The app reads it from assets (KeyboardLanguages.bind).
        getByName("test") {
            resources.srcDir("${rootDir}/../assets/keyboard/layouts")
        }
    }

    flavorDimensions += "distribution"

    // Anonymous usage reporting goes to a self-hosted Aptabase instance.
    //
    // The key is committed on purpose, and it is not in the same class as the
    // signing keystore above. It is an append-only ingest credential: it can
    // add events and cannot read the dashboard, change the app, or reach
    // anything else. It also ships inside every APK, so it can be extracted
    // from a Play download in seconds -- keeping it out of the repository would
    // hide it from contributors and from nobody else, while making release
    // builds depend on an environment variable that is easy to forget and
    // silently disables reporting when it is missing.
    //
    // The real exposure is someone posting junk events to skew the beta
    // numbers. That is handled where it can actually be handled -- rate
    // limiting at the reverse proxy -- and by rotating this key if it ever
    // happens, which costs one release.
    //
    // Forks override it with -PaptabaseAppKey= or APTABASE_APP_KEY. An empty
    // value disables transmission entirely rather than falling back to ours.
    val aptabaseHost = "https://telemetry.vocahq.com"
    val aptabaseKey = providers.gradleProperty("aptabaseAppKey").orNull
        ?: System.getenv("APTABASE_APP_KEY")
        ?: "A-SH-3275173609"

    productFlavors {
        // Everything the project ships itself. sherpa-onnx reaches Android as a
        // prebuilt JNI library, so its .so files live in this flavor's source
        // set rather than in src/main.
        create("full") {
            dimension = "distribution"
            isDefault = true
            buildConfigField("boolean", "SHERPA_ONNX", "true")
            buildConfigField("boolean", "TELEMETRY", "true")
            buildConfigField("boolean", "FLOATING_INPUT", "false")
            buildConfigField("String", "APTABASE_HOST", "\"$aptabaseHost\"")
            buildConfigField("String", "APTABASE_KEY", "\"$aptabaseKey\"")
            // The grammar model's JNI bridge to the ONNX Runtime above. See
            // src/main/cpp/grammar/grammar_jni.c. And TinyASR, built from
            // native/tinyasr with Rust.
            externalNativeBuild {
                cmake { arguments += listOf("-DVOCAPHONE_GRAMMAR=ON", "-DVOCAPHONE_TINYASR=ON") }
            }
        }
        // The floating-mic variant: same dictation pipeline, same engines and
        // same settings, but the VocaPhone keyboard is left out and text reaches
        // other apps' fields through a display-over-other-apps bubble plus an
        // accessibility service. It shares the prebuilt sherpa-onnx libraries
        // from src/full/jniLibs, which the source set wiring below points at.
        create("x") {
            dimension = "distribution"
            applicationIdSuffix = ".x"
            // No versionNameSuffix: X ships on the same android/v* tag as the
            // keyboard APK, so its versionName is the tag like every flavor.
            buildConfigField("boolean", "SHERPA_ONNX", "true")
            buildConfigField("boolean", "TELEMETRY", "true")
            buildConfigField("boolean", "FLOATING_INPUT", "true")
            buildConfigField("String", "APTABASE_HOST", "\"$aptabaseHost\"")
            buildConfigField("String", "APTABASE_KEY", "\"$aptabaseKey\"")
            externalNativeBuild {
                cmake { arguments += listOf("-DVOCAPHONE_GRAMMAR=ON", "-DVOCAPHONE_TINYASR=ON") }
            }
        }
        // F-Droid builds every byte it ships from source, which rules out the
        // prebuilt sherpa-onnx and ONNX Runtime libraries. This flavor drops
        // them and leaves whisper.cpp, which is compiled from the pinned
        // submodule, as the on-device engine.
        //
        // It also compiles usage reporting out. TELEMETRY is a constant
        // false, so R8 removes AptabaseSink, the host, the app key and every
        // control that could switch reporting on. Scanning the release dex
        // finds no host, no ingest path and no App-Key header; what survives is
        // an unreachable queue whose sink is the no-op. That keeps this flavor
        // clear of F-Droid's Tracking anti-feature without anyone having to
        // trust a runtime check, and it leaves the flavor's dependency graph --
        // and so the reproducible build -- exactly as it was.
        create("fdroid") {
            dimension = "distribution"
            buildConfigField("boolean", "SHERPA_ONNX", "false")
            buildConfigField("boolean", "TELEMETRY", "false")
            buildConfigField("boolean", "FLOATING_INPUT", "false")
            buildConfigField("String", "APTABASE_HOST", "\"\"")
            buildConfigField("String", "APTABASE_KEY", "\"\"")
        }
    }

    // x ships the same prebuilt sherpa-onnx JNI libraries as full, so its
    // source set borrows full's jniLibs directory instead of keeping a copy.
    //
    // assets/vad holds Silero VAD (MIT, 644 KB), shared with iOS. It runs on
    // sherpa-onnx, so only the two flavors that ship that runtime carry it;
    // see SileroSpeechDetector.
    sourceSets {
        getByName("full") {
            assets.srcDir("${rootDir}/../assets/vad")
        }
        getByName("x") {
            jniLibs.srcDir("src/full/jniLibs")
            assets.srcDir("${rootDir}/../assets/vad")
        }
    }

    if (!project.hasProperty("skipNative")) {
        ndkVersion = "27.2.12479018"
        externalNativeBuild {
            cmake {
                path = file("src/main/cpp/whisper/CMakeLists.txt")
                version = "3.22.1"
            }
        }
    }

    signingConfigs {
        create("release") {
            // Reads android/keystore.properties (gitignored) on dev machines and
            // falls back to CI env vars injected from GitHub secrets.
            val props = Properties().apply {
                val propFile = rootProject.file("keystore.properties")
                if (propFile.exists()) propFile.inputStream().use { load(it) }
            }
            val env = System.getenv()
            val storePath = props.getProperty("storeFile") ?: env["KEYSTORE_FILE"]
            val storePass = props.getProperty("storePassword") ?: env["KEYSTORE_PASSWORD"]
            val alias = props.getProperty("keyAlias") ?: env["KEY_ALIAS"]
            val keyPass = props.getProperty("keyPassword") ?: env["KEY_PASSWORD"]
            if (storePath != null) storeFile = file(storePath)
            if (storePass != null) storePassword = storePass
            if (alias != null) keyAlias = alias
            if (keyPass != null) keyPassword = keyPass
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Builders without the keystore -- F-Droid, or anyone checking out
            // the tree -- get an unsigned release APK instead of a Gradle
            // failure over a signing config that could not be populated.
            signingConfig = signingConfigs.getByName("release").takeIf { it.storeFile != null }
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    // AGP embeds a "Dependency metadata" block in the APK signing block that
    // lists every dependency and its hash. Google Play reads it for tracking,
    // and F-Droid's scanner rejects APKs that carry it.
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    androidComponents {
        onVariants(selector().all()) { variant ->
            variant.outputs.forEach { output ->
                output.outputFileName.set("vocaphone-${variant.name}.apk")
            }
        }
    }

    compileOptions {
        // The bytecode level is not the reproducibility knob: F-Droid rebuilds
        // this APK on JDK 21, and byte-identical output requires compiling with
        // the same JDK, whatever the target level. The project builds on JDK 21
        // (gradle-daemon-jvm.properties, setup-android) for that reason.
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.isReturnDefaultValues = true
        // Gradle does not pass the daemon's system properties to the test JVM,
        // so the keyboard's timing harness could not be switched on from the
        // command line without this. Absent by default, which is what keeps the
        // harness out of an ordinary `test` run.
        unitTests.all { test ->
            System.getProperty("vocaphone.benchmark")?.let {
                test.systemProperty("vocaphone.benchmark", it)
            }
            // WhisperModelEndToEndTest: a downloaded model, synthesized speech,
            // and the host build of the whisper JNI library to decode it with.
            // `just model-test` sets all three; without them the test skips.
            System.getProperty("vocaphone.modelE2E")?.let {
                test.systemProperty("vocaphone.modelE2E", it)
            }
            System.getProperty("vocaphone.modelE2E.model")?.let {
                test.systemProperty("vocaphone.modelE2E.model", it)
            }
            System.getProperty("vocaphone.modelE2E.report")?.let {
                test.systemProperty("vocaphone.modelE2E.report", it)
            }
            // WhisperAccuracyBenchmarkTest: `just accuracy` names the test sets,
            // the run and the settings to measure.
            System.getProperties().stringPropertyNames()
                .filter { it.startsWith("vocaphone.asrBench") }
                .forEach { test.systemProperty(it, System.getProperty(it)) }
            System.getProperty("vocaphone.whisperLibrary")?.let {
                test.systemProperty("java.library.path", it)
            }
        }
    }

    packaging {
        resources.excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }

    lint {
        abortOnError = true
        // targetSdk 36 is deliberate: it is what Play requires from 31 August
        // 2026, and moving further would opt the app into runtime behaviour it
        // has not been tested against on a physical Pixel.
        disable += "OldTargetApi"
        // The Compose compiler plugin has to match the Kotlin version AGP builds
        // with, so it cannot simply track the newest release.
        disable += "NewerVersionAvailable"
    }
}

kotlin {
    compilerOptions {
        // Kept at 17 on purpose, matching compileOptions above; see the comment
        // there on why the compiling JDK (21), not this level, is what has to
        // agree with the F-Droid buildserver.
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

room {
    schemaDirectory("$projectDir/schemas")
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.process)
    implementation(libs.androidx.activity.compose)

    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)
    debugImplementation(libs.androidx.compose.ui.tooling)

    implementation(libs.androidx.datastore.preferences)
    implementation(libs.androidx.room.runtime)
    implementation(libs.androidx.room.ktx)
    ksp(libs.androidx.room.compiler)
    implementation(libs.androidx.work.runtime.ktx)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.okhttp)
    implementation(libs.androidx.camera.camera2)
    implementation(libs.androidx.camera.lifecycle)
    implementation(libs.androidx.camera.view)
    implementation(libs.zxing.core)
    // Inline autofill chips in the suggestion strip: the style a password
    // manager or the SMS code filler renders its suggestions with.
    implementation(libs.androidx.autofill)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    // TelemetryVocabularyTest walks Telemetry's public signatures to assert none
    // of them can carry free text. Test-only: nothing in the APK reflects.
    testImplementation(kotlin("reflect"))
    testImplementation(libs.okhttp.mockwebserver)
    // The unit-test android.jar only stubs org.json; the real implementation lets
    // the gateway client be tested against MockWebServer on a plain JVM.
    testImplementation(libs.json)

    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.espresso.core)
    androidTestImplementation(platform(libs.androidx.compose.bom))
    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    debugImplementation(libs.androidx.compose.ui.test.manifest)

    // Room's KSP processor and AGP's lint tool still request a Guava with
    // GHSA-xxph-c9ww-hj94. Both run only at build time; nothing here reaches
    // either flavor's runtime classpath.
    constraints {
        ksp("com.google.guava:guava:33.7.2-jre")
        add("androidLintTool", "com.google.guava:guava:33.7.2-jre")
        add("androidLintTool", "org.bouncycastle:bcprov-jdk18on:1.85")
        add("androidLintTool", "org.bouncycastle:bcpkix-jdk18on:1.85")
        add("androidLintTool", "org.bouncycastle:bcutil-jdk18on:1.85")
    }
}
