package com.vocahq.vocaphone.ui

import android.app.Application
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.provider.Telephony
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.input.TextFieldValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.vocahq.vocaphone.VocaPhoneApplication
import com.vocahq.vocaphone.audio.DictationTonePlayer
import com.vocahq.vocaphone.audio.InputDevices
import com.vocahq.vocaphone.audio.TonePreview
import com.vocahq.vocaphone.core.MergedWork
import com.vocahq.vocaphone.core.WordReplacements
import com.vocahq.vocaphone.core.ChineseScript
import com.vocahq.vocaphone.core.DictationTone
import com.vocahq.vocaphone.core.TraditionalChinese
import com.vocahq.vocaphone.core.GatewayEndpoint
import com.vocahq.vocaphone.core.MaximumRecordingLength
import com.vocahq.vocaphone.core.UsageStats
import com.vocahq.vocaphone.core.MicrophonePreference
import com.vocahq.vocaphone.core.TranscriptionLanguage
import com.vocahq.vocaphone.core.TranscriptionQuality
import com.vocahq.vocaphone.core.WritingStyle
import com.vocahq.vocaphone.data.DictationRecordEntity
import com.vocahq.vocaphone.dictation.DictationService
import com.vocahq.vocaphone.dictation.DictationSource
import com.vocahq.vocaphone.gateway.GatewayClient
import com.vocahq.vocaphone.gateway.GatewayException
import com.vocahq.vocaphone.local.DeviceProfile
import com.vocahq.vocaphone.local.GrammarModelState
import com.vocahq.vocaphone.local.FavouriteLanguage
import com.vocahq.vocaphone.local.LocalModelDescriptor
import com.vocahq.vocaphone.local.ModelDownloadService
import com.vocahq.vocaphone.local.LocalModelIntegrityException
import com.vocahq.vocaphone.local.LocalModelState
import com.vocahq.vocaphone.local.WarmTrigger
import com.vocahq.vocaphone.settings.AudioRetention
import com.vocahq.vocaphone.settings.AutocorrectStrength
import com.vocahq.vocaphone.settings.BubbleBehavior
import com.vocahq.vocaphone.settings.CorrectionLearningState
import com.vocahq.vocaphone.settings.KeyboardHeight
import com.vocahq.vocaphone.settings.ModelIdleTimeout
import com.vocahq.vocaphone.settings.SplitKeyboard
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import com.vocahq.vocaphone.spell.SpellCheckerSettings
import com.vocahq.vocaphone.telemetry.TelemetryDownloadOutcome
import com.vocahq.vocaphone.telemetry.TelemetrySetupStep
import com.vocahq.vocaphone.telemetry.TelemetrySource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** The outcome of a connection test, shown in full so nothing is guessed at. */
data class ConnectionReport(
    val reachable: Boolean,
    val tokenValid: Boolean,
    val engine: String,
    val engineReady: Boolean,
    val streamingSupported: Boolean?,
    val message: String,
)

/** The settings as the screens draw them: the defaults, until the store has answered. */
data class ScreenSettings(
    val values: VocaPhoneSettings = VocaPhoneSettings(),
    val isLoaded: Boolean = false,
)

/** One launchable app, for the X build bubble's allowed and excluded app lists. */
data class InstalledApp(val packageName: String, val label: String)

/**
 * What the Microphone setting can offer right now. The route is only knowable
 * while capture holds the microphone, so it is remembered afterwards rather than
 * blanked — "last used" is a truthful answer, an empty line is not.
 */
data class MicrophoneStatus(
    val available: Set<MicrophonePreference> = setOf(MicrophonePreference.AUTOMATIC),
    val route: String? = null,
    val recording: Boolean = false,
) {
    /** Changing the input rebuilds the recorder, which a live dictation cannot survive. */
    val changeable: Boolean get() = !recording

    fun inUseLabel(preference: MicrophonePreference): String = when {
        route == null ->
            if (preference == MicrophonePreference.AUTOMATIC) {
                "Selected when recording starts"
            } else {
                preference.displayName
            }

        recording -> route
        else -> "Last used: $route"
    }
}

class VocaPhoneViewModel @JvmOverloads constructor(
    application: Application,
    private val languageSource: () -> List<String> = {
        DeviceProfile.phoneLanguages() + KeyboardInputLanguages.enabled(application)
    },
) : AndroidViewModel(application) {

    private val container = VocaPhoneApplication.container(application)

    private val _deviceLanguages = MutableStateFlow<List<String>>(emptyList())
    val deviceLanguages: StateFlow<List<String>> = _deviceLanguages.asStateFlow()

    /** One state rather than two, so no frame can pair "loaded" with the defaults. */
    val settings: StateFlow<ScreenSettings> = container.settings.settings
        .map { ScreenSettings(it, isLoaded = true) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), ScreenSettings())

    /**
     * The Dictate page's text. Here rather than in the page, which leaves the
     * composition for History and Settings, and is rebuilt by a rotation. Not
     * in saved state: a long pasted text would overrun its size limit.
     */
    var scratchpad by mutableStateOf(TextFieldValue())

    val history: StateFlow<List<DictationRecordEntity>> = container.history.observeRecent()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    /**
     * Only collected while the companion app is on screen, so the statistics
     * file is never read on the path that brings the keyboard up.
     */
    val usageStats: StateFlow<UsageStats> = container.usageStats.stats
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), UsageStats())

    val dictation = container.dictation.state
    val localModels: StateFlow<LocalModelState> = container.localModels.state

    private val _setup = MutableStateFlow(SetupStatus(isLoaded = false))
    val setup: StateFlow<SetupStatus> = _setup.asStateFlow()

    /** Chosen in the system's Settings, so it is read with [setup], on every return. */
    private val _spellCheckerActive = MutableStateFlow(false)
    val spellCheckerActive: StateFlow<Boolean> = _spellCheckerActive.asStateFlow()

    /** Coming back to the app asks up to three times over: resumed, focused, setting changed. */
    private val setupReads = MergedWork(viewModelScope) { readSetup() }

    /** Launchable apps for the X build blocklist; loaded lazily by its page. */
    private val _installedApps = MutableStateFlow<List<InstalledApp>>(emptyList())
    val installedApps: StateFlow<List<InstalledApp>> = _installedApps.asStateFlow()

    private val _connection = MutableStateFlow<ConnectionReport?>(null)
    val connection: StateFlow<ConnectionReport?> = _connection.asStateFlow()

    private val _testing = MutableStateFlow(false)
    val testing: StateFlow<Boolean> = _testing.asStateFlow()

    private val _microphone = MutableStateFlow(MicrophoneStatus())
    val microphone: StateFlow<MicrophoneStatus> = _microphone.asStateFlow()

    private val _tonePreviewListening = MutableStateFlow(false)
    val tonePreviewListening: StateFlow<Boolean> = _tonePreviewListening.asStateFlow()

    private val audioManager = application.getSystemService(AudioManager::class.java)
    private var localModelDownloadJob: Job? = null

    /** Superseded rather than queued: only the newest selection is worth loading. */
    private var localEnginePreloadJob: Job? = null

    /**
     * Headsets are plugged and unplugged while the settings screen is open, so the
     * offered inputs track the hardware rather than a snapshot taken at launch.
     * Registration fires the callback once with what is already attached.
     */
    private val deviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>?) = refreshMicrophones()

        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>?) = refreshMicrophones()
    }

    /**
     * Guided setup's keyboard step finishes outside the app, and neither half of
     * it reliably brings the activity back through onResume. The picker is a
     * system dialog drawn over an activity that stays resumed, so nothing
     * re-reads once it closes; and the settings screen commits its write
     * asynchronously, so a read taken on resume can still return the old value.
     * Either way the checklist keeps asking for a step the user has just
     * finished, and killing the app is the only way to move on.
     *
     * Watching the settings makes the state arrive rather than be sampled, so
     * the step ticks while they are still looking at it.
     */
    private val imeSettingsObserver = object : ContentObserver(Handler(Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) = refreshSetup()
    }

    init {
        audioManager?.registerAudioDeviceCallback(deviceCallback, null)
        ImeSetup.watchSettings(application, imeSettingsObserver)
        FloatingSetup.watchSettings(application, imeSettingsObserver)
        container.telemetry.appFirstOpen()
        viewModelScope.launch {
            container.dictation.state.collect { state ->
                _microphone.update {
                    it.copy(route = state.inputRouteLabel ?: it.route, recording = state.isRecording)
                }
            }
        }
        // A download starting or landing changes whether the speech source is
        // satisfied, and neither is a resume. Same reasoning as the IME
        // observer above: the state should arrive, not wait to be sampled.
        viewModelScope.launch {
            container.localModels.state
                .map { Triple(it.downloading, it.downloaded, it.pendingUse) }
                .distinctUntilChanged()
                .drop(1)
                .collect { refreshSetup() }
        }
        // Until that first listing setup goes by file sizes, and a model that
        // then fails its digest check need not change the list watched above.
        viewModelScope.launch {
            container.firstModelRefresh.join()
            refreshSetup()
        }
        viewModelScope.launch {
            settings
                .map { it.values.localModelId to it.values.localTranscriptionEnabled }
                .distinctUntilChanged()
                .drop(1)
                .collect { refreshSetup() }
        }
    }

    override fun onCleared() {
        audioManager?.unregisterAudioDeviceCallback(deviceCallback)
        ImeSetup.stopWatchingSettings(getApplication(), imeSettingsObserver)
        FloatingSetup.stopWatchingSettings(getApplication(), imeSettingsObserver)
        super.onCleared()
    }

    private fun refreshMicrophones() {
        val manager = audioManager ?: return
        _microphone.update { it.copy(available = InputDevices.available(manager)) }
    }

    fun refreshSetup() = setupReads.request()

    /** All Binder calls and file checks, so nothing here is asked on the main thread. */
    private suspend fun readSetup() {
        // Cheap, and stale here is wrong in the direction that matters: the
        // setup card decides whether to warn about a 670 MB download from
        // the radio the phone came back on, not the one it left on.
        container.localModels.refreshConditions()
        val configuration = container.settings.current()
        withContext(Dispatchers.IO) {
            _deviceLanguages.value = runCatching(languageSource).getOrDefault(emptyList())
            _spellCheckerActive.value = SpellCheckerSettings.isActive(getApplication())
            _setup.value = SetupStatus.read(
                context = getApplication(),
                // A model on its way counts: setup finishes while it downloads,
                // as on iOS, and the keyboard says "downloading" until it lands
                // rather than the app holding the person on the setup screen.
                // Any download in progress counts, not only the chosen id: a
                // download started from setup is always download-and-use, and
                gatewayConfigured = configuration.isConfigured || (
                    configuration.localTranscriptionEnabled && (
                        container.hasLocalModel(configuration.localModelId) ||
                            container.localModels.isDownloadingAny() ||
                            container.localModels.hasPendingUse()
                        )
                    ),
                disclosureAccepted = configuration.disclosureAccepted,
            )
        }
        reportSetupProgress(_setup.value)
    }

    /**
     * Reports each setup step the first time it is satisfied.
     *
     * Driven from the refreshed status rather than from the buttons that grant
     * each permission, because most of these steps are completed in iOS-style
     * trips out to system Settings and come back as state, not as a callback.
     * Each step is a once-ever milestone inside [Telemetry], so repeatedly
     * refreshing a finished checklist reports nothing.
     */
    private fun reportSetupProgress(status: SetupStatus) {
        if (status.microphone) container.telemetry.setupStepCompleted(TelemetrySetupStep.MICROPHONE)
        if (status.notifications) {
            container.telemetry.setupStepCompleted(TelemetrySetupStep.NOTIFICATIONS)
        }
        if (status.ime.selected) container.telemetry.setupStepCompleted(TelemetrySetupStep.KEYBOARD)
        if (status.gatewayConfigured) {
            container.telemetry.setupStepCompleted(TelemetrySetupStep.SOURCE)
        }
    }

    // ------------------------------------------------------------- gateway

    fun saveGateway(url: String, token: String, onResult: (String?) -> Unit) {
        when (val validation = GatewayEndpoint.validate(url)) {
            is GatewayEndpoint.Validation.Invalid -> onResult(validation.reason)
            is GatewayEndpoint.Validation.Valid -> viewModelScope.launch {
                val trimmed = token.trim()
                if (trimmed.isEmpty() && !container.settings.current().hasToken) {
                    onResult("Enter the bearer token your gateway printed on first run.")
                    return@launch
                }
                // A blank token with one already stored means "keep it", which is
                // what the field promises. Correcting a typo in the address should
                // not require digging the secret out again.
                if (trimmed.isEmpty()) {
                    container.settings.setGatewayUrl(validation.url)
                } else {
                    container.settings.setGateway(validation.url, trimmed)
                }
                container.settings.setLocalTranscriptionEnabled(false)
                refreshSetup()
                testConnection()
                onResult(null)
            }
        }
    }

    fun clearGateway() {
        viewModelScope.launch {
            container.settings.clearGateway()
            _connection.value = null
            refreshSetup()
        }
    }

    fun testConnection() {
        if (_testing.value) return
        viewModelScope.launch {
            _testing.value = true
            _connection.value = runConnectionTest()
            _testing.value = false
        }
    }

    private suspend fun runConnectionTest(): ConnectionReport {
        val configuration = container.settings.current()
        val token = container.settings.token()
        if (configuration.gatewayUrl.isEmpty() || token.isNullOrEmpty()) {
            return ConnectionReport(
                reachable = false,
                tokenValid = false,
                engine = "",
                engineReady = false,
                streamingSupported = null,
                message = "Add your gateway address and token first.",
            )
        }
        val client = GatewayClient(configuration.gatewayUrl, token)
        val health = try {
            client.health()
        } catch (error: GatewayException) {
            return ConnectionReport(
                reachable = false,
                tokenValid = false,
                engine = "",
                engineReady = false,
                streamingSupported = null,
                message = error.userMessage,
            )
        }
        val tokenValid = try {
            client.verifyAuthentication()
            true
        } catch (error: GatewayException) {
            return ConnectionReport(
                reachable = true,
                tokenValid = false,
                engine = health.engine,
                engineReady = health.engineReady,
                streamingSupported = health.streamingSupported,
                message = error.userMessage,
            )
        }
        container.settings.recordEngineStatus(
            engine = health.engine,
            ready = health.engineReady,
            streamingSupported = health.streamingSupported == true,
            modelLanguages = health.languages,
            modelDetectsLanguage = health.detectsLanguageAutomatically,
            maximumDurationSeconds = health.maximumDurationSeconds,
        )
        return ConnectionReport(
            reachable = true,
            tokenValid = tokenValid,
            engine = health.engine,
            engineReady = health.engineReady,
            streamingSupported = health.streamingSupported,
            message = when {
                !health.engineReady -> "Connected, but no model is loaded yet. Select one in your gateway's Models page."
                else -> "Ready for dictation."
            },
        )
    }

    // ------------------------------------------------------------ settings

    fun setLanguage(language: TranscriptionLanguage) =
        viewModelScope.launch { container.settings.setLanguage(language) }

    fun setTranslateTo(language: TranscriptionLanguage) =
        viewModelScope.launch { container.settings.setTranslateTo(language) }

    /** [style] for [packageName] only; null makes that app follow the global style again. */
    fun setAppStyle(packageName: String, label: String, style: WritingStyle?) = viewModelScope.launch {
        if (style == null) {
            container.settings.removeAppStyle(packageName)
        } else {
            container.settings.setAppStyle(packageName, label, style)
        }
    }

    fun setStyle(style: WritingStyle) =
        viewModelScope.launch { container.settings.setStyle(style) }

    fun setRepairSpeech(enabled: Boolean) =
        viewModelScope.launch { container.settings.setRepairSpeech(enabled) }

    val grammarModel: StateFlow<GrammarModelState> = container.grammarModel.state

    /**
     * Turning Fix grammar on downloads the model first when it is missing, and
     * writes the setting only once the files have been verified: it can never
     * be on without a model. A failed download leaves it off and says why in
     * [grammarModel]. The download outlives the screen, like a speech model's.
     */
    fun setFixGrammar(enabled: Boolean) {
        if (!enabled) {
            viewModelScope.launch { container.settings.setFixGrammar(false) }
            return
        }
        afterGrammarModel { container.settings.setFixGrammar(true) }
    }

    /**
     * "Check while typing": Writing check in the keyboard. The rules ship in
     * the app, so this needs no download; the grammar model joins in once it
     * is downloaded ([downloadGrammarModel]).
     */
    fun setTypingGrammar(enabled: Boolean) =
        viewModelScope.launch { container.settings.setTypingGrammar(enabled) }

    /** Writing check's offer: fetches and verifies the grammar model; [grammarModel] says how it went. */
    fun downloadGrammarModel() = afterGrammarModel {}

    fun setGrammarSureOnly(enabled: Boolean) =
        viewModelScope.launch { container.settings.setGrammarSureOnly(enabled) }

    fun setWritingClarity(enabled: Boolean) =
        viewModelScope.launch { container.settings.setWritingClarity(enabled) }

    fun setWritingEngagement(enabled: Boolean) =
        viewModelScope.launch { container.settings.setWritingEngagement(enabled) }

    fun setWritingDelivery(enabled: Boolean) =
        viewModelScope.launch { container.settings.setWritingDelivery(enabled) }

    fun setWritingSerialComma(enabled: Boolean) =
        viewModelScope.launch { container.settings.setWritingSerialComma(enabled) }

    fun setWritingTone(enabled: Boolean) =
        viewModelScope.launch { container.settings.setWritingTone(enabled) }

    fun setTypoAutoFix(enabled: Boolean) =
        viewModelScope.launch { container.settings.setTypoAutoFix(enabled) }

    /**
     * Every grammar model download the person asks for goes through here, so
     * this is where their agreement is recorded: app start retries a missing
     * model (a moved pin, a failed attempt) only for someone who agreed.
     */
    private fun afterGrammarModel(enable: suspend () -> Unit) {
        container.workScope.launch {
            container.settings.setGrammarModelRequested()
            // Already verified: no download, and the session the other
            // setting may have loaded is kept rather than thrown away.
            if (container.grammarModel.state.value.ready) {
                enable()
                return@launch
            }
            val ready = runCatching { container.grammarModel.download() }.isSuccess
            if (ready) {
                container.grammar.modelChanged()
                enable()
            }
        }
    }

    /**
     * Stops a grammar model download and discards what it fetched. Changing
     * your mind withdraws the agreement too, so the next start does not fetch
     * it anyway, and Fix grammar stays off.
     */
    fun cancelGrammarDownload() {
        container.grammarModel.cancel()
        container.workScope.launch { container.settings.withdrawGrammarModelRequest() }
    }

    fun setNumbersAsDigits(enabled: Boolean) =
        viewModelScope.launch { container.settings.setNumbersAsDigits(enabled) }

    fun setSmallNumbersAsWords(enabled: Boolean) =
        viewModelScope.launch { container.settings.setSmallNumbersAsWords(enabled) }

    fun setStopAfterPause(enabled: Boolean) =
        viewModelScope.launch { container.settings.setStopAfterPause(enabled) }

    fun setTranscribeWhileRecording(enabled: Boolean) =
        viewModelScope.launch { container.settings.setTranscribeWhileRecording(enabled) }

    fun setMaximumRecordingLength(length: MaximumRecordingLength) =
        viewModelScope.launch { container.settings.setMaximumRecordingLength(length) }

    fun setSpokenEmoji(enabled: Boolean) =
        viewModelScope.launch { container.settings.setSpokenEmoji(enabled) }

    fun setSpokenPunctuation(enabled: Boolean) =
        viewModelScope.launch { container.settings.setSpokenPunctuation(enabled) }

    fun setSpokenLists(enabled: Boolean) =
        viewModelScope.launch { container.settings.setSpokenLists(enabled) }

    fun setChineseScript(script: ChineseScript) =
        viewModelScope.launch {
            container.settings.setChineseScript(script)
            // Read the tables now rather than on the first transcript.
            if (script != ChineseScript.UNCHANGED) {
                withContext(Dispatchers.Default) { TraditionalChinese.warm() }
            }
        }

    fun setSerbianLatin(enabled: Boolean) =
        viewModelScope.launch { container.settings.setSerbianLatin(enabled) }

    fun setDictationTone(tone: DictationTone) {
        previewJob?.cancel()
        _tonePreviewListening.value = false
        viewModelScope.launch { container.settings.setDictationTone(tone) }
    }

    fun toggleDictationTonePreview(tone: DictationTone) {
        val next = TonePreview.nextListening(_tonePreviewListening.value, tone)
        if (!next) {
            if (_tonePreviewListening.value) {
                container.dictationCues.haptic()
                previewCue { stopCue(tone) }
            }
            _tonePreviewListening.value = false
            return
        }
        container.dictationCues.haptic()
        previewCue { startCue(tone) }
        _tonePreviewListening.value = true
    }

    private var previewJob: Job? = null

    /** Off the main thread: a tone that is not the chosen one is loaded by its first preview. */
    private fun previewCue(play: suspend DictationTonePlayer.() -> Unit) {
        // One still loading must not sound after the tap that stopped it.
        previewJob?.cancel()
        previewJob = viewModelScope.launch(Dispatchers.Default) { container.dictationCues.play() }
    }

    fun setTranscriptionQuality(quality: TranscriptionQuality) =
        viewModelScope.launch {
            container.settings.setTranscriptionQuality(quality)
            // A sherpa engine has the decoding method baked in, so this rebuilds
            // it. Doing that here means it happens while the user is still on
            // this screen rather than in front of the next dictation.
            preloadLocalEngine()
        }

    fun setCustomVocabulary(vocabulary: String) =
        viewModelScope.launch { container.settings.setCustomVocabulary(vocabulary) }

    fun setUseNearbyText(enabled: Boolean) =
        viewModelScope.launch { container.settings.setUseNearbyText(enabled) }

    fun setSyncWhisperDictionary(enabled: Boolean) {
        viewModelScope.launch {
            if (!enabled) {
                val current = container.settings.current()
                if (current.customVocabulary.isBlank() && current.personalDictionary.isNotBlank()) {
                    container.settings.setCustomVocabulary(current.personalDictionary)
                }
            }
            container.settings.setSyncWhisperDictionary(enabled)
        }
    }

    fun setMicrophone(preference: MicrophonePreference) {
        // Applied when the recorder is built, so a live dictation would keep the
        // old input while the screen claimed otherwise.
        if (_microphone.value.recording) return
        viewModelScope.launch {
            container.settings.setMicrophone(preference)
            // The remembered route described the previous selection.
            _microphone.update { it.copy(route = null) }
        }
    }

    fun setAudioRetention(retention: AudioRetention) =
        viewModelScope.launch { container.settings.setAudioRetention(retention) }

    // X build only: the floating mic's insert/show behavior and its app lists.
    fun setAutomaticInsertion(enabled: Boolean) =
        viewModelScope.launch { container.settings.setAutomaticInsertion(enabled) }

    fun setBubbleBehavior(behavior: BubbleBehavior) =
        viewModelScope.launch { container.settings.setBubbleBehavior(behavior) }

    fun setDisclosureAccepted(accepted: Boolean) = viewModelScope.launch {
        container.settings.setDisclosureAccepted(accepted)
        refreshSetup()
    }

    fun toggleExcludedApp(packageName: String) {
        viewModelScope.launch { container.settings.toggleExcludedPackage(packageName) }
    }

    /** Adds or removes an app from the floating mic's allowlist (#504). */
    fun toggleAllowedApp(packageName: String) {
        viewModelScope.launch {
            container.settings.toggleBubbleAllowedPackage(packageName, defaultSmsPackage())
        }
    }

    /** The phone's default SMS app, which the allowlist's defaults include. */
    fun defaultSmsPackage(): String? =
        runCatching { Telephony.Sms.getDefaultSmsPackage(getApplication()) }.getOrNull()

    fun loadInstalledApps() {
        if (_installedApps.value.isNotEmpty()) return
        viewModelScope.launch {
            _installedApps.value = withContext(Dispatchers.IO) { queryLauncherApps() }
        }
    }

    private fun queryLauncherApps(): List<InstalledApp> {
        val packageManager = getApplication<Application>().packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return packageManager
            .queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
            .mapNotNull { resolved ->
                val info: ApplicationInfo = resolved.activityInfo?.applicationInfo
                    ?: return@mapNotNull null
                if (info.packageName == getApplication<Application>().packageName) return@mapNotNull null
                InstalledApp(info.packageName, packageManager.getApplicationLabel(info).toString())
            }
            .distinctBy { it.packageName }
            .sortedBy { it.label.lowercase() }
    }

    fun setModelIdleTimeout(timeout: ModelIdleTimeout) =
        viewModelScope.launch { container.settings.setModelIdleTimeout(timeout) }

    fun setNumberRowEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setNumberRowEnabled(enabled) }

    fun setKeyboardHeight(height: KeyboardHeight) =
        viewModelScope.launch { container.settings.setKeyboardHeight(height) }

    fun setSplitKeyboard(mode: SplitKeyboard) =
        viewModelScope.launch { container.settings.setSplitKeyboard(mode) }

    fun setDynamicColorEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setDynamicColorEnabled(enabled) }

    fun setSuggestionsEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setSuggestionsEnabled(enabled) }

    fun setCorrectionsEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setCorrectionsEnabled(enabled) }

    fun setAutocorrectStrength(strength: AutocorrectStrength) =
        viewModelScope.launch { container.settings.setAutocorrectStrength(strength) }

    fun setDoubleSpacePeriod(enabled: Boolean) =
        viewModelScope.launch { container.settings.setDoubleSpacePeriod(enabled) }

    /** "Reset blocked suggestions": every long-pressed word may be suggested again. */
    fun resetBlockedSuggestions() =
        viewModelScope.launch { container.settings.clearBlockedSuggestions() }

    fun setNumberKeyHintsEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setNumberKeyHintsEnabled(enabled) }

    fun setLongPressSymbolsEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setLongPressSymbolsEnabled(enabled) }

    fun setQuickAccentsEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setQuickAccentsEnabled(enabled) }

    fun setKeySoundEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setKeySoundEnabled(enabled) }

    fun setLearnTypingFixes(enabled: Boolean) =
        viewModelScope.launch { container.settings.setLearnTypingFixes(enabled) }

    fun setSuggestSwearWords(enabled: Boolean) =
        viewModelScope.launch { container.settings.setSuggestSwearWords(enabled) }

    private val settingsBackup = com.vocahq.vocaphone.settings.SettingsBackupService(
        container.settings,
        container.correctionLearning,
        container.typingFixes,
        container.localModels::canRun,
    )

    private val _backupResult = MutableStateFlow<SettingsBackupResult?>(null)

    /** What the last Export or Import settings did, until the page is left. */
    val backupResult: StateFlow<SettingsBackupResult?> = _backupResult.asStateFlow()

    /** Writes the settings file to [uri], which the person picked in the system file picker. */
    fun exportSettings(uri: android.net.Uri) = viewModelScope.launch {
        val app = getApplication<Application>()
        _backupResult.value = try {
            val text = settingsBackup.export(appVersion = com.vocahq.vocaphone.BuildConfig.VERSION_NAME)
            withContext(Dispatchers.IO) {
                val stream = app.contentResolver.openOutputStream(uri, "wt")
                    ?: throw java.io.IOException("No stream")
                stream.use { it.write(text.toByteArray(Charsets.UTF_8)) }
            }
            SettingsBackupResult.Exported
        } catch (error: CancellationException) {
            throw error
        } catch (error: com.vocahq.vocaphone.core.SettingsBackup.InvalidBackup) {
            // The picker already made an empty file; do not leave it behind
            // looking like a backup.
            withContext(Dispatchers.IO) {
                runCatching { android.provider.DocumentsContract.deleteDocument(app.contentResolver, uri) }
            }
            SettingsBackupResult.Failed(error.failure.message)
        } catch (_: Exception) {
            SettingsBackupResult.Failed("The settings file could not be saved there. Try another place.")
        }
    }

    /** Reads and merges the settings file at [uri], which the person picked in the system file picker. */
    fun importSettings(uri: android.net.Uri) = viewModelScope.launch {
        val app = getApplication<Application>()
        _backupResult.value = try {
            val text = withContext(Dispatchers.IO) {
                val stream = app.contentResolver.openInputStream(uri) ?: throw java.io.IOException("No stream")
                stream.use { input ->
                    val bytes = input.readNBytes(com.vocahq.vocaphone.core.SettingsBackup.MAX_BYTES + 1)
                    if (bytes.size > com.vocahq.vocaphone.core.SettingsBackup.MAX_BYTES) {
                        throw com.vocahq.vocaphone.core.SettingsBackup.InvalidBackup(
                            com.vocahq.vocaphone.core.SettingsBackup.Failure.TOO_LARGE,
                        )
                    }
                    String(bytes, Charsets.UTF_8)
                }
            }
            SettingsBackupResult.Imported(settingsBackup.import(text))
        } catch (error: CancellationException) {
            throw error
        } catch (error: com.vocahq.vocaphone.core.SettingsBackup.InvalidBackup) {
            SettingsBackupResult.Failed(error.failure.message)
        } catch (_: Exception) {
            SettingsBackupResult.Failed("That file could not be read.")
        }
    }

    fun clearBackupResult() {
        _backupResult.value = null
    }

    /** "Forget learned fixes": the learned fixes and the undone ones. */
    fun forgetTypingFixes() =
        viewModelScope.launch { container.typingFixes.clear() }

    fun setAutoCapitalizeEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setAutoCapitalizeEnabled(enabled) }

    fun setPersonalDictionary(words: String) =
        viewModelScope.launch {
            container.settings.setPersonalDictionary(
                com.vocahq.vocaphone.ime.PersonalDictionary.normalize(words),
            )
        }

    fun addSnippet(trigger: String, expansion: String) =
        viewModelScope.launch { container.settings.addSnippet(trigger, expansion) }

    fun updateSnippet(id: String, trigger: String, expansion: String) =
        viewModelScope.launch { container.settings.updateSnippet(id, trigger, expansion) }

    fun deleteSnippet(id: String) =
        viewModelScope.launch { container.settings.deleteSnippet(id) }

    fun addReplacement(heard: String, written: String) =
        viewModelScope.launch { container.settings.addReplacement(heard, written) }

    fun updateReplacement(id: String, heard: String, written: String) =
        viewModelScope.launch { container.settings.updateReplacement(id, heard, written) }

    fun deleteReplacement(id: String) =
        viewModelScope.launch { container.settings.deleteReplacement(id) }

    /** Spellings learned from the user's fixes to dictated text, under Suggested. */
    val correctionLearning: StateFlow<CorrectionLearningState> = container.correctionLearning.state
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), CorrectionLearningState())

    fun setLearnFromCorrections(enabled: Boolean) =
        viewModelScope.launch { container.correctionLearning.setEnabled(enabled) }

    fun acceptCorrection(key: String) =
        viewModelScope.launch { container.correctionLearning.accept(key) }

    fun dismissCorrection(key: String) =
        viewModelScope.launch { container.correctionLearning.dismiss(key) }

    fun clearCorrections() =
        viewModelScope.launch { container.correctionLearning.clear() }

    fun setAsciiEmojiEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setAsciiEmojiEnabled(enabled) }

    fun setSwipeTypingEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setSwipeTypingEnabled(enabled) }

    fun setClipboardChipEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setClipboardChipEnabled(enabled) }

    fun setClipboardHistoryEnabled(enabled: Boolean) =
        viewModelScope.launch { container.settings.setClipboardHistoryEnabled(enabled) }

    fun clearClipboardHistory() =
        viewModelScope.launch { container.settings.clearClipboardHistory() }

    /** Writes for the keyboard-surface settings rows; see [KeyboardSurfaceActions]. */
    val keyboardSurfaceActions = KeyboardSurfaceActions(
        onClipboardRetention = { viewModelScope.launch { container.settings.setClipboardRetention(it) } },
        onKeyHaptics = { viewModelScope.launch { container.settings.setKeyHapticsEnabled(it) } },
        onKeyPopup = { viewModelScope.launch { container.settings.setKeyPopupEnabled(it) } },
        onSpaceCursor = { viewModelScope.launch { container.settings.setSpaceCursorEnabled(it) } },
        onEmojiSuggestions = { viewModelScope.launch { container.settings.setEmojiSuggestionsEnabled(it) } },
        onKeyboardLayouts = { viewModelScope.launch { container.settings.setKeyboardLayouts(it) } },
        onOneHandedMode = { viewModelScope.launch { container.settings.setOneHandedMode(it) } },
    )

    fun setOnboardingStage(stage: String) =
        viewModelScope.launch { container.settings.setOnboardingStage(stage) }

    fun setOnboardingComplete(complete: Boolean) =
        viewModelScope.launch {
            container.settings.setOnboardingComplete(complete)
            if (complete) container.telemetry.setupFinished()
        }

    fun setOnboardingIntroSeen() =
        viewModelScope.launch { container.settings.setOnboardingIntroSeen(true) }

    fun setLocalTranscriptionEnabled(enabled: Boolean) =
        viewModelScope.launch {
            container.settings.setLocalTranscriptionEnabled(enabled)
            container.telemetry.sourceSelected(
                if (enabled) TelemetrySource.ON_DEVICE else TelemetrySource.GATEWAY
            )
            refreshSetup()
        }

    // ----------------------------------------------------------- telemetry

    /** Anonymous usage reporting; see `TelemetryConfig` for what this does and does not send. */
    fun setTelemetryEnabled(enabled: Boolean) = container.telemetry.setEnabled(enabled)

    /** Records that the onboarding step was shown, whichever way it was answered. */
    fun setTelemetryAsked() =
        viewModelScope.launch { container.settings.setTelemetryAsked(true) }

    /** The literal JSON the next flush would POST, for the "See what's sent" screen. */
    fun telemetryPayload(): String = container.telemetry.pendingPayload()

    fun telemetryPendingCount(): Int = container.telemetry.pendingCount()

    /** Whether reporting is actually getting through; counts only, no content. */
    fun telemetryDeliveryStatus(): String = container.telemetry.deliveryStatus()

    fun telemetryInspect() = container.telemetry.inspectPayload()

    fun setFavouriteLanguages(favourites: List<FavouriteLanguage>) =
        viewModelScope.launch { container.settings.setFavouriteLanguages(favourites) }

    fun setLocalModel(model: LocalModelDescriptor) {
        viewModelScope.launch {
            container.settings.setLocalModel(model.id)
            container.settings.setLocalTranscriptionEnabled(true)
            refreshSetup()
            preloadLocalEngine()
        }
    }

    /**
     * Loads the selected model before the user reaches for the microphone:
     * setup's Ready page, and every return to it. The first dictation used to
     * start with the whole load; now it starts with a model that is already in.
     */
    fun warmSelectedLocalModel() = preloadLocalEngine()

    /** The Dictate screen is in front, so the next tap may well be its microphone. */
    fun warmForDictateScreen() = preloadLocalEngine(WarmTrigger.DICTATE_SCREEN)

    /** See [com.vocahq.vocaphone.AppContainer.warmSelectedModel]. */
    private fun preloadLocalEngine(trigger: WarmTrigger = WarmTrigger.MODEL_CHOICE) {
        localEnginePreloadJob?.cancel()
        localEnginePreloadJob = viewModelScope.launch { container.warmSelectedModel(trigger) }
    }

    /** What the "Transcribe while recording" switch shows: the choice, or this phone's default. */
    fun transcribesWhileRecording(settings: VocaPhoneSettings): Boolean =
        container.localModels.transcribesWhileRecording(
            chosen = settings.transcribeWhileRecording,
            modelID = settings.localModelId,
            quality = settings.transcriptionQuality,
            translateTo = settings.translationTarget,
        )

    fun downloadLocalModel(model: LocalModelDescriptor) {
        startLocalModelDownload(model, useWhenReady = false)
    }

    fun downloadAndUseLocalModel(model: LocalModelDescriptor) {
        startLocalModelDownload(model, useWhenReady = true)
    }

    private fun startLocalModelDownload(model: LocalModelDescriptor, useWhenReady: Boolean) {
        val job = container.localModels.startDownload(model, useWhenReady = useWhenReady)
        // Keeps the process alive while the person is in system Settings, and
        // puts progress in the shade. The download itself stays in the manager.
        ModelDownloadService.start(getApplication(), model.id, model.displayName)
        localModelDownloadJob = job
        job.invokeOnCompletion { cause ->
            if (localModelDownloadJob === job) localModelDownloadJob = null
            when {
                cause is CancellationException ->
                    container.telemetry.modelDownloadFinished(
                        model,
                        TelemetryDownloadOutcome.CANCELLED,
                    )
                cause != null ->
                    container.telemetry.modelDownloadFinished(
                        model,
                        if (cause is LocalModelIntegrityException ||
                            cause.cause is LocalModelIntegrityException
                        ) {
                            TelemetryDownloadOutcome.INTEGRITY_FAILED
                        } else {
                            TelemetryDownloadOutcome.FAILED
                        },
                    )
                else -> {
                    container.telemetry.modelDownloadFinished(
                        model,
                        TelemetryDownloadOutcome.COMPLETED,
                    )
                    if (useWhenReady) {
                        container.workScope.launch {
                            val current = container.settings.current()
                            val intended = current.copy(
                                localTranscriptionEnabled = true,
                                localModelId = model.id,
                            )
                            try {
                                container.localModels.prepare(
                                    modelID = model.id,
                                    language = intended.effectiveLanguage.wireValue,
                                    quality = intended.transcriptionQuality,
                                    translateTo = intended.translationTarget,
                                    vocabulary = intended.whisperVocabulary,
                                    replacementTargets = WordReplacements.hintTargets(intended.replacements),
                                )
                            } catch (error: CancellationException) {
                                throw error
                            } catch (_: Exception) {
                                container.localModels.reportPreparationFailure(model)
                                container.localModels.clearPendingUse(model.id)
                                refreshSetup()
                                return@launch
                            }
                            container.settings.setLocalModel(model.id)
                            container.settings.setLocalTranscriptionEnabled(true)
                            container.localModels.markAdopted(model.id)
                            refreshSetup()
                            // Loaded for the dictation setup is about to ask
                            // for, not for good.
                            container.localModels.unloadWhenIdle()
                        }
                    }
                }
            }
        }
    }

    fun cancelLocalModelDownload() {
        container.localModels.cancelDownload()
        localModelDownloadJob?.cancel()
        localModelDownloadJob = null
    }

    fun deleteLocalModel(model: LocalModelDescriptor) {
        viewModelScope.launch { runCatching { container.localModels.delete(model) } }
    }

    // ----------------------------------------------------------- dictation

    fun startInAppDictation() =
        DictationService.start(getApplication(), DictationSource.COMPANION_APP)

    fun finishDictation() =
        DictationService.send(getApplication(), DictationService.ACTION_FINISH)

    fun cancelDictation() =
        DictationService.send(getApplication(), DictationService.ACTION_CANCEL)

    fun retry(sessionId: String) = container.dictation.retry(sessionId)

    fun dismissDictation() = container.dictation.clearTransient()

    fun deleteRecord(sessionId: String) =
        viewModelScope.launch { container.history.delete(sessionId) }

    fun deleteRecords(sessionIds: Collection<String>) = viewModelScope.launch {
        sessionIds.forEach { container.history.delete(it) }
    }

    fun deleteAllHistory() = viewModelScope.launch { container.history.deleteAll() }

    /** Deliberately not called by [deleteAllHistory]: totals outlive transcripts. */
    fun resetUsageStats() = viewModelScope.launch { container.usageStats.reset() }

    fun diagnosticEvents(): String = container.diagnostics.read()

    fun clearDiagnosticEvents() = container.diagnostics.clear()
}
