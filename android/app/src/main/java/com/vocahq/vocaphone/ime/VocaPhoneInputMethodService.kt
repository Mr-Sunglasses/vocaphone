package com.vocahq.vocaphone.ime

import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Size
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.ExtractedTextRequest
import android.view.inputmethod.InlineSuggestionsRequest
import android.view.inputmethod.InlineSuggestionsResponse
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputContentInfo
import android.view.inputmethod.InputMethodManager
import android.view.inputmethod.InputMethodSubtype
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.vocahq.vocaphone.VocaPhoneApplication
import com.vocahq.vocaphone.core.CorrectionLearningPolicy
import com.vocahq.vocaphone.core.CustomVocabulary
import com.vocahq.vocaphone.core.DictatedTranscript
import com.vocahq.vocaphone.core.DictationPhase
import com.vocahq.vocaphone.core.DictationState
import com.vocahq.vocaphone.core.ImeInputPolicy
import com.vocahq.vocaphone.core.InsertionFit
import com.vocahq.vocaphone.core.ModelLanguageSupport
import com.vocahq.vocaphone.core.TranscriptionLanguage
import com.vocahq.vocaphone.local.FavouriteLanguages
import com.vocahq.vocaphone.core.TextInsertion
import com.vocahq.vocaphone.core.TranscriptSanitizer
import com.vocahq.vocaphone.core.WritingStyle
import com.vocahq.vocaphone.core.AppStyles
import com.vocahq.vocaphone.dictation.AppliedInsertion
import com.vocahq.vocaphone.dictation.CursorText
import com.vocahq.vocaphone.dictation.CursorTextReader
import com.vocahq.vocaphone.dictation.DictationService
import com.vocahq.vocaphone.dictation.DictationSource
import com.vocahq.vocaphone.dictation.InsertionOutcome
import com.vocahq.vocaphone.dictation.InsertionReport
import com.vocahq.vocaphone.dictation.TranscriptInserter
import com.vocahq.vocaphone.local.GrammarModelCatalog
import com.vocahq.vocaphone.settings.ClipboardHistory
import com.vocahq.vocaphone.settings.ClipboardImages
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import com.vocahq.vocaphone.writing.WritingCheck
import com.vocahq.vocaphone.writing.WritingLanguage
import com.vocahq.vocaphone.writing.WritingSuggestion
import com.vocahq.vocaphone.writing.writingCategories
import com.vocahq.vocaphone.writing.writingOptIn
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.abs

/** VocaPhone's private, full typing keyboard with a dedicated dictation control. */
class VocaPhoneInputMethodService : LifecycleInputMethodService(), TranscriptInserter {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val container by lazy { VocaPhoneApplication.container(this) }
    private val visibleDictationState = MutableStateFlow(DictationState())
    private val visibleSettings = MutableStateFlow(VocaPhoneSettings())
    private val visibleClipboard = MutableStateFlow<ClipboardChip?>(null)
    private val visibleEditorText = MutableStateFlow(EditorTextWindow())
    /**
     * Typing data, loaded off the thread that draws the keyboard.
     *
     * Both were `by lazy`, and the first thing to touch them was composition:
     * bringing the keyboard up for the first time parsed a ten thousand word
     * list, its bigram table, a four thousand entry emoji catalog and the
     * suggestion table — a few hundred kilobytes of assets — inside the first
     * frame. Nothing could be drawn until it finished.
     *
     * Both surfaces already render without them: the strip takes a nullable
     * dictionary and the emoji panel an empty catalog, so the keyboard appears
     * immediately and gains suggestions a moment later.
     */
    private val suggestionDictionary = MutableStateFlow<SuggestionDictionary?>(null)
    private val emojiCatalog = MutableStateFlow<List<EmojiEntry>>(emptyList())
    /** Skin-tone groups, built from the catalog with it, off the main thread. */
    private val emojiTones = MutableStateFlow(EmojiTones.EMPTY)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val clipboardListener = ClipboardManager.OnPrimaryClipChangedListener {
        // A failed empty dictation owns the suggestion strip. A new copy is
        // the user moving on; drop the banner so the clipboard chip can show.
        if (lastState.phase == DictationPhase.FAILED) {
            container.dictation.clearTransient()
        }
        refreshClipboard(changed = true)
    }
    private val preferenceWrites by lazy {
        KeyboardPreferenceCoordinator(scope) {
            container.diagnostics.recordError("settings", DictationSource.IME.name)
        }
    }

    private var lastState = DictationState()
    private var currentInputType: Int = 0
    private var startedImeDictation = false
    private var voiceShortcutActive by mutableStateOf(false)
    private var voiceShortcutOwnedSession = false
    private var voiceShortcutStartRequested = false
    private var voiceShortcutLeftIdle = false
    private var voiceShortcutReturned = false
    private var voiceShortcutWindowWaits = 0
    private var voiceShortcutRejectGuidance by mutableStateOf(false)
    private val startVoiceShortcutDictation = Runnable { maybeStartVoiceShortcutDictation() }
    private val delayedRejectedHandback = Runnable {
        // EditorInfo can land a frame after the picker flips us to voice.
        // Re-check before leaving so a late dictation-capable field can still
        // auto-start instead of bouncing back.
        when (
            VoiceShortcutIme.rejectedHandback(
                isVoiceShortcut = voiceShortcutActive,
                dictationAllowed = editorConfig.dictationAllowed,
                sensitive = editorConfig.sensitive,
            )
        ) {
            VoiceShortcutIme.RejectedHandback.NONE -> {
                voiceShortcutRejectGuidance = false
                maybeStartVoiceShortcutDictation()
            }
            VoiceShortcutIme.RejectedHandback.IMMEDIATE,
            VoiceShortcutIme.RejectedHandback.GUIDED,
            -> returnToPreviousIme()
        }
    }
    /**
     * Hands back after a failure has been on screen long enough to read; see
     * [VoiceShortcutIme.handbackDelayMillis]. Re-checked when it fires: a
     * Retry or a new dictation in the meantime keeps the shortcut up.
     */
    private val delayedFailedHandback = Runnable {
        if (voiceShortcutActive && !lastState.phase.isBusy) returnToPreviousIme()
    }

    /**
     * [editorSession] when this keyboard's dictation started (or was retried).
     * A transcript is only ever inserted into that same field: leaving it
     * mid-dictation finishes the dictation into History instead.
     */
    private var dictationEditorSession = -1
    private var ignoredClipboardText: String? = null
    private var lastRecordedClip: String? = null
    private var lastClipboardPrune = Long.MIN_VALUE / 2
    /** The text-editing panel's selection: where Select started, and the end that moves. */
    private var editSelectionAnchor: Int? = null
    private var editSelectionFocus: Int? = null
    /** Clips that changed while a sensitive field was focused; see [ClipboardPrivacy]. */
    private val sensitiveClips = SensitiveClips()
    private var lastImageSource: String? = null
    private var editorSession = 0

    /** A saved transcript's Insert is under way; a second tap waits for it. */
    private var savedInsertInFlight = false
    private var editorIdentity: EditorIdentity? = null
    private var editorConfig by mutableStateOf(KeyboardEditorConfig.empty())

    /**
     * The app being typed into, for the style panel's "Only in <app>". Its
     * name is looked up off the main thread once per app; until then, or when
     * Android will not say, the package name stands in.
     */
    private var styleTarget by mutableStateOf<StyleTarget?>(null)
    private var lastCandidatesStart = -1
    private var lastCandidatesEnd = -1
    private var lastSelStart = -1
    private var lastSelEnd = -1
    private var caseCycleOriginal: String? = null
    private var caseCycleEmitted: String? = null
    /** Set in onDestroy; posted work checks it before touching the service. */
    private var destroyed = false
    /** True while the editor still has a composing region we set. */
    private var composingRegionActive = false

    /** Where the keyboard's own edits leave the cursor; see [SelectionForecast]. */
    private val selectionForecast = SelectionForecast()

    private val editorTextRefresh = Runnable { refreshEditorText() }

    /** Writing check's rules, parsed off the main thread in [onCreate]. */
    private val writingChecker = MutableStateFlow<WritingCheck?>(null)

    /** "Fixed: teh → the", with what Undo needs, until the next edit. */
    private val autoFixed = MutableStateFlow<AutoFix?>(null)

    /** Learned and undone typing fixes ([AutocorrectMemory]), kept current from their store. */
    private val typingMemory = MutableStateFlow(AutocorrectMemory.EMPTY)

    /** Autofill's inline chips for this field (passwords, one-time codes), at most three. */
    private val inlineViews = MutableStateFlow<List<View>>(emptyList())
    private var inlineGeneration = 0

    /** Counts `onStartInputView`, so the strip knows when the keyboard came up. */
    private val viewShows = MutableStateFlow(0)

    /**
     * The selection a dictation started over. The transcript replaces it only
     * if the editor still has that same selection when it arrives.
     */
    private var dictationSelection: DictationSelection.Range? = null
    private val replacesSelection = MutableStateFlow(false)

    /** Push-to-talk let go before the dictation was listening: finish once it is. */
    private var pushToTalkFinishPending = false

    /** [editorSession] the last dictation was typed into; undo works only there. */
    private var insertionSession = -1

    /**
     * Writing check: the rules everywhere, and the app's own grammar model
     * ([com.vocahq.vocaphone.grammar.GrammarCorrector], shared with
     * dictation's Fix grammar) once it is downloaded. This keyboard runs in
     * the app's process, so the typed text never leaves it.
     */
    private val writingCheck by lazy {
        WritingCheckSession(
            scope = scope,
            worker = Dispatchers.Default,
            read = ::readWritingField,
            checker = { writingChecker.value },
            model = ::writingModel,
            // The same test as the Writing check screen: short text is always
            // checked, and typed text keeps its typos from voting it foreign.
            isEnglish = { text ->
                WritingLanguage.applies(text) { rest ->
                    WritingLanguage.typedEnglish(
                        rest,
                        { suggestionDictionary.value?.isKnown(it) == true },
                        writingChecker.value?.spelling,
                    )
                }
            },
        )
    }

    /**
     * Gives the grammar session back a while after the keyboard goes away.
     * Dictation's idle release only runs after a dictation, and somebody who
     * only types would otherwise keep tens of megabytes loaded for nothing.
     */
    private val releaseTypedGrammar = Runnable {
        if (!lastState.phase.isBusy) container.grammar.release()
    }

    /**
     * Learns the spellings the user fixes in a dictation this keyboard just
     * typed. Only the "heard → corrected" pairs reach storage, as suggestions
     * under Dictionary; see [followDictationForCorrections].
     */
    private val correctionObserver by lazy {
        DictationCorrectionObserver(scope, deliver = { found ->
            container.workScope.launch { container.correctionLearning.receive(found) }
        })
    }
    private val finishCorrections = Runnable { correctionObserver.finish() }

    /** "Learn from my corrections", kept current from its store. */
    private var learnsFromCorrections = false

    override fun onCreate() {
        super.onCreate()
        publishVoiceShortcutSubtypes()
        container.dictation.imeInserter = this
        scope.launch {
            container.dictation.state.collect { state ->
                val wasBusy = lastState.phase.isBusy
                lastState = state
                visibleDictationState.value = state
                keepScreenOnWhileDictating(state.phase.keepsScreenOn)
                if (wasBusy && !state.phase.isBusy) {
                    dictationSelection = null
                    replacesSelection.value = false
                }
                if (pushToTalkFinishPending) {
                    when {
                        state.phase == DictationPhase.LISTENING -> {
                            pushToTalkFinishPending = false
                            container.diagnostics.recordAction("finish", DictationSource.IME.name)
                            finishImeDictation()
                        }
                        state.phase != DictationPhase.IDLE && !state.phase.isBusy -> pushToTalkFinishPending = false
                    }
                }
                if (!state.phase.isBusy) startedImeDictation = false
                if (voiceShortcutOwnedSession && state.phase != DictationPhase.IDLE) {
                    voiceShortcutLeftIdle = true
                }
                maybeReturnToPreviousIme()
            }
        }
        scope.launch {
            container.settings.settings.collect { settings ->
                visibleSettings.value = settings
                if (ignoredClipboardText == null && settings.dismissedClipboardText.isNotEmpty()) {
                    ignoredClipboardText = settings.dismissedClipboardText
                }
                refreshClipboard()
            }
        }
        scope.launch(Dispatchers.Default) {
            // Failures are silent on purpose: a keyboard that cannot read its
            // word list still types, and there is no screen here to report on.
            suggestionDictionary.value = runCatching { SuggestionDictionary.load(assets) }.getOrNull()
            val catalog = runCatching { EmojiCatalog.load(assets) }.getOrNull().orEmpty()
            emojiTones.value = runCatching { EmojiTones.build(catalog) }.getOrDefault(EmojiTones.EMPTY)
            emojiCatalog.value = catalog
            runCatching { EmojiSuggestions.load(assets) }
            writingChecker.value = container.writingCheck
        }
        scope.launch {
            writingCheck.report.collect { report -> if (report != null) maybeAutoFix(report) }
        }
        scope.launch {
            container.typingFixes.memory.collect { typingMemory.value = it }
        }
        scope.launch {
            container.correctionLearning.enabled.collect { enabled ->
                learnsFromCorrections = enabled
                if (!enabled) stopFollowingDictation()
            }
        }
    }

    @Composable
    override fun KeyboardContent() {
        val dictationState by visibleDictationState.collectAsState()
        val settings by visibleSettings.collectAsState()
        val isPreferenceWritePending by preferenceWrites.pending.collectAsState()
        if (voiceShortcutActive) {
            VoiceShortcutListeningChrome(
                dictationState = dictationState,
                editor = editorConfig,
                settings = settings,
                isPreferenceWritePending = isPreferenceWritePending,
                rejectGuidance = voiceShortcutRejectGuidance,
                onMicTap = ::toggleDictation,
                onMicLongPress = ::cancelDictationFromMic,
                onRetry = ::retryImeDictation,
                onInsertSaved = ::insertSavedTranscript,
                onReadyToListen = ::scheduleVoiceShortcutDictation,
                onMicHoldStart = ::startPushToTalk,
                onMicHoldEnd = ::finishPushToTalk,
            )
        } else {
            val clipboard by visibleClipboard.collectAsState()
            val editorText by visibleEditorText.collectAsState()
            val dictionary by suggestionDictionary.collectAsState()
            val emojis by emojiCatalog.collectAsState()
            val tones by emojiTones.collectAsState()
            val writingReport by writingCheck.report.collectAsState()
            val writingChecking by writingCheck.checking.collectAsState()
            val writingAutoFix by autoFixed.collectAsState()
            val memory by typingMemory.collectAsState()
            val inline by inlineViews.collectAsState()
            val overSelection by replacesSelection.collectAsState()
            val shown by viewShows.collectAsState()
            // The button is there in every field it can check, whether or not
            // "Check while typing" is on; that setting only decides whether
            // the check also runs by itself.
            val writing = WritingStripState(writingReport, writingChecking, writingAutoFix?.label)
                .takeIf { writingAvailable() }
            VocaPhoneKeyboard(
                dictationState = dictationState,
                editor = editorConfig,
                settings = settings,
                isPreferenceWritePending = isPreferenceWritePending,
                clipboard = clipboard,
                editorText = editorText,
                suggestions = dictionary,
                emojiCatalog = emojis,
                emojiTones = tones,
                onEmojiSkinTone = { tone -> scope.launch { container.settings.setEmojiSkinTone(tone) } },
                writing = writing,
                onCommand = ::handleCommand,
                onMicTap = ::toggleDictation,
                onMicLongPress = ::cancelDictationFromMic,
                onRetry = ::retryImeDictation,
                onInsertSaved = ::insertSavedTranscript,
                onOpenSettings = ::openCompanion,
                onLanguageSelected = ::setLanguage,
                onStyleSelected = ::setStyle,
                styleTarget = styleTarget,
                onAppStyleSelected = ::setAppStyle,
                onSuggestionPicked = ::commitSuggestion,
                onSaveToDictionary = ::addPersonalWord,
                onEmojiSuggestion = ::commitEmojiSuggestion,
                onPasteClipboard = { pasteClipboard(it) },
                onDismissClipboard = ::dismissClipboard,
                onRemoveClipboardHistory = ::removeClipboardHistory,
                onClearClipboardHistory = ::clearClipboardHistory,
                onPinClipboardHistory = ::pinClipboardHistory,
                onLayoutChanged = ::setActiveLayout,
                onOneHandedMode = { mode -> scope.launch { container.settings.setOneHandedMode(mode) } },
                onEmojiUsed = ::recordEmojiRecent,
                onSpaceLongPress = ::showKeyboardPicker,
                onWritingApply = ::applyWriting,
                onWritingDismiss = writingCheck::dismiss,
                onWritingAddWord = ::addWritingWord,
                onWritingAcceptAll = ::acceptAllWriting,
                onWritingRecheck = { writingCheck.checkNow(writingOptions()) },
                onWritingCheckNow = ::checkWritingNow,
                onWritingUndoAutoFix = ::undoAutoFix,
                onWritingOpenApp = ::openWritingEditor,
                typingMemory = memory,
                onLearnPick = ::learnTypingPick,
                onRejectFix = ::rejectTypingFix,
                onBlockSuggestion = ::blockSuggestion,
                onUnblockSuggestion = ::unblockSuggestion,
                onMicHoldStart = ::startPushToTalk,
                onMicHoldEnd = ::finishPushToTalk,
                readTextBeforeCursor = ::readTextBeforeCursorForSlide,
                inlineSuggestions = inline,
                replacesSelection = overSelection,
                viewShown = shown,
                onFavouriteLanguage = ::switchFavouriteLanguage,
            )
        }
    }

    override fun onStartInput(attribute: EditorInfo?, restarting: Boolean) {
        super.onStartInput(attribute, restarting)
        currentInputType = attribute?.inputType ?: 0
        updateStyleTarget(attribute?.packageName)
        applyVoiceShortcutSubtype(currentSubtype())
        val identity = EditorIdentity.of(attribute)
        val sameEditor = EditorRestart.keepsSession(editorIdentity, identity)
        editorIdentity = identity
        if (!sameEditor) {
            editorSession += 1
            clearInlineSuggestions()
        }
        lastCandidatesStart = -1
        lastCandidatesEnd = -1
        lastSelStart = attribute?.initialSelStart ?: -1
        lastSelEnd = attribute?.initialSelEnd ?: -1
        selectionForecast.reset(lastSelStart, lastSelEnd)
        composingRegionActive = false
        val autoCapitalize = visibleSettings.value.autoCapitalizeEnabled
        // Off, the answer is ignored, so skip the Binder call.
        val cursorCapsMode = if (voiceShortcutActive || !autoCapitalize) {
            0
        } else {
            runCatching {
                currentInputConnection?.getCursorCapsMode(currentInputType) ?: 0
            }.getOrDefault(0)
        }
        val started = KeyboardEditorConfig.from(attribute, editorSession, autoCapitalize).let { config ->
            if (config.initialLayer == KeyboardLayer.LETTERS) {
                config.copy(
                    initialShift = KeyboardEditorConfig.shiftFromCapsMode(cursorCapsMode, autoCapitalize),
                )
            } else {
                config
            }
        }
        editorConfig = if (sameEditor) {
            started.copy(
                // The keyboard is still the one the user left, so leave its
                // shift alone: a restart is not a reason to unlock caps.
                shiftSync = editorConfig.shiftSync,
                // The restart did drop the editor's composing region, so the
                // half-typed word the strip was building there has to go with
                // it, or the next letter commits the whole prefix again.
                cursorSync = editorConfig.cursorSync + 1,
            )
        } else {
            started
        }
        if (!voiceShortcutActive) {
            refreshEditorText()
        } else {
            // Picker activation can finish StartInput after the subtype flip.
            // Re-evaluate reject/handback against the editor we just learned.
            maybeHandBackVoiceShortcut()
        }
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        viewShows.value += 1
        applyVoiceShortcutSubtype(currentSubtype())
        if (!voiceShortcutActive) {
            pruneClipboardHistory()
            startClipboardWatch()
            refreshEditorText()
        }
        mainHandler.removeCallbacks(releaseTypedGrammar)
        // Loaded while the user types their first sentence, so the first
        // pause has a model to ask.
        if (writingModel() != null) container.grammar.warm()
        // Auto-start waits for VoiceShortcutListeningChrome's first frame.
        // A microphone FGS is not eligible on this handoff (targetSdk 36).
        maybeHandBackVoiceShortcut()
        // A permission granted while the keyboard was away clears its repair
        // here, rather than on a tap that would otherwise open the app.
        if (lastState.phase == DictationPhase.PERMISSION_REPAIR) {
            scope.launch { container.dictation.recheckRepair(DictationSource.IME) }
        }
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        if (VoiceShortcutIme.shouldKeepShortcutSession(
                voiceShortcutActive,
                voiceShortcutStartRequested,
                voiceShortcutLeftIdle,
            )
        ) {
            super.onFinishInputView(finishingInput)
            return
        }
        mainHandler.removeCallbacks(startVoiceShortcutDictation)
        mainHandler.removeCallbacks(delayedRejectedHandback)
        mainHandler.removeCallbacks(delayedFailedHandback)
        voiceShortcutWindowWaits = 0
        voiceShortcutRejectGuidance = false
        if (voiceShortcutActive) {
            releaseOwnedDictation("voice_shortcut_hidden")
            if (VoiceShortcutIme.shouldReturnWhenViewFinishes(
                    voiceShortcutActive,
                    voiceShortcutReturned,
                )
            ) {
                returnToPreviousIme()
            }
        }
        stopFollowingDictation()
        stopClipboardWatch()
        visibleClipboard.value = null
        writingCheck.reset()
        autoFixed.value = null
        mainHandler.removeCallbacks(releaseTypedGrammar)
        mainHandler.postDelayed(releaseTypedGrammar, TYPED_GRAMMAR_RELEASE_DELAY_MS)
        super.onFinishInputView(finishingInput)
    }

    override fun onCurrentInputMethodSubtypeChanged(newSubtype: InputMethodSubtype?) {
        super.onCurrentInputMethodSubtypeChanged(newSubtype)
        val wasActive = voiceShortcutActive
        applyVoiceShortcutSubtype(newSubtype)
        if (voiceShortcutActive && !wasActive) {
            maybeHandBackVoiceShortcut()
        }
    }

    override fun onUpdateSelection(
        oldSelStart: Int,
        oldSelEnd: Int,
        newSelStart: Int,
        newSelEnd: Int,
        candidatesStart: Int,
        candidatesEnd: Int,
    ) {
        super.onUpdateSelection(
            oldSelStart,
            oldSelEnd,
            newSelStart,
            newSelEnd,
            candidatesStart,
            candidatesEnd,
        )
        if (voiceShortcutActive) {
            lastCandidatesStart = candidatesStart
            lastCandidatesEnd = candidatesEnd
            lastSelStart = newSelStart
            lastSelEnd = newSelEnd
            selectionForecast.reset(newSelStart, newSelEnd, candidatesStart)
            return
        }
        // The echo of the keyboard's own commit is not a tap, whatever the
        // composing region did. Checked first and with no editor read.
        val forecast = selectionForecast.onUpdate(newSelStart, newSelEnd, candidatesStart)
        val userMove = !forecast && EditorCursorSync.isUserMove(
            oldSelStart,
            oldSelEnd,
            newSelStart,
            newSelEnd,
            lastCandidatesStart,
            lastCandidatesEnd,
            candidatesStart,
            candidatesEnd,
        )
        lastCandidatesStart = candidatesStart
        lastCandidatesEnd = candidatesEnd
        lastSelStart = newSelStart
        lastSelEnd = newSelEnd
        if (userMove) {
            editorConfig = editorConfig.copy(cursorSync = editorConfig.cursorSync + 1)
            // A tap somewhere else is a new sentence position, so the pending
            // shift has to be re-read there. Without this the ONCE armed at the
            // start of the field, or by the last ". ", follows the cursor into
            // the middle of an existing word and capitalizes inside it.
            //
            // Only for a plain cursor. Once there is a selection the shift key
            // cycles its case instead of arming a capital, and "in a word" has
            // no answer for a span that covers several.
            //
            // finishComposingText on a range selection is what made shift-to-
            // cycle miss: several editors collapse the highlight when composing
            // is finished, so getSelectedText came back empty.
            if (newSelStart == newSelEnd) {
                currentInputConnection?.finishComposingText()
                syncShiftFromCursor()
            }
        }
        // Selecting text is rare and the shift key changes meaning once there
        // is a selection, so that one reads straight away. Typing conflates.
        if (EditorSelectionSync.mustReadSelection(newSelStart, newSelEnd)) {
            refreshEditorText()
        } else {
            scheduleEditorTextRefresh()
        }
    }

    override fun onFinishInput() {
        mainHandler.removeCallbacks(startVoiceShortcutDictation)
        mainHandler.removeCallbacks(delayedRejectedHandback)
        mainHandler.removeCallbacks(delayedFailedHandback)
        voiceShortcutWindowWaits = 0
        voiceShortcutRejectGuidance = false
        releaseOwnedDictation("editor_finished")
        stopFollowingDictation()
        if (VoiceShortcutIme.shouldReturnWhenViewFinishes(
                voiceShortcutActive,
                voiceShortcutReturned,
            )
        ) {
            returnToPreviousIme()
        }
        voiceShortcutOwnedSession = false
        voiceShortcutStartRequested = false
        voiceShortcutLeftIdle = false
        currentInputType = 0
        editorIdentity = null
        editorSession += 1
        lastCandidatesStart = -1
        lastCandidatesEnd = -1
        lastSelStart = -1
        lastSelEnd = -1
        selectionForecast.reset(-1, -1)
        caseCycleOriginal = null
        caseCycleEmitted = null
        composingRegionActive = false
        mainHandler.removeCallbacks(editorTextRefresh)
        writingCheck.reset()
        autoFixed.value = null
        clearInlineSuggestions()
        dictationSelection = null
        replacesSelection.value = false
        pushToTalkFinishPending = false
        editorConfig = KeyboardEditorConfig.empty().copy(sessionId = editorSession)
        super.onFinishInput()
    }

    override fun onUnbindInput() {
        releaseOwnedDictation("input_unbound")
        super.onUnbindInput()
    }

    override fun onDestroy() {
        destroyed = true
        // Everything this service posts — the clipboard read, the coalesced
        // editor read, the voice shortcut runnables — reads the service or its
        // connection, and none of it means anything once it is gone.
        mainHandler.removeCallbacksAndMessages(null)
        voiceShortcutWindowWaits = 0
        voiceShortcutRejectGuidance = false
        stopClipboardWatch()
        releaseOwnedDictation("keyboard_destroyed")
        correctionObserver.close()
        // The delayed release was just removed with everything else posted.
        if (!lastState.phase.isBusy) container.grammar.release()
        if (container.dictation.imeInserter === this) {
            container.dictation.imeInserter = null
        }
        scope.cancel()
        super.onDestroy()
    }

    override suspend fun insert(transcript: String, fit: InsertionFit.Style?): InsertionReport =
        withContext(Dispatchers.Main.immediate) {
            if (!ImeInputPolicy.acceptsDictation(currentInputType)) {
                return@withContext InsertionReport(InsertionOutcome.NO_TARGET)
            }
            // The field this dictation was for has closed since it started.
            // Whatever has focus now is not where it was meant to go, so it
            // lands in History ("Saved to History") rather than here.
            if (dictationEditorSession != editorSession) {
                return@withContext InsertionReport(InsertionOutcome.NO_TARGET)
            }

            val reading = currentInputConnection
                ?: return@withContext InsertionReport(InsertionOutcome.NO_TARGET)
            // Line breaks a dictated "new line" put at either end stay.
            val keepsBreaks = visibleSettings.value.spokenPunctuation
            val cleaned = TranscriptSanitizer.clean(transcript).let {
                if (keepsBreaks) TextInsertion.withEdgeBreaks(transcript, it) else it
            }
            if (cleaned.isBlank() && !(keepsBreaks && '\n' in cleaned)) {
                return@withContext InsertionReport(InsertionOutcome.NO_TARGET)
            }
            // The keyboard suspends for this read, so the field may have moved
            // on meanwhile: everything below is decided again after it.
            val context = insertionContext(reading, fit)
            if (!ImeInputPolicy.acceptsDictation(currentInputType) || dictationEditorSession != editorSession) {
                return@withContext InsertionReport(InsertionOutcome.NO_TARGET)
            }
            val connection = currentInputConnection
                ?: return@withContext InsertionReport(InsertionOutcome.NO_TARGET)

            // Over a selection only if it is the one the dictation started
            // over; any other selection is left alone and the transcript goes
            // in at its end. One read, and only when there is a selection.
            val hasSelection = lastSelStart >= 0 && lastSelEnd >= 0 && lastSelStart != lastSelEnd
            val selectedText = if (hasSelection) {
                runCatching { connection.getSelectedText(0)?.toString() }.getOrNull()
            } else {
                null
            }
            val target = DictationSelection.target(dictationSelection, lastSelStart, lastSelEnd, selectedText)
            // The commit moves the selection; Undo needs the size it had.
            val lastSelStartBefore = lastSelStart
            val lastSelEndBefore = lastSelEnd
            dictationSelection = null
            selectionForecast.forget()
            replacesSelection.value = false
            val committedText = commitDictationText(
                connection,
                cleaned,
                composingRegionActive,
                selectionStart = if (target == DictationSelection.Target.AsIs) lastSelStart else -1,
                selectionEnd = if (target == DictationSelection.Target.AsIs) lastSelEnd else -1,
                collapseTo = (target as? DictationSelection.Target.CollapseTo)?.position ?: -1,
                fit = fit,
                field = InsertionFit.Field.of(currentInputType),
                context = context?.let {
                    InsertionContextRead.landing(
                        it,
                        collapses = target is DictationSelection.Target.CollapseTo,
                        selectedText = selectedText,
                    )
                },
                keepsEdgeBreaks = keepsBreaks,
            )
            val committed = committedText != null
            val insertionStart = when (target) {
                DictationSelection.Target.AsIs ->
                    if (lastSelStart >= 0 && lastSelEnd >= 0) minOf(lastSelStart, lastSelEnd) else -1
                is DictationSelection.Target.CollapseTo -> target.position
            }
            // The composing region was finished before the commit, so the
            // half-typed word stays in the field and the keyboard has to drop
            // it. Cleared here rather than left to onUpdateSelection, whose
            // EditorCursorSync takes a cursor landing at or one past the old
            // composing end for the keyboard's own update; the next letter
            // would then recompose the stale prefix after the transcript.
            composingRegionActive = false
            editorConfig = editorConfig.copy(cursorSync = editorConfig.cursorSync + 1)
            if (committedText != null) {
                followDictationForCorrections(committedText)
                syncShiftFromCursor()
                refreshEditorText()
                insertionSession = editorSession
                InsertionReport(
                    InsertionOutcome.INSERTED,
                    applied = AppliedInsertion(
                        currentInputEditorInfo?.packageName,
                        insertionStart,
                        committedText,
                        replaced = DictationUndo.replacedSelection(
                            replacesSelection = target == DictationSelection.Target.AsIs && hasSelection,
                            selectedText = selectedText,
                            selectionLength = kotlin.math.abs(lastSelEndBefore - lastSelStartBefore),
                        ),
                    ),
                )
            } else {
                InsertionReport(InsertionOutcome.UNSUPPORTED_EDITOR)
            }
        }

    /**
     * Removes the last dictation this keyboard typed, if it is still exactly
     * where it was put: same field, cursor right after it, nothing selected.
     * One bounded read, only when asked.
     */
    override suspend fun undo(insertion: AppliedInsertion): Boolean =
        withContext(Dispatchers.Main.immediate) {
            if (insertionSession != editorSession) return@withContext false
            if (insertion.packageName != currentInputEditorInfo?.packageName) return@withContext false
            if (lastSelStart != lastSelEnd) return@withContext false
            // A selection was replaced but could not be read whole: taking the
            // transcript out would lose it, so Undo is not offered.
            val replaced = insertion.replaced ?: return@withContext false
            val connection = currentInputConnection ?: return@withContext false
            val before = runCatching {
                connection.getTextBeforeCursor(insertion.inserted.length, 0)?.toString()
            }.getOrNull()
            if (!DictationUndo.matches(insertion.inserted, insertion.insertionStart, before, lastSelStart)) {
                return@withContext false
            }
            selectionForecast.forget()
            connection.beginBatchEdit()
            if (composingRegionActive) connection.finishComposingText()
            val deleted = connection.deleteSurroundingText(insertion.inserted.length, 0)
            if (deleted && replaced.isNotEmpty()) {
                // Put the selection back, selected, as the editor's own Undo would.
                connection.commitText(replaced, 1)
                val start = insertion.insertionStart
                if (start >= 0) connection.setSelection(start, start + replaced.length)
            }
            connection.endBatchEdit()
            composingRegionActive = false
            insertionSession = -1
            editorConfig = editorConfig.copy(cursorSync = editorConfig.cursorSync + 1)
            syncShiftFromCursor()
            scheduleEditorTextRefresh()
            deleted
        }

    override fun currentTargetPackage(): String? = currentInputEditorInfo?.packageName

    private fun handleCommand(command: KeyboardCommand) {
        val connection = currentInputConnection
        when (command) {
            is KeyboardCommand.CommitText -> {
                if (connection == null) return
                selectionForecast.commit(command.text.length)
                if (composingRegionActive) {
                    connection.beginBatchEdit()
                    connection.finishComposingText()
                    connection.commitText(command.text, 1)
                    connection.endBatchEdit()
                } else {
                    connection.commitText(command.text, 1)
                }
                composingRegionActive = false
            }
            is KeyboardCommand.SetComposingText -> {
                if (connection != null && (composingRegionActive || command.text.isNotEmpty())) {
                    selectionForecast.compose(command.text.length)
                }
                connection?.setComposingText(command.text, 1)
                composingRegionActive = command.text.isNotEmpty()
            }
            is KeyboardCommand.ReplaceBeforeCursor -> {
                if (connection == null) return
                selectionForecast.commit(command.text.length, deleteBefore = command.length.coerceAtLeast(0))
                connection.beginBatchEdit()
                if (composingRegionActive) connection.finishComposingText()
                if (command.length > 0) connection.deleteSurroundingText(command.length, 0)
                connection.commitText(command.text, 1)
                connection.endBatchEdit()
                composingRegionActive = false
            }
            KeyboardCommand.FinishComposing -> {
                if (composingRegionActive && connection != null) selectionForecast.finishComposing()
                if (composingRegionActive) connection?.finishComposingText()
                composingRegionActive = false
            }
            KeyboardCommand.DeleteBackward -> {
                // One key event, but how many characters it takes (a surrogate
                // pair, a whole emoji sequence) is the editor's call.
                selectionForecast.forget()
                sendKey(KeyEvent.KEYCODE_DEL)
                composingRegionActive = false
            }
            is KeyboardCommand.DeleteSurrounding -> {
                if (connection == null) return
                // Left to the editor on purpose: a delete that reaches the
                // start of a sentence should re-read the caps mode there.
                selectionForecast.forget()
                connection.beginBatchEdit()
                if (composingRegionActive) connection.finishComposingText()
                if (command.before > 0 || command.after > 0) {
                    connection.deleteSurroundingText(command.before, command.after)
                }
                connection.endBatchEdit()
                composingRegionActive = false
            }
            KeyboardCommand.PerformEditorAction -> {
                selectionForecast.forget()
                if (composingRegionActive) connection?.finishComposingText()
                composingRegionActive = false
                performEditorAction()
            }
            is KeyboardCommand.MoveCursor -> {
                selectionForecast.forget()
                if (composingRegionActive) connection?.finishComposingText()
                composingRegionActive = false
                moveCursor(command.positions)
                moveLines(command.lines)
            }
            is KeyboardCommand.ReplaceLastCommitted -> {
                if (connection == null) return
                selectionForecast.commit(command.text.length, deleteBefore = 1)
                connection.beginBatchEdit()
                if (composingRegionActive) connection.finishComposingText()
                connection.deleteSurroundingText(1, 0)
                connection.commitText(command.text, 1)
                connection.endBatchEdit()
                composingRegionActive = false
            }
            KeyboardCommand.DoubleSpacePeriod -> {
                if (connection == null) return
                selectionForecast.commit(2, deleteBefore = 1)
                connection.beginBatchEdit()
                if (composingRegionActive) connection.finishComposingText()
                connection.deleteSurroundingText(1, 0)
                connection.commitText(". ", 1)
                connection.endBatchEdit()
                composingRegionActive = false
            }
            is KeyboardCommand.EditText -> {
                selectionForecast.forget()
                if (composingRegionActive) connection?.finishComposingText()
                composingRegionActive = false
                editText(command.action, command.selecting)
            }
            KeyboardCommand.CycleSelectionCase -> cycleSelectionCase()
            KeyboardCommand.ShiftTap -> {
                if (cycleSelectionCase()) {
                    // Compose already armed a capital from a stale snapshot.
                    editorConfig = editorConfig.copy(
                        initialShift = ShiftState.OFF,
                        shiftSync = editorConfig.shiftSync + 1,
                    )
                }
            }
        }
        // Typing has started: autofill's chips have had their moment.
        if (command is KeyboardCommand.SetComposingText || command is KeyboardCommand.CommitText) {
            if (inlineViews.value.isNotEmpty()) clearInlineSuggestions()
        }
        // Composing lives in keyboard state; the strip does not need a
        // round-trip into the editor until a word is committed or the cursor
        // moves.
        if (command !is KeyboardCommand.SetComposingText) {
            scheduleEditorTextRefresh()
        }
    }

    private fun commitSuggestion(word: String, replaceWord: Boolean) {
        val connection = currentInputConnection ?: return
        selectionForecast.forget()
        var after = runCatching {
            connection.getTextAfterCursor(32, 0)?.toString().orEmpty()
        }.getOrDefault("")
        if (replaceWord) {
            connection.finishComposingText()
            val before = runCatching {
                connection.getTextBeforeCursor(32, 0)?.toString().orEmpty()
            }.getOrDefault("")
            val span = SuggestionEngine.replaceableWord(before, after)
            if (span != null) {
                connection.deleteSurroundingText(span.beforeLength, span.afterLength)
                // What the commit lands in front of is what survives the
                // delete, not what was there when the suggestion was picked.
                after = after.substring(span.afterLength)
            }
        }
        // Leave composing alone so commitText replaces "hel" with "hello ".
        // Finishing first commits the stub, then this would insert in front of it.
        connection.commitText(SuggestionEngine.suggestionCommit(word, after), 1)
        // `commitText` ends the composing region whether or not it replaced one.
        composingRegionActive = false
        syncShiftFromCursor()
        scheduleEditorTextRefresh()
    }

    private fun commitEmojiSuggestion(emoji: String) {
        val connection = currentInputConnection ?: return
        selectionForecast.forget()
        connection.finishComposingText()
        val before = runCatching {
            connection.getTextBeforeCursor(32, 0)?.toString().orEmpty()
        }.getOrDefault("")
        val after = runCatching {
            connection.getTextAfterCursor(32, 0)?.toString().orEmpty()
        }.getOrDefault("")
        if (EmojiCommit.shouldReplaceTrigger("", before)) {
            val span = SuggestionEngine.replaceableWord(before, after)
            if (span != null) {
                connection.deleteSurroundingText(span.beforeLength, span.afterLength)
            }
            connection.commitText(emoji, 1)
        } else {
            connection.commitText(EmojiCommit.insertText(before, emoji), 1)
        }
        composingRegionActive = false
        recordEmojiRecent(emoji)
        syncShiftFromCursor()
        scheduleEditorTextRefresh()
    }

    private fun pasteClipboard(text: String = visibleClipboard.value?.fullText.orEmpty()) {
        if (text.isEmpty()) return
        selectionForecast.forget()
        currentInputConnection?.finishComposingText()
        val image = ClipboardHistory.parseImage(text)
        val pasted = if (image != null) {
            pasteClipboardImage(image.first, image.second)
        } else {
            currentInputConnection?.commitText(text, 1) == true
        }
        if (!pasted) return
        rememberDismissedClip(text)
        if (visibleClipboard.value?.fullText == text) visibleClipboard.value = null
        syncShiftFromCursor()
        scheduleEditorTextRefresh()
    }

    private fun pasteClipboardImage(mime: String, relativePath: String): Boolean {
        val file = ClipboardImages.file(this, relativePath)
        if (!file.exists()) return false
        val uri = ClipboardImages.contentUri(this, relativePath)
        currentInputEditorInfo?.packageName?.let { target ->
            grantUriPermission(target, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val info = InputContentInfo(uri, ClipDescription("image", arrayOf(mime)))
        return currentInputConnection?.commitContent(
            info,
            InputConnection.INPUT_CONTENT_GRANT_READ_URI_PERMISSION,
            null,
        ) == true
    }

    private fun dismissClipboard() {
        val text = visibleClipboard.value?.fullText ?: return
        rememberDismissedClip(text)
        visibleClipboard.value = null
    }

    private fun rememberDismissedClip(text: String) {
        ignoredClipboardText = text
        persistPreference { container.settings.setDismissedClipboardText(text) }
    }

    private fun dismissedClip(settings: VocaPhoneSettings): String? =
        ignoredClipboardText ?: settings.dismissedClipboardText.takeIf { it.isNotEmpty() }

    private fun removeClipboardHistory(text: String) {
        persistPreference { container.settings.removeClipboardHistory(text) }
    }

    private fun clearClipboardHistory() {
        persistPreference { container.settings.clearClipboardHistory() }
    }

    /** Not [persistPreference]: two layout swipes in a row must both land. */
    private fun setActiveLayout(id: String) {
        scope.launch { container.settings.setActiveKeyboardLayout(id) }
    }

    private fun pinClipboardHistory(text: String, pinned: Boolean) {
        persistPreference { container.settings.setClipboardPinned(text, pinned) }
    }

    /**
     * Deletes clips past the retention limit, and their cached images, at
     * most once a minute as the keyboard comes up. Reading already hides
     * them; this is what removes them from the phone.
     */
    private fun pruneClipboardHistory() {
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastClipboardPrune < CLIPBOARD_PRUNE_INTERVAL_MS) return
        lastClipboardPrune = now
        scope.launch { runCatching { container.settings.pruneClipboardHistory() } }
    }

    private fun recordEmojiRecent(emoji: String) {
        persistPreference { container.settings.recordEmojiRecent(emoji) }
    }

    private fun addPersonalWord(word: String) {
        // Not persistPreference: that gate drops a write while another is in
        // flight, and two + chips in a row would lose the first word.
        scope.launch {
            container.settings.addPersonalWord(word)
        }
    }

    private fun cycleSelectionCase(): Boolean {
        val connection = currentInputConnection ?: return false
        val selected = selectedText(connection)
        val start = selectionStart(connection) ?: return false
        if (selected != caseCycleEmitted) {
            caseCycleOriginal = selected
        }
        val plan = planCaseCycle(
            selected = selected,
            original = caseCycleOriginal,
            start = start,
            composingActive = composingRegionActive,
        ) ?: return false
        selectionForecast.forget()
        connection.beginBatchEdit()
        if (plan.restoreSelectionAfterFinish) {
            connection.finishComposingText()
            connection.setSelection(start, start + selected.length)
        }
        connection.commitText(plan.next, 1)
        connection.setSelection(plan.start, plan.end)
        connection.endBatchEdit()
        composingRegionActive = false
        lastSelStart = plan.start
        lastSelEnd = plan.end
        caseCycleEmitted = plan.next
        visibleEditorText.value = visibleEditorText.value.copy(
            selected = plan.next,
            hasSelection = true,
        )
        return true
    }

    private fun selectedText(connection: InputConnection): String {
        val surrounding = runCatching {
            connection.getSurroundingText(1024, 1024, 0)
        }.getOrNull()
        if (surrounding != null) {
            val text = surrounding.text.toString()
            val start = minOf(surrounding.selectionStart, surrounding.selectionEnd).coerceAtLeast(0)
            val end = maxOf(surrounding.selectionStart, surrounding.selectionEnd).coerceAtMost(text.length)
            if (start < end) return text.substring(start, end)
        }
        val live = runCatching {
            connection.getSelectedText(0)?.toString()
        }.getOrNull()
        if (!live.isNullOrEmpty()) return live
        val extracted = runCatching {
            connection.getExtractedText(ExtractedTextRequest(), 0)
        }.getOrNull() ?: return ""
        val start = minOf(extracted.selectionStart, extracted.selectionEnd)
        val end = maxOf(extracted.selectionStart, extracted.selectionEnd)
        val text = extracted.text?.toString().orEmpty()
        if (start < 0 || end > text.length || start >= end) return ""
        return text.substring(start, end)
    }

    private fun selectionStart(connection: InputConnection): Int? {
        val surrounding = runCatching {
            connection.getSurroundingText(1024, 1024, 0)
        }.getOrNull()
        if (surrounding != null) {
            val start = minOf(surrounding.selectionStart, surrounding.selectionEnd)
            if (start >= 0) return start
        }
        val extracted = runCatching {
            connection.getExtractedText(ExtractedTextRequest(), 0)
        }.getOrNull()
        if (extracted != null) {
            val start = minOf(extracted.selectionStart, extracted.selectionEnd)
            if (start >= 0) return start
        }
        if (lastSelStart >= 0 && lastSelEnd >= 0 && lastSelStart != lastSelEnd) {
            return minOf(lastSelStart, lastSelEnd)
        }
        return null
    }

    /**
     * Asks for the text around the cursor once typing settles, rather than on
     * the frame that has a key to draw.
     *
     * [InputConnection.getTextBeforeCursor] and its neighbours are blocking
     * round trips into the app being typed into, and the moment just after
     * pushing an edit is the worst one to make them: that app's main thread is
     * busy applying the edit, so the read queues behind it. Measured on a POCO
     * F1 typing into Messages, that was 7 to 16 ms per keystroke against a
     * 16.7 ms frame — the whole budget, spent unevenly depending on how busy
     * the other app happened to be, which is what made it read as a stutter
     * rather than as lag.
     *
     * Deferring alone is not enough, because the read is just as slow wherever
     * it lands; it only stops being slow *here*. So this also conflates: each
     * keystroke cancels the pending read and posts another, and a run of them
     * costs one read after the last, not one per letter. Nothing on the other
     * side needs to be fresher than that — the composing prefix the strip is
     * built from lives in the keyboard's own state, and what this supplies is
     * the surrounding context, which changes a word at a time.
     */
    private fun scheduleEditorTextRefresh() {
        mainHandler.removeCallbacks(editorTextRefresh)
        mainHandler.postDelayed(editorTextRefresh, EDITOR_TEXT_REFRESH_DELAY_MS)
    }

    private fun refreshEditorText() {
        mainHandler.removeCallbacks(editorTextRefresh)
        val hasSelection = lastSelStart >= 0 && lastSelEnd >= 0 && lastSelStart != lastSelEnd
        val selected = if (EditorSelectionSync.mustReadSelection(lastSelStart, lastSelEnd)) {
            runCatching {
                currentInputConnection?.getSelectedText(0)?.toString().orEmpty()
            }.getOrDefault("")
        } else {
            ""
        }
        // Wider while a dictation is followed for corrections, in the same
        // two reads; the strip still sees its 32 characters.
        val limit = maxOf(EDITOR_WINDOW_CHARS, correctionObserver.readLimit)
        if (!visibleSettings.value.suggestionsEnabled || editorConfig.sensitive) {
            visibleEditorText.value = EditorTextWindow(
                selected = selected,
                hasSelection = hasSelection,
            )
            writingCheck.textChanged("", enabled = false, options = ::writingOptions)
            if (correctionObserver.isActive && !editorConfig.sensitive) readForCorrections(limit)
            return
        }
        val beforeRead = runCatching {
            currentInputConnection?.getTextBeforeCursor(limit, 0)?.toString().orEmpty()
        }.getOrDefault("")
        val afterRead = runCatching {
            currentInputConnection?.getTextAfterCursor(limit, 0)?.toString().orEmpty()
        }.getOrDefault("")
        correctionObserver.fieldRead(beforeRead, afterRead, limit)
        val before = beforeRead.takeLast(EDITOR_WINDOW_CHARS)
        val after = afterRead.take(EDITOR_WINDOW_CHARS)
        visibleEditorText.value = EditorTextWindow(before, after, selected, hasSelection)
        // An edit or a cursor move after an automatic fix ends its Undo: the
        // text before the cursor must still end with what the fix left.
        autoFixed.value?.let { fix ->
            if (!fix.stillOffered(before, hasSelection)) autoFixed.value = null
        }
        // Restarts the pause timer only. The read the check needs, and the
        // model, wait until the typing stops.
        writingCheck.textChanged(
            before,
            enabled = writingAvailable() && !hasSelection,
            auto = visibleSettings.value.typingGrammar,
            options = ::writingOptions,
        )
    }

    /**
     * Starts following a dictation just typed into this field, to learn the
     * spellings the user fixes in it ([DictationCorrectionObserver]). Only
     * with "Learn from my corrections" on, never for the voice shortcut —
     * the user goes back to their own keyboard to edit — and never in a
     * field [CorrectionLearningPolicy] rules out. Waits for the word list,
     * which tells a respelled name from a reworded sentence.
     */
    private fun followDictationForCorrections(inserted: String) {
        stopFollowingDictation()
        if (!learnsFromCorrections || voiceShortcutActive) return
        val info = currentInputEditorInfo ?: return
        if (!CorrectionLearningPolicy.allowsLearning(info.inputType, info.imeOptions, info.hintText, info.fieldName)) {
            return
        }
        val dictionary = suggestionDictionary.value ?: return
        correctionObserver.dictationInserted(inserted, dictionary::isKnown)
        mainHandler.postDelayed(finishCorrections, DictationCorrectionObserver.WATCH_MILLIS)
    }

    private fun stopFollowingDictation() {
        mainHandler.removeCallbacks(finishCorrections)
        correctionObserver.finish()
    }

    /** The read [refreshEditorText] makes for a followed dictation where the strip reads nothing. */
    private fun readForCorrections(limit: Int) {
        val connection = currentInputConnection ?: return
        val before = runCatching { connection.getTextBeforeCursor(limit, 0)?.toString() }.getOrNull() ?: return
        val after = runCatching { connection.getTextAfterCursor(limit, 0)?.toString() }.getOrNull() ?: return
        correctionObserver.fieldRead(before, after, limit)
    }

    /**
     * A field worth checking: prose, not a password or an address, in a field
     * that has not asked for no suggestions. The button shows here.
     */
    private fun writingAvailable(): Boolean {
        val settings = visibleSettings.value
        return settings.suggestionsEnabled && !voiceShortcutActive &&
            !editorConfig.sensitive && ImeInputPolicy.acceptsGrammarCheck(currentInputType)
    }

    /** "Check while typing" is on, and this is a field worth checking. */
    private fun writingEnabled(): Boolean = visibleSettings.value.typingGrammar && writingAvailable()

    /** The Writing check button: check the field now, setting or no setting. */
    private fun checkWritingNow() {
        if (!writingAvailable() || lastSelStart != lastSelEnd) return
        writingCheck.checkNow(writingOptions())
    }

    /** The grammar model, when it is downloaded; the rules work without it. */
    private fun writingModel(): ((String, Set<String>, Boolean) -> WritingCheckSession.Answer?)? {
        if (!GrammarModelCatalog.available || !container.grammarModel.state.value.ready) return null
        return { text, keep, thorough ->
            container.grammar.correctTypedAnswer(text, keep, thorough)?.let { WritingCheckSession.Answer(it.text, it.complete) }
        }
    }

    private fun writingOptions(): WritingCheckSession.Options {
        val settings = visibleSettings.value
        return WritingCheckSession.Options(
            categories = settings.writingCategories(),
            keep = typedGrammarKeeps(),
            tone = settings.writingTone,
            optIn = settings.writingOptIn(),
            sureOnly = settings.grammarSureOnly,
        )
    }

    /**
     * The field around the cursor in one Binder call, with where it starts in
     * the editor, so a suggestion anywhere in it can be applied in place.
     */
    private fun readWritingField(): WritingCheckSession.Field? {
        val connection = currentInputConnection ?: return null
        val surrounding = runCatching {
            connection.getSurroundingText(WritingCheckSession.READ_EACH_SIDE, WritingCheckSession.READ_EACH_SIDE, 0)
        }.getOrNull() ?: return null
        if (surrounding.selectionStart != surrounding.selectionEnd) return null
        val text = surrounding.text.toString()
        // Some editors do not say where the text starts; the cursor's own
        // position, from onUpdateSelection, gives it back.
        val offset = surrounding.offset.takeIf { it >= 0 }
            ?: (lastSelStart - surrounding.selectionStart).takeIf { lastSelStart >= 0 && it >= 0 }
            ?: return null
        return WritingCheckSession.Field(text, offset, surrounding.selectionStart).withoutCutSentence()
    }

    /** Words the grammar model may not change: the user's own, as for dictation. */
    private fun typedGrammarKeeps(): Set<String> {
        val settings = visibleSettings.value
        return DictatedTranscript.grammarKeeps(
            PersonalDictionary.terms(settings.personalDictionary) + CustomVocabulary.terms(settings.customVocabulary),
            settings.snippets,
        )
    }

    /**
     * A suggestion, accepted from a chip or a card. The field is read again
     * first and the suggestion moved to where its words now are; it is
     * applied only if they still say what was checked, as one batch edit
     * that puts the cursor back where the user left it.
     */
    private fun applyWriting(suggestion: WritingSuggestion) {
        applyWritingAll(listOf(suggestion))
    }

    /** "Accept all": every mechanical fix (spelling, punctuation, capitals) in one edit. */
    private fun acceptAllWriting() {
        val report = writingCheck.report.value ?: return
        applyWritingAll(report.suggestions.filter { it.isActionable && it.mechanical })
    }

    /**
     * Applies [suggestions] from the current report to the field, each moved
     * to where its words now are and kept only if they still say what was
     * checked. When none still does, the field is checked again.
     */
    private fun applyWritingAll(suggestions: List<WritingSuggestion>) {
        // commitText replaces a selection, so a fix applied over one would
        // delete it. Checks stop while there is a selection; this is the
        // backstop for a tap that lands as one is made.
        if (lastSelStart != lastSelEnd || suggestions.isEmpty()) return
        val report = writingCheck.report.value ?: return
        val connection = currentInputConnection ?: return
        val fresh = readWritingField() ?: return
        val fixes = writingFixesFor(suggestions, report.field.text, fresh)
        if (fixes.isEmpty()) {
            writingCheck.checkNow(writingOptions())
            return
        }
        commitWriting(connection, fresh, fixes)
    }

    /**
     * Commits [fixes] to [fresh], the field as just read, and takes off the
     * report only the ones the editor accepted.
     */
    private fun commitWriting(
        connection: InputConnection,
        fresh: WritingCheckSession.Field,
        fixes: List<WritingFix>,
    ): WritingCommit {
        selectionForecast.forget()
        val commit = commitWritingFixes(connection, fixes, fresh.offset + fresh.cursor, composingRegionActive)
        composingRegionActive = false
        writingCheck.applied(commit.applied.mapNotNull { it.suggestion })
        editorConfig = editorConfig.copy(cursorSync = editorConfig.cursorSync + 1)
        syncShiftFromCursor()
        scheduleEditorTextRefresh()
        return commit
    }

    /** "Add to dictionary": the word is the user's from now on, here and in dictation. */
    private fun addWritingWord(suggestion: WritingSuggestion) {
        addPersonalWord(suggestion.shownOriginal)
        writingCheck.dismiss(suggestion)
    }

    /**
     * "Fix obvious typos as I type": a known misspelling or a missing
     * apostrophe the user has finished typing is corrected without a tap, and
     * the strip offers Undo until the next edit. Nothing else is ever applied
     * on its own.
     */
    private fun maybeAutoFix(report: WritingCheckSession.Report) {
        if (!visibleSettings.value.typoAutoFix || !writingEnabled() || lastSelStart != lastSelEnd) return
        // One fix per Undo. The fix's edit republishes the report, still
        // holding any other typos; it is collected once this call has
        // recorded the Undo, and waits until that offer ends.
        val candidate = autoFixCandidate(report, undoPending = autoFixed.value != null, allowed = autoFixAllowed()) ?: return
        val connection = currentInputConnection ?: return
        val fresh = readWritingField() ?: return
        // Checked against where the cursor is now, before anything is edited.
        val fix = autoFixFor(report, candidate, fresh) ?: return
        val commit = commitWriting(connection, fresh, listOf(fix))
        autoFixed.value = commit.applied.singleOrNull()?.let { AutoFix.of(it, fresh) }
    }

    private fun undoAutoFix() {
        val fix = autoFixed.value ?: return
        autoFixed.value = null
        val connection = currentInputConnection ?: return
        val field = readWritingField() ?: return
        // The occurrence that was fixed, still as the fix left it, with the
        // cursor still where the fix put it; anything else is left alone.
        val undo = fix.undoIn(field) ?: return
        selectionForecast.forget()
        val commit = commitWritingFixes(connection, listOf(undo), field.offset + field.cursor, composingRegionActive)
        composingRegionActive = false
        // Undone means "I meant that": the same fix is not made again here,
        // and undone twice it is not made again anywhere.
        if (commit.applied.isNotEmpty()) {
            writingCheck.dismissKey(fix.key)
            rejectTypingFix(fix.typed, fix.wrote)
        }
        scheduleEditorTextRefresh()
    }

    /**
     * Which typo fixes may be made without a tap: not one the user undid
     * twice, not to a word the keyboard never offers, and not of one typed
     * in full that it never corrects away.
     */
    private fun autoFixAllowed(): (String, String) -> Boolean {
        val memory = typingMemory.value
        val dictionary = suggestionDictionary.value
        val settings = visibleSettings.value
        val personal = SuggestionDictionary.personalSet(settings.personalDictionary)
        return { typed, fix ->
            !memory.isRejected(typed, fix) && (
                dictionary == null || (
                    !dictionary.isHeldBack(typed.trim(), settings.suggestSwearWords, personal) &&
                        fix.split(' ').none { dictionary.isHeldBack(it, settings.suggestSwearWords, personal) }
                    )
                )
        }
    }

    /** A correction picked from the strip for a typed word: counted toward a learned fix. */
    private fun learnTypingPick(typed: String, picked: String) {
        if (!visibleSettings.value.learnTypingFixes || !editorConfig.learningAllowed || editorConfig.sensitive) return
        scope.launch { container.typingFixes.recordPick(typed, picked) }
    }

    /** A word long-pressed off the strip: never suggested or corrected to again. */
    private fun blockSuggestion(word: String) {
        // Not persistPreference, for the same reason as addPersonalWord.
        scope.launch { container.settings.addBlockedSuggestion(word) }
    }

    /** Undo on the notice a long press leaves: the word is suggested again. */
    private fun unblockSuggestion(word: String) {
        scope.launch { container.settings.removeBlockedSuggestion(word) }
    }

    /** An automatic fix taken back: undone twice, it is not made again. */
    private fun rejectTypingFix(typed: String, fix: String) {
        if (!editorConfig.learningAllowed || editorConfig.sensitive) return
        scope.launch { container.typingFixes.recordRejection(typed, fix) }
    }

    /** "Open in app": the field's text in VocaPhone's Writing check screen. */
    private fun openWritingEditor() {
        val text = writingCheck.report.value?.field?.text ?: readWritingField()?.text ?: return
        startActivity(
            Intent(this, com.vocahq.vocaphone.ui.WritingCheckActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(com.vocahq.vocaphone.ui.WritingCheckActivity.EXTRA_TEXT, text),
        )
    }

    /**
     * Re-reads the platform's caps mode for wherever the cursor is now.
     *
     * `getCursorCapsMode` is position-aware: mid-word it answers 0 even when
     * the field asks for sentence capitalization, which is exactly the check
     * the keyboard's own shift state cannot make for itself.
     */
    private fun syncShiftFromCursor() {
        if (editorConfig.initialLayer != KeyboardLayer.LETTERS) return
        // With "Capitalize sentences" off nothing here may arm shift, and
        // leaving the user's own shift alone needs no editor read at all.
        if (!visibleSettings.value.autoCapitalizeEnabled) return
        val capsMode = runCatching {
            currentInputConnection?.getCursorCapsMode(currentInputType) ?: 0
        }.getOrDefault(0)
        editorConfig = editorConfig.copy(
            initialShift = KeyboardEditorConfig.shiftFromCapsMode(capsMode),
            shiftSync = editorConfig.shiftSync + 1,
        )
    }

    private fun startClipboardWatch() {
        val manager = getSystemService(ClipboardManager::class.java) ?: return
        manager.removePrimaryClipChangedListener(clipboardListener)
        manager.addPrimaryClipChangedListener(clipboardListener)
        refreshClipboard()
    }

    private fun stopClipboardWatch() {
        getSystemService(ClipboardManager::class.java)
            ?.removePrimaryClipChangedListener(clipboardListener)
    }

    /**
     * [changed] is true when the system just told us the primary clip changed,
     * as opposed to the keyboard re-reading it on show or on a settings update.
     */
    private fun refreshClipboard(changed: Boolean = false) {
        if (destroyed) return
        mainHandler.post {
            // The settings collector and the clipboard listener can both get
            // here in the frame onDestroy runs; the post then lands after it.
            if (destroyed) return@post
            val settings = visibleSettings.value
            val manager = getSystemService(ClipboardManager::class.java)
            val description = manager?.primaryClipDescription
            if (editorConfig.sensitive) {
                // A copy made while a password field has the keyboard came
                // from the secret: remember that, so moving to a normal field
                // does not record it. Only on a change, so merely tapping
                // into a password field does not taint an older clip.
                if (changed && description != null) {
                    val text = runCatching {
                        manager?.primaryClip?.getItemAt(0)?.let { it.text?.toString() ?: it.uri?.toString() }
                    }.getOrNull()
                    sensitiveClips.mark(SensitiveClips.of(description.timestamp, text))
                }
                visibleClipboard.value = null
                return@post
            }
            if (ClipboardPrivacy.markedSensitive(clipSensitiveExtra(description))) {
                visibleClipboard.value = null
                return@post
            }
            val clip = manager?.primaryClip
            val firstItem = runCatching { clip?.getItemAt(0) }.getOrNull()
            if (
                description != null &&
                sensitiveClips.contains(
                    SensitiveClips.of(description.timestamp, firstItem?.let { it.text?.toString() ?: it.uri?.toString() }),
                )
            ) {
                visibleClipboard.value = null
                return@post
            }
            val imageMime = clipImageMime(description)
            val rawText = runCatching {
                firstItem?.coerceToText(this)?.toString()
            }.getOrNull()?.trim().orEmpty()
            val text = rawText.takeIf { it.isNotEmpty() && !isImageUriText(it, imageMime != null) }
            when {
                !text.isNullOrEmpty() -> showClipboardText(text, settings)
                imageMime != null -> {
                    val uri = firstItem?.uri
                    if (uri != null) showClipboardImage(uri, imageMime, settings)
                    else visibleClipboard.value = null
                }
                else -> visibleClipboard.value = null
            }
        }
    }

    private fun showClipboardText(text: String, settings: VocaPhoneSettings) {
        if (settings.clipboardHistoryEnabled && text != lastRecordedClip) {
            lastRecordedClip = text
            persistPreference { container.settings.recordClipboardHistory(text) }
        }
        visibleClipboard.value = text.takeIf {
            KeyboardChrome.offersClipboardChip(it, dismissedClip(settings), settings.clipboardChipEnabled)
        }?.let { value ->
            ClipboardChip(
                preview = KeyboardChrome.clipboardPreview(value),
                fullText = value,
            )
        }
    }

    private fun showClipboardImage(uri: Uri, mime: String, settings: VocaPhoneSettings) {
        val source = uri.toString()
        val reused = lastRecordedClip
        // The cached copy can be gone: history pruning deletes images it no
        // longer lists, and with history off it lists none. Reuse only a
        // copy that is still on disk, or the chip would offer a paste that
        // cannot happen; otherwise cache the clip again below.
        val reusable = reused?.takeIf { ClipboardHistory.isImage(it) }?.let { clip ->
            ClipboardHistory.parseImage(clip)?.second?.takeIf { ClipboardImages.file(this, it).exists() }
        }
        if (source == lastImageSource && reused != null && reusable != null) {
            visibleClipboard.value = reused.takeIf {
                KeyboardChrome.offersClipboardChip(it, dismissedClip(settings), settings.clipboardChipEnabled)
            }?.let {
                ClipboardChip(
                    preview = "Image",
                    fullText = it,
                    imagePath = ClipboardHistory.parseImage(it)?.second,
                )
            }
            return
        }
        scope.launch {
            val relative = withContext(Dispatchers.IO) {
                ClipboardImages.cache(this@VocaPhoneInputMethodService, uri, mime)
            } ?: run {
                visibleClipboard.value = null
                return@launch
            }
            val encoded = ClipboardHistory.encodeImage(mime, relative)
            lastImageSource = source
            if (settings.clipboardHistoryEnabled && encoded != lastRecordedClip) {
                lastRecordedClip = encoded
                persistPreference { container.settings.recordClipboardHistory(encoded) }
            } else {
                lastRecordedClip = encoded
            }
            visibleClipboard.value = encoded.takeIf {
                KeyboardChrome.offersClipboardChip(it, dismissedClip(settings), settings.clipboardChipEnabled)
            }?.let {
                ClipboardChip(preview = "Image", fullText = it, imagePath = relative)
            }
        }
    }

    /** The raw [ClipboardPrivacy.EXTRA_IS_SENSITIVE] value, whatever type the copying app used. */
    @Suppress("DEPRECATION")
    private fun clipSensitiveExtra(description: ClipDescription?): Any? =
        runCatching { description?.extras?.get(ClipboardPrivacy.EXTRA_IS_SENSITIVE) }.getOrNull()

    private fun clipImageMime(description: ClipDescription?): String? {
        if (description == null) return null
        for (index in 0 until description.mimeTypeCount) {
            val mime = description.getMimeType(index)
            if (mime.startsWith("image/")) return mime
        }
        return null
    }

    private fun isImageUriText(text: String, hasImage: Boolean): Boolean =
        hasImage && (text.startsWith("content://") || text.startsWith("file://"))

    private fun performEditorAction() {
        val actionId = editorConfig.editorActionId
        val handled = actionId != null &&
            currentInputConnection?.performEditorAction(actionId) == true
        if (!handled) sendKey(KeyEvent.KEYCODE_ENTER)
    }

    private fun moveCursor(positions: Int) {
        if (positions == 0) return
        val keyCode = if (positions > 0) KeyEvent.KEYCODE_DPAD_RIGHT else KeyEvent.KEYCODE_DPAD_LEFT
        repeat(abs(positions).coerceAtMost(MAX_CURSOR_STEPS_PER_EVENT)) { sendKey(keyCode) }
    }

    /** Line steps from the space-bar trackpad: the editor moves by its own lines. */
    private fun moveLines(lines: Int) {
        if (lines == 0) return
        val keyCode = if (lines > 0) KeyEvent.KEYCODE_DPAD_DOWN else KeyEvent.KEYCODE_DPAD_UP
        repeat(abs(lines).coerceAtMost(MAX_CURSOR_STEPS_PER_EVENT)) { sendKey(keyCode) }
    }

    /**
     * The text-editing panel. Context-menu actions first (what TextView
     * understands), the desktop shortcut when the editor declines; arrows
     * as key events, and left/right with Select on as an exact range from
     * where selecting started. See [TextEditing].
     */
    private fun editText(action: TextEditAction, selecting: Boolean) {
        val connection = currentInputConnection ?: return
        TextEditing.contextMenuId(action)?.let { id ->
            val handled = runCatching { connection.performContextMenuAction(id) }.getOrDefault(false)
            if (!handled) TextEditing.shortcut(action)?.let { sendKey(it.keyCode, it.metaState) }
            editSelectionAnchor = null
            return
        }
        val sideways = action == TextEditAction.LEFT || action == TextEditAction.RIGHT
        if (selecting && sideways && lastSelStart >= 0 && lastSelEnd >= 0) {
            val current = setOf(lastSelStart, lastSelEnd)
            val anchor = editSelectionAnchor
            val focus = editSelectionFocus
            val (from, to) = if (anchor != null && focus != null && current == setOf(anchor, focus)) {
                anchor to focus
            } else {
                lastSelStart to lastSelEnd
            }
            // A little text either side of the selection, to find where the
            // next whole character ends.
            val around = runCatching { connection.getSurroundingText(16, 16, 0) }.getOrNull()
            TextEditing.extend(from, to, action, around?.text, around?.offset ?: -1)?.let { (start, end) ->
                editSelectionAnchor = start
                editSelectionFocus = end
                connection.setSelection(start, end)
                return
            }
        } else if (!selecting) {
            editSelectionAnchor = null
        }
        TextEditing.movement(action, selecting)?.let { sendKey(it.keyCode, it.metaState) }
    }

    private fun sendKey(keyCode: Int, metaState: Int) {
        val connection = currentInputConnection ?: return
        val now = android.os.SystemClock.uptimeMillis()
        connection.sendKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0, metaState))
        connection.sendKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0, metaState))
    }

    private fun sendKey(keyCode: Int) {
        val connection = currentInputConnection ?: return
        connection.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        connection.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, keyCode))
    }

    private fun toggleDictation() {
        when {
            preferenceWrites.isPending -> Unit
            !ImeInputPolicy.acceptsDictation(currentInputType) -> {
                container.diagnostics.recordAction("input_rejected", DictationSource.IME.name)
            }
            else -> when (MicDictationControl.tap(lastState.phase)) {
                MicDictationAction.FINISH -> {
                    container.diagnostics.recordAction("finish", DictationSource.IME.name)
                    finishImeDictation()
                }
                MicDictationAction.CANCEL -> {
                    container.diagnostics.recordAction("cancel", DictationSource.IME.name)
                    cancelImeDictation()
                }
                MicDictationAction.RECHECK_SETUP -> scope.launch {
                    if (container.dictation.recheckRepair(DictationSource.IME)) {
                        startImeDictation()
                    } else {
                        // Straight to the page with the fix: Models for a
                        // model, Speech for a gateway, Dictate for permissions.
                        openCompanion(page = container.dictation.state.value.repairPage)
                    }
                }
                MicDictationAction.NONE -> Unit
                MicDictationAction.START -> startImeDictation()
            }
        }
    }

    /** Mic held still while idle: push-to-talk starts, as a tap would. */
    private fun startPushToTalk() {
        if (MicDictationControl.tap(lastState.phase) != MicDictationAction.START) return
        toggleDictation()
    }

    /** The finger lifted after push-to-talk: finish, exactly as tapping Stop does. */
    /**
     * The text before the cursor, read fresh once when a delete slide starts.
     * One blocking read per slide, never per press: the cached window and the
     * composing word cannot be merged reliably (a stale read can already hold
     * part of the word), and a slide that miscounts deletes text the user
     * never meant and types back words they never wrote.
     */
    private fun readTextBeforeCursorForSlide(): String? =
        runCatching { currentInputConnection?.getTextBeforeCursor(DELETE_SLIDE_CONTEXT, 0)?.toString() }.getOrNull()

    private fun finishPushToTalk() {
        when {
            lastState.phase == DictationPhase.LISTENING -> {
                container.diagnostics.recordAction("finish", DictationSource.IME.name)
                finishImeDictation()
            }
            // Still starting: finish the moment it is listening.
            startedImeDictation && !lastState.phase.isBusy -> pushToTalkFinishPending = true
        }
    }

    private fun cancelDictationFromMic() {
        if (MicDictationControl.longPress(lastState.phase) != MicDictationAction.CANCEL) return
        container.diagnostics.recordAction("cancel", DictationSource.IME.name)
        cancelImeDictation()
    }

    private fun setLanguage(language: TranscriptionLanguage) {
        val settings = visibleSettings.value
        if (!ModelLanguageSupport.isSelectable(language, settings.activeModelLanguages)) {
            return
        }
        persistPreference { container.settings.setLanguage(language) }
    }

    /**
     * The strip's language switch: the next favourite language, with its
     * model. A favourite whose model is not on the phone opens Voice model,
     * where the favourites list offers that download, instead of switching
     * to a model that cannot run.
     */
    private fun switchFavouriteLanguage() {
        if (lastState.phase.isBusy) return
        val settings = visibleSettings.value
        if (!settings.localTranscriptionEnabled) return
        val step = FavouriteLanguages.next(
            favourites = settings.favouriteLanguages,
            language = settings.effectiveLanguage.wireValue,
            modelId = settings.localModelId,
            downloaded = container.localModels.state.value.downloaded,
        ) ?: return
        when (step) {
            is FavouriteLanguages.Step.Use ->
                persistPreference { container.settings.useFavouriteLanguage(step.favourite) }
            is FavouriteLanguages.Step.Download -> openCompanion(page = "models")
        }
    }

    private fun setStyle(style: WritingStyle) {
        persistPreference { container.settings.setStyle(style) }
    }

    /** [style] for the app being typed into; null makes it follow the global style again. */
    private fun setAppStyle(style: WritingStyle?) {
        val target = styleTarget ?: return
        persistPreference {
            if (style == null) {
                container.settings.removeAppStyle(target.packageName)
            } else {
                // An unresolved name is not stored: the saved one, if any, stays.
                val label = target.label.takeIf { it != target.packageName }.orEmpty()
                container.settings.setAppStyle(target.packageName, label, style)
            }
        }
    }

    private fun updateStyleTarget(packageName: String?) {
        if (packageName == styleTarget?.packageName) return
        if (packageName.isNullOrEmpty()) {
            styleTarget = null
            return
        }
        val saved = AppStyles.overrideFor(visibleSettings.value.appStyles, packageName)?.label
        styleTarget = StyleTarget(packageName, saved ?: packageName)
        scope.launch {
            val label = withContext(Dispatchers.IO) {
                runCatching {
                    val info = packageManager.getApplicationInfo(
                        packageName,
                        PackageManager.ApplicationInfoFlags.of(0),
                    )
                    packageManager.getApplicationLabel(info).toString().trim()
                }.getOrNull()
            }
            if (!label.isNullOrEmpty() && styleTarget?.packageName == packageName) {
                styleTarget = StyleTarget(packageName, label)
            }
        }
    }

    private fun persistPreference(write: suspend () -> Unit) {
        if (lastState.phase.isBusy) return
        preferenceWrites.submit(write)
    }

    /**
     * The field this keyboard's dictation was for is going away.
     *
     * This used to cancel, which deleted the recording -- a sentence lost to
     * tapping another field, or the keyboard being swapped out, mid-dictation.
     * It finishes instead: recording stops now, and transcription carries on.
     * The transcript can never land in whichever field has focus by then,
     * because [insert] only accepts the field the dictation started in; it is
     * saved to History, and the keyboard offers it as "Saved to History".
     * finish() only completes a signal, so it is safe from onDestroy too.
     */
    private fun releaseOwnedDictation(reason: String) {
        if (!startedImeDictation) return
        container.diagnostics.recordAction(reason, DictationSource.IME.name)
        startedImeDictation = false
        container.dictation.finish()
    }

    /** Retry of the recording the keyboard's failure kept, into this field. */
    private fun retryImeDictation() {
        val state = lastState
        if (!state.canRetry || preferenceWrites.isPending) return
        val sessionId = state.sessionId ?: return
        if (!ImeInputPolicy.acceptsDictation(currentInputType)) return
        container.diagnostics.recordAction("retry", DictationSource.IME.name)
        rememberDictationSelection()
        startedImeDictation = true
        dictationEditorSession = editorSession
        if (voiceShortcutActive) {
            mainHandler.removeCallbacks(delayedFailedHandback)
            voiceShortcutOwnedSession = true
            voiceShortcutStartRequested = true
        }
        container.dictation.retry(sessionId.toString(), DictationSource.IME)
    }

    /**
     * "Insert" on a transcript saved to History: the user asking for it here,
     * in the field they are in now. Never automatic -- see [insert].
     */
    private fun insertSavedTranscript() {
        if (savedInsertInFlight) return
        val state = lastState
        if (state.phase != DictationPhase.READY_TO_INSERT) return
        // Line breaks a dictated "new line" put at either end stay, as in [insert].
        val keepsBreaks = visibleSettings.value.spokenPunctuation
        val transcript = state.transcript?.let { saved ->
            TranscriptSanitizer.clean(saved).let { if (keepsBreaks) TextInsertion.withEdgeBreaks(saved, it) else it }
        }?.takeIf { it.isNotBlank() || (keepsBreaks && '\n' in it) } ?: return
        if (!ImeInputPolicy.acceptsDictation(currentInputType)) return
        val reading = currentInputConnection ?: return
        // Fitted as the dictation was finished (its style and language), not
        // by today's settings: a Raw transcript stays as the model returned it.
        val fit = state.insertionFit
        val session = editorSession
        // The selection at the tap: Insert replaces it, and only it.
        val tapStart = lastSelStart
        val tapEnd = lastSelEnd
        savedInsertInFlight = true
        scope.launch {
            try {
                // The keyboard suspends for this read; the tap still has to
                // hold for the same field and the same saved transcript after.
                val context = insertionContext(reading, fit)
                if (editorSession != session || lastState.phase != DictationPhase.READY_TO_INSERT ||
                    lastState.transcript != state.transcript ||
                    !ImeInputPolicy.acceptsDictation(currentInputType)
                ) {
                    return@launch
                }
                val connection = currentInputConnection ?: return@launch
                // A selection made while the read was out is the user's and is
                // left alone: the transcript goes in at its end, as a
                // dictation's does (DictationSelection.target).
                val target = DictationSelection.savedTarget(tapStart, tapEnd, lastSelStart, lastSelEnd)
                selectionForecast.forget()
                val committedText = commitDictationText(
                    connection,
                    transcript,
                    composingRegionActive,
                    selectionStart = if (target == DictationSelection.Target.AsIs) lastSelStart else -1,
                    selectionEnd = if (target == DictationSelection.Target.AsIs) lastSelEnd else -1,
                    collapseTo = (target as? DictationSelection.Target.CollapseTo)?.position ?: -1,
                    fit = fit,
                    field = InsertionFit.Field.of(currentInputType),
                    // Read against the tap's selection; any change discarded it.
                    context = context,
                    keepsEdgeBreaks = keepsBreaks,
                )
                composingRegionActive = false
                editorConfig = editorConfig.copy(cursorSync = editorConfig.cursorSync + 1)
                if (committedText == null) return@launch
                container.diagnostics.recordAction("saved_inserted", DictationSource.IME.name)
                followDictationForCorrections(committedText)
                syncShiftFromCursor()
                refreshEditorText()
                container.dictation.savedTranscriptInserted(currentInputEditorInfo?.packageName)
            } finally {
                savedInsertInFlight = false
            }
        }
    }

    /**
     * The text either side of the cursor for fitting a dictation to its
     * sentence ([InsertionContextRead]), or null where it may not be read
     * ([ImeInputPolicy.allowsInsertionContextRead]: secret fields, no
     * personalized learning, Use nearby text off), for Raw ([fit] null), or
     * when the read fails, runs late, or the editor moved while it was out.
     * Suspends; never blocks the keyboard's thread.
     */
    private suspend fun insertionContext(
        connection: InputConnection,
        fit: InsertionFit.Style?,
    ): InsertionContextRead.Context? {
        if (fit == null) return null
        val info = currentInputEditorInfo ?: return null
        if (!ImeInputPolicy.allowsInsertionContextRead(
                info.inputType,
                info.imeOptions,
                info.hintText,
                info.fieldName,
                useNearbyText = visibleSettings.value.useNearbyText,
            )
        ) {
            return null
        }
        val mark = insertionMark()
        val context = InsertionContextRead.read(connection)
        return context.takeIf { insertionMark() == mark }
    }

    private fun insertionMark() =
        InsertionContextRead.Mark(editorSession, lastSelStart, lastSelEnd, composingRegionActive)

    private fun startImeDictation() {
        // The next dictation is the moment VocaMac compares too: the fixes to
        // the last one are done by now.
        stopFollowingDictation()
        pushToTalkFinishPending = false
        rememberDictationSelection()
        if (lastState.phase == DictationPhase.FAILED ||
            lastState.phase == DictationPhase.READY_TO_INSERT ||
            lastState.phase == DictationPhase.INSERTED
        ) {
            container.dictation.clearTransient()
        }
        startedImeDictation = true
        dictationEditorSession = editorSession
        if (voiceShortcutActive) {
            voiceShortcutOwnedSession = true
            voiceShortcutStartRequested = true
        }
        container.dictation.offerCursorText(cursorTextReader())
        if (VoiceShortcutIme.usesMicrophoneForegroundService(voiceShortcutActive)) {
            DictationService.start(this, DictationSource.IME)
        } else {
            container.dictation.start(DictationSource.IME)
        }
    }

    /**
     * A dictation starting over a selection remembers it (one read, only when
     * there is one), and the bar says "Replaces selection" while it records.
     */
    private fun rememberDictationSelection() {
        dictationSelection = if (lastSelStart >= 0 && lastSelEnd >= 0 && lastSelStart != lastSelEnd) {
            DictationSelection.remember(
                lastSelStart,
                lastSelEnd,
                runCatching { currentInputConnection?.getSelectedText(0)?.toString() }.getOrNull(),
            )
        } else {
            null
        }
        replacesSelection.value = dictationSelection != null
    }

    /**
     * The text around the cursor of this field, for the dictation about to
     * start ([com.vocahq.vocaphone.core.ContextTerms]), or null where it may
     * not be read: passwords and PINs, fields that ask keyboards not to learn,
     * fields whose hint or id names a secret. Nothing is read here. The
     * controller calls the reader once, off the main thread and only with
     * "Use nearby text" on; `getTextBeforeCursor` is safe from any thread on
     * this side of the connection.
     */
    private fun cursorTextReader(): CursorTextReader? {
        val info = currentInputEditorInfo ?: return null
        if (!ImeInputPolicy.allowsContextRead(info.inputType, info.imeOptions, info.hintText, info.fieldName)) {
            return null
        }
        val connection = currentInputConnection ?: return null
        return CursorTextReader { limit ->
            CursorText(
                before = connection.getTextBeforeCursor(limit, 0)?.toString().orEmpty(),
                after = connection.getTextAfterCursor(limit, 0)?.toString().orEmpty(),
            )
        }
    }

    /** Whether the keyboard window currently asks for the screen to stay on. */
    private var keepingScreenOn = false

    /**
     * Keeps the screen awake while a dictation is busy (#403). A sleeping
     * screen locks the phone, which finishes the input and sends the
     * transcript to History instead of the field. Set on the keyboard's own
     * window, so it ends with the keyboard; only on a change, because this
     * runs for every level update while recording.
     */
    private fun keepScreenOnWhileDictating(keep: Boolean) {
        if (keep == keepingScreenOn) return
        val keyboardWindow = window?.window ?: return
        keepingScreenOn = keep
        if (keep) {
            keyboardWindow.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            keyboardWindow.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    private fun finishImeDictation() {
        if (VoiceShortcutIme.usesMicrophoneForegroundService(voiceShortcutActive)) {
            DictationService.send(this, DictationService.ACTION_FINISH)
        } else {
            container.dictation.finish()
        }
    }

    private fun cancelImeDictation() {
        if (VoiceShortcutIme.usesMicrophoneForegroundService(voiceShortcutActive)) {
            DictationService.send(this, DictationService.ACTION_CANCEL)
        } else {
            container.dictation.cancel()
        }
    }

    private fun currentSubtype(): InputMethodSubtype? =
        getSystemService(InputMethodManager::class.java)?.currentInputMethodSubtype

    private fun publishVoiceShortcutSubtypes() {
        VoiceShortcutIme.publishEnabledSubtypes(this)
    }

    private fun applyVoiceShortcutSubtype(subtype: InputMethodSubtype?) {
        val active = VoiceShortcutIme.isVoiceShortcutSubtype(
            mode = subtype?.mode,
            auxiliary = subtype?.isAuxiliary == true,
        )
        if (active == voiceShortcutActive) return
        voiceShortcutActive = active
        voiceShortcutOwnedSession = false
        voiceShortcutStartRequested = false
        voiceShortcutLeftIdle = false
        voiceShortcutReturned = false
        voiceShortcutWindowWaits = 0
        mainHandler.removeCallbacks(delayedRejectedHandback)
        mainHandler.removeCallbacks(delayedFailedHandback)
        voiceShortcutRejectGuidance = false
    }

    private fun scheduleVoiceShortcutDictation() {
        if (!voiceShortcutActive) return
        mainHandler.removeCallbacks(startVoiceShortcutDictation)
        voiceShortcutWindowWaits = 0
        mainHandler.post(startVoiceShortcutDictation)
    }

    private fun maybeStartVoiceShortcutDictation() {
        if (VoiceShortcutIme.shouldAutoStart(
                isVoiceShortcut = voiceShortcutActive,
                dictationAllowed = editorConfig.dictationAllowed,
                isBusy = lastState.phase.isBusy,
                alreadyRequested = voiceShortcutStartRequested,
                inputViewShown = isInputViewShown,
            )
        ) {
            startImeDictation()
            return
        }
        if (VoiceShortcutIme.shouldWaitForInputView(
                isVoiceShortcut = voiceShortcutActive,
                alreadyRequested = voiceShortcutStartRequested,
                inputViewShown = isInputViewShown,
                waitAttempts = voiceShortcutWindowWaits,
            )
        ) {
            voiceShortcutWindowWaits++
            mainHandler.postDelayed(startVoiceShortcutDictation, VoiceShortcutIme.WINDOW_WAIT_DELAY_MS)
        }
    }

    private fun maybeHandBackVoiceShortcut() {
        val effects = VoiceShortcutIme.rejectedHandbackEffects(
            decision = VoiceShortcutIme.rejectedHandback(
                isVoiceShortcut = voiceShortcutActive,
                dictationAllowed = editorConfig.dictationAllowed,
                sensitive = editorConfig.sensitive,
            ),
            alreadyReturned = voiceShortcutReturned,
        ) ?: return
        // Keep the chrome up for a beat with a one-line hint so the system
        // IME picker path does not look like a broken flicker. Late-capable
        // EditorInfo while GUIDED chrome is up cancels the bounce and starts
        // (same as delayedRejectedHandback's NONE arm).
        if (effects.cancelDelayedHandback) {
            mainHandler.removeCallbacks(delayedRejectedHandback)
        }
        voiceShortcutRejectGuidance = effects.showGuidance
        if (effects.scheduleDelayedHandback) {
            mainHandler.postDelayed(
                delayedRejectedHandback,
                VoiceShortcutIme.REJECTED_HANDBACK_DELAY_MS,
            )
        }
        if (effects.returnImmediately) {
            returnToPreviousIme()
        }
        if (effects.requestAutoStart) {
            maybeStartVoiceShortcutDictation()
        }
    }

    private fun maybeReturnToPreviousIme() {
        if (voiceShortcutReturned) return
        if (!VoiceShortcutIme.shouldReturnToPreviousIme(
                isVoiceShortcut = voiceShortcutActive,
                ownedSession = voiceShortcutOwnedSession,
                sessionLeftIdle = voiceShortcutLeftIdle,
                phase = lastState.phase,
            )
        ) {
            // A Retry, or anything else that keeps the shortcut, calls off a
            // handback a failure scheduled.
            mainHandler.removeCallbacks(delayedFailedHandback)
            return
        }
        val delay = VoiceShortcutIme.handbackDelayMillis(lastState.phase)
        if (delay > 0L) {
            // Once per failure: a later emission of the same state must not
            // push the handback back again.
            if (!mainHandler.hasCallbacks(delayedFailedHandback)) {
                mainHandler.postDelayed(delayedFailedHandback, delay)
            }
            return
        }
        mainHandler.removeCallbacks(delayedFailedHandback)
        returnToPreviousIme()
    }

    private fun returnToPreviousIme() {
        if (voiceShortcutReturned) return
        voiceShortcutReturned = true
        voiceShortcutOwnedSession = false
        if (!switchToPreviousInputMethod()) {
            voiceShortcutReturned = false
        }
    }

    /**
     * Inline autofill: password managers and the SMS one-time-code filler
     * offer their suggestions as chips in the strip. Not for the voice
     * shortcut, which has no strip.
     */
    override fun onCreateInlineSuggestionsRequest(uiExtras: Bundle): InlineSuggestionsRequest? {
        if (voiceShortcutActive) return null
        return runCatching { InlineAutofill.request(this) }.getOrNull()
    }

    override fun onInlineSuggestionsResponse(response: InlineSuggestionsResponse): Boolean {
        val suggestions = response.inlineSuggestions.take(InlineAutofill.MAX_SUGGESTIONS)
        val generation = ++inlineGeneration
        if (suggestions.isEmpty()) {
            inlineViews.value = emptyList()
            return true
        }
        val views = arrayOfNulls<View>(suggestions.size)
        var waiting = suggestions.size
        fun landed(index: Int, view: View?) {
            if (destroyed || generation != inlineGeneration) return
            views[index] = view
            waiting -= 1
            if (waiting == 0) inlineViews.value = views.filterNotNull()
        }
        val size = Size(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        suggestions.forEachIndexed { index, suggestion ->
            val inflated = runCatching {
                suggestion.inflate(this, size, mainExecutor) { view -> landed(index, view) }
            }
            if (inflated.isFailure) landed(index, null)
        }
        return true
    }

    private fun clearInlineSuggestions() {
        inlineGeneration += 1
        inlineViews.value = emptyList()
    }

    /** Space bar long-press: the system list of enabled keyboards (#402). */
    private fun showKeyboardPicker() {
        getSystemService(InputMethodManager::class.java)?.showInputMethodPicker()
    }

    private fun openCompanion(page: String? = null) {
        val intent = packageManager.getLaunchIntentForPackage(packageName) ?: return
        intent.addFlags(
            android.content.Intent.FLAG_ACTIVITY_NEW_TASK or
                android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP,
        )
        intent.putExtra(com.vocahq.vocaphone.ui.MainActivity.EXTRA_OPEN_SETTINGS, true)
        if (!page.isNullOrEmpty()) {
            intent.putExtra(com.vocahq.vocaphone.ui.MainActivity.EXTRA_SETTINGS_PAGE, page)
        }
        startActivity(intent)
    }

    private companion object {
        const val MAX_CURSOR_STEPS_PER_EVENT = 12
        const val CLIPBOARD_PRUNE_INTERVAL_MS = 60_000L
        /** Enough text for the words a delete slide can reach. */
        const val DELETE_SLIDE_CONTEXT = 1_000

        /**
         * Long enough that a burst of typing collapses into one read, short
         * enough that it has landed before anyone who paused looks up.
         */
        const val EDITOR_TEXT_REFRESH_DELAY_MS = 50L

        /** How long the grammar session outlives the keyboard going away. */
        const val TYPED_GRAMMAR_RELEASE_DELAY_MS = 60_000L

        /** Characters either side of the cursor the strip reads. */
        const val EDITOR_WINDOW_CHARS = 32
    }
}
