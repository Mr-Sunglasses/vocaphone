package com.vocahq.vocaphone

import android.app.Application
import android.content.ComponentCallbacks2
import android.content.Context
import androidx.room.Room
import com.vocahq.vocaphone.audio.DictationTonePlayer
import com.vocahq.vocaphone.core.ChineseScript
import com.vocahq.vocaphone.core.EmojiTable
import com.vocahq.vocaphone.core.TraditionalChinese
import com.vocahq.vocaphone.data.HistoryRepository
import com.vocahq.vocaphone.data.DiagnosticLog
import com.vocahq.vocaphone.data.ProcessExitReporter
import com.vocahq.vocaphone.data.recentProcessExits
import com.vocahq.vocaphone.data.UsageStatsRepository
import com.vocahq.vocaphone.data.VocaPhoneDatabase
import com.vocahq.vocaphone.dictation.DictationController
import com.vocahq.vocaphone.dictation.SharedAudioScratch
import com.vocahq.vocaphone.dictation.SharedAudioTranscriber
import com.vocahq.vocaphone.grammar.GrammarCorrector
import com.vocahq.vocaphone.ime.KeyboardLanguages
import com.vocahq.vocaphone.ime.VoiceShortcutIme
import com.vocahq.vocaphone.local.DeviceProfile
import com.vocahq.vocaphone.local.GrammarModelCatalog
import com.vocahq.vocaphone.local.GrammarModelConsent
import com.vocahq.vocaphone.local.GrammarModelStore
import com.vocahq.vocaphone.writing.PosTagger
import com.vocahq.vocaphone.writing.WritingCheck
import com.vocahq.vocaphone.writing.WritingRules
import com.vocahq.vocaphone.writing.WritingSpelling
import com.vocahq.vocaphone.local.LocalModelManager
import com.vocahq.vocaphone.local.RetiredModels
import com.vocahq.vocaphone.local.WarmRequest
import com.vocahq.vocaphone.local.WarmTrigger
import com.vocahq.vocaphone.local.catalogLanguageCode
import com.vocahq.vocaphone.settings.CorrectionLearningStore
import com.vocahq.vocaphone.settings.SettingsRepository
import com.vocahq.vocaphone.telemetry.Telemetry
import com.vocahq.vocaphone.telemetry.TelemetryFlushScheduler
import com.vocahq.vocaphone.ui.KeyboardInputLanguages
import java.io.File
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The IME, microphone service and companion app all run in one process and
 * share exactly one dictation, so the container is held on the application
 * rather than injected per component.
 */
class AppContainer(context: Context) {

    private val appContext = context.applicationContext

    val settings = SettingsRepository(context)

    /** Spellings learned from the user's fixes to dictated text; pairs only. */
    val correctionLearning = CorrectionLearningStore(context, settings)

    /** The keyboard's typed → fix pairs: learned fixes and undone ones. */
    internal val typingFixes = com.vocahq.vocaphone.settings.TypingFixStore(context)

    val dictationCues = DictationTonePlayer(context)

    private val database = Room
        .databaseBuilder(context, VocaPhoneDatabase::class.java, "vocaphone.db")
        .fallbackToDestructiveMigration(dropAllTables = true)
        .build()

    val history = HistoryRepository(database.dictationRecordDao())

    /** Counts only, in their own store, and never sent anywhere. */
    val usageStats = UsageStatsRepository(context)

    /** App-private and bounded; it never contains transcript or gateway data. */
    val diagnostics = DiagnosticLog(context)

    /**
     * SupervisorJob keeps one failed job from cancelling its siblings. It does
     * not stop an exception escaping a root `launch`, and an uncaught one there
     * reaches the thread's default handler and takes the process down.
     *
     * Everything on this scope is upkeep or reporting -- model verification,
     * expired-audio purging, exit reporting, telemetry -- and none of it is
     * worth killing the app for. It also runs on every process start, which for
     * this app includes every time the keyboard is raised, so a throw here is a
     * crash the user meets again the moment they try to type. Record it where
     * the bug report will show it and let the app carry on.
     */
    private val backgroundFailures = CoroutineExceptionHandler { _, _ ->
        // No source: SOURCES names where a dictation came from, and this did
        // not come from one. Anything else would be written out as "none".
        diagnostics.recordError("background", null)
    }

    private val applicationScope =
        CoroutineScope(SupervisorJob() + Dispatchers.Default + backgroundFailures)

    /** Survives the companion activity. Model downloads and their follow-up writes use this. */
    internal val workScope: CoroutineScope get() = applicationScope

    /**
     * Why the previous process ended, written into [diagnostics] at start.
     *
     * A killed process cannot log its own death, so without this the log of a
     * crashing device is a dictation that reaches TRANSCRIBING and then a bare
     * IDLE from the rebuilt controller — the same shape whether the cause was a
     * native crash, an out-of-memory kill, or an OEM background sweep.
     */
    private val processExits = ProcessExitReporter(
        diagnostics = diagnostics,
        claimExitsUpTo = settings::claimProcessExitsUpTo,
        recentExits = { appContext.recentProcessExits() },
    )

    /** App-private, no-backup storage: recordings never leave the device except to the gateway. */
    val audioDirectory = File(context.filesDir, "recordings")

    val localModels = LocalModelManager(
        context.applicationContext,
        spokenLanguages = { KeyboardInputLanguages.spoken(appContext, settings.current()) },
    )

    /**
     * The optional "Fix grammar (English)" model and the stage that runs it.
     * Its failures go to the diagnostic log as a closed set of event names;
     * nothing about it reaches telemetry.
     */
    val grammarModel = GrammarModelStore(context.applicationContext)
    val grammar = GrammarCorrector(grammarModel) { event -> diagnostics.recordError(event, null) }

    /**
     * Writing check's rules and spelling dictionary, parsed once for the
     * keyboard, the spell checker and the Writing check screen. Tens of
     * milliseconds to parse, so first use belongs off the main thread. Null
     * only if the bundled rules are broken; a broken dictionary checks
     * without spelling.
     */
    val writingCheck: WritingCheck? by lazy {
        runCatching {
            val rules = WritingRules.parse(asset("writing-rules.json"))
            val spelling = runCatching { WritingSpelling.parse(asset("en-spelling.txt"), asset("en.txt")) }.getOrNull()
            val tagger = runCatching { PosTagger.parse(appContext.assets.open("en-pos.bin").use { it.readBytes() }) }.getOrNull()
            WritingCheck(rules, spelling, tagger)
        }.getOrNull()
    }

    private fun asset(name: String): String = appContext.assets.open(name).bufferedReader().use { it.readText() }

    /**
     * The keyboard's shipped English word list, for the Writing check screen's
     * and the spell checker's question of whether a text is English at all.
     * Read once, off the main thread, on first use.
     */
    val englishWords: Set<String> by lazy {
        runCatching {
            appContext.assets.open("en.txt").bufferedReader().useLines { lines ->
                lines.map { it.trim().lowercase() }.filter { it.isNotEmpty() }.toHashSet()
            }
        }.getOrDefault(emptySet())
    }

    /**
     * Anonymous usage reporting. Does nothing at all until the user turns it on,
     * and is compiled out of the F-Droid flavor.
     */
    val telemetry = Telemetry(settings, applicationScope)

    private val telemetryFlush = TelemetryFlushScheduler(telemetry, applicationScope)

    /**
     * One-time settings migration, started as early as the container exists.
     *
     * Held as a [Job] rather than left anonymous so [dictation] can wait on it:
     * a dictation that begins before it finishes would read a retired model id
     * with on-device transcription still switched on, record, and fail.
     */
    private val settingsMigration: Job = applicationScope.launch {
        // Bounded, because the first dictation waits on this and a settings
        // read that never returns would otherwise be a keyboard that never
        // records. Two DataStore reads and one write take milliseconds; anything
        // beyond this is broken rather than slow.
        //
        // Timing out is survivable rather than merely tolerable: a dictation
        // that proceeds on un-migrated settings finds a model id the catalog
        // does not have, and `missingPermissions` turns that into setup before
        // the microphone opens rather than a failed recording. The wait is an
        // optimisation -- it keeps the common case off the repair screen -- not
        // the thing that makes the state correct.
        withTimeoutOrNull(SETTINGS_MIGRATION_TIMEOUT_MILLIS) {
            migrateRetiredModelSelection()
        }
    }

    /** For anything else that reads the model selection at startup. */
    internal suspend fun awaitSettingsMigration() = settingsMigration.join()

    val dictation = DictationController(
        context = context.applicationContext,
        settings = settings,
        history = history,
        diagnostics = diagnostics,
        audioDirectory = audioDirectory,
        localModels = localModels,
        grammar = grammar,
        telemetry = telemetry,
        cues = dictationCues,
        englishWords = { englishWords },
        usageStats = usageStats,
        scope = applicationScope,
        awaitSettingsMigration = settingsMigration::join,
    )

    internal val firstModelRefresh: Job = applicationScope.launch {
        // The manager reads the selection and sweeps retired downloads, so
        // it has to see the migrated state rather than race it.
        settingsMigration.join()
        localModels.refresh()
    }

    /**
     * Whether [id] can be dictated with. Until the launch refresh has listed
     * the models this asks the disk, or a model that is right there would be
     * reported missing for the app's first moments. Off the main thread.
     */
    internal fun hasLocalModel(id: String): Boolean =
        if (firstModelRefresh.isCompleted) localModels.isDownloaded(id) else localModels.modelFilesPresent(id)

    init {
        // The chosen tone's cues, now and whenever another tone is picked.
        applicationScope.launch {
            settings.settings.map { it.dictationTone }.distinctUntilChanged().collect { dictationCues.prepare(it) }
        }
        // The grammar session goes when the speech engines go: idle, or the
        // system asking for memory back.
        localModels.onIdleRelease = grammar::release
        applicationScope.launch { refreshGrammarModel() }
        applicationScope.launch {
            settings.settings.map { it.grammarSureOnly }.distinctUntilChanged().collect { grammar.sureOnly = it }
        }
        telemetryFlush.start()
    }

    /**
     * Checks the grammar model, replacing one an earlier build downloaded.
     *
     * A new pin is a new folder, so after an update the old model's files are
     * dead weight and the current one is missing. Whoever agreed to the model
     * (Fix grammar, or Writing check's download offer) agreed to this download
     * already; leaving Fix grammar on over a missing model would quietly stop
     * correcting anything. A failed download (offline, or the app stopped
     * mid-way) is retried on every start while that agreement stands and the
     * model is still missing. "Check while typing" alone is not an agreement:
     * it works without the model.
     */
    private suspend fun refreshGrammarModel() {
        // Before restore() sweeps the retired folders: they are what shows an
        // earlier build's download was agreed to.
        settings.migrateGrammarModelRequested(filesOnPhone = grammarModel.hasFiles())
        val downloaded = grammarModel.restore(
            wanted = {
                settings.current().let {
                    GrammarModelConsent.wanted(GrammarModelCatalog.available, it.grammarModelRequested, it.fixGrammar)
                }
            },
        )
        if (downloaded) grammar.modelChanged()
    }

    /**
     * Move a stored selection off a model that has left the catalog.
     *
     * `local_model_id` holds an id verbatim, so a catalog that stops shipping a
     * row strands whoever had picked it: `LocalModelCatalog.find` returns null
     * and the app silently re-derives a first-run recommendation. Someone who
     * deliberately downloaded Whisper Medium would come back to Tiny, with
     * nothing on screen to say why.
     *
     * Runs before the first [LocalModelManager.refresh] so the manager sees the
     * migrated id, and writes the replacement back rather than translating on
     * every read -- the stored value is shared with the keyboard process, which
     * has no reason to know the catalog's history.
     */
    private suspend fun migrateRetiredModelSelection() {
        val snapshot = settings.settings.first()
        val languages = buildList {
            add(snapshot.language.wireValue)
            addAll(snapshot.modelLanguages)
            addAll(DeviceProfile.phoneLanguages())
            addAll(KeyboardInputLanguages.enabled(appContext))
        }.mapNotNull(::catalogLanguageCode).distinct()
        RetiredModels.migrate(
            stored = snapshot.localModelId,
            totalRamGB = localModels.totalRamGB(),
            languages = languages,
            primaryLanguage = snapshot.language.wireValue,
            replace = { replacement ->
                settings.replaceRetiredLocalModel(
                    replacement,
                    // The gateway reads the same setting: a model that is only
                    // kept for later must not change what it is asked for.
                    language = if (snapshot.localTranscriptionEnabled) {
                        RetiredModels.languageToKeep(
                            retired = snapshot.localModelId,
                            selected = snapshot.language.wireValue,
                            spoken = KeyboardInputLanguages.spoken(appContext, snapshot),
                        )
                    } else {
                        null
                    },
                )
            },
            // No fitting replacement: turn the switch off with the selection.
            clear = settings::clearLocalModelSelection,
        )
        val favourites = RetiredModels.migrateFavourites(snapshot.favouriteLanguages, localModels.totalRamGB())
        if (favourites != snapshot.favouriteLanguages) settings.setFavouriteLanguages(favourites)
    }

    private companion object {
        /**
         * Long enough for a cold DataStore read on a slow phone, short enough
         * that nobody waits on it before their first word.
         */
        const val SETTINGS_MIGRATION_TIMEOUT_MILLIS = 5_000L
    }

    /**
     * Loads the selected on-device model before a dictation asks for it. Best
     * effort: a failure is silent, because the dictation that follows attempts
     * the same load and reports it where the user is looking. Does nothing on
     * the gateway route, or for someone who chose to have the model unloaded
     * at once; see [LocalModelManager.warmAhead] for the rest of the limits.
     * Cancel it when the surface that wanted it goes away.
     */
    suspend fun warmSelectedModel(trigger: WarmTrigger) {
        // A retired model id is still being replaced until this is done.
        awaitSettingsMigration()
        val request = WarmRequest.of(settings.current()) ?: return
        // Asked again when the load is about to begin: the model, the route or
        // the timeout may have been changed while it waited.
        localModels.warmAhead(trigger, request) { WarmRequest.of(settings.current()) == request }
    }

    /**
     * Called once, from [VocaPhoneApplication.onCreate], before anything can
     * start a dictation. Listing the directory here rather than in the launched
     * job is what tells a recording a dead process left behind from one this
     * process is about to make.
     */
    fun settleKeptAudio() {
        val leftBehind = audioDirectory.listFiles().orEmpty().toList()
        applicationScope.launch {
            history.purgeExpiredAudio()
            if (leftBehind.isEmpty()) return@launch
            val current = settings.current()
            history.recoverInterrupted(
                leftBehind = leftBehind,
                language = current.effectiveLanguage.wireValue,
                style = current.style.wireValue,
                retentionHours = current.audioRetention.hours,
            )
        }
    }

    fun reportProcessExits() {
        applicationScope.launch { processExits.report() }
    }
}

class VocaPhoneApplication : Application() {

    private val container by lazy { AppContainer(this) }

    override fun onCreate() {
        super.onCreate()
        // Audio kept for a retry that never happened must not outlive its window,
        // and a recording whose process was killed mid-dictation becomes one the
        // user can retry.
        container.settleKeptAudio()
        // The decoded copy of a shared file whose transcription the process
        // died in; nothing else would ever delete it.
        container.workScope.launch {
            SharedAudioScratch.sweepLeftovers(File(cacheDir, SharedAudioTranscriber.SCRATCH_DIRECTORY))
        }
        // Runs for every process start, which for this app is every time the
        // keyboard is brought up after the last one was reclaimed — so a crash
        // is explained in the log the user pastes, not only after they manage
        // to reproduce it with a cable attached.
        container.reportProcessExits()
        // Read here rather than in the input method service: the typing strip
        // is not the only reader any more. `SpokenEmoji` needs the same table
        // wherever a transcript is finished, which includes the app's own
        // recordings, in a process the keyboard may never have started in.
        // Bind assets first so a transcript that finishes while the warm is
        // still in flight can load synchronously from the same file rather
        // than seeing a permanently empty table. Warm itself stays off the
        // main thread via workScope (Dispatchers.Default).
        EmojiTable.bind(assets)
        container.workScope.launch {
            runCatching { EmojiTable.load(assets) }
        }
        // The same reasoning, for the megabyte of Chinese tables, and only for
        // someone who will use them.
        TraditionalChinese.bind(assets)
        container.workScope.launch {
            if (container.settings.current().chineseScript != ChineseScript.UNCHANGED) {
                runCatching { TraditionalChinese.warm() }
            }
        }
        // The typing layouts (assets/keyboard/layouts/layouts.json): a few
        // kilobytes, parsed once here so neither the keyboard's first frame
        // nor Settings reads the file.
        KeyboardLanguages.bind(assets)
        container.workScope.launch {
            runCatching { KeyboardLanguages.catalogue }
        }
        // Same process/UID as the IME (see AppContainer). Setup already opens
        // the companion app, so this runs without VocaPhone being the typing IME.
        // The X build removes the IME service from the manifest, so there is no voice
        // shortcut subtype to publish.
        if (!BuildConfig.FLOATING_INPUT) {
            VoiceShortcutIme.publishEnabledSubtypes(this, container.workScope)
        }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_BACKGROUND) {
            container.localModels.releaseIfIdle()
        }
    }

    companion object {
        fun container(context: Context): AppContainer =
            (context.applicationContext as VocaPhoneApplication).container
    }
}
