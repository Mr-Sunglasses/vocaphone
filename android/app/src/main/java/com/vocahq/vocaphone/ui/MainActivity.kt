package com.vocahq.vocaphone.ui

import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.view.View
import android.view.ViewTreeObserver
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.vocahq.vocaphone.VocaPhoneApplication
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import com.vocahq.vocaphone.spell.SpellCheckerSettings
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.vocahq.vocaphone.R
import com.vocahq.vocaphone.core.DictationState
import com.vocahq.vocaphone.ui.theme.VocaPhoneTheme
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filter

class MainActivity : ComponentActivity() {
    private val launchIntents = MutableStateFlow<Intent?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        launchIntents.value = intent
        enableEdgeToEdge()
        keepScreenOnWhileDictating()
        setContent {
            val launchIntent by launchIntents.collectAsStateWithLifecycle()
            val appViewModel: VocaPhoneViewModel = viewModel()
            val settings by appViewModel.settings.collectAsStateWithLifecycle()
            VocaPhoneTheme(dynamicColor = settings.values.dynamicColorEnabled, appSurfaces = true) {
                VocaPhoneApp(
                    viewModel = appViewModel,
                    launchIntent = launchIntent,
                    onReady = { firstPageReady = true },
                )
            }
        }
        holdSplashUntilReady()
    }

    /** Whether the settings and setup state behind the first page have been read. */
    private var firstPageReady = false

    /**
     * Keeps the system's splash up until the first page is the right one.
     * Before the settings are read the app only has their defaults, which say
     * setup was never finished, so everyone saw setup for a moment on the way
     * to Dictate. Bounded: a read that fails or hangs shows the app anyway.
     */
    private fun holdSplashUntilReady() {
        val deadline = SystemClock.uptimeMillis() + SPLASH_HOLD_MILLIS
        val content = findViewById<View>(android.R.id.content)
        content.viewTreeObserver.addOnPreDrawListener(
            object : ViewTreeObserver.OnPreDrawListener {
                override fun onPreDraw(): Boolean {
                    if (holdsFirstFrame(firstPageReady, SystemClock.uptimeMillis(), deadline)) return false
                    content.viewTreeObserver.removeOnPreDrawListener(this)
                    return true
                }
            },
        )
    }

    /**
     * The app's own Dictate screen keeps the screen awake while a dictation
     * is busy (#403), as the keyboard and the bubble do. Collected as a
     * boolean so the 10 Hz level updates never reach this window.
     */
    private fun keepScreenOnWhileDictating() {
        val states = VocaPhoneApplication.container(this).dictation.state
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                states.map { it.phase.keepsScreenOn }.distinctUntilChanged().collect { keep ->
                    if (keep) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        launchIntents.value = intent
    }

    companion object {
        const val EXTRA_OPEN_SETTINGS = "open_settings"
        const val EXTRA_OPEN_MODELS = "open_models"
        const val EXTRA_SETTINGS_PAGE = "settings_page"

        private const val SPLASH_HOLD_MILLIS = 1_000L
    }
}

internal fun holdsFirstFrame(ready: Boolean, nowMillis: Long, deadlineMillis: Long): Boolean =
    !ready && nowMillis < deadlineMillis

/**
 * Dictate is home; History and Settings open from its app bar and come back
 * with the back arrow, as on iOS. A three-tab bar spent 80 dp on every screen
 * for two pages most people open now and then.
 */
private enum class Destination(val label: String, @param:DrawableRes val icon: Int) {
    DICTATE("Dictate", R.drawable.ic_dictation),
    HISTORY("History", R.drawable.ic_history),
    SETTINGS("Settings", R.drawable.ic_settings),
}

/** Home carries the mark. Every other page keeps a plain title. */
@Composable
private fun BrandedAppBarTitle(text: String) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(
            painter = painterResource(SetupCopy.LOGO),
            contentDescription = null,
            modifier = Modifier.size(24.dp),
            tint = Color.Unspecified,
        )
        Text(text)
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun VocaPhoneApp(
    viewModel: VocaPhoneViewModel = viewModel(),
    launchIntent: android.content.Intent? = null,
    /** The settings and setup state are in, and this composition is drawn from them. */
    onReady: () -> Unit = {},
) {
    val screenSettings by viewModel.settings.collectAsStateWithLifecycle()
    val settings = screenSettings.values
    val setupRead by viewModel.setup.collectAsStateWithLifecycle()
    // Setup's pages start from the saved settings, so its status alone is not
    // enough to show one.
    val setup = if (screenSettings.isLoaded) setupRead else setupRead.copy(isLoaded = false)
    if (setup.isLoaded) SideEffect(onReady)
    val spellCheckerActive by viewModel.spellCheckerActive.collectAsStateWithLifecycle()
    val grammarModel by viewModel.grammarModel.collectAsStateWithLifecycle()
    val dictation by viewModel.dictation.collectAsStateWithLifecycle()
    val history by viewModel.history.collectAsStateWithLifecycle()
    val connection by viewModel.connection.collectAsStateWithLifecycle()
    val testing by viewModel.testing.collectAsStateWithLifecycle()
    val microphone by viewModel.microphone.collectAsStateWithLifecycle()
    val localModels by viewModel.localModels.collectAsStateWithLifecycle()
    val deviceLanguages by viewModel.deviceLanguages.collectAsStateWithLifecycle()
    val usageStats by viewModel.usageStats.collectAsStateWithLifecycle()
    val tonePreviewListening by viewModel.tonePreviewListening.collectAsStateWithLifecycle()
    val correctionLearning by viewModel.correctionLearning.collectAsStateWithLifecycle()

    // The selected keyboard is a system setting, so its state can change while
    // the app is in the background; re-read setup on every resume.
    val lifecycleOwner = LocalLifecycleOwner.current
    val appContext = LocalContext.current.applicationContext
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                viewModel.refreshSetup()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // The keyboard picker is a system dialog: it takes the window's focus
    // without taking the activity out of the resumed state, so choosing a
    // keyboard there produces no lifecycle event to read on. Getting focus back
    // is the event it does produce. VocaPhoneViewModel watches the settings
    // themselves, which is the mechanism that should carry this; this is here
    // because a ROM is allowed to refuse that observer, and a stuck checklist
    // is not a good way to find out.
    val windowInfo = LocalWindowInfo.current
    LaunchedEffect(windowInfo) {
        snapshotFlow { windowInfo.isWindowFocused }
            .filter { it }
            .collect { viewModel.refreshSetup() }
    }

    // Saveable, so a theme or rotation change does not throw the user back home.
    var destination by rememberSaveable { mutableStateOf(Destination.DICTATE) }
    var settingsPage by rememberSaveable { mutableStateOf(SettingsPage.HOME) }
    var showingGateway by rememberSaveable { mutableStateOf(false) }
    val backProgress = remember { mutableFloatStateOf(0f) }
    var openLanguagePicker by remember { mutableStateOf(false) }
    var historySelection by remember { mutableStateOf(emptySet<String>()) }
    var historySelecting by remember { mutableStateOf(false) }
    var confirmDeleteHistory by remember { mutableStateOf(false) }
    val selectingHistory = destination == Destination.HISTORY && historySelecting
    fun exitHistorySelection() {
        historySelecting = false
        historySelection = emptySet()
        confirmDeleteHistory = false
    }

    LaunchedEffect(launchIntent) {
        val incoming = launchIntent ?: return@LaunchedEffect
        if (!incoming.getBooleanExtra(MainActivity.EXTRA_OPEN_SETTINGS, false)) return@LaunchedEffect
        val page = incoming.getStringExtra(MainActivity.EXTRA_SETTINGS_PAGE)
            ?: incoming.takeIf { it.getBooleanExtra(MainActivity.EXTRA_OPEN_MODELS, false) }
                ?.let { "models" }
        // A permission the keyboard needs is granted from the Dictate
        // screen's repair list, not from anywhere in Settings.
        if (page == DictationState.REPAIR_PAGE_DICTATE) {
            destination = Destination.DICTATE
            return@LaunchedEffect
        }
        destination = Destination.SETTINGS
        settingsPage = SettingsPage.fromExtra(page)
    }

    val showSetup = !settings.onboardingComplete && !showingGateway
    val showingMotionIntro = showSetup && setup.isLoaded && !settings.onboardingIntroSeen

    Scaffold(
        containerColor = if (showingMotionIntro) Color(0xFF111A15) else MaterialTheme.colorScheme.background,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = {
            // Setup pages carry their own back button, progress bar and title;
            // a "Setup" app bar above them was a second header saying less.
            if (!showingMotionIntro && !showSetup) {
            TopAppBar(
                colors = if (selectingHistory) {
                    TopAppBarDefaults.topAppBarColors(
                        containerColor = MaterialTheme.colorScheme.primaryContainer,
                        navigationIconContentColor = MaterialTheme.colorScheme.onPrimaryContainer,
                        titleContentColor = MaterialTheme.colorScheme.onPrimaryContainer,
                        actionIconContentColor = MaterialTheme.colorScheme.onPrimaryContainer,
                    )
                } else {
                    TopAppBarDefaults.topAppBarColors()
                },
                title = {
                    if (selectingHistory) {
                        Text(historySelectionTitle(historySelection.size))
                    } else {
                        val titleText = when {
                            showingGateway -> "Gateway"
                            showSetup -> "Setup"
                            destination == Destination.DICTATE -> "VocaPhone"
                            destination == Destination.SETTINGS -> settingsPage.title
                            else -> destination.label
                        }
                        val branded = !showingGateway && destination == Destination.DICTATE
                        if (branded) {
                            BrandedAppBarTitle(titleText)
                        } else {
                            Text(titleText)
                        }
                    }
                },
                navigationIcon = {
                    when {
                        selectingHistory -> {
                            IconButton(onClick = { exitHistorySelection() }) {
                                Icon(
                                    painterResource(R.drawable.ic_cancel),
                                    contentDescription = "Close",
                                )
                            }
                        }
                        showingGateway -> {
                            IconButton(onClick = { showingGateway = false }) {
                                Icon(
                                    painterResource(R.drawable.ic_back),
                                    contentDescription = "Back",
                                )
                            }
                        }
                        destination == Destination.SETTINGS && settingsPage != SettingsPage.HOME -> {
                            IconButton(onClick = { settingsPage = SettingsPage.HOME }) {
                                Icon(
                                    painterResource(R.drawable.ic_back),
                                    contentDescription = "Back",
                                )
                            }
                        }
                        destination != Destination.DICTATE -> {
                            IconButton(onClick = { destination = Destination.DICTATE }) {
                                Icon(
                                    painterResource(R.drawable.ic_back),
                                    contentDescription = "Back",
                                )
                            }
                        }
                    }
                },
                actions = {
                    if (selectingHistory) {
                        val allSelected = history.isNotEmpty() &&
                            historySelection.size == history.size
                        TextButton(
                            onClick = {
                                historySelection = if (allSelected) {
                                    emptySet()
                                } else {
                                    history.map { it.sessionId }.toSet()
                                }
                            },
                            colors = ButtonDefaults.textButtonColors(
                                contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
                            ),
                        ) {
                            Text(if (allSelected) "Clear" else "Select all")
                        }
                        if (historySelection.isNotEmpty()) {
                            IconButton(onClick = { confirmDeleteHistory = true }) {
                                Icon(
                                    painter = painterResource(R.drawable.ic_delete),
                                    contentDescription = "Delete",
                                    tint = MaterialTheme.colorScheme.error,
                                )
                            }
                        }
                    } else if (
                        !showSetup &&
                        !showingGateway &&
                        destination == Destination.HISTORY &&
                        history.isNotEmpty()
                    ) {
                        TextButton(onClick = { historySelecting = true }) {
                            Text("Select")
                        }
                    } else if (!showSetup && !showingGateway && destination == Destination.DICTATE) {
                        listOf(Destination.HISTORY, Destination.SETTINGS).forEach { entry ->
                            IconButton(
                                onClick = {
                                    if (entry == Destination.SETTINGS) settingsPage = SettingsPage.HOME
                                    destination = entry
                                },
                            ) {
                                Icon(painterResource(entry.icon), contentDescription = entry.label)
                            }
                        }
                    }
                },
            )
            }
        },
    ) { padding ->
        val content = Modifier.padding(padding)
        val page = when {
            !screenSettings.isLoaded -> null
            showingGateway -> "gateway"
            showSetup -> "setup"
            destination == Destination.SETTINGS -> settingsPage
            else -> destination
        }
        PageMotion(page, backProgress) {
        when {
            showingGateway -> GatewayScreen(
                settings = settings,
                connection = connection,
                testing = testing,
                inOnboarding = !settings.onboardingComplete,
                onSave = viewModel::saveGateway,
                onTest = viewModel::testConnection,
                onClear = {
                    viewModel.clearGateway()
                    showingGateway = false
                },
                onDone = { showingGateway = false },
                modifier = content,
            )

            showSetup -> SetupScreen(
                status = setup,
                settings = settings,
                localModels = localModels,
                deviceLanguages = deviceLanguages,
                onOpenGateway = { showingGateway = true },
                onLanguage = viewModel::setLanguage,
                onLocalTranscriptionEnabled = viewModel::setLocalTranscriptionEnabled,
                onLocalModel = viewModel::setLocalModel,
                onDownloadLocalModel = viewModel::downloadLocalModel,
                onDownloadAndUseLocalModel = viewModel::downloadAndUseLocalModel,
                onCancelLocalModelDownload = viewModel::cancelLocalModelDownload,
                onTelemetryDecision = { enabled ->
                    // The answer and the fact of having asked are recorded
                    // separately: "declined" and "not asked yet" have to stay
                    // distinguishable, or a no becomes a question repeated on
                    // every trip through guided setup.
                    viewModel.setTelemetryEnabled(enabled)
                    viewModel.setTelemetryAsked()
                },
                telemetryInspect = viewModel::telemetryInspect,
                telemetryPendingCount = viewModel::telemetryPendingCount,
                telemetryDeliveryStatus = viewModel::telemetryDeliveryStatus,
                onFinish = { viewModel.setOnboardingComplete(true) },
                onStageChange = viewModel::setOnboardingStage,
                onIntroSeen = viewModel::setOnboardingIntroSeen,
                onRefreshSetup = viewModel::refreshSetup,
                onWarmLocalModel = viewModel::warmSelectedLocalModel,
                onAcceptDisclosure = { viewModel.setDisclosureAccepted(true) },
                modifier = content,
            )

            destination == Destination.DICTATE -> {
                LifecycleResumeEffect(Unit) {
                    viewModel.warmForDictateScreen()
                    onPauseOrDispose {}
                }
                DictateScreen(
                    state = dictation,
                    scratchpad = viewModel.scratchpad,
                    onScratchpad = { viewModel.scratchpad = it },
                    settings = settings,
                    setup = setup,
                    localModels = localModels,
                    onCancelLocalModelDownload = viewModel::cancelLocalModelDownload,
                    onStart = viewModel::startInAppDictation,
                    onFinish = viewModel::finishDictation,
                    onCancel = viewModel::cancelDictation,
                    onRetry = viewModel::retry,
                    onDismiss = viewModel::dismissDictation,
                    onOpenGateway = { showingGateway = true },
                    onRefreshSetup = viewModel::refreshSetup,
                    onOpenLanguage = {
                        destination = Destination.SETTINGS
                        settingsPage = SettingsPage.HOME
                        openLanguagePicker = true
                    },
                    onOpenStyle = {
                        destination = Destination.SETTINGS
                        settingsPage = SettingsPage.DICTATION
                    },
                    onOpenModel = {
                        if (settings.localTranscriptionEnabled) {
                            destination = Destination.SETTINGS
                            settingsPage = SettingsPage.MODELS
                        } else {
                            showingGateway = true
                        }
                    },
                    onTelemetryDecision = { enabled ->
                        viewModel.setTelemetryEnabled(enabled)
                        viewModel.setTelemetryAsked()
                    },
                    telemetryInspect = viewModel::telemetryInspect,
                    telemetryPendingCount = viewModel::telemetryPendingCount,
                    telemetryDeliveryStatus = viewModel::telemetryDeliveryStatus,
                    onAcceptDisclosure = { viewModel.setDisclosureAccepted(true) },
                    modifier = content,
                )
            }

            destination == Destination.HISTORY -> HistoryScreen(
                records = history,
                selectedIds = historySelection,
                selecting = historySelecting,
                onRetry = viewModel::retry,
                onDelete = { id -> viewModel.deleteRecords(setOf(id)) },
                onToggleSelect = { id ->
                    historySelection = toggleHistorySelection(historySelection, id)
                },
                onEnterSelect = { id ->
                    historySelecting = true
                    historySelection = setOf(id)
                },
                retryingSessionId = dictation.sessionId?.toString()?.takeIf { dictation.phase.isBusy },
                modifier = content,
            )

            else -> SettingsScreen(
                settings = settings,
                setup = setup,
                microphone = microphone,
                onLanguage = { viewModel.setLanguage(it) },
                onTranslateTo = { viewModel.setTranslateTo(it) },
                onStyle = { viewModel.setStyle(it) },
                onAppStyle = viewModel::setAppStyle,
                onRepairSpeech = { viewModel.setRepairSpeech(it) },
                onSpokenPunctuation = { viewModel.setSpokenPunctuation(it) },
                onSpokenLists = { viewModel.setSpokenLists(it) },
                grammarModel = grammarModel,
                onFixGrammar = { viewModel.setFixGrammar(it) },
                onCancelGrammarDownload = { viewModel.cancelGrammarDownload() },
                onNumbersAsDigits = { viewModel.setNumbersAsDigits(it) },
                onSmallNumbersAsWords = { viewModel.setSmallNumbersAsWords(it) },
                onSpokenEmoji = { viewModel.setSpokenEmoji(it) },
                onChineseScript = { viewModel.setChineseScript(it) },
                onSerbianLatin = { viewModel.setSerbianLatin(it) },
                onDictationTone = { viewModel.setDictationTone(it) },
                onStopAfterPause = { viewModel.setStopAfterPause(it) },
                onMaximumRecordingLength = { viewModel.setMaximumRecordingLength(it) },
                onPreviewDictationTone = { viewModel.toggleDictationTonePreview(it) },
                tonePreviewListening = tonePreviewListening,
                onMicrophone = { viewModel.setMicrophone(it) },
                onAudioRetention = { viewModel.setAudioRetention(it) },
                onModelIdleTimeout = { viewModel.setModelIdleTimeout(it) },
                transcribesWhileRecording = viewModel.transcribesWhileRecording(settings),
                onTranscribeWhileRecording = { viewModel.setTranscribeWhileRecording(it) },
                onTranscriptionQuality = { viewModel.setTranscriptionQuality(it) },
                onCustomVocabulary = { viewModel.setCustomVocabulary(it) },
                onSyncWhisperDictionary = { viewModel.setSyncWhisperDictionary(it) },
                onUseNearbyText = { viewModel.setUseNearbyText(it) },
                onNumberRow = { viewModel.setNumberRowEnabled(it) },
                onKeyboardHeight = { viewModel.setKeyboardHeight(it) },
                onSplitKeyboard = { viewModel.setSplitKeyboard(it) },
                onDynamicColor = { viewModel.setDynamicColorEnabled(it) },
                onSuggestions = { viewModel.setSuggestionsEnabled(it) },
                onCorrections = { viewModel.setCorrectionsEnabled(it) },
                writing = WritingSettingsActions(
                    onCheckWhileTyping = { viewModel.setTypingGrammar(it) },
                    onDownloadModel = { viewModel.downloadGrammarModel() },
                    onSureOnly = { viewModel.setGrammarSureOnly(it) },
                    onClarity = { viewModel.setWritingClarity(it) },
                    onEngagement = { viewModel.setWritingEngagement(it) },
                    onDelivery = { viewModel.setWritingDelivery(it) },
                    onSerialComma = { viewModel.setWritingSerialComma(it) },
                    onTone = { viewModel.setWritingTone(it) },
                    onTypoAutoFix = { viewModel.setTypoAutoFix(it) },
                    onOpenSpellChecker = { SpellCheckerSettings.open(appContext) },
                    onOpenEditor = { WritingCheckActivity.open(appContext) },
                    spellCheckerActive = spellCheckerActive,
                ),
                onNumberKeyHints = { viewModel.setNumberKeyHintsEnabled(it) },
                onLongPressSymbols = { viewModel.setLongPressSymbolsEnabled(it) },
                typing = KeyboardTypingActions(
                    onQuickAccents = { viewModel.setQuickAccentsEnabled(it) },
                    onKeySound = { viewModel.setKeySoundEnabled(it) },
                    onLearnTypingFixes = { viewModel.setLearnTypingFixes(it) },
                    onForgetTypingFixes = { viewModel.forgetTypingFixes() },
                    onSuggestSwearWords = { viewModel.setSuggestSwearWords(it) },
                    onAutocorrectStrength = { viewModel.setAutocorrectStrength(it) },
                    onDoubleSpacePeriod = { viewModel.setDoubleSpacePeriod(it) },
                    onResetBlockedSuggestions = { viewModel.resetBlockedSuggestions() },
                ),
                onAutoCapitalize = { viewModel.setAutoCapitalizeEnabled(it) },
                onPersonalDictionary = { viewModel.setPersonalDictionary(it) },
                onAddSnippet = { trigger, expansion -> viewModel.addSnippet(trigger, expansion) },
                onUpdateSnippet = { id, trigger, expansion -> viewModel.updateSnippet(id, trigger, expansion) },
                onDeleteSnippet = { viewModel.deleteSnippet(it) },
                onAddReplacement = { heard, written -> viewModel.addReplacement(heard, written) },
                onUpdateReplacement = { id, heard, written -> viewModel.updateReplacement(id, heard, written) },
                onDeleteReplacement = { viewModel.deleteReplacement(it) },
                correctionLearning = correctionLearning,
                correctionActions = CorrectionLearningActions(
                    onEnabled = { viewModel.setLearnFromCorrections(it) },
                    onAdd = { viewModel.acceptCorrection(it) },
                    onDismiss = { viewModel.dismissCorrection(it) },
                    onClear = { viewModel.clearCorrections() },
                ),
                onAsciiEmoji = { viewModel.setAsciiEmojiEnabled(it) },
                onSwipeTyping = { viewModel.setSwipeTypingEnabled(it) },
                onClipboardChip = { viewModel.setClipboardChipEnabled(it) },
                onClipboardHistory = { viewModel.setClipboardHistoryEnabled(it) },
                surface = viewModel.keyboardSurfaceActions,
                localModels = localModels,
                deviceLanguages = deviceLanguages,
                onLocalTranscriptionEnabled = viewModel::setLocalTranscriptionEnabled,
                onLocalModel = viewModel::setLocalModel,
                onDownloadLocalModel = viewModel::downloadLocalModel,
                onDownloadAndUseLocalModel = viewModel::downloadAndUseLocalModel,
                onCancelLocalModelDownload = viewModel::cancelLocalModelDownload,
                onDeleteLocalModel = viewModel::deleteLocalModel,
                onFavouriteLanguages = viewModel::setFavouriteLanguages,
                onOpenGateway = { showingGateway = true },
                diagnosticEvents = viewModel::diagnosticEvents,
                onClearDiagnosticEvents = viewModel::clearDiagnosticEvents,
                // Answering the switch in Settings counts as answering the
                // question, or the onboarding card keeps asking someone to opt
                // into something they already turned on.
                onTelemetryEnabled = { enabled ->
                    viewModel.setTelemetryEnabled(enabled)
                    viewModel.setTelemetryAsked()
                },
                telemetryInspect = viewModel::telemetryInspect,
                telemetryPendingCount = viewModel::telemetryPendingCount,
                telemetryDeliveryStatus = viewModel::telemetryDeliveryStatus,
                usageStats = usageStats,
                onResetUsageStats = { viewModel.resetUsageStats() },
                historyCount = history.size,
                onDeleteAllHistory = { viewModel.deleteAllHistory() },
                installedApps = viewModel.installedApps.collectAsStateWithLifecycle().value,
                onLoadInstalledApps = viewModel::loadInstalledApps,
                onAutomaticInsertion = viewModel::setAutomaticInsertion,
                onBubbleBehavior = viewModel::setBubbleBehavior,
                onToggleExcludedApp = viewModel::toggleExcludedApp,
                onToggleAllowedApp = viewModel::toggleAllowedApp,
                defaultSmsPackage = remember { viewModel.defaultSmsPackage() },
                backup = SettingsBackupActions(
                    result = viewModel.backupResult.collectAsStateWithLifecycle().value,
                    onExport = viewModel::exportSettings,
                    onImport = viewModel::importSettings,
                    onLeave = viewModel::clearBackupResult,
                ),
                page = settingsPage,
                onPageChange = { settingsPage = it },
                backProgress = backProgress,
                openLanguagePicker = openLanguagePicker,
                onLanguagePickerOpened = { openLanguagePicker = false },
                modifier = content,
            )
        }
        }
    }

    if (confirmDeleteHistory && historySelection.isNotEmpty()) {
        val count = historySelection.size
        val deletingAll = count == history.size
        AlertDialog(
            onDismissRequest = { confirmDeleteHistory = false },
            title = {
                Text(
                    when {
                        deletingAll -> "Delete all history?"
                        count == 1 -> "Delete this dictation?"
                        else -> "Delete $count dictations?"
                    },
                )
            },
            text = {
                Text(
                    if (deletingAll) {
                        "This removes them from this phone. Usage totals are " +
                            "kept — reset them in Settings → Stats."
                    } else {
                        "This removes them from this phone."
                    },
                )
            },
            confirmButton = {
                DestructiveTextButton(
                    text = if (deletingAll) "Delete all" else "Delete",
                    onClick = {
                        if (deletingAll) viewModel.deleteAllHistory()
                        else viewModel.deleteRecords(historySelection)
                        exitHistorySelection()
                    },
                )
            },
            dismissButton = {
                TextButton(onClick = { confirmDeleteHistory = false }) {
                    Text("Cancel")
                }
            },
        )
    }

    // Back from History or the Settings list returns home. A Settings
    // sub-page handles its own back (to the list) in SettingsScreen.
    PageBackHandler(
        enabled = !showSetup && !showingGateway && !selectingHistory &&
            destination != Destination.DICTATE &&
            (destination != Destination.SETTINGS || settingsPage == SettingsPage.HOME),
        progress = backProgress,
    ) { destination = Destination.DICTATE }

    BackHandler(enabled = selectingHistory) { exitHistorySelection() }

    // Returning from the gateway screen after setup is complete drops back into
    // the app rather than the checklist.
    if (showingGateway) {
        PageBackHandler(progress = backProgress) { showingGateway = false }
    }
}
