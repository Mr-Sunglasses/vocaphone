package com.vocahq.vocaphone.ime

import androidx.compose.foundation.border
import androidx.compose.ui.graphics.luminance
import android.graphics.BitmapFactory
import android.media.AudioManager
import android.os.SystemClock
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.ViewGroup
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.snap
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.input.pointer.changedToDownIgnoreConsumed
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.runtime.MutableState
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import com.vocahq.vocaphone.R
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.layout.positionInWindow
import com.vocahq.vocaphone.core.DictationPhase
import com.vocahq.vocaphone.core.DictationState
import com.vocahq.vocaphone.core.ElapsedTime
import com.vocahq.vocaphone.core.ModelLanguageSupport
import com.vocahq.vocaphone.core.ModelTranslationSupport
import com.vocahq.vocaphone.core.TranscriptionLanguage
import com.vocahq.vocaphone.local.FavouriteLanguages
import com.vocahq.vocaphone.core.WritingStyle
import com.vocahq.vocaphone.core.AppStyles
import com.vocahq.vocaphone.writing.WritingSuggestion
import com.vocahq.vocaphone.settings.BlockedSuggestions
import com.vocahq.vocaphone.settings.ClipboardHistory
import com.vocahq.vocaphone.settings.ClipEntry
import com.vocahq.vocaphone.settings.OneHandedMode
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.customActions
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import java.io.File
import com.vocahq.vocaphone.ui.theme.VocaPhoneTheme
import kotlin.math.PI
import kotlin.math.sin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt
import java.util.Locale

private enum class PreferencePanel {
    MENU,
    LANGUAGE,
    STYLE,
    CLIPBOARD,
    WRITING,
    /** Gboard's text-editing panel ([TextEditingPanel]). */
    EDIT,
}

@Composable
internal fun VocaPhoneKeyboard(
    dictationState: DictationState,
    editor: KeyboardEditorConfig,
    settings: VocaPhoneSettings,
    isPreferenceWritePending: Boolean,
    clipboard: ClipboardChip?,
    editorText: EditorTextWindow,
    suggestions: SuggestionDictionary?,
    emojiCatalog: List<EmojiEntry>,
    emojiTones: EmojiTones = EmojiTones.EMPTY,
    onEmojiSkinTone: (Int) -> Unit = {},
    writing: WritingStripState? = null,
    onCommand: (KeyboardCommand) -> Unit,
    onMicTap: () -> Unit,
    onMicLongPress: () -> Unit,
    onRetry: () -> Unit = {},
    onInsertSaved: () -> Unit = {},
    onOpenSettings: (String) -> Unit,
    onLanguageSelected: (TranscriptionLanguage) -> Unit,
    onStyleSelected: (WritingStyle) -> Unit,
    /** The app being typed into, for a style of its own. Null when unknown. */
    styleTarget: StyleTarget? = null,
    /** Sets [styleTarget]'s own style, or with null makes it follow the global one again. */
    onAppStyleSelected: (WritingStyle?) -> Unit = {},
    onSuggestionPicked: (String, Boolean) -> Unit,
    onSaveToDictionary: (String) -> Unit,
    onEmojiSuggestion: (String) -> Unit,
    onPasteClipboard: (String) -> Unit,
    onDismissClipboard: () -> Unit,
    onRemoveClipboardHistory: (String) -> Unit,
    onClearClipboardHistory: () -> Unit,
    onEmojiUsed: (String) -> Unit,
    onPinClipboardHistory: (String, Boolean) -> Unit = { _, _ -> },
    onLayoutChanged: (String) -> Unit = {},
    onOneHandedMode: (OneHandedMode) -> Unit = {},
    onSpaceLongPress: () -> Unit = {},
    onWritingApply: (WritingSuggestion) -> Unit = {},
    onWritingDismiss: (WritingSuggestion) -> Unit = {},
    onWritingAddWord: (WritingSuggestion) -> Unit = {},
    onWritingAcceptAll: () -> Unit = {},
    onWritingRecheck: () -> Unit = {},
    onWritingUndoAutoFix: () -> Unit = {},
    onWritingOpenApp: () -> Unit = {},
    onWritingCheckNow: () -> Unit = {},
    typingMemory: AutocorrectMemory = AutocorrectMemory.EMPTY,
    onLearnPick: (typed: String, picked: String) -> Unit = { _, _ -> },
    onRejectFix: (typed: String, fix: String) -> Unit = { _, _ -> },
    onBlockSuggestion: (String) -> Unit = {},
    onUnblockSuggestion: (String) -> Unit = {},
    onMicHoldStart: () -> Unit = {},
    onMicHoldEnd: () -> Unit = {},
    readTextBeforeCursor: () -> String? = { null },
    inlineSuggestions: List<View> = emptyList(),
    replacesSelection: Boolean = false,
    viewShown: Int = 0,
    onFavouriteLanguage: () -> Unit = {},
) {
    // One set of state holders for the life of the composition, reset when the
    // editor changes rather than rebuilt.
    //
    // These were all `remember(editor.sessionId)`, which built a *new*
    // MutableState for every editor. The callbacks further down are remembered
    // without keys so that forty keys can skip recomposition, and the Compose
    // compiler memoizes the `::handleKey` reference handed to
    // `rememberUpdatedState` along with them. So from the second editor onward
    // the key handlers read and wrote the state objects belonging to the
    // session they were built in, while the keyboard drew from the new ones.
    //
    // That is why this looked like "only the layer keys are broken". Tapping
    // `?123` did run the reducer and did set the layer — on an orphaned state
    // that nothing rendered, so no recomposition followed and the key looked
    // dead. Letters were unaffected because a character reaches the editor
    // through `onCommand`, which never goes near this state. Caps lock went the
    // same way as the layer, for the same reason.
    var keyboardState by remember {
        mutableStateOf(
            KeyboardState(
                layer = editor.initialLayer,
                shift = editor.initialShift,
            ),
        )
    }
    var preferencePanel by remember { mutableStateOf<PreferencePanel?>(null) }
    // Clear wiped the whole clipboard history on one tap, with no undo. The
    // first tap now asks; a second within a few seconds clears.
    var confirmingClipboardClear by remember { mutableStateOf(false) }
    LaunchedEffect(confirmingClipboardClear, preferencePanel) {
        if (preferencePanel != PreferencePanel.CLIPBOARD) {
            confirmingClipboardClear = false
        } else if (confirmingClipboardClear) {
            delay(CLIPBOARD_CLEAR_CONFIRM_MILLIS)
            confirmingClipboardClear = false
        }
    }
    var emojiCategory by remember { mutableStateOf(EmojiCategory.SMILEYS) }
    // Emoji search: null when not searching. While searching, the letter keys
    // type into the query instead of the editor (EmojiSearchPanel).
    var emojiQuery by remember { mutableStateOf<String?>(null) }
    var emojiResults by remember { mutableStateOf(emptyList<String>()) }
    // The emoji whose skin tones are on offer after a hold, if any.
    var toneTarget by remember { mutableStateOf<String?>(null) }
    var skinTone by remember { mutableStateOf(settings.emojiSkinTone) }
    LaunchedEffect(settings.emojiSkinTone) { skinTone = settings.emojiSkinTone }
    var swipeChoices by remember { mutableStateOf<List<String>>(emptyList()) }
    var swipeWord by remember { mutableStateOf<String?>(null) }
    var suggestionStrip by remember { mutableStateOf(SuggestionStrip(emptyList())) }
    // The word a long press just blocked: the strip says so, with Undo, for a
    // few seconds or until the next key.
    var blockedNotice by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(blockedNotice) {
        if (blockedNotice != null) {
            delay(BLOCKED_NOTICE_MILLIS)
            blockedNotice = null
        }
    }
    // Words saved this editor session, so the + chip vanishes before DataStore
    // has come back around. Reset with the editor; the persisted list is source of truth.
    var savedThisSession by remember { mutableStateOf(emptyList<String>()) }
    // Shift before the letter that went out on pointer down, so a swipe can
    // restore one-shot caps after undoing that letter.
    var swipeSeedShift by remember { mutableStateOf<ShiftState?>(null) }
    // The shift the letter a swipe took back had been typed with, kept until
    // the swipe is handed over: a swipe that matches no word puts it back.
    val undoneSeedShift = remember { arrayOfNulls<ShiftState>(1) }
    // Text-before-cursor for the current delete hold. Editor reads are
    // coalesced at 50 ms and skipped while composing, so measuring the word
    // off `editorText` on the 1 s tick often saw an empty or stale string and
    // kept sending character deletes.
    val deleteHoldBefore = remember { arrayOf("") }
    val keyPreview = remember { mutableStateOf<KeyPreview?>(null) }
    // "Popup on keypress" off hides the letter balloon; a held key's accent
    // row still shows, since picking from it needs to be seen.
    val popupOn = rememberUpdatedState(settings.keyPopupEnabled)
    // The balloon stays a moment after the finger lifts, as Gboard's does
    // (about 70 ms): a quick tap otherwise shows it for a frame or two, which
    // reads as a flicker rather than as the letter you hit.
    val previewView = LocalView.current
    val clearPreview = remember { Runnable { keyPreview.value = null } }
    val onKeyPreview: (KeyPreview?) -> Unit = remember(previewView) {
        { preview: KeyPreview? ->
            previewView.removeCallbacks(clearPreview)
            if (preview == null && keyPreview.value != null) {
                previewView.postDelayed(clearPreview, KEY_PREVIEW_LINGER_MS)
                Unit
            } else {
                keyPreview.value = preview?.takeIf { popupOn.value || it.accentIndex >= 0 }
            }
        }
    }
    // Where each letter of the composing word was tapped (TapTrace), and the
    // offset of the tap the key being pressed reports on its way to handleKey.
    val tapTrace = remember { TapTrace() }
    val tapSink = remember { floatArrayOf(Float.NaN, Float.NaN) }
    // Letter rectangles in root pixels, shared by swipe typing and the strip's
    // dead zone, and when a key was last touched.
    val keyBounds = remember { mutableMapOf<String, Pair<KeyboardKey, Rect>>() }
    val keyTouch = remember { KeyTouchClock() }
    // The correction a word boundary just made, which the next delete takes back.
    val corrector = remember { TypingCorrector() }
    // Delete slid left by words, while that press lasts.
    val deleteSlide = remember { arrayOfNulls<DeleteSlide>(1) }
    val context = LocalContext.current
    val keyFeedback = remember { KeyFeedback(context.getSystemService(AudioManager::class.java)) }
    SideEffect {
        keyFeedback.soundOn = settings.keySoundEnabled
        keyFeedback.hapticsOn = settings.keyHapticsEnabled
        keyFeedback.spaceCursorOn = settings.spaceCursorEnabled
    }
    // Strip changes cross-fade only once the keyboard has been on screen for a
    // frame: before that, and in every new field, they apply at once, so the
    // capital a field starts with never visibly rolls in.
    var stripAnimates by remember { mutableStateOf(false) }
    LaunchedEffect(viewShown, editor.sessionId) {
        stripAnimates = false
        withFrameNanos { }
        withFrameNanos { }
        stripAnimates = true
    }

    // The one place a new editor wipes the keyboard. Replacing the holders did
    // this implicitly and broke the handlers that had closed over them.
    LaunchedEffect(editor.sessionId) {
        keyboardState = KeyboardState(
            layer = editor.initialLayer,
            shift = editor.initialShift,
        )
        preferencePanel = null
        emojiCategory = EmojiCategory.SMILEYS
        swipeChoices = emptyList()
        swipeWord = null
        suggestionStrip = SuggestionStrip(emptyList())
        savedThisSession = emptyList()
        swipeSeedShift = null
        keyPreview.value = null
        deleteHoldBefore[0] = ""
        tapTrace.clear()
        corrector.reset()
        deleteSlide[0] = null
        emojiQuery = null
        toneTarget = null
        blockedNotice = null
    }
    LaunchedEffect(keyboardState.layer) {
        if (keyboardState.layer != KeyboardLayer.EMOJI) {
            emojiQuery = null
            toneTarget = null
        }
    }
    // Off the composition thread, like the strip: 3,800 entries per keystroke.
    LaunchedEffect(emojiQuery, emojiCatalog, emojiTones) {
        val query = emojiQuery
        emojiResults = if (query.isNullOrBlank()) {
            emptyList()
        } else {
            withContext(Dispatchers.Default) {
                EmojiSearch.search(emojiCatalog, query, emojiTones, shouldAbort = { !isActive })
            }
        }
    }

    LaunchedEffect(dictationState.phase, editor.dictationAllowed) {
        if (!MicDictationControl.allowsMenu(dictationState.phase) || !editor.dictationAllowed) {
            preferencePanel = null
        }
    }
    LaunchedEffect(editor.shiftSync) {
        if (editor.shiftSync > 0) {
            keyboardState = keyboardState.copy(
                shift = KeyboardChrome.shiftAfterCursorSync(
                    current = keyboardState.shift,
                    atCursor = editor.initialShift,
                ),
            )
        }
    }
    LaunchedEffect(settings.autoCapitalizeEnabled) {
        if (!settings.autoCapitalizeEnabled) {
            keyboardState = keyboardState.copy(
                shift = KeyboardChrome.shiftWhenAutoCapitalizeOff(
                    current = keyboardState.shift,
                    autoArmed = editor.initialShift,
                ),
                capitalizeAfterSpace = false,
            )
        }
    }
    LaunchedEffect(editor.cursorSync) {
        if (editor.cursorSync > 0) {
            // Both flags describe the character the cursor was sitting after,
            // and it is no longer sitting there. Left set, the next space
            // capitalizes because of a period somewhere else in the field.
            keyboardState = keyboardState.copy(
                composing = "",
                capitalizeAfterSpace = false,
                lastWasSpace = false,
                token = "",
                lineStart = false,
            )
            tapTrace.clear()
            corrector.forget()
        }
    }
    LaunchedEffect(settings.asciiEmojiEnabled, emojiCategory) {
        if (!settings.asciiEmojiEnabled && emojiCategory == EmojiCategory.ASCII) {
            emojiCategory = EmojiCategory.SMILEYS
        }
    }

    // Typing layouts (KeyboardLanguages). The active one is local state so a
    // switch shows on the next frame; the store catches up behind it.
    val languageTags = remember { KeyboardLanguages.deviceLanguageTags() }
    val enabledLayouts = remember(settings.keyboardLayouts, languageTags) {
        KeyboardLanguages.enabled(settings.keyboardLayouts, languageTags)
    }
    var activeLayoutId by remember { mutableStateOf(settings.activeKeyboardLayout) }
    LaunchedEffect(settings.activeKeyboardLayout) {
        if (settings.activeKeyboardLayout.isNotEmpty()) activeLayoutId = settings.activeKeyboardLayout
    }
    val activeLayout = KeyboardLanguages.active(activeLayoutId, enabledLayouts)
    val layoutSwitchable = enabledLayouts.size > 1
    // The one flag the English-only machinery reads: word-list suggestions,
    // swipe, autocorrect and learned fixes are off on other layouts.
    val isEnglishLayout = activeLayout.isEnglish
    SideEffect { keyFeedback.layoutSwipeOn = layoutSwitchable }
    val composeWords = settings.suggestionsEnabled && !editor.sensitive && isEnglishLayout
    // One-handed mode, local so the frame moves on the tap; the store follows.
    var oneHandedMode by remember { mutableStateOf(settings.oneHandedMode) }
    LaunchedEffect(settings.oneHandedMode) { oneHandedMode = settings.oneHandedMode }
    val configuration = androidx.compose.ui.platform.LocalConfiguration.current
    val oneHandedAvailable = OneHandedLayout.available(
        smallestWidthDp = configuration.smallestScreenWidthDp,
        portrait = configuration.orientation == android.content.res.Configuration.ORIENTATION_PORTRAIT,
    )
    val oneHandedShown = if (oneHandedAvailable) oneHandedMode else OneHandedMode.OFF
    fun setOneHanded(mode: OneHandedMode) {
        oneHandedMode = mode
        onOneHandedMode(mode)
    }
    val keyHeight = settings.keyboardHeight.keyHeightDp.dp
    val letterRows = KeyboardLayouts.letterRowCount(settings.numberRowEnabled)
    val keyAreaHeight = keyHeight * letterRows + RowGap * (letterRows - 1)
    // Worked out off the composition thread, and off the frame the keystroke
    // that triggered it is drawn in.
    //
    // This was a `remember` block, so every keystroke ran a dictionary lookup
    // inside composition and the key could not paint until it returned. The
    // cost landed unevenly, which is what made it feel like a stutter rather
    // than a constant delay: a prefix that happens to be a word skips the
    // correction scan, and a prefix that does not — most of them, mid-word —
    // paid for it.
    //
    // LaunchedEffect gives the conflation for free. Its keys change on the next
    // keystroke, which cancels a scan still running for the previous one, so a
    // fast typist computes a strip for the word they stopped on rather than for
    // every letter on the way there.
    //
    // The trade is that the strip is one frame behind the key, so for that
    // frame it offers the previous keystroke's words. Tapping one in that
    // window would commit a suggestion for the word as it was a letter ago —
    // reachable in principle, sixteen milliseconds wide in practice, and the
    // same trade every keyboard that does this off the main thread makes.
    val personalRaw = remember(settings.personalDictionary, savedThisSession) {
        savedThisSession.fold(settings.personalDictionary) { acc, word ->
            PersonalDictionary.add(acc, word)
        }
    }
    val personalWords = remember(personalRaw) { SuggestionDictionary.personalSet(personalRaw) }
    // Learned fixes are learned and made only where suggestions are, and only
    // in fields that allow learning: never a password, a code or an incognito tab.
    val learnsFixes = settings.learnTypingFixes && editor.learningAllowed
    // Space and `.,!?;:` correct a typo: Corrections on, in a field that allows it.
    val autocorrects = composeWords && settings.correctionsEnabled && editor.autocorrectAllowed
    val blockedWords = remember(settings.blockedSuggestions) { BlockedSuggestions.words(settings.blockedSuggestions) }
    // Mid-word the strip is built from [keyboardState.composing]; surrounding
    // editor text is only needed once the word is committed. Keying on
    // editorText during a word ran a second scan ~50ms after every letter.
    val stripEditorText = if (keyboardState.composing.isEmpty()) editorText else null
    LaunchedEffect(
        composeWords,
        settings.correctionsEnabled,
        keyboardState.composing,
        stripEditorText,
        suggestions,
        personalRaw,
        settings.suggestSwearWords,
        typingMemory,
        learnsFixes,
        autocorrects,
        settings.autocorrectStrength,
        corrector.assertedVersion,
        blockedWords,
        settings.snippets,
    ) {
        suggestionStrip = if (!composeWords || suggestions == null) {
            SuggestionStrip(emptyList())
        } else {
            // Read here, on the main thread, before the scan moves off it.
            val options = StripOptions(
                allowSwears = settings.suggestSwearWords,
                memory = typingMemory,
                learnedFixes = learnsFixes,
                taps = tapTrace.snapshot(keyboardState.composing),
                autocorrect = AutocorrectTuning.of(settings.autocorrectStrength).takeIf { autocorrects },
                asserted = corrector.asserted,
                blocked = blockedWords,
            )
            val composing = keyboardState.composing
            withContext(Dispatchers.Default) {
                suggestions.strip(
                    composing = composing,
                    before = editorText.before,
                    after = editorText.after,
                    correctionsEnabled = settings.correctionsEnabled,
                    personalRaw = personalRaw,
                    shouldAbort = { !isActive },
                    options = options,
                ).copy(extras = TypingChips.extras(editorText.before, composing, settings.snippets))
            }
        }
    }
    val clipboardChip = clipboard.takeIf { settings.clipboardChipEnabled && !editor.sensitive }
    val startedTyping = KeyboardChrome.startedTyping(keyboardState.composing, editorText.before)
    val swipeArmed = KeyboardChrome.swipeWordArmed(swipeWord, editorText.before, editorText.after)
    val swipeChoicesActive = KeyboardChrome.swipeChoicesActive(
        hasChoices = swipeChoices.isNotEmpty(),
        swipeArmed = swipeArmed,
        startedTyping = startedTyping,
        composing = keyboardState.composing,
    )
    val stripClipboard = KeyboardChrome.clipboardForStrip(
        clipboardChip,
        startedTyping,
        swipeChoicesActive = swipeChoicesActive,
    )
    val stripSuggestions = if (swipeChoicesActive) {
        buildList(swipeChoices.size + 1) {
            swipeWord?.let { add(SuggestionItem(it)) }
            addAll(swipeChoices.map { SuggestionItem(it) })
        }
    } else {
        // Right after a correction: what was typed, to put back, and the other readings.
        corrector.undo?.takeIf { keyboardState.composing.isEmpty() }?.strip
            ?: KeyboardChrome.suggestionsForStrip(suggestionStrip.items, startedTyping)
                .let { items -> if (settings.emojiSuggestionsEnabled) items else items.filterNot { it.isEmoji } }
    }
    val swipeReplacesWord = swipeChoicesActive
    // The button is there whenever the field has words to check, typing or
    // not, and so is the one fix chip beside it: the session never flags the
    // word under the cursor. The automatic-fix Undo waits for a word break.
    val fieldHasWords = keyboardState.composing.any(Char::isLetter) ||
        editorText.before.any(Char::isLetter) || editorText.after.any(Char::isLetter)
    val stripWriting = writing?.takeIf {
        composeWords && (fieldHasWords || it.report != null || it.checking || it.autoFixed != null)
    }
    val writingChipsVisible = !swipeChoicesActive
    val writingAutoFixVisible = keyboardState.composing.isEmpty() && !swipeChoicesActive
    // Password managers' and one-time-code autofill, only before typing starts.
    val stripInline = inlineSuggestions.takeIf {
        !startedTyping && !swipeChoicesActive && keyboardState.composing.isEmpty()
    }.orEmpty()

    fun clearSwipe() {
        swipeChoices = emptyList()
        swipeWord = null
    }

    fun handleDelete(heldMs: Long) {
        blockedNotice = null
        emojiQuery?.let { query ->
            if (keyboardState.layer == KeyboardLayer.EMOJI) {
                emojiQuery = query.dropLast(1)
                return
            }
        }
        if (heldMs == 0L) {
            deleteSlide[0] = null
            // Right after a correction: put back what was typed, count it
            // against the fix, and leave the word alone in this field.
            val undo = corrector.undo
            corrector.undo = null
            if (undo != null && keyboardState.composing.isEmpty()) {
                clearSwipe()
                keyboardState = keyboardState.copy(lastWasSpace = false, capitalizeAfterSpace = false, token = undo.typed)
                onCommand(undo.deleteCommand())
                onRejectFix(undo.typed, undo.fixed)
                corrector.assert(undo.typed)
                deleteHoldBefore[0] = ""
                return
            }
        }
        val swipeUndo = heldMs == 0L && swipeArmed
        if (heldMs == 0L) {
            val before = editorText.before
            deleteHoldBefore[0] = when {
                before.isNotEmpty() -> before
                keyboardState.composing.isNotEmpty() -> keyboardState.composing
                else -> ""
            }
            swipeChoices = emptyList()
            if (swipeUndo) swipeWord = null
        }
        val stage = DeleteHold.stage(heldMs)
        val composing = keyboardState.composing
        if (composeWords && composing.isNotEmpty() && stage == DeleteHold.Stage.CHAR && !swipeUndo) {
            val reduction = KeyboardReducer.press(
                state = keyboardState,
                key = KeyboardKey("delete", "Delete", type = KeyboardKeyType.DELETE),
                nowMillis = SystemClock.uptimeMillis(),
                composeWords = true,
            )
            keyboardState = reduction.state
            reduction.command?.let(onCommand)
            deleteHoldBefore[0] = DeleteHold.remainingBefore(
                deleteHoldBefore[0],
                KeyboardCommand.DeleteBackward,
            )
            return
        }
        keyboardState = keyboardState.copy(
            composing = "",
            lastWasSpace = false,
            capitalizeAfterSpace = false,
        )
        val before = deleteHoldBefore[0].ifEmpty { editorText.before }
        val command = DeleteHold.command(
            heldMs = heldMs,
            swipeUndo = swipeUndo,
            before = before,
            after = editorText.after,
        )
        deleteHoldBefore[0] = DeleteHold.remainingBefore(before, command)
        onCommand(command)
    }

    /** Delete slid left: [steps] words deleted from where the press left the text. */
    fun handleDeleteSlide(steps: Int) {
        // A fresh read when the slide starts: the cached window can predate
        // the word being typed, and a slide counted against it would delete
        // text the user never meant and type back words they never wrote. If
        // the editor will not say, the slide does nothing rather than guess.
        val slide = deleteSlide[0] ?: DeleteSlide(readTextBeforeCursor() ?: return).also {
            deleteSlide[0] = it
            clearSwipe()
            corrector.forget()
            tapTrace.clear()
            keyboardState = keyboardState.copy(composing = "", lastWasSpace = false, capitalizeAfterSpace = false)
        }
        val commands = slide.moveTo(steps)
        if (commands.isEmpty()) return
        commands.forEach(onCommand)
        deleteHoldBefore[0] = slide.before
    }

    val currentEditorText = rememberUpdatedState(editorText)

    /**
     * The chips that are not a word to type: put back or replace a correction,
     * keep a word as typed, expand a snippet, type a sum's result. True when
     * [item] was one of them; see [SuggestionKind].
     */
    fun handleAssistPick(item: SuggestionItem): Boolean {
        val undo = corrector.undo
        val commands = TypingAssist.pick(item, undo, currentEditorText.value.after) ?: run {
            if (item.kind == SuggestionKind.KEEP_TYPED) corrector.assert(item.text)
            return false
        }
        corrector.undo = null
        clearSwipe()
        tapTrace.clear()
        keyboardState = keyboardState.copy(composing = "", lastWasSpace = false, capitalizeAfterSpace = false, token = "", lineStart = false)
        commands.forEach(onCommand)
        if (undo != null && (item.kind == SuggestionKind.REVERT || item.kind == SuggestionKind.REPLACE_FIX)) {
            onRejectFix(undo.typed, undo.fixed)
            if (item.kind == SuggestionKind.REVERT) corrector.assert(undo.typed)
            if (item.kind == SuggestionKind.REPLACE_FIX && learnsFixes && LearnedFixes.isCorrection(undo.typed, item.text)) {
                onLearnPick(undo.typed, item.text)
            }
        }
        return true
    }

    /** Long press on a word chip: never offered, predicted or corrected to again. */
    fun blockSuggestion(item: SuggestionItem) {
        if (!item.kind.blockable || item.isEmoji || item.savesWord) return
        onBlockSuggestion(item.text)
        blockedNotice = item.text
        suggestionStrip = suggestionStrip.without(item.text)
        swipeChoices = swipeChoices.filterNot { it.equals(item.text, ignoreCase = true) }
        corrector.undo = corrector.undo?.let { pending ->
            pending.copy(alternatives = pending.alternatives.filterNot { it.equals(item.text, ignoreCase = true) })
        }
    }

    /**
     * The learned fix space should make for the word being typed, or null.
     * Only for a typo: a word the list or the personal dictionary knows is
     * typed as it is.
     */
    fun learnedFixForSpace(typed: String): String? {
        if (!learnsFixes || !composeWords || typed.isEmpty()) return null
        val dictionary = suggestions ?: return null
        val allowSwears = settings.suggestSwearWords
        return LearnedFixes.fixFor(
            typed = typed,
            memory = typingMemory,
            isWord = { dictionary.isKnown(it) || it.lowercase() in personalWords },
            blocked = { !dictionary.allows(it, null, allowSwears, personalWords, blockedWords) },
            personalSpelling = { fix -> PersonalDictionary.terms(personalRaw).firstOrNull { it.equals(fix, ignoreCase = true) } },
        )
    }

    /**
     * What sits in front of [typed] back to the last whitespace (`@`, `www.`):
     * from the keyboard's own token while it saw the whole word typed, else
     * from the last editor read. No editor read here.
     */
    fun tokenBefore(typed: String): String =
        keyboardState.token.takeIf { typed.isNotEmpty() && it.endsWith(typed) }?.dropLast(typed.length)
            ?: SuggestionEngine.beforeComposing(currentEditorText.value.before, typed).takeLastWhile { !it.isWhitespace() }

    fun switchLayout(forward: Boolean) {
        val next = KeyboardLanguages.next(activeLayout, enabledLayouts, forward) ?: return
        clearSwipe()
        corrector.undo = null
        tapTrace.clear()
        if (keyboardState.composing.isNotEmpty()) onCommand(KeyboardCommand.FinishComposing)
        keyboardState = keyboardState.copy(composing = "", lastWasSpace = false, capitalizeAfterSpace = false)
        // The old layout's letters must not answer the strip's dead zone
        // before the new keys have been laid out and recorded.
        keyBounds.clear()
        activeLayoutId = next.id
        onLayoutChanged(next.id)
    }

    // A blocked word, or a fix undone until unlearned, is never applied —
    // including by the short-word table when space beats the strip.
    val refusesFix: (String, String) -> Boolean = { typed, fix ->
        fix.lowercase() in blockedWords || typingMemory.isRejected(typed, fix)
    }

    fun handleKey(key: KeyboardKey) {
        blockedNotice = null
        if (key.type == KeyboardKeyType.DELETE) {
            handleDelete(0L)
            return
        }
        if (key.type == KeyboardKeyType.LANGUAGE) {
            switchLayout(forward = true)
            return
        }
        // Searching emoji: the letter keys type the query, not into the field.
        // An emoji picked from the results still goes to the field.
        val query = emojiQuery
        if (query != null && keyboardState.layer == KeyboardLayer.EMOJI && !key.id.startsWith("emoji-")) {
            // `?123` and `ABC` close the search and still go where they say,
            // through the ordinary path below.
            if (key.type == KeyboardKeyType.LAYER_SWITCH) {
                emojiQuery = null
            } else {
                when (key.type) {
                    KeyboardKeyType.CHARACTER -> emojiQuery = query + key.output.lowercase()
                    KeyboardKeyType.SPACE -> if (query.isNotEmpty() && !query.endsWith(" ")) emojiQuery = "$query "
                    KeyboardKeyType.RETURN -> emojiQuery = null
                    else -> Unit
                }
                return
            }
        }
        corrector.undo = null
        val tapX = tapSink[0]
        val tapY = tapSink[1]
        tapSink[0] = Float.NaN
        tapSink[1] = Float.NaN
        if (
            key.type == KeyboardKeyType.CHARACTER ||
            key.type == KeyboardKeyType.SPACE ||
            key.type == KeyboardKeyType.RETURN
        ) {
            clearSwipe()
        }
        if (key.type == KeyboardKeyType.CHARACTER) {
            swipeSeedShift = keyboardState.shift
        }
        // Space or `.,!?;:` after a typo corrects it: a fix the user taught
        // first, then the one the strip worked out for this word.
        val typed = keyboardState.composing
        val boundary = TypingCorrector.boundary(key)
            ?.takeUnless { key.type == KeyboardKeyType.SPACE && keyboardState.lastWasSpace }
        val fix = boundary?.let {
            TypingCorrector.correction(
                typed, it, learnedFixForSpace(typed), suggestionStrip, autocorrects, corrector.asserted,
                isPersonal = typed.lowercase() in personalWords,
                tokenBefore = tokenBefore(typed),
                refuses = refusesFix,
            )
        }
        if (fix != null) onCommand(KeyboardCommand.SetComposingText(fix))
        // `?123` finished the word; the `?` it was switched for still corrects it.
        val held = corrector.takeHeld(boundary)
        held?.let { (word, heldFix) -> onCommand(KeyboardCommand.ReplaceBeforeCursor(word.length, heldFix)) }
        if (key.type == KeyboardKeyType.LAYER_SWITCH) {
            corrector.hold(
                typed,
                TypingCorrector.correction(
                    typed, ",", learnedFixForSpace(typed), suggestionStrip, autocorrects, corrector.asserted,
                    isPersonal = typed.lowercase() in personalWords,
                    tokenBefore = tokenBefore(typed),
                    refuses = refusesFix,
                ),
            )
        }
        val text = currentEditorText.value
        val reduction = KeyboardReducer.press(
            state = keyboardState,
            key = key,
            nowMillis = SystemClock.uptimeMillis(),
            composeWords = composeWords,
            hasSelection = text.hasSelection || text.selected.any { it.isLetter() },
            autoCapitalize = settings.autoCapitalizeEnabled,
            doubleSpacePeriod = settings.doubleSpacePeriod,
        )
        keyboardState = reduction.state
        reduction.command?.let(onCommand)
        val corrected = if (fix != null) typed to fix else held
        if (corrected != null && boundary != null && !TypingCorrector.isApostrophe(boundary) && reduction.command == KeyboardCommand.CommitText(boundary)) {
            corrector.undo = AutocorrectUndo(
                typed = corrected.first,
                fixed = corrected.second,
                boundary = boundary,
                alternatives = suggestionStrip.words.takeIf { suggestionStrip.forWord == corrected.first }.orEmpty(),
            )
        }
        val composing = reduction.state.composing
        if (composing.isEmpty()) {
            tapTrace.clear()
        } else if (key.type == KeyboardKeyType.CHARACTER && composing.length == typed.length + 1) {
            tapTrace.record(composing, tapX, tapY)
        }
    }

    fun undoSwipeSeed() {
        val reduction = KeyboardReducer.undoLastCharacter(
            state = keyboardState,
            composeWords = composeWords,
            restoreShift = swipeSeedShift,
        )
        undoneSeedShift[0] = swipeSeedShift
        swipeSeedShift = null
        if (reduction.command == null && reduction.state == keyboardState) return
        keyboardState = reduction.state
        reduction.command?.let(onCommand)
        onKeyPreview(null)
    }

    fun commitLongPressVariant(text: String) {
        emojiQuery?.let { query ->
            if (keyboardState.layer == KeyboardLayer.EMOJI) {
                emojiQuery = query.dropLast(1) + text.lowercase()
                onKeyPreview(null)
                return
            }
        }
        val reduction = KeyboardReducer.replaceLastCharacter(
            state = keyboardState,
            replacement = text,
            composeWords = composeWords,
            restoreShift = swipeSeedShift,
            autoCapitalize = settings.autoCapitalizeEnabled,
        )
        swipeSeedShift = null
        keyboardState = reduction.state
        reduction.command?.let(onCommand)
        onKeyPreview(null)
    }

    fun applySwipe(matches: List<String>, similar: List<String>, trace: SwipeInput) {
        if (matches.isEmpty()) {
            // The letter the glide began on was taken back when it became a
            // glide. A path that matched no word must not leave nothing at
            // all: put that letter back, as the tap it began as, capital
            // included.
            val seed = trace.keys.take(1)
            val key = keyBounds.values
                .firstOrNull { (key, _) -> isLetterKey(key) && key.output.equals(seed, ignoreCase = true) }
                ?.first
                ?: return
            keyboardState = keyboardState.copy(
                shift = SwipeLayout.restoredShift(typedWith = trace.seedShift, now = keyboardState.shift),
            )
            handleKey(key)
            return
        }
        corrector.forget()
        tapTrace.clear()
        KeyboardChrome.swipePrefixCommand(keyboardState.composing)?.let(onCommand)
        val capitalize = keyboardState.shift != ShiftState.OFF
        fun cased(word: String) = if (capitalize) word.replaceFirstChar { it.uppercase() } else word
        val chosen = cased(matches.first())
        swipeWord = chosen
        swipeChoices = KeyboardChrome.swipeAlternatives(
            committed = chosen,
            swipeMatches = matches.map(::cased),
            similar = similar.map(::cased),
        )
        keyboardState = keyboardState.afterWordAndSpace(SystemClock.uptimeMillis()).copy(
            shift = if (keyboardState.shift == ShiftState.LOCKED) ShiftState.LOCKED else ShiftState.OFF,
        )
        onSuggestionPicked(chosen, false)
    }

    // Finished gestures, handed over rather than resolved in place.
    //
    // Matching a swipe walks the whole word list twice, and it used to do that
    // on the thread delivering the pointer events. The keyboard stopped reading
    // the screen for as long as it took, so a second swipe started during that
    // window went nowhere at all: no letters, no feedback, the gesture simply
    // swallowed. That is the "hidden cooldown" it felt like from the outside.
    //
    // A channel with one consumer keeps that work off this thread while still
    // applying results in the order the gestures were made, so swiping two
    // words in quick succession still writes them down in that order.
    val swipePaths = remember { Channel<SwipeInput>(Channel.UNLIMITED) }

    fun handleSwipe(input: SwipeInput) {
        val previous = SuggestionEngine.lastWord(currentEditorText.value.before).orEmpty()
        swipePaths.trySend(input.copy(previousWord = previous, seedShift = undoneSeedShift[0]))
        undoneSeedShift[0] = null
    }

    // Swiped words are held back like typed ones; read on the main thread
    // before each swipe is matched.
    val swipeGate by rememberUpdatedState(Triple(settings.suggestSwearWords, personalWords, blockedWords))

    // The consumer below outlives the composition that started it, so it has to
    // reach the current `applySwipe` rather than the one it closed over: that
    // one still holds the `onCommand` and `onSuggestionPicked` it was handed.
    val latestApplySwipe by rememberUpdatedState<(List<String>, List<String>, SwipeInput) -> Unit>(::applySwipe)

    LaunchedEffect(suggestions) {
        val dictionary = suggestions ?: return@LaunchedEffect
        for (trace in swipePaths) {
            val (allowSwears, personal, blocked) = swipeGate
            val resolved = withContext(Dispatchers.Default) {
                val abort = { !isActive }
                val matches = dictionary.swipe(
                    path = trace.keys,
                    shouldAbort = abort,
                    points = trace.points,
                    previousWord = trace.previousWord,
                    allowed = { word -> dictionary.allows(word, trace.previousWord, allowSwears, personal, blocked) },
                )
                // Strip after a swipe is the other same-path words, not
                // edit-distance cousins of the winner. Those cousins are
                // how a four-key "what" grew a nine-letter neighbour.
                Pair(matches, emptyList<String>())
            }
            latestApplySwipe(resolved.first, resolved.second, trace)
        }
    }

    // Callbacks with an identity that survives recomposition.
    //
    // Compose can only skip a child whose inputs are unchanged, and a local
    // function reference is a fresh object every time this composable runs. So
    // every keystroke handed all forty keys a new `onKey`, and all forty
    // rebuilt their modifier chain, semantics and label for it — even though a
    // letter changes nothing a key draws. `remember` with no keys pins the
    // identity; `rememberUpdatedState` keeps the body current.
    val latestKey by rememberUpdatedState<(KeyboardKey) -> Unit>(::handleKey)
    val latestDelete by rememberUpdatedState<(Long) -> Unit>(::handleDelete)
    val latestSwipe by rememberUpdatedState<(SwipeInput) -> Unit>(::handleSwipe)
    val latestUndoSwipe by rememberUpdatedState(::undoSwipeSeed)
    val latestLongPressVariant by rememberUpdatedState(::commitLongPressVariant)
    val latestCursorMove by rememberUpdatedState<(Int, Int) -> Unit> { positions, lines ->
        clearSwipe()
        corrector.forget()
        tapTrace.clear()
        keyboardState = keyboardState.copy(composing = "", lastWasSpace = false, token = "", lineStart = false)
        onCommand(KeyboardCommand.MoveCursor(positions, lines))
    }
    val latestEmojiUsed by rememberUpdatedState(onEmojiUsed)
    val onKeyStable = remember { { key: KeyboardKey -> latestKey(key) } }
    val onSwipeStable = remember { { input: SwipeInput -> latestSwipe(input) } }
    val onUndoSwipeStable = remember { { latestUndoSwipe() } }
    val onLongPressVariantStable = remember { { text: String -> latestLongPressVariant(text) } }
    val onCursorMoveStable = remember { { positions: Int, lines: Int -> latestCursorMove(positions, lines) } }
    val latestDeleteSlide by rememberUpdatedState<(Int) -> Unit>(::handleDeleteSlide)
    val onDeleteSlideStable = remember { { steps: Int -> latestDeleteSlide(steps) } }
    val latestSwitchLayout by rememberUpdatedState<(Boolean) -> Unit>(::switchLayout)
    val onLayoutSwipeStable = remember { { direction: Int -> latestSwitchLayout(direction > 0) } }
    // A tap low on the strip just after a key: the top-row letter under it.
    val latestDeadZone by rememberUpdatedState<(Float, Float) -> Boolean> { rootX, yFraction ->
        if (
            keyboardState.layer != KeyboardLayer.LETTERS ||
            !StripDeadZone.typesKey(SystemClock.uptimeMillis(), keyTouch.lastDownMs, keyTouch.pointersDown, yFraction)
        ) {
            false
        } else {
            val spans = keyBounds.values
                .filter { (key, _) -> isLetterKey(key) }
                .map { (key, rect) -> StripDeadZone.KeySpan(key to rect, rect.left, rect.right, rect.top) }
            val hit = StripDeadZone.topRowKey(rootX, spans)
            if (hit == null) {
                false
            } else {
                val (key, rect) = hit
                tapSink[0] = if (rect.width > 0f) (rootX - rect.center.x) / rect.width else Float.NaN
                tapSink[1] = -0.5f
                keyFeedback.play(key.type)
                handleKey(key)
                true
            }
        }
    }
    val onDeadZoneStable = remember { { rootX: Float, yFraction: Float -> latestDeadZone(rootX, yFraction) } }
    val latestSpaceLongPress by rememberUpdatedState(onSpaceLongPress)
    val onSpaceLongPressStable = remember { { latestSpaceLongPress() } }
    val onKeyHoldStable = remember {
        { key: KeyboardKey, heldMs: Long ->
            if (key.type == KeyboardKeyType.DELETE) latestDelete(heldMs)
        }
    }
    val onEmojiStable = remember {
        { glyph: String ->
            latestKey(KeyboardKey(id = "emoji-$glyph", label = glyph, output = glyph))
            latestEmojiUsed(glyph)
        }
    }
    val latestToneTarget by rememberUpdatedState<(String?) -> Unit> { toneTarget = it }
    val onEmojiHoldStable = remember { { glyph: String -> latestToneTarget(glyph) } }

    VocaPhoneTheme(dynamicColor = settings.dynamicColorEnabled, keyboard = true) {
        ReportKeyboardSurface(MaterialTheme.colorScheme.surfaceContainerLowest)
        Surface(
            color = MaterialTheme.colorScheme.surfaceContainerLowest,
            contentColor = MaterialTheme.colorScheme.onSurface,
        ) {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val widthDp = maxWidth.value.roundToInt()
                // One-handed keys are already narrow; splitting them too would not fit a thumb.
                val splitKeys = oneHandedShown == OneHandedMode.OFF &&
                    SplitKeyboardLayout.shouldSplit(settings.splitKeyboard, widthDp)
                val spacerFraction = SplitKeyboardLayout.spacerFraction(widthDp)
                val hostCoords = remember { arrayOfNulls<LayoutCoordinates>(1) }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .onGloballyPositioned { hostCoords[0] = it },
            ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 4.dp, bottom = KeyAreaBottom),
            ) {
                DictationBar(
                    state = dictationState,
                    editor = editor,
                    settings = settings,
                    barHeight = settings.keyboardHeight.dictationBarDp.dp,
                    isPreferenceWritePending = isPreferenceWritePending,
                    clipboard = stripClipboard.takeIf {
                        preferencePanel == null && keyboardState.layer != KeyboardLayer.EMOJI
                    },
                    writing = stripWriting.takeIf {
                        preferencePanel == null && keyboardState.layer != KeyboardLayer.EMOJI
                    },
                    writingChips = writingChipsVisible,
                    writingAutoFixVisible = writingAutoFixVisible,
                    onWritingBadge = {
                        preferencePanel = PreferencePanel.WRITING
                        onWritingCheckNow()
                    },
                    onWritingApply = onWritingApply,
                    onWritingUndoAutoFix = onWritingUndoAutoFix,
                    suggestions = stripSuggestions.takeIf {
                        preferencePanel == null && keyboardState.layer != KeyboardLayer.EMOJI
                    }.orEmpty(),
                    inline = stripInline.takeIf {
                        preferencePanel == null && keyboardState.layer != KeyboardLayer.EMOJI
                    }.orEmpty(),
                    stripAnimates = stripAnimates,
                    replacesSelection = replacesSelection,
                    onStripDeadZone = onDeadZoneStable,
                    onMicHoldStart = onMicHoldStart,
                    onMicHoldEnd = onMicHoldEnd,
                    onFavouriteLanguage = onFavouriteLanguage.takeIf {
                        preferencePanel == null && keyboardState.layer != KeyboardLayer.EMOJI
                    },
                    onMicSlideMenu = {
                        if (MicDictationControl.allowsMenu(dictationState.phase) && editor.dictationAllowed) {
                            preferencePanel = PreferencePanel.MENU
                        }
                    },
                    emojiCategory = emojiCategory.takeIf {
                        preferencePanel == null && keyboardState.layer == KeyboardLayer.EMOJI
                    },
                    hasEmojiRecents = settings.emojiRecents.isNotEmpty(),
                    asciiEmojiEnabled = settings.asciiEmojiEnabled,
                    onEmojiCategory = { emojiCategory = it },
                    onMicTap = onMicTap,
                    onMicLongPress = onMicLongPress,
                    onRetry = onRetry,
                    onInsertSaved = onInsertSaved,
                    menuOpen = preferencePanel == PreferencePanel.MENU,
                    panelTitle = when (preferencePanel) {
                        PreferencePanel.MENU -> "Keyboard"
                        PreferencePanel.LANGUAGE -> "Language"
                        PreferencePanel.STYLE -> "Style"
                        PreferencePanel.CLIPBOARD -> "Clipboard"
                        PreferencePanel.WRITING -> "Writing check"
                        PreferencePanel.EDIT -> "Text editing"
                        null -> null
                    },
                    panelActionLabel = if (
                        preferencePanel == PreferencePanel.CLIPBOARD &&
                            // Clear keeps pins, so with only pins there is nothing to clear.
                            settings.clipboardEntries.any { !it.pinned }
                    ) {
                        if (confirmingClipboardClear) "Clear all?" else "Clear"
                    } else {
                        null
                    },
                    panelActionDestructive = true,
                    onPanelAction = {
                        if (confirmingClipboardClear) {
                            confirmingClipboardClear = false
                            onClearClipboardHistory()
                        } else {
                            confirmingClipboardClear = true
                        }
                    },
                    onClosePanel = { preferencePanel = null },
                    onMenuTap = {
                        preferencePanel = if (preferencePanel == PreferencePanel.MENU) {
                            null
                        } else {
                            PreferencePanel.MENU
                        }
                    },
                    onPaste = { onPasteClipboard(clipboardChip?.fullText.orEmpty()) },
                    onDismissClipboard = onDismissClipboard,
                    onSuggestionLongPress = ::blockSuggestion,
                    blockedNotice = blockedNotice.takeIf {
                        preferencePanel == null && keyboardState.layer != KeyboardLayer.EMOJI
                    },
                    onUndoBlock = {
                        blockedNotice?.let(onUnblockSuggestion)
                        blockedNotice = null
                    },
                    onSuggestion = onSuggestion@{ item ->
                        if (handleAssistPick(item)) return@onSuggestion
                        corrector.undo = null
                        tapTrace.clear()
                        if (item.isEmoji) {
                            clearSwipe()
                            keyboardState = keyboardState.copy(
                                composing = "",
                                lastWasSpace = false,
                            )
                            onEmojiSuggestion(item.text)
                        } else if (item.savesWord) {
                            savedThisSession = savedThisSession + item.text
                            onSaveToDictionary(item.text)
                            if (keyboardState.composing.isNotEmpty()) {
                                clearSwipe()
                                keyboardState = keyboardState.afterWordAndSpace(SystemClock.uptimeMillis())
                                onSuggestionPicked(item.text, false)
                            }
                        } else {
                            val replace = KeyboardChrome.suggestionReplacesWord(
                                composing = keyboardState.composing,
                                swipeChoicesActive = swipeReplacesWord,
                                stripReplacesWord = suggestionStrip.replacesWord,
                            )
                            // A correction picked for a typed word is remembered;
                            // the same fix twice, and it is made by space.
                            val typedWord = when {
                                keyboardState.composing.isNotEmpty() -> keyboardState.composing
                                replace && !swipeReplacesWord ->
                                    SuggestionEngine.wordSpan(editorText.before, editorText.after)?.word
                                else -> null
                            }
                            if (
                                learnsFixes && composeWords && typedWord != null &&
                                LearnedFixes.isCorrection(typedWord, item.text) &&
                                suggestions?.isHeldBack(item.text, settings.suggestSwearWords, personalWords) != true
                            ) {
                                onLearnPick(typedWord, item.text)
                            }
                            swipeChoices = emptyList()
                            swipeWord = if (replace) item.text else null
                            keyboardState = keyboardState.afterWordAndSpace(SystemClock.uptimeMillis())
                            onSuggestionPicked(item.text, replace)
                        }
                    },
                )
                Spacer(Modifier.height(KeyAreaTop))
                OneHandedFrame(
                    mode = oneHandedShown,
                    height = keyAreaHeight,
                    onSwitchSide = { setOneHanded(OneHandedLayout.otherSide(oneHandedMode)) },
                    onExpand = { setOneHanded(OneHandedMode.OFF) },
                ) {
                when (preferencePanel) {
                    PreferencePanel.MENU -> ToolbarMenuPanel(
                        clipboardOn = settings.clipboardHistoryEnabled && !editor.sensitive,
                        height = keyAreaHeight,
                        onLanguage = { preferencePanel = PreferencePanel.LANGUAGE },
                        onStyle = { preferencePanel = PreferencePanel.STYLE },
                        onClipboard = { preferencePanel = PreferencePanel.CLIPBOARD },
                        onEdit = { preferencePanel = PreferencePanel.EDIT },
                        oneHandedTile = if (oneHandedAvailable) {
                            MenuTile(
                                if (oneHandedMode == OneHandedMode.OFF) "One-handed" else "Full width",
                                R.drawable.ic_one_handed,
                            ) {
                                preferencePanel = null
                                setOneHanded(OneHandedLayout.toggled(oneHandedMode))
                            }
                        } else {
                            null
                        },
                        onOpenSettings = { page ->
                            preferencePanel = null
                            onOpenSettings(page)
                        },
                        onClose = { preferencePanel = null },
                    )
                    PreferencePanel.CLIPBOARD -> ClipboardHistoryPanel(
                        items = settings.clipboardEntries,
                        height = keyAreaHeight,
                        enabled = !isPreferenceWritePending,
                        onPaste = { text ->
                            preferencePanel = null
                            onPasteClipboard(text)
                        },
                        onRemove = onRemoveClipboardHistory,
                        onPin = onPinClipboardHistory,
                        onClose = { preferencePanel = null },
                    )
                    PreferencePanel.LANGUAGE -> LanguagePreferencePanel(
                        settings = settings,
                        height = keyAreaHeight,
                        enabled = !isPreferenceWritePending,
                        onSelected = { language ->
                            preferencePanel = null
                            onLanguageSelected(language)
                        },
                        onClose = { preferencePanel = null },
                    )
                    PreferencePanel.WRITING -> WritingCheckPanel(
                        state = writing ?: WritingStripState(report = null, checking = false),
                        height = keyAreaHeight,
                        onApply = onWritingApply,
                        onDismiss = onWritingDismiss,
                        onAddWord = onWritingAddWord,
                        onAcceptAll = onWritingAcceptAll,
                        onRecheck = onWritingRecheck,
                        onOpenApp = {
                            preferencePanel = null
                            onWritingOpenApp()
                        },
                    )
                    PreferencePanel.EDIT -> TextEditingPanel(
                        height = keyAreaHeight,
                        hapticsOn = { keyFeedback.hapticsOn },
                        onEdit = { action, selecting ->
                            clearSwipe()
                            corrector.undo = null
                            tapTrace.clear()
                            keyboardState = keyboardState.copy(composing = "", lastWasSpace = false)
                            onCommand(KeyboardCommand.EditText(action, selecting))
                        },
                        onDelete = {
                            keyboardState = keyboardState.copy(composing = "", lastWasSpace = false)
                            onCommand(KeyboardCommand.DeleteBackward)
                        },
                        onClose = { preferencePanel = null },
                    )
                    PreferencePanel.STYLE -> StylePreferencePanel(
                        global = settings.style,
                        target = styleTarget,
                        appStyle = AppStyles.overrideFor(settings.appStyles, styleTarget?.packageName)?.style,
                        height = keyAreaHeight,
                        enabled = !isPreferenceWritePending,
                        onSelected = { style ->
                            preferencePanel = null
                            onStyleSelected(style)
                        },
                        onAppSelected = { style ->
                            preferencePanel = null
                            onAppStyleSelected(style)
                        },
                        onClose = { preferencePanel = null },
                    )
                    null -> if (keyboardState.layer == KeyboardLayer.EMOJI && emojiQuery != null) {
                        EmojiSearchPanel(
                            height = keyAreaHeight,
                            query = emojiQuery.orEmpty(),
                            results = emojiResults,
                            tones = emojiTones,
                            skinTone = skinTone,
                            editor = editor,
                            feedback = keyFeedback,
                            onEmoji = onEmojiStable,
                            onKey = onKeyStable,
                            onKeyHold = onKeyHoldStable,
                            onCursorMove = onCursorMoveStable,
                            onPreview = onKeyPreview,
                            onLongPressVariant = onLongPressVariantStable,
                            onClose = { emojiQuery = null },
                        )
                    } else if (keyboardState.layer == KeyboardLayer.EMOJI) {
                        EmojiLayer(
                            tones = emojiTones,
                            skinTone = skinTone,
                            toneTarget = toneTarget,
                            onEmojiHold = onEmojiHoldStable,
                            onTonePicked = { base, tone ->
                                toneTarget = null
                                skinTone = tone
                                onEmojiSkinTone(tone)
                                onEmojiStable(emojiTones.applied(base, tone))
                            },
                            onToneDismiss = { toneTarget = null },
                            onSearch = { emojiQuery = "" },
                            height = keyAreaHeight,
                            keyHeight = keyHeight,
                            editor = editor,
                            shift = keyboardState.shift,
                            layer = keyboardState.layer,
                            catalog = emojiCatalog,
                            recents = settings.emojiRecents,
                            category = emojiCategory,
                            split = splitKeys,
                            spacerFraction = spacerFraction,
                            numberRow = settings.numberRowEnabled,
                            feedback = keyFeedback,
                            onDeleteSlide = onDeleteSlideStable,
                            onEmoji = onEmojiStable,
                            onKey = onKeyStable,
                            onKeyHold = onKeyHoldStable,
                            onCursorMove = onCursorMoveStable,
                            onSpaceLongPress = onSpaceLongPressStable,
                            onPreview = onKeyPreview,
                            onLongPressVariant = onLongPressVariantStable,
                        )
                    } else {
                        val rows = remember(
                            keyboardState.layer,
                            editor.returnKey,
                            editor.leadingPunctuation,
                            settings.numberRowEnabled,
                            editor.initialLayer,
                            editor.padKind,
                            activeLayout.id,
                            layoutSwitchable,
                        ) {
                            KeyboardLayouts.rows(
                                keyboardState.layer,
                                editor,
                                numberRow = settings.numberRowEnabled,
                                layout = activeLayout,
                                languageKey = layoutSwitchable,
                            )
                        }
                        val fittedKeyHeight = if (rows.size <= 1) {
                            keyHeight
                        } else {
                            ((keyAreaHeight - RowGap * (rows.size - 1)) / rows.size)
                                .coerceAtLeast(36.dp)
                        }
                        KeyboardRows(
                            rows = rows,
                            shift = keyboardState.shift,
                            layer = keyboardState.layer,
                            returnKey = editor.returnKey,
                            keyHeight = fittedKeyHeight,
                            // On ?123 the symbols these hint at are the row
                            // right underneath, so the marks are only noise.
                            numberKeyHints = settings.numberKeyHintsEnabled &&
                                keyboardState.layer == KeyboardLayer.LETTERS,
                            longPressSymbols = settings.longPressSymbolsEnabled,
                            quickAccents = settings.quickAccentsEnabled,
                            numberRow = settings.numberRowEnabled,
                            keyBounds = keyBounds,
                            // The strip under the bar and the margin under
                            // the bottom row type the row beside them.
                            touchAbove = KeyAreaTop,
                            touchBelow = KeyAreaBottom,
                            touchClock = keyTouch,
                            tapSink = tapSink,
                            feedback = keyFeedback,
                            onDeleteSlide = onDeleteSlideStable,
                            split = splitKeys,
                            spacerFraction = spacerFraction,
                            swipeEnabled = settings.swipeTypingEnabled &&
                                editor.swipeAllowed &&
                                isEnglishLayout &&
                                keyboardState.layer == KeyboardLayer.LETTERS,
                            layout = activeLayout,
                            onLayoutSwipe = onLayoutSwipeStable,
                            onSwipe = onSwipeStable,
                            onSwipeSeedUndo = onUndoSwipeStable,
                            onLongPressVariant = onLongPressVariantStable,
                            onPreview = onKeyPreview,
                            onKey = onKeyStable,
                            onKeyHold = onKeyHoldStable,
                            onCursorMove = onCursorMoveStable,
                            onSpaceLongPress = onSpaceLongPressStable,
                        )
                    }
                }
                }
            }
            KeyPreviewLayer(preview = keyPreview, hostCoords = hostCoords)
            }
            }
        }
    }
}

private val RowGap = KeyCell.ROW_GAP_DP.dp
private val KeyCorner = RoundedCornerShape(7.dp)

/** Between the bar and the top row, and under the bottom row. */
private val KeyAreaTop = 4.dp
private val KeyAreaBottom = 6.dp
private val PreviewCorner = RoundedCornerShape(9.dp)

/** How far a pressed key goes toward its label's colour. */
private const val PRESSED_TINT = 0.14f

/** How long the key balloon stays after the finger lifts. */
private const val KEY_PREVIEW_LINGER_MS = 70L

private data class KeyPreview(
    val label: String,
    val windowX: Float,
    val windowY: Float,
    val accents: List<String> = emptyList(),
    val accentIndex: Int = -1,
)

@Composable
private fun KeyPreviewLayer(
    preview: MutableState<KeyPreview?>,
    hostCoords: Array<LayoutCoordinates?>,
) {
    val density = LocalDensity.current
    val current = preview.value ?: return
    val host = hostCoords[0] ?: return
    val local = host.windowToLocal(Offset(current.windowX, current.windowY))
    val balloonHeightPx = with(density) { 52.dp.roundToPx() }
    val simpleWidthPx = with(density) { 42.dp.roundToPx() }
    val cellPx = with(density) { AccentPicker.CELL_DP.dp.toPx() }
    val accent = current.accentIndex >= 0 && current.accents.isNotEmpty()
    val leftPx = if (accent) {
        AccentPicker.rowLeft(
            centerX = local.x,
            count = current.accents.size,
            cellPx = cellPx,
            parentWidth = host.size.width.toFloat(),
        )
    } else {
        local.x - simpleWidthPx / 2f
    }
    Box(
        modifier = Modifier.absoluteOffset {
            IntOffset(
                x = leftPx.roundToInt(),
                y = (local.y - balloonHeightPx - with(density) { 8.dp.roundToPx() }).roundToInt(),
            )
        },
    ) {
        if (accent) {
            Row(
                modifier = Modifier
                    .clip(PreviewCorner)
                    .background(MaterialTheme.colorScheme.surfaceContainerHighest)
                    .border(0.5.dp, MaterialTheme.colorScheme.outlineVariant, PreviewCorner)
                    .padding(vertical = 4.dp),
            ) {
                current.accents.forEachIndexed { index, glyph ->
                    Box(
                        modifier = Modifier
                            .width(AccentPicker.CELL_DP.dp)
                            .clip(RoundedCornerShape(6.dp))
                            .background(
                                if (index == current.accentIndex) {
                                    MaterialTheme.colorScheme.primaryContainer
                                } else {
                                    Color.Transparent
                                },
                            )
                            .padding(vertical = 6.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            glyph,
                            fontSize = 20.sp,
                            color = MaterialTheme.colorScheme.onSurface,
                        )
                    }
                }
            }
        } else {
            Box(
                modifier = Modifier
                    .size(width = 42.dp, height = 52.dp)
                    .clip(PreviewCorner)
                    .background(MaterialTheme.colorScheme.surfaceContainerHighest)
                    // The balloon is the key's colour and rises over keys of
                    // the same colour: a hairline keeps its edge.
                    .border(0.5.dp, MaterialTheme.colorScheme.outlineVariant, PreviewCorner),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    current.label,
                    fontSize = 27.sp,
                    color = MaterialTheme.colorScheme.onSurface,
                )
            }
        }
    }
}

@Composable
private fun SwipeTrailLayer(
    modifier: Modifier,
    points: SnapshotStateList<Offset>,
    color: Color,
) {
    val path = remember { Path() }
    if (points.size < 2) return
    Canvas(modifier) {
        path.rewind()
        path.moveTo(points[0].x, points[0].y)
        for (index in 1 until points.size) {
            path.lineTo(points[index].x, points[index].y)
        }
        drawPath(
            path = path,
            color = color,
            style = Stroke(width = 5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
        )
    }
}

/** Material 3 icon-button minimum. Fits Compact's 48 dp dictation bar. */
// Fits Gboard's 44 dp bar with a little air; it was 48 in a 52 dp bar.
private val ToolbarControlSize = 40.dp

/** Material's minimum touch target, for controls drawn smaller than it. */
private val MinimumTouchTarget = 48.dp

/** How long "Clear all?" waits for the second tap before going back to "Clear". */
private const val CLIPBOARD_CLEAR_CONFIRM_MILLIS = 4_000L

/** How long "“word” won't be suggested · Undo" stays, unless a key comes first. */
private const val BLOCKED_NOTICE_MILLIS = 4_000L

/** Suggestion-strip slot for a clipboard chip. Short clips pad out; long ones ellipsize. */
private val ClipboardChipMinWidth = 148.dp
private val ClipboardChipMaxWidth = 220.dp
private val ClipboardChipHeight = 32.dp

@Composable
private fun DictationBar(
    state: DictationState,
    editor: KeyboardEditorConfig,
    settings: VocaPhoneSettings,
    barHeight: Dp,
    isPreferenceWritePending: Boolean,
    clipboard: ClipboardChip?,
    writing: WritingStripState? = null,
    writingChips: Boolean = false,
    writingAutoFixVisible: Boolean = false,
    onWritingBadge: () -> Unit = {},
    onWritingApply: (WritingSuggestion) -> Unit = {},
    onWritingUndoAutoFix: () -> Unit = {},
    suggestions: List<SuggestionItem>,
    emojiCategory: EmojiCategory?,
    hasEmojiRecents: Boolean,
    asciiEmojiEnabled: Boolean,
    onEmojiCategory: (EmojiCategory) -> Unit,
    onMicTap: () -> Unit,
    onMicLongPress: () -> Unit,
    onRetry: () -> Unit,
    onInsertSaved: () -> Unit,
    menuOpen: Boolean,
    panelTitle: String? = null,
    panelActionLabel: String? = null,
    panelActionDestructive: Boolean = false,
    onPanelAction: () -> Unit = {},
    onClosePanel: () -> Unit = {},
    onMenuTap: () -> Unit,
    onPaste: () -> Unit,
    onDismissClipboard: () -> Unit,
    onSuggestion: (SuggestionItem) -> Unit,
    onSuggestionLongPress: (SuggestionItem) -> Unit = {},
    blockedNotice: String? = null,
    onUndoBlock: () -> Unit = {},
    inline: List<View> = emptyList(),
    stripAnimates: Boolean = false,
    replacesSelection: Boolean = false,
    onStripDeadZone: (rootX: Float, yFraction: Float) -> Boolean = { _, _ -> false },
    onMicHoldStart: () -> Unit = {},
    onMicHoldEnd: () -> Unit = {},
    onMicSlideMenu: (() -> Unit)? = null,
    onFavouriteLanguage: (() -> Unit)? = null,
) {
    val view = LocalView.current
    val idle = state.phase == DictationPhase.IDLE
    val menuEnabled = MicDictationControl.allowsMenu(state.phase)
    val status = when {
        editor.sensitive -> "Private field"
        !editor.dictationAllowed -> "Typing only"
        else -> DictationBarCopy.status(state, formatDuration(state.recordedMillis))
    }
    val detail = when {
        editor.sensitive -> "Dictation is off here"
        !editor.dictationAllowed -> "Dictation is available in text fields"
        // Said while it can still be stopped: the transcript will go over
        // the selected text, if that selection is still there when it lands.
        replacesSelection && state.phase == DictationPhase.LISTENING -> REPLACES_SELECTION
        else -> DictationBarCopy.detail(
            state,
            idleDetail = "",
            busyDetail = "You can keep typing while VocaPhone works",
        )
    }
    val barAction = DictationBarCopy.action(state).takeIf { editor.dictationAllowed && panelTitle == null }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(barHeight)
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        // The menu is disabled while dictation runs, so its slot carries the
        // discard X instead: the leading edge, as on iOS, and across the strip
        // from Stop so a tap reaching for Stop cannot discard.
        if (MicDictationControl.showsSeparateCancel(state.phase)) {
            DictationCancelButton(onClick = onMicLongPress)
        } else {
            // Bare icon until the menu is open: a filled disc on both ends of the
            // strip framed the suggestions like a toolbar rather than a keyboard.
            Box(
                modifier = Modifier
                    .size(ToolbarControlSize)
                    .clip(CircleShape)
                    .background(
                        if (menuOpen) {
                            MaterialTheme.colorScheme.surfaceContainerHigh
                        } else {
                            Color.Transparent
                        },
                    )
                    .semantics {
                        role = Role.Button
                        // The only way to close the tile menu now (#299), so
                        // TalkBack needs an action, not just the raw tap below.
                        contentDescription = if (menuOpen) "Close keyboard menu" else "Keyboard menu"
                        if (!menuEnabled) {
                            disabled()
                        } else {
                            onClick {
                                onMenuTap()
                                true
                            }
                        }
                    }
                    .pointerInput(menuEnabled, menuOpen) {
                        if (!menuEnabled) return@pointerInput
                        detectTapGestures(
                            onTap = {
                                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                                onMenuTap()
                            },
                        )
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_keyboard_menu),
                    contentDescription = null,
                    modifier = Modifier.size(20.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(
                        alpha = if (menuEnabled) 1f else 0.38f,
                    ),
                )
            }
        }

        Row(
            modifier = Modifier.weight(1f),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            // Grammarly's "G": always first, so it never jumps as the strip changes.
            if (writing != null && panelTitle == null && idle && emojiCategory == null) {
                WritingBadge(state = writing, onClick = onWritingBadge)
            }
            val writingChipList = writing?.report?.chips.orEmpty()
            when {
                panelTitle != null -> {
                    Text(
                        text = panelTitle,
                        modifier = Modifier
                            .weight(1f)
                            .padding(start = 8.dp),
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                !idle -> DictationStatus(
                    state = state,
                    status = status,
                    detail = detail,
                    modifier = Modifier.weight(1f),
                )
                emojiCategory != null -> EmojiCategoryRow(
                    selected = emojiCategory,
                    hasRecents = hasEmojiRecents,
                    asciiEmojiEnabled = asciiEmojiEnabled,
                    onSelect = onEmojiCategory,
                    modifier = Modifier.weight(1f),
                )
                // Answers the long press just made, so it outranks the rest.
                blockedNotice != null -> BlockedSuggestionNotice(word = blockedNotice, onUndo = onUndoBlock)
                // Ahead of the predictions: they are about what was just
                // written, and show only between words, when a prediction is
                // the least of what the strip could say.
                writing?.autoFixed != null && writingAutoFixVisible -> AutoFixNotice(
                    label = writing.autoFixed,
                    onUndo = onWritingUndoAutoFix,
                )
                // One fix, nearest the cursor, then the words as usual.
                writingChips && writingChipList.isNotEmpty() -> {
                    WritingFixChip(suggestion = writingChipList.first(), onApply = onWritingApply)
                    if (suggestions.isNotEmpty()) {
                        // Two words beside the fix: three left each too narrow to read.
                        SuggestionStripRow(suggestions = suggestions.take(2), onSuggestion = onSuggestion, onLongPress = onSuggestionLongPress)
                    } else {
                        Spacer(Modifier.weight(1f))
                    }
                }
                inline.isNotEmpty() -> InlineSuggestionRow(views = inline)
                suggestions.isNotEmpty() -> StripDeadZoneBox(
                    onDeadZone = onStripDeadZone,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxHeight(),
                ) {
                    // Cross-faded once the keyboard has been up for a frame
                    // (stripAnimates); before that a change simply lands.
                    Crossfade(
                        targetState = suggestions,
                        animationSpec = if (stripAnimates) tween(STRIP_FADE_MS) else snap(),
                        label = "strip",
                    ) { shown ->
                        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
                            SuggestionStripRow(suggestions = shown, onSuggestion = onSuggestion, onLongPress = onSuggestionLongPress)
                        }
                    }
                }
                clipboard != null -> {
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight(),
                        contentAlignment = Alignment.Center,
                    ) {
                        ClipboardChipButton(
                            preview = clipboard.preview,
                            imagePath = clipboard.imagePath,
                            onClick = onPaste,
                            onLongClick = onDismissClipboard,
                        )
                    }
                }
                // Last, not first. This note used to take the whole strip in
                // every field without dictation, which hid the emoji tabs
                // (no way to change category) and the clipboard chip in
                // number fields, where pasting a copied code is the point.
                !editor.dictationAllowed -> Text(
                    text = if (editor.sensitive) "Private field · dictation off" else "Typing only",
                    modifier = Modifier.weight(1f),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.labelMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                )
                else -> Spacer(Modifier.weight(1f))
            }
        }

        if (panelActionLabel != null) {
            TextButton(
                onClick = {
                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onPanelAction()
                },
                enabled = !isPreferenceWritePending,
                colors = ButtonDefaults.textButtonColors(
                    contentColor = if (panelActionDestructive) {
                        MaterialTheme.colorScheme.error
                    } else {
                        MaterialTheme.colorScheme.primary
                    },
                ),
                contentPadding = PaddingValues(horizontal = 8.dp),
            ) {
                Text(
                    panelActionLabel,
                    style = MaterialTheme.typography.labelLarge,
                    maxLines = 1,
                )
            }
        }
        // The tile menu closes from the menu button that opened it (#299). A
        // grey X beside the mic read as part of the mic, and in the same spot
        // as the red discard X a dictation shows. The pickers the menu opens
        // keep theirs: the menu button there goes back to the tiles.
        if (panelTitle != null && !menuOpen) {
            ToolbarCloseButton(onClick = onClosePanel)
        }
        // The language switch (#422): beside the mic, so it is one tap away
        // while typing as well as in the empty strip, and only while nothing
        // is being recorded -- a switch mid-dictation would change nothing.
        if (
            onFavouriteLanguage != null && idle && barAction == null && panelTitle == null &&
            editor.dictationAllowed &&
            FavouriteLanguages.isShown(settings.favouriteLanguages, settings.localTranscriptionEnabled)
        ) {
            FavouriteLanguageButton(
                settings = settings,
                enabled = !isPreferenceWritePending,
                onClick = onFavouriteLanguage,
            )
        }
        if (barAction != null) {
            DictationActionButton(
                action = barAction,
                enabled = !isPreferenceWritePending,
                onClick = if (barAction == DictationBarAction.RETRY) onRetry else onInsertSaved,
            )
        }
        MicButton(
            state = state,
            enabled = editor.dictationAllowed && !isPreferenceWritePending,
            onClick = onMicTap,
            onLongPress = onMicLongPress,
            onHoldStart = onMicHoldStart,
            onHoldEnd = onMicHoldEnd,
            onSlideMenu = onMicSlideMenu.takeIf { menuEnabled && panelTitle == null },
        )
    }
}

private const val REPLACES_SELECTION = "Replaces selection"

/** Strip changes fade this long, once the keyboard is settled on screen. */
private const val STRIP_FADE_MS = 120

/**
 * The strip's dead zone ([StripDeadZone]): a tap on its lower half just after
 * a key, while [onDeadZone] says it typed the key under it, is consumed before
 * the chip under it sees it. Anything else passes through untouched.
 */
@Composable
private fun StripDeadZoneBox(
    onDeadZone: (rootX: Float, yFraction: Float) -> Boolean,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val coords = remember { arrayOfNulls<LayoutCoordinates>(1) }
    val currentOnDeadZone by rememberUpdatedState(onDeadZone)
    Box(
        modifier = modifier
            .onGloballyPositioned { coords[0] = it }
            .pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    val layout = coords[0] ?: return@awaitEachGesture
                    val yFraction = if (size.height > 0) down.position.y / size.height else 0f
                    val rootX = layout.localToRoot(down.position).x
                    if (!currentOnDeadZone(rootX, yFraction)) return@awaitEachGesture
                    down.consume()
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        event.changes.forEach { it.consume() }
                        if (event.changes.none { it.pressed }) break
                    }
                }
            },
    ) {
        content()
    }
}

/** Autofill's own chips (passwords, one-time codes), drawn by the autofill service. */
@Composable
private fun RowScope.InlineSuggestionRow(views: List<View>) {
    Row(
        modifier = Modifier
            .weight(1f)
            .fillMaxHeight()
            .horizontalScroll(rememberScrollState()),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        views.forEach { inlineView ->
            key(inlineView) {
                AndroidView(
                    factory = {
                        (inlineView.parent as? ViewGroup)?.removeView(inlineView)
                        inlineView
                    },
                )
            }
        }
    }
}

/**
 * The status in the middle of the bar while dictation is doing something.
 *
 * The whole status is one node for TalkBack, labelled with the phase alone
 * and announced as a polite live region only when that changes. The timer and
 * partial transcript under it were a live region of their own, and so was the
 * suggestion strip beside them: TalkBack read them out over the person
 * speaking, about once a second.
 */
@Composable
private fun DictationStatus(
    state: DictationState,
    status: String,
    detail: String,
    modifier: Modifier = Modifier,
    announcement: String = DictationBarCopy.announcement(state) ?: status,
) {
    Box(
        modifier = modifier
            .fillMaxHeight()
            .clearAndSetSemantics {
                contentDescription = announcement
                liveRegion = LiveRegionMode.Polite
            },
        contentAlignment = Alignment.Center,
    ) {
        if (state.isRecording) {
            Waveform(
                level = state.level,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(34.dp),
                alpha = 0.34f,
                bars = 13,
            )
        }
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                text = status,
                modifier = Modifier.fillMaxWidth(),
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
            )
            if (detail.isNotEmpty()) {
                Text(
                    text = detail,
                    modifier = Modifier.fillMaxWidth(),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.labelSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

/**
 * The current dictation language as a code ("EN"), on a small pill. A tap
 * moves to the next favourite language and its model; see [FavouriteLanguages].
 */
@Composable
private fun FavouriteLanguageButton(
    settings: VocaPhoneSettings,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val view = LocalView.current
    val language = settings.effectiveLanguage
    val favourites = settings.favouriteLanguages
    val current = FavouriteLanguages.currentIndex(favourites, language.wireValue, settings.localModelId)
    val upcoming = favourites[(current + 1) % favourites.size]
    val upcomingName = TranscriptionLanguage.fromWire(upcoming.language).displayName
    Surface(
        onClick = {
            view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            onClick()
        },
        enabled = enabled,
        modifier = Modifier
            .heightIn(min = 32.dp)
            .widthIn(min = 40.dp)
            .semantics {
                contentDescription = "Dictation language ${language.displayName}. Switch to $upcomingName"
            },
        shape = RoundedCornerShape(8.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp)) {
            Text(
                text = FavouriteLanguages.label(language.wireValue),
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
            )
        }
    }
}

/** Retry or Insert, beside the mic. */
@Composable
private fun DictationActionButton(
    action: DictationBarAction,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val view = LocalView.current
    TextButton(
        onClick = {
            view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            onClick()
        },
        enabled = enabled,
        contentPadding = PaddingValues(horizontal = 8.dp),
    ) {
        Text(action.label, style = MaterialTheme.typography.labelLarge, maxLines = 1)
    }
}

@Composable
internal fun VoiceShortcutListeningChrome(
    dictationState: DictationState,
    editor: KeyboardEditorConfig,
    settings: VocaPhoneSettings,
    isPreferenceWritePending: Boolean,
    rejectGuidance: Boolean = false,
    onMicTap: () -> Unit,
    onMicLongPress: () -> Unit,
    onRetry: () -> Unit = {},
    onInsertSaved: () -> Unit = {},
    onReadyToListen: () -> Unit = {},
    onMicHoldStart: () -> Unit = {},
    onMicHoldEnd: () -> Unit = {},
) {
    LaunchedEffect(Unit) { onReadyToListen() }
    VocaPhoneTheme(dynamicColor = settings.dynamicColorEnabled, keyboard = true) {
        ReportKeyboardSurface(MaterialTheme.colorScheme.surfaceContainerLowest)
        Surface(
            color = MaterialTheme.colorScheme.surfaceContainerLowest,
            contentColor = MaterialTheme.colorScheme.onSurface,
        ) {
            VoiceShortcutListeningBar(
                state = dictationState,
                editor = editor,
                barHeight = settings.keyboardHeight.dictationBarDp.dp,
                isPreferenceWritePending = isPreferenceWritePending,
                rejectGuidance = rejectGuidance,
                onMicTap = onMicTap,
                onMicLongPress = onMicLongPress,
                onRetry = onRetry,
                onInsertSaved = onInsertSaved,
                onMicHoldStart = onMicHoldStart,
                onMicHoldEnd = onMicHoldEnd,
            )
        }
    }
}

@Composable
private fun VoiceShortcutListeningBar(
    state: DictationState,
    editor: KeyboardEditorConfig,
    barHeight: Dp,
    isPreferenceWritePending: Boolean,
    rejectGuidance: Boolean = false,
    onMicTap: () -> Unit,
    onMicLongPress: () -> Unit,
    onRetry: () -> Unit,
    onInsertSaved: () -> Unit,
    onMicHoldStart: () -> Unit = {},
    onMicHoldEnd: () -> Unit = {},
) {
    val status = when {
        rejectGuidance -> "Voice shortcut"
        editor.sensitive -> "Private field"
        !editor.dictationAllowed -> "Typing only"
        else -> DictationBarCopy.status(state, formatDuration(state.recordedMillis))
    }
    val detail = when {
        rejectGuidance -> VoiceShortcutIme.REJECTED_HANDBACK_GUIDANCE
        editor.sensitive -> "Dictation is off here"
        !editor.dictationAllowed -> "Dictation is available in text fields"
        else -> DictationBarCopy.detail(state, idleDetail = "Voice input", busyDetail = "")
    }
    val barAction = DictationBarCopy.action(state).takeIf { editor.dictationAllowed && !rejectGuidance }
    val announcement = DictationBarCopy.shortcutAnnouncement(
        state = state,
        status = status,
        detail = detail,
        guidance = rejectGuidance || editor.sensitive || !editor.dictationAllowed,
    )

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 4.dp, bottom = 6.dp)
            .height(barHeight)
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        // Leading, opposite Stop, matching the keyboard toolbar. The spacer
        // keeps the status centred over the bar when there is nothing to cancel.
        if (MicDictationControl.showsSeparateCancel(state.phase)) {
            DictationCancelButton(onClick = onMicLongPress)
        } else {
            Spacer(Modifier.size(ToolbarControlSize))
        }
        DictationStatus(
            state = state,
            status = status,
            detail = detail,
            modifier = Modifier.weight(1f),
            announcement = announcement,
        )
        if (barAction != null) {
            DictationActionButton(
                action = barAction,
                enabled = !isPreferenceWritePending,
                onClick = if (barAction == DictationBarAction.RETRY) onRetry else onInsertSaved,
            )
        }
        MicButton(
            state = state,
            enabled = editor.dictationAllowed && !isPreferenceWritePending,
            onClick = onMicTap,
            onLongPress = onMicLongPress,
            onHoldStart = onMicHoldStart,
            onHoldEnd = onMicHoldEnd,
        )
    }
}

@Composable
private fun ToolbarIconButton(
    contentDescription: String,
    onClick: () -> Unit,
    active: Boolean = false,
    enabled: Boolean = true,
    content: @Composable () -> Unit,
) {
    Surface(
        modifier = Modifier
            .size(ToolbarControlSize)
            .semantics {
                role = Role.Button
                this.contentDescription = contentDescription
                if (!enabled) disabled()
            },
        shape = CircleShape,
        color = if (active) {
            MaterialTheme.colorScheme.primaryContainer
        } else {
            MaterialTheme.colorScheme.surfaceContainerHigh
        },
        enabled = enabled,
        onClick = onClick,
    ) {
        Box(contentAlignment = Alignment.Center) { content() }
    }
}

@Composable
private fun SelectedMark() {
    Text(
        text = "✓",
        color = MaterialTheme.colorScheme.primary,
        fontWeight = FontWeight.Bold,
    )
}

@Composable
private fun ToolbarMenuPanel(
    clipboardOn: Boolean,
    height: Dp,
    onLanguage: () -> Unit,
    onStyle: () -> Unit,
    onClipboard: () -> Unit,
    onEdit: () -> Unit = {},
    oneHandedTile: MenuTile? = null,
    onOpenSettings: (String) -> Unit,
    onClose: () -> Unit,
) {
    PreferencePanelShell(height = height) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            // Two rows: what the keyboard changes in place, then where in the
            // app to go. About is one tap further, under Settings.
            listOf(
                listOfNotNull(
                    MenuTile("Language", R.drawable.ic_language, onLanguage),
                    MenuTile("Style", R.drawable.ic_style, onStyle),
                    MenuTile(
                        "Clipboard",
                        R.drawable.ic_clipboard,
                        if (clipboardOn) onClipboard else ({ onOpenSettings("keyboard") }),
                    ),
                    MenuTile("Edit", R.drawable.ic_text_edit, onEdit),
                    oneHandedTile,
                ),
                listOf(
                    MenuTile("Keyboard", R.drawable.ic_keyboard) { onOpenSettings("keyboard") },
                    MenuTile("Dictation", R.drawable.ic_dictation) { onOpenSettings("dictation") },
                    MenuTile("Speech", R.drawable.ic_connection) { onOpenSettings("connection") },
                    MenuTile("Models", R.drawable.ic_models) { onOpenSettings("models") },
                    MenuTile("Settings", R.drawable.ic_settings) { onOpenSettings("") },
                ),
            ).forEach { row ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    row.forEach { tile ->
                        ToolbarMenuTile(title = tile.title, icon = tile.icon, onClick = tile.onClick)
                    }
                }
            }
        }
    }
}

private data class MenuTile(
    val title: String,
    val icon: Int,
    val onClick: () -> Unit,
)

@Composable
private fun RowScope.ToolbarMenuTile(
    title: String,
    icon: Int,
    onClick: () -> Unit,
) {
    Surface(
        modifier = Modifier
            .weight(1f)
            .fillMaxHeight(),
        shape = RoundedCornerShape(16.dp),
        color = Color.Transparent,
        onClick = onClick,
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 4.dp, vertical = 4.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically),
        ) {
            // The label is measured first and the disc takes what is left, up
            // to 48 dp. A fixed 48 dp disc clipped the label in Compact
            // without a number row once the font scale went up.
            Box(
                modifier = Modifier
                    .weight(1f, fill = false)
                    .sizeIn(maxWidth = 48.dp, maxHeight = 48.dp)
                    .aspectRatio(1f, matchHeightConstraintsFirst = true)
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.surfaceContainerHigh),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    painter = painterResource(icon),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.fillMaxSize(0.46f),
                )
            }
            Text(
                title,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                fontWeight = FontWeight.Medium,
                fontSize = 12.sp,
                lineHeight = 14.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun ClipboardHistoryPanel(
    items: List<ClipEntry>,
    height: Dp,
    enabled: Boolean,
    onPaste: (String) -> Unit,
    onRemove: (String) -> Unit,
    onPin: (String, Boolean) -> Unit,
    onClose: () -> Unit,
) {
    PreferencePanelShell(height = height) {
        if (items.isEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    "Nothing saved yet",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    fontSize = 13.sp,
                )
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(2),
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentPadding = PaddingValues(2.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                gridItems(
                    items,
                    key = { it.text.hashCode().toString() + it.text.take(12) },
                ) { entry ->
                    ClipboardHistoryTile(
                        stored = entry.text,
                        pinned = entry.pinned,
                        enabled = enabled,
                        onPaste = { onPaste(entry.text) },
                        onRemove = { onRemove(entry.text) },
                        onPin = { onPin(entry.text, !entry.pinned) },
                    )
                }
            }
        }
    }
}

@Composable
private fun ClipboardHistoryTile(
    stored: String,
    pinned: Boolean,
    enabled: Boolean,
    onPaste: () -> Unit,
    onRemove: () -> Unit,
    onPin: () -> Unit,
) {
    val image = ClipboardHistory.parseImage(stored)
    val preview = if (image != null) {
        "Image"
    } else {
        KeyboardChrome.clipboardPreview(stored).let { short ->
            if (short == "Copied JSON") short else ClipboardHistory.preview(stored)
        }
    }
    // Swipe a tile sideways past a third of its width to delete it, as in
    // Gboard; the x stays as the explicit way.
    var dragX by remember(stored) { mutableStateOf(0f) }
    Surface(
        modifier = Modifier
            .height(88.dp)
            .semantics {
                customActions = listOf(
                    CustomAccessibilityAction(if (pinned) "Unpin" else "Pin") { onPin(); true },
                    CustomAccessibilityAction("Delete") { onRemove(); true },
                )
            }
            .graphicsLayer {
                translationX = dragX
                alpha = 1f - (kotlin.math.abs(dragX) / size.width.coerceAtLeast(1f)).coerceIn(0f, 0.6f)
            }
            .pointerInput(stored, enabled) {
                if (!enabled) return@pointerInput
                detectHorizontalDragGestures(
                    onDragEnd = {
                        if (ClipboardSwipe.deletes(dragX, size.width.toFloat())) onRemove() else dragX = 0f
                    },
                    onDragCancel = { dragX = 0f },
                ) { change, amount ->
                    change.consume()
                    dragX += amount
                }
            },
        shape = RoundedCornerShape(10.dp),
        color = if (pinned) {
            MaterialTheme.colorScheme.secondaryContainer
        } else {
            MaterialTheme.colorScheme.surfaceContainerHigh
        },
        enabled = enabled,
        onClick = onPaste,
    ) {
        Box(Modifier.fillMaxSize()) {
            if (image != null) {
                ClipboardThumb(
                    relativePath = image.second,
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(6.dp)
                        .clip(RoundedCornerShape(6.dp)),
                )
            } else {
                Text(
                    text = preview,
                    modifier = Modifier
                        .fillMaxSize()
                        // Clear of the remove target's full 48 dp.
                        .padding(start = 10.dp, end = 40.dp, top = 8.dp, bottom = 8.dp),
                    fontSize = 13.sp,
                    lineHeight = 16.sp,
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            // Drawn as a 14 dp glyph but a full 48 dp target: at 32 dp the tap
            // that missed it pasted the clip instead.
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .size(MinimumTouchTarget)
                    .semantics {
                        role = Role.Button
                        contentDescription = "Remove from clipboard"
                    }
                    .clickable(enabled = enabled, onClick = onRemove),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_cancel),
                    contentDescription = null,
                    modifier = Modifier.size(14.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            // Pinned clips survive Clear and the retention limit.
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .size(MinimumTouchTarget)
                    .semantics {
                        role = Role.Button
                        contentDescription = if (pinned) "Unpin" else "Pin"
                        selected = pinned
                    }
                    .clickable(enabled = enabled, onClick = onPin),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_pin),
                    contentDescription = null,
                    modifier = Modifier.size(16.dp),
                    tint = if (pinned) {
                        MaterialTheme.colorScheme.primary
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f)
                    },
                )
            }
        }
    }
}

@Composable
private fun LanguagePreferencePanel(
    settings: VocaPhoneSettings,
    height: Dp,
    enabled: Boolean,
    onSelected: (TranscriptionLanguage) -> Unit,
    onClose: () -> Unit,
) {
    val languages = remember(settings.activeModelLanguages, settings.activeModelDetectsLanguage) {
        TranscriptionLanguage.entries.sortedWith(
            compareBy<TranscriptionLanguage>(
                { language ->
                    when {
                        language == TranscriptionLanguage.AUTOMATIC -> 0
                        ModelLanguageSupport.isSelectable(
                            language,
                            settings.activeModelLanguages,
                        ) -> 1
                        else -> 2
                    }
                },
                TranscriptionLanguage::displayName,
            ),
        )
    }
    val restriction = ModelLanguageSupport.restriction(
        settings.activeModelLanguages,
        settings.activeModelDetectsLanguage,
        canTranslate = ModelTranslationSupport.isSupported(settings.activeModelTranslationTargets),
        onDevice = settings.localTranscriptionEnabled,
    )

    PreferencePanelShell(height = height) {
        if (restriction != null) {
            Text(
                restriction,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.labelSmall,
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            )
        }
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            contentPadding = PaddingValues(bottom = 2.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            items(languages, key = TranscriptionLanguage::wireValue) { language ->
                val selectable =
                    ModelLanguageSupport.isSelectable(language, settings.activeModelLanguages)
                LanguageOptionRow(
                    language = language,
                    selected = language == settings.effectiveLanguage,
                    enabled = enabled && selectable,
                    onClick = { onSelected(language) },
                )
            }
        }
    }
}

@Composable
private fun LanguageOptionRow(
    language: TranscriptionLanguage,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .semantics { this.selected = selected },
        shape = RoundedCornerShape(8.dp),
        color = if (selected) {
            MaterialTheme.colorScheme.primaryContainer
        } else {
            MaterialTheme.colorScheme.surfaceContainerHigh
        },
        contentColor = if (selected) {
            MaterialTheme.colorScheme.onPrimaryContainer
        } else {
            MaterialTheme.colorScheme.onSurface
        },
        enabled = enabled,
        onClick = onClick,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = language.displayName,
                modifier = Modifier.weight(1f),
                style = MaterialTheme.typography.labelMedium,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            )
            when {
                selected -> SelectedMark()
                !enabled -> Text(
                    text = "Unavailable",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.labelMedium,
                )
            }
        }
    }
}

/** The app the keyboard is typing into, as the style panel names it. */
data class StyleTarget(val packageName: String, val label: String)

/**
 * The writing style picker. With a [target] app it edits one of two things:
 * the style used everywhere, or this app's own style ("Only in WhatsApp"),
 * which wins over the global one for every dictation into that app. It opens
 * on whichever is in force here, so the highlighted card is always the style
 * the next dictation will use.
 */
@Composable
private fun StylePreferencePanel(
    global: WritingStyle,
    target: StyleTarget?,
    appStyle: WritingStyle?,
    height: Dp,
    enabled: Boolean,
    onSelected: (WritingStyle) -> Unit,
    onAppSelected: (WritingStyle?) -> Unit,
    onClose: () -> Unit,
) {
    var forApp by remember(target?.packageName) { mutableStateOf(target != null && appStyle != null) }
    val editingApp = forApp && target != null
    val selected = if (editingApp) appStyle ?: global else global
    PreferencePanelShell(height = height) {
        if (target != null) {
            StyleScopeRow(
                appLabel = target.label,
                forApp = editingApp,
                hasAppStyle = appStyle != null,
                enabled = enabled,
                onScope = { forApp = it },
                onReset = { onAppSelected(null) },
            )
            Spacer(Modifier.height(4.dp))
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            WritingStyle.entries.chunked(2).forEach { styles ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    styles.forEach { style ->
                        StyleOptionCard(
                            style = style,
                            selected = style == selected,
                            enabled = enabled,
                            onClick = { if (editingApp) onAppSelected(style) else onSelected(style) },
                        )
                    }
                    if (styles.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }
    }
}

/** "Everywhere" or "Only in <app>", and a reset while the app has its own style. */
@Composable
private fun StyleScopeRow(
    appLabel: String,
    forApp: Boolean,
    hasAppStyle: Boolean,
    enabled: Boolean,
    onScope: (Boolean) -> Unit,
    onReset: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth().height(36.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        StyleScopeChip(
            text = "Everywhere",
            selected = !forApp,
            onClick = { onScope(false) },
            modifier = Modifier.weight(1f),
        )
        StyleScopeChip(
            text = "Only in $appLabel",
            selected = forApp,
            onClick = { onScope(true) },
            modifier = Modifier.weight(1f),
        )
        if (forApp && hasAppStyle) {
            TextButton(
                onClick = onReset,
                enabled = enabled,
                contentPadding = PaddingValues(horizontal = 8.dp),
            ) {
                Text("Reset", style = MaterialTheme.typography.labelLarge, maxLines = 1)
            }
        }
    }
}

@Composable
private fun StyleScopeChip(
    text: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        modifier = modifier
            .fillMaxHeight()
            .semantics { this.selected = selected },
        shape = RoundedCornerShape(8.dp),
        color = if (selected) {
            MaterialTheme.colorScheme.secondaryContainer
        } else {
            MaterialTheme.colorScheme.surfaceContainerHigh
        },
        contentColor = if (selected) {
            MaterialTheme.colorScheme.onSecondaryContainer
        } else {
            MaterialTheme.colorScheme.onSurfaceVariant
        },
        onClick = onClick,
    ) {
        Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(horizontal = 8.dp)) {
            Text(
                text = text,
                style = MaterialTheme.typography.labelLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun RowScope.StyleOptionCard(
    style: WritingStyle,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Surface(
        modifier = Modifier
            .weight(1f)
            .fillMaxHeight()
            .heightIn(min = 48.dp)
            .semantics { this.selected = selected },
        shape = RoundedCornerShape(8.dp),
        color = if (selected) {
            MaterialTheme.colorScheme.primaryContainer
        } else {
            MaterialTheme.colorScheme.surfaceContainerHigh
        },
        contentColor = if (selected) {
            MaterialTheme.colorScheme.onPrimaryContainer
        } else {
            MaterialTheme.colorScheme.onSurface
        },
        enabled = enabled,
        onClick = onClick,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    text = style.displayName,
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = style.keyboardDetail,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.labelMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (selected) {
                Spacer(Modifier.width(4.dp))
                SelectedMark()
            }
        }
    }
}

@Composable
private fun PreferencePanelShell(
    height: Dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .height(height)
            .padding(horizontal = 4.dp),
        // No card behind the panel: the rows and tiles inside carry their own
        // fill, and a second surface around them was one layer too many.
        color = Color.Transparent,
    ) {
        Column(
            modifier = Modifier.padding(4.dp),
            content = content,
        )
    }
}

@Composable
private fun ToolbarCloseButton(onClick: () -> Unit) {
    val view = LocalView.current
    Box(
        modifier = Modifier
            .size(ToolbarControlSize)
            .clip(CircleShape)
            .semantics {
                role = Role.Button
                contentDescription = "Close"
            }
            .clickable {
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                onClick()
            },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            painter = painterResource(R.drawable.ic_cancel),
            contentDescription = null,
            modifier = Modifier.size(18.dp),
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

private val WritingStyle.keyboardDetail: String
    get() = when (this) {
        WritingStyle.RAW -> "Unchanged output"
        WritingStyle.CLEAN -> "Tidy spacing + period"
        WritingStyle.FORMAL -> "Caps + final period"
        WritingStyle.CASUAL -> "No final period"
        WritingStyle.VERY_CASUAL -> "Lowercase + commas"
        WritingStyle.EXCITED -> "Ends with !"
    }

@Composable
private fun DictationCancelButton(onClick: () -> Unit) {
    val view = LocalView.current
    Surface(
        modifier = Modifier
            .size(ToolbarControlSize)
            .semantics {
                role = Role.Button
                contentDescription = "Cancel dictation"
            }
            .clickable {
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                onClick()
            },
        shape = CircleShape,
        color = MaterialTheme.colorScheme.errorContainer,
    ) {
        Box(contentAlignment = Alignment.Center) {
            Icon(
                painter = painterResource(R.drawable.ic_cancel),
                contentDescription = null,
                modifier = Modifier.size(18.dp),
                tint = MaterialTheme.colorScheme.onErrorContainer,
            )
        }
    }
}

@Composable
private fun MicButton(
    state: DictationState,
    enabled: Boolean,
    onClick: () -> Unit,
    onLongPress: () -> Unit,
    onHoldStart: () -> Unit = {},
    onHoldEnd: () -> Unit = {},
    onSlideMenu: (() -> Unit)? = null,
) {
    val view = LocalView.current
    val processing = state.phase in setOf(
        DictationPhase.FINALIZING,
        DictationPhase.UPLOADING,
        DictationPhase.TRANSCRIBING,
        DictationPhase.INSERTING,
    )
    val recording = state.phase == DictationPhase.LISTENING
    val description = DictationBarCopy.micDescription(state, enabled)
    // The gesture below is keyed on `enabled` only; the phase it checks has
    // to be the current one, not the one it was first composed with.
    val currentPhase by rememberUpdatedState(state.phase)
    val currentOnClick by rememberUpdatedState(onClick)
    val currentOnLongPress by rememberUpdatedState(onLongPress)
    val currentOnHoldStart by rememberUpdatedState(onHoldStart)
    val currentOnHoldEnd by rememberUpdatedState(onHoldEnd)
    val currentOnSlideMenu by rememberUpdatedState(onSlideMenu)
    val container = when {
        !enabled -> MaterialTheme.colorScheme.surfaceContainerHigh
        recording -> MaterialTheme.colorScheme.error
        processing -> MaterialTheme.colorScheme.surfaceContainerHighest
        else -> MaterialTheme.colorScheme.primary
    }
    val content = when {
        !enabled -> MaterialTheme.colorScheme.outline
        recording -> MaterialTheme.colorScheme.onError
        processing -> MaterialTheme.colorScheme.onSurface
        else -> MaterialTheme.colorScheme.onPrimary
    }

    Surface(
        modifier = Modifier
            .size(ToolbarControlSize)
            .semantics {
                role = Role.Button
                contentDescription = description
                if (!enabled) disabled()
            }
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                val slop = MicDictationControl.SLIDE_DP.dp.toPx()
                val longPressMs = viewConfiguration.longPressTimeoutMillis
                coroutineScope {
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        down.consume()
                        val press = MicPress(currentPhase, menuAllowed = currentOnSlideMenu != null, slopPx = slop)
                        fun act(event: MicPressEvent?) {
                            when (event) {
                                MicPressEvent.TAP -> {
                                    // The spinner does nothing on a tap (cancel is
                                    // the X), so it does not confirm one either.
                                    if (MicDictationControl.tap(currentPhase) != MicDictationAction.NONE) {
                                        view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
                                    }
                                    currentOnClick()
                                }
                                MicPressEvent.HOLD_START -> {
                                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                                    currentOnHoldStart()
                                }
                                MicPressEvent.HOLD_END -> {
                                    view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
                                    currentOnHoldEnd()
                                }
                                MicPressEvent.OPEN_MENU -> {
                                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                                    currentOnSlideMenu?.invoke()
                                }
                                MicPressEvent.CANCEL -> {
                                    view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                                    currentOnLongPress()
                                }
                                null -> Unit
                            }
                        }
                        val hold = launch {
                            delay(MicDictationControl.HOLD_MS)
                            act(press.holdElapsed())
                        }
                        val longPress = launch {
                            delay(longPressMs)
                            act(press.longPressElapsed())
                        }
                        try {
                            while (true) {
                                val event = awaitPointerEvent()
                                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                if (!change.pressed) {
                                    change.consume()
                                    break
                                }
                                act(press.move(change.position.x - down.position.x, change.position.y - down.position.y))
                                change.consume()
                            }
                        } finally {
                            hold.cancel()
                            longPress.cancel()
                        }
                        act(press.release())
                    }
                }
            },
        shape = CircleShape,
        color = container,
    ) {
        Box(contentAlignment = Alignment.Center) {
            when {
                processing -> CircularProgressIndicator(
                    modifier = Modifier.size(20.dp),
                    color = content,
                    strokeWidth = 2.dp,
                )
                recording -> KeyboardIcon(Glyph.STOP, content)
                else -> KeyboardIcon(Glyph.MIC, content)
            }
        }
    }
}

@Composable
private fun Waveform(
    level: Float,
    modifier: Modifier = Modifier.size(width = 44.dp, height = 28.dp),
    alpha: Float = 1f,
    bars: Int = 7,
) {
    val color = MaterialTheme.colorScheme.primary.copy(alpha = alpha)
    val phase by rememberInfiniteTransition(label = "wave").animateFloat(
        initialValue = 0f,
        targetValue = (PI * 2).toFloat(),
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 650, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "phase",
    )
    Canvas(modifier) {
        val normalized = level.coerceIn(0.14f, 1f)
        val barWidth = 2.6.dp.toPx()
        val gap = if (bars <= 1) 0f else (size.width - barWidth * bars) / (bars - 1)
        repeat(bars) { index ->
            val pulse = ((sin(phase + index * 0.75f) + 1f) / 2f)
            val height = size.height * (0.16f + 0.84f * normalized * (0.28f + 0.72f * pulse))
            val x = index * (barWidth + gap) + barWidth / 2
            drawLine(
                color = color,
                start = Offset(x, (size.height - height) / 2),
                end = Offset(x, (size.height + height) / 2),
                strokeWidth = barWidth,
                cap = StrokeCap.Round,
            )
        }
    }
}

@Composable
private fun ClipboardChipButton(
    preview: String,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    modifier: Modifier = Modifier,
    imagePath: String? = null,
) {
    val view = LocalView.current
    // Material 3 input chip: label + trailing remove, fixed height, ellipsis
    // instead of growing with the clip. Centered in the suggestion strip so a
    // short paste and a long one occupy the same slot.
    //
    // The chip is drawn 32 dp tall, but its dismiss target is a full 48 dp
    // square laid over the chip's trailing end: at 32 dp, in a strip people
    // hit while typing, a dismiss that just missed pasted the clip instead.
    Box(
        modifier = modifier
            .height(MinimumTouchTarget)
            .widthIn(min = ClipboardChipMinWidth, max = ClipboardChipMaxWidth),
        contentAlignment = Alignment.CenterStart,
    ) {
        Surface(
            modifier = Modifier
                .height(ClipboardChipHeight)
                .widthIn(min = ClipboardChipMinWidth, max = ClipboardChipMaxWidth),
            shape = RoundedCornerShape(percent = 50),
            color = Color.Transparent,
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .semantics {
                        role = Role.Button
                        contentDescription = "Paste clipboard, $preview"
                    }
                    .clickable {
                        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                        onClick()
                    }
                    .padding(start = 12.dp, end = MinimumTouchTarget),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (imagePath != null) {
                    ClipboardThumb(
                        relativePath = imagePath,
                        modifier = Modifier
                            .size(20.dp)
                            .clip(RoundedCornerShape(4.dp)),
                    )
                } else {
                    KeyboardIcon(
                        glyph = Glyph.CLIPBOARD,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(16.dp),
                    )
                }
                Text(
                    text = preview,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Box(
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .size(MinimumTouchTarget)
                .semantics {
                    role = Role.Button
                    contentDescription = "Dismiss clipboard"
                }
                .clickable {
                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    onLongClick()
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                painter = painterResource(R.drawable.ic_cancel),
                contentDescription = null,
                modifier = Modifier.size(16.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/**
 * Candidates as plain words with hairline dividers, the way a system keyboard
 * draws them. Each one used to sit in its own filled pill, which on a strip
 * already flanked by two round buttons read as a row of buttons, not a word
 * list.
 */
@Composable
private fun RowScope.SuggestionStripRow(
    suggestions: List<SuggestionItem>,
    onSuggestion: (SuggestionItem) -> Unit,
    onLongPress: (SuggestionItem) -> Unit = {},
) {
    if (suggestions.size <= 3) {
        Row(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            suggestions.forEachIndexed { index, item ->
                if (index > 0) StripDivider()
                SuggestionChip(
                    item = item,
                    onClick = { onSuggestion(item) },
                    onLongClick = { onLongPress(item) },
                    modifier = Modifier.weight(1f),
                )
            }
        }
        return
    }
    val scroll = rememberScrollState()
    val fade = MaterialTheme.colorScheme.surfaceContainerLowest
    Box(
        modifier = Modifier
            .weight(1f)
            .fillMaxHeight()
            .drawWithContent {
                drawContent()
                if (scroll.canScrollForward) {
                    drawRect(
                        brush = Brush.horizontalGradient(
                            0.82f to Color.Transparent,
                            1f to fade,
                        ),
                    )
                }
            },
    ) {
        Row(
            modifier = Modifier
                .fillMaxHeight()
                .horizontalScroll(scroll),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            suggestions.forEachIndexed { index, item ->
                if (index > 0) StripDivider()
                SuggestionChip(
                    item = item,
                    onClick = { onSuggestion(item) },
                    onLongClick = { onLongPress(item) },
                    modifier = Modifier.widthIn(min = if (item.isEmoji) 44.dp else 72.dp),
                )
            }
        }
    }
}

@Composable
private fun StripDivider() {
    Box(
        Modifier
            .width(1.dp)
            .height(18.dp)
            .background(MaterialTheme.colorScheme.outlineVariant),
    )
}

@Composable
private fun SuggestionChip(
    item: SuggestionItem,
    onClick: () -> Unit,
    onLongClick: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val view = LocalView.current
    // A word on offer can be blocked with a long press, or TalkBack's action.
    val blockable = item.kind.blockable && !item.isEmoji && !item.savesWord
    Surface(
        modifier = modifier
            .height(40.dp)
            .clip(RoundedCornerShape(10.dp))
            .combinedClickable(
                onClick = onClick,
                onLongClick = if (blockable) {
                    {
                        view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                        onLongClick()
                    }
                } else {
                    null
                },
                onLongClickLabel = if (blockable) "Never suggest" else null,
            )
            .semantics {
                role = Role.Button
                contentDescription = suggestionDescription(item)
                if (blockable) {
                    customActions = listOf(
                        CustomAccessibilityAction("Never suggest ${item.text}") {
                            onLongClick()
                            true
                        },
                    )
                }
            },
        shape = RoundedCornerShape(10.dp),
        color = Color.Transparent,
        // Adding to the dictionary is an action, not a word: say so in colour
        // rather than with a filled chip.
        contentColor = if (item.savesWord || item.kind == SuggestionKind.SNIPPET || item.kind == SuggestionKind.RESULT) {
            MaterialTheme.colorScheme.primary
        } else {
            MaterialTheme.colorScheme.onSurface
        },
    ) {
        Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(horizontal = 10.dp)) {
            Text(
                text = suggestionLabel(item),
                fontSize = if (item.isEmoji) 20.sp else 15.sp,
                // What space will type stands out, as on a system keyboard.
                fontWeight = if (item.kind == SuggestionKind.AUTOCORRECT) FontWeight.Bold else FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun ClipboardThumb(
    relativePath: String,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    // Read and decoded off the IME thread. This was a `remember` block, so a
    // screenshot on the clipboard put a file read and a JPEG/PNG decode inside
    // the frame that brought the keyboard up.
    val bitmap by produceState<ImageBitmap?>(null, relativePath) {
        // produceState keeps its value across a key change, so without this
        // a new clip shows the previous image until its own has decoded.
        value = null
        value = withContext(Dispatchers.IO) {
            val file = File(context.filesDir, relativePath)
            if (!file.exists()) {
                null
            } else {
                BitmapFactory.decodeFile(
                    file.absolutePath,
                    BitmapFactory.Options().apply { inSampleSize = 8 },
                )?.asImageBitmap()
            }
        }
    }
    bitmap?.let { decoded ->
        Image(
            bitmap = decoded,
            contentDescription = null,
            modifier = modifier,
            contentScale = ContentScale.Crop,
        )
    }
}

@Composable
private fun EmojiLayer(
    tones: EmojiTones = EmojiTones.EMPTY,
    skinTone: Int = 0,
    toneTarget: String? = null,
    onEmojiHold: (String) -> Unit = {},
    onTonePicked: (String, Int) -> Unit = { _, _ -> },
    onToneDismiss: () -> Unit = {},
    onSearch: () -> Unit = {},
    height: Dp,
    keyHeight: Dp,
    editor: KeyboardEditorConfig,
    shift: ShiftState,
    layer: KeyboardLayer,
    catalog: List<EmojiEntry>,
    recents: List<String>,
    category: EmojiCategory,
    split: Boolean = false,
    spacerFraction: Float = SplitKeyboardLayout.MIN_SPACER_FRACTION,
    numberRow: Boolean = false,
    feedback: KeyFeedback? = null,
    onDeleteSlide: (Int) -> Unit = {},
    onEmoji: (String) -> Unit,
    onKey: (KeyboardKey) -> Unit,
    onKeyHold: (KeyboardKey, Long) -> Unit = { _, _ -> },
    onCursorMove: (Int, Int) -> Unit,
    onSpaceLongPress: () -> Unit = {},
    onPreview: (KeyPreview?) -> Unit = {},
    onLongPressVariant: (String) -> Unit = {},
) {
    val bottomBounds = remember { mutableMapOf<String, Pair<KeyboardKey, Rect>>() }
    // Keyed like the letter rows (android/AGENTS.md), so a layout that one day
    // reads another input here cannot serve a stale row.
    val bottomRow = remember(layer, editor.returnKey, editor.leadingPunctuation, numberRow) {
        KeyboardLayouts.rows(KeyboardLayer.EMOJI, editor, numberRow = numberRow)
    }
    // Toned forms live behind a hold on their base, not in the grid.
    val glyphs = remember(category, catalog, tones, recents) {
        when (category) {
            EmojiCategory.RECENTS -> recents
            EmojiCategory.ASCII -> EmojiCatalog.asciiEmoticons
            else -> EmojiCatalog.inCategory(catalog, category).filterNot { tones.isToned(it.glyph) }.map { it.glyph }
        }
    }
    Column(Modifier.fillMaxWidth()) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(EmojiTopStripHeight)
                .padding(horizontal = 4.dp),
            contentAlignment = Alignment.CenterStart,
        ) {
            if (toneTarget != null) {
                EmojiToneRow(base = toneTarget, tones = tones, selectedTone = skinTone, onPick = onTonePicked, onDismiss = onToneDismiss)
            } else {
                EmojiSearchPill(onClick = onSearch)
            }
        }
        EmojiGrid(
            glyphs = glyphs,
            modifier = Modifier
                .fillMaxWidth()
                .height((height - keyHeight - RowGap - EmojiTopStripHeight).coerceAtLeast(48.dp)),
            display = { glyph -> tones.applied(glyph, skinTone) },
            onHold = { glyph -> if (tones.hasTones(glyph)) onEmojiHold(glyph) },
            onEmoji = onEmoji,
        )
        KeyboardRows(
            rows = bottomRow,
            shift = shift,
            layer = layer,
            returnKey = editor.returnKey,
            keyHeight = keyHeight,
            keyBounds = bottomBounds,
            feedback = feedback,
            onDeleteSlide = onDeleteSlide,
            split = split,
            spacerFraction = spacerFraction,
            onPreview = onPreview,
            onKey = onKey,
            onKeyHold = onKeyHold,
            onCursorMove = onCursorMove,
            onSpaceLongPress = onSpaceLongPress,
            onLongPressVariant = onLongPressVariant,
        )
    }
}

private val EmojiTopStripHeight = 36.dp

@Composable
private fun EmojiSearchPill(onClick: () -> Unit) {
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .height(30.dp)
            .semantics { contentDescription = "Search emoji" },
        shape = RoundedCornerShape(15.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        onClick = onClick,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(
                painter = painterResource(R.drawable.ic_search),
                contentDescription = null,
                modifier = Modifier.size(16.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text("Search emoji", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** The held emoji in its five tones and untoned; the pick becomes the default. */
@Composable
private fun EmojiToneRow(
    base: String,
    tones: EmojiTones,
    selectedTone: Int,
    onPick: (String, Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val options = listOf(base) + tones.variantsOf(base).orEmpty()
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        options.forEachIndexed { tone, glyph ->
            Surface(
                modifier = Modifier
                    .weight(1f)
                    .height(34.dp)
                    .semantics {
                        contentDescription = if (tone == 0) "$glyph default" else glyph
                        selected = tone == selectedTone
                    },
                shape = RoundedCornerShape(8.dp),
                color = if (tone == selectedTone) MaterialTheme.colorScheme.primaryContainer else Color.Transparent,
                onClick = { onPick(base, tone) },
            ) {
                Box(contentAlignment = Alignment.Center) { Text(glyph, fontSize = 22.sp, maxLines = 1) }
            }
        }
        Box(
            modifier = Modifier
                .size(34.dp)
                .semantics {
                    role = Role.Button
                    contentDescription = "Close skin tones"
                }
                .clickable(onClick = onDismiss),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                painter = painterResource(R.drawable.ic_cancel),
                contentDescription = null,
                modifier = Modifier.size(14.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/**
 * Emoji search, Gboard-style: results on top, the query under them, and the
 * English letter keys typing into the query (the catalog's keywords are
 * English). Picking a result types it into the field; ABC, ?123 or return
 * leaves the search.
 */
@Composable
private fun EmojiSearchPanel(
    height: Dp,
    query: String,
    results: List<String>,
    tones: EmojiTones,
    skinTone: Int,
    editor: KeyboardEditorConfig,
    feedback: KeyFeedback?,
    onEmoji: (String) -> Unit,
    onKey: (KeyboardKey) -> Unit,
    onKeyHold: (KeyboardKey, Long) -> Unit,
    onCursorMove: (Int, Int) -> Unit,
    onPreview: (KeyPreview?) -> Unit,
    onLongPressVariant: (String) -> Unit,
    onClose: () -> Unit,
) {
    val rows = remember(editor.returnKey, editor.leadingPunctuation) {
        KeyboardLayouts.rows(KeyboardLayer.LETTERS, editor, numberRow = false)
    }
    val bounds = remember { mutableMapOf<String, Pair<KeyboardKey, Rect>>() }
    val resultsHeight = 44.dp
    val queryHeight = 34.dp
    val keyHeight = ((height - resultsHeight - queryHeight - 8.dp - RowGap * (rows.size - 1)) / rows.size)
        .coerceAtLeast(30.dp)
    Column(Modifier.fillMaxWidth()) {
        Box(Modifier.fillMaxWidth().height(resultsHeight), contentAlignment = Alignment.CenterStart) {
            if (results.isEmpty()) {
                Text(
                    if (query.isBlank()) "Type to search emoji" else "No emoji for “${query.trim()}”",
                    modifier = Modifier.padding(horizontal = 12.dp),
                    fontSize = 13.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            } else {
                LazyRow(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                    contentPadding = PaddingValues(horizontal = 4.dp),
                ) {
                    items(results, key = { it }) { glyph ->
                        val shown = tones.applied(glyph, skinTone)
                        Box(
                            modifier = Modifier
                                .size(44.dp)
                                .semantics {
                                    role = Role.Button
                                    contentDescription = shown
                                }
                                .clickable { onEmoji(shown) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(shown, fontSize = 24.sp, maxLines = 1)
                        }
                    }
                }
            }
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(queryHeight)
                .padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .size(queryHeight)
                    .semantics {
                        role = Role.Button
                        contentDescription = "Close emoji search"
                    }
                    .clickable(onClick = onClose),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_arrow_back),
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Surface(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .padding(vertical = 2.dp)
                    .semantics { liveRegion = LiveRegionMode.Polite },
                shape = RoundedCornerShape(15.dp),
                color = MaterialTheme.colorScheme.surfaceContainerHigh,
            ) {
                Box(Modifier.padding(horizontal = 12.dp), contentAlignment = Alignment.CenterStart) {
                    Text(
                        text = if (query.isEmpty()) "Search emoji" else "$query|",
                        fontSize = 14.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        color = if (query.isEmpty()) {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        } else {
                            MaterialTheme.colorScheme.onSurface
                        },
                    )
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        KeyboardRows(
            rows = rows,
            shift = ShiftState.OFF,
            layer = KeyboardLayer.LETTERS,
            returnKey = editor.returnKey,
            keyHeight = keyHeight,
            keyBounds = bounds,
            feedback = feedback,
            onPreview = onPreview,
            onKey = onKey,
            onKeyHold = onKeyHold,
            onCursorMove = onCursorMove,
            onLongPressVariant = onLongPressVariant,
        )
    }
}

@Composable
private fun EmojiCategoryRow(
    selected: EmojiCategory,
    hasRecents: Boolean,
    asciiEmojiEnabled: Boolean,
    onSelect: (EmojiCategory) -> Unit,
    modifier: Modifier = Modifier,
) {
    val categories = buildList {
        if (hasRecents) add(EmojiCategory.RECENTS)
        addAll(EmojiCategory.browsable(asciiEmojiEnabled))
    }
    LazyRow(
        modifier = modifier
            .height(36.dp)
            .padding(horizontal = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items(categories, key = { it.id }) { category ->
            Surface(
                shape = RoundedCornerShape(8.dp),
                color = if (category == selected) {
                    MaterialTheme.colorScheme.surfaceContainerHigh
                } else {
                    Color.Transparent
                },
                onClick = { onSelect(category) },
            ) {
                Text(
                    text = category.icon,
                    modifier = Modifier
                        .padding(horizontal = 8.dp, vertical = 6.dp)
                        .semantics { contentDescription = category.label },
                    fontSize = 16.sp,
                )
            }
        }
    }
}

@Composable
private fun EmojiGrid(
    glyphs: List<String>,
    modifier: Modifier,
    display: (String) -> String = { it },
    onHold: (String) -> Unit = {},
    onEmoji: (String) -> Unit,
) {
    LazyVerticalGrid(
        columns = GridCells.Adaptive(minSize = 42.dp),
        modifier = modifier.padding(horizontal = 4.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        gridItems(glyphs, key = { it }) { glyph ->
            val shown = display(glyph)
            Box(
                modifier = Modifier
                    .height(42.dp)
                    // A hold offers the skin tones (when the emoji has them).
                    .pointerInput(shown) {
                        detectTapGestures(
                            onTap = { onEmoji(shown) },
                            onLongPress = { onHold(glyph) },
                        )
                    }
                    .semantics {
                        role = Role.Button
                        contentDescription = shown
                        onClick { onEmoji(shown); true }
                        onLongClick(label = "Skin tones") { onHold(glyph); true }
                    },
                contentAlignment = Alignment.Center,
            ) {
                Text(shown, fontSize = if (shown.length > 2 && glyph in EmojiCatalog.asciiEmoticons) 14.sp else 22.sp, maxLines = 1)
            }
        }
    }
}

@Composable
private fun KeyboardRows(
    rows: List<KeyboardRow>,
    shift: ShiftState,
    layer: KeyboardLayer,
    returnKey: ReturnKeyKind,
    keyHeight: Dp,
    keyBounds: MutableMap<String, Pair<KeyboardKey, Rect>>,
    numberKeyHints: Boolean = false,
    longPressSymbols: Boolean = false,
    quickAccents: Boolean = false,
    numberRow: Boolean = false,
    touchAbove: Dp = 0.dp,
    touchBelow: Dp = 0.dp,
    touchClock: KeyTouchClock? = null,
    tapSink: FloatArray? = null,
    feedback: KeyFeedback? = null,
    onDeleteSlide: (Int) -> Unit = {},
    split: Boolean = false,
    spacerFraction: Float = SplitKeyboardLayout.MIN_SPACER_FRACTION,
    swipeEnabled: Boolean = false,
    layout: TypingLayout = KeyboardLanguages.ENGLISH,
    onLayoutSwipe: (Int) -> Unit = {},
    onSwipe: (SwipeInput) -> Unit = {},
    onSwipeSeedUndo: () -> Unit = {},
    onLongPressVariant: (String) -> Unit = {},
    onPreview: (KeyPreview?) -> Unit = {},
    onKey: (KeyboardKey) -> Unit,
    onKeyHold: (KeyboardKey, Long) -> Unit = { _, _ -> },
    onCursorMove: (Int, Int) -> Unit,
    onSpaceLongPress: () -> Unit = {},
) {
    val swipeConsumed = remember { mutableStateOf(false) }
    val parentCoords = remember { arrayOfNulls<LayoutCoordinates>(1) }
    // Each key's touch rectangle in root pixels (KeyCell), beside the drawn
    // rectangle in keyBounds: a swipe starts on the key the touch typed.
    val keyCells = remember { mutableMapOf<String, Rect>() }
    val trail = remember { mutableStateListOf<Offset>() }
    val trailColor = MaterialTheme.colorScheme.primary
    val currentOnSwipe = rememberUpdatedState(onSwipe)
    val currentOnUndo = rememberUpdatedState(onSwipeSeedUndo)
    val currentOnLongPressVariant = rememberUpdatedState(onLongPressVariant)
    val currentOnPreview = rememberUpdatedState(onPreview)
    val currentOnKey = rememberUpdatedState(onKey)
    val currentOnKeyHold = rememberUpdatedState(onKeyHold)
    val onPreviewStable = remember {
        { preview: KeyPreview? -> currentOnPreview.value(preview) }
    }

    // Only the swipe gesture clears this, and it is only installed on the
    // letter layer, so a swipe that was still consuming when the layer changed
    // would leave the flag raised with nothing left to lower it.
    LaunchedEffect(swipeEnabled) {
        if (!swipeEnabled) swipeConsumed.value = false
    }

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .touchReach(above = touchAbove, below = touchBelow)
            .onGloballyPositioned { parentCoords[0] = it }
            .then(
                // One observer for the whole key area, never consuming: when a
                // key was last touched, for the strip's dead zone.
                if (touchClock != null) {
                    Modifier.pointerInput(touchClock) {
                        awaitPointerEventScope {
                            while (true) {
                                val event = awaitPointerEvent(PointerEventPass.Initial)
                                touchClock.observe(
                                    newDown = event.changes.any { it.changedToDownIgnoreConsumed() },
                                    pressed = event.changes.count { it.pressed },
                                )
                            }
                        }
                    }
                } else {
                    Modifier
                },
            )
            .then(
                if (swipeEnabled) {
                    Modifier.swipeTypingGesture(
                        keyBounds = keyBounds,
                        keyCells = keyCells,
                        parentCoords = { parentCoords[0] },
                        swipeConsumed = swipeConsumed,
                        trail = trail,
                        onSwipeSeedUndo = { currentOnUndo.value() },
                        onPreview = { currentOnPreview.value(it) },
                        onSwipe = { currentOnSwipe.value(it) },
                    )
                } else {
                    Modifier
                },
            ),
    ) {
        // Cells, not keys with gaps between them: each key's touch rectangle
        // runs to its neighbours' (KeyCell), and the key is drawn inside it.
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = KeyCell.EDGE_DP.dp),
        ) {
            rows.forEachIndexed { rowIndex, row ->
                val firstRow = rowIndex == 0
                val lastRow = rowIndex == rows.lastIndex
                // The space bar's row: its punctuation is drawn as a function key.
                val functionRow = row.keys.any { it.type == KeyboardKeyType.SPACE }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(
                            keyHeight +
                                (if (firstRow) touchAbove else RowGap / 2) +
                                (if (lastRow) touchBelow else RowGap / 2),
                        ),
                ) {
                    val items = if (split) {
                        SplitKeyboardLayout.splitRow(row, spacerFraction).items
                    } else {
                        row.keys.map { SplitItem.Key(it) }
                    }
                    items.forEachIndexed { itemIndex, item ->
                        when (item) {
                            is SplitItem.Gap -> Spacer(Modifier.weight(item.weight))
                            is SplitItem.Key -> {
                                val key = item.key
                                key(key.id) {
                                val onPress = remember(key.id) {
                                    { currentOnKey.value(key) }
                                }
                                val onHold = remember(key.id) {
                                    { heldMs: Long -> currentOnKeyHold.value(key, heldMs) }
                                }
                                val onCommitText = remember(key.id) {
                                    { text: String -> currentOnLongPressVariant.value(text) }
                                }
                                val firstKey = itemIndex == 0
                                val lastKey = itemIndex == items.lastIndex
                                val cell = remember(
                                    firstRow, lastRow, firstKey, lastKey, key.weight,
                                    row.leadingSpace, row.trailingSpace, touchAbove, touchBelow,
                                ) {
                                    KeyCell.of(
                                        firstRow = firstRow,
                                        lastRow = lastRow,
                                        firstKey = firstKey,
                                        lastKey = lastKey,
                                        weight = key.weight,
                                        leadingSpace = row.leadingSpace,
                                        trailingSpace = row.trailingSpace,
                                        aboveDp = touchAbove.value,
                                        belowDp = touchBelow.value,
                                    )
                                }
                                val onPlaced = remember(key) {
                                    { drawn: Rect, touch: Rect ->
                                        keyBounds[key.id] = key to drawn
                                        keyCells[key.id] = touch
                                    }
                                }
                                KeyButton(
                                    key = key,
                                    shift = shift,
                                    layer = layer,
                                    returnKey = returnKey,
                                    cell = cell,
                                    functionTone = functionRow &&
                                        key.type == KeyboardKeyType.CHARACTER &&
                                        key.output.firstOrNull()?.isLetterOrDigit() != true,
                                    numberKeyHints = numberKeyHints,
                                    longPressSymbols = longPressSymbols,
                                    quickAccents = quickAccents,
                                    numberRow = numberRow,
                                    typingLayout = layout,
                                    onLayoutSwipe = onLayoutSwipe.takeIf { key.type == KeyboardKeyType.SPACE },
                                    tapSink = tapSink.takeIf { key.type == KeyboardKeyType.CHARACTER },
                                    feedback = feedback,
                                    onDeleteSlide = onDeleteSlide.takeIf { key.type == KeyboardKeyType.DELETE },
                                    // A swipe can only begin on a letter, so a
                                    // letter is the only key whose own tap can
                                    // be the tail of one. Handing the flag to
                                    // shift or `?123` let a swipe that ended
                                    // without a match swallow the next tap on
                                    // them instead.
                                    swipeConsumed = if (key.type == KeyboardKeyType.CHARACTER) {
                                        swipeConsumed
                                    } else {
                                        null
                                    },
                                    onPress = onPress,
                                    onHold = onHold,
                                    onCommitText = onCommitText,
                                    onPreview = onPreviewStable,
                                    onCursorMove = onCursorMove,
                                    onSpaceLongPress = onSpaceLongPress,
                                    onPlaced = onPlaced,
                                    modifier = Modifier.weight(
                                        KeyCell.weight(
                                            firstKey = firstKey,
                                            lastKey = lastKey,
                                            weight = key.weight,
                                            leadingSpace = row.leadingSpace,
                                            trailingSpace = row.trailingSpace,
                                        ),
                                    ),
                                )
                                }
                            }
                        }
                    }
                }
            }
        }
        SwipeTrailLayer(
            modifier = Modifier.matchParentSize(),
            points = trail,
            color = trailColor,
        )
    }
}

private fun Modifier.swipeTypingGesture(
    keyBounds: Map<String, Pair<KeyboardKey, Rect>>,
    keyCells: Map<String, Rect>,
    parentCoords: () -> LayoutCoordinates?,
    swipeConsumed: MutableState<Boolean>,
    trail: SnapshotStateList<Offset>,
    onSwipeSeedUndo: () -> Unit,
    onPreview: (KeyPreview?) -> Unit,
    onSwipe: (SwipeInput) -> Unit,
) = pointerInput(Unit) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        swipeConsumed.value = false
        trail.clear()
        val downAt = SystemClock.uptimeMillis()
        val downRoot = parentCoords()?.localToRoot(down.position) ?: return@awaitEachGesture
        // Start only on a letter's touch rectangle, the same one that typed
        // the seed. Nearest-key here stole taps on period / space / the edge
        // of a letter: the seed went out on down with one-shot shift, then the
        // gesture undid it and shift died.
        val start = hitLetter(keyBounds, keyCells, downRoot) ?: return@awaitEachGesture
        val startHit = keyBounds[start.id] ?: return@awaitEachGesture
        val startGrid = gridPoint(startHit, downRoot) ?: return@awaitEachGesture
        val path = StringBuilder(start.output.lowercase())
        var lastId = start.id
        val samples = ArrayList<Float>(64)
        addSample(samples, startGrid)
        trail.add(down.position)
        while (true) {
            val event = awaitPointerEvent(PointerEventPass.Initial)
            val change = event.changes.firstOrNull { it.id == down.id } ?: break
            val root = parentCoords()?.localToRoot(change.position)
            val contained = if (root != null) hitLetter(keyBounds, keyCells, root) else null
            // Entering the next letter is not enough to begin: a tap on the
            // edge of a key rolls over it within a few pixels.
            val far = swipeConsumed.value || SwipeLayout.travelledEnough(
                dx = change.position.x - down.position.x,
                dy = change.position.y - down.position.y,
                keyWidth = startHit.second.width,
            )
            if (far && contained != null && SwipeLayout.enteredAnotherLetter(lastId, contained.id)) {
                if (SystemClock.uptimeMillis() - downAt >= AccentPicker.HOLD_MS) {
                    // Finger stayed long enough for the accent row. Sliding
                    // now picks a variant; it is not a swipe.
                    if (!change.pressed) break
                    continue
                }
                if (!swipeConsumed.value) {
                    // The letter already went out on down. Drop only that seed
                    // so a swipe after "he" does not wipe the whole word.
                    onSwipeSeedUndo()
                    onPreview(null)
                    swipeConsumed.value = true
                }
                path.append(contained.output.lowercase())
                lastId = contained.id
            }
            if (swipeConsumed.value) {
                if (root != null) {
                    nearestLetter(keyBounds, root)?.let { hit ->
                        gridPoint(hit, root)?.let { addSample(samples, it) }
                    }
                }
                if (trail.size < 80) trail.add(change.position)
                change.consume()
            }
            if (!change.pressed) break
        }
        trail.clear()
        if (swipeConsumed.value) {
            onSwipe(SwipeInput(keys = path.toString(), points = samples.toFloatArray()))
        }
    }
}

private fun isLetterKey(key: KeyboardKey): Boolean =
    key.type == KeyboardKeyType.CHARACTER && key.output.length == 1 && key.output[0].isLetter()

/**
 * Letter under the finger by hit rectangle. Activation uses this, not
 * nearest-key: a tap near an edge must stay a tap or one-shot shift
 * (sentence capitals) is undone with the seed letter.
 */
private fun hitLetter(
    keyBounds: Map<String, Pair<KeyboardKey, Rect>>,
    keyCells: Map<String, Rect>,
    root: Offset?,
): KeyboardKey? {
    if (root == null) return null
    val hit = keyBounds.values.firstOrNull { (key, rect) ->
        (keyCells[key.id] ?: rect).contains(root)
    }?.first ?: return null
    return hit.takeIf(::isLetterKey)
}

/**
 * Lets the key area take touches [above] and [below] the space it is laid out
 * in: the content is measured that much taller and placed that much higher,
 * and the area still reports its own height, so nothing around it moves.
 * Nothing above clips, so a touch in the strip between the bar and the top
 * row, or under the bottom row, reaches the row beside it.
 */
private fun Modifier.touchReach(above: Dp, below: Dp): Modifier =
    if (above == 0.dp && below == 0.dp) {
        this
    } else {
        layout { measurable, constraints ->
            val top = above.roundToPx()
            val bottom = below.roundToPx()
            val placeable = measurable.measure(
                constraints.copy(
                    minHeight = 0,
                    maxHeight = if (constraints.hasBoundedHeight) {
                        constraints.maxHeight + top + bottom
                    } else {
                        Constraints.Infinity
                    },
                ),
            )
            layout(placeable.width, (placeable.height - top - bottom).coerceAtLeast(0)) {
                placeable.place(0, -top)
            }
        }
    }

/**
 * Draws the key inside its touch rectangle. Pointer modifiers placed before
 * this one see the whole [cell]; [insetPx] is how far in the key sits (left,
 * top, right, bottom), for the gestures that measure against the key itself.
 */
private fun Modifier.keyInset(cell: KeyCell, insetPx: IntArray): Modifier =
    layout { measurable, constraints ->
        cell.insets(constraints.maxWidth, density, insetPx)
        if (layoutDirection == LayoutDirection.Rtl) {
            val left = insetPx[0]
            insetPx[0] = insetPx[2]
            insetPx[2] = left
        }
        val placeable = measurable.measure(
            Constraints.fixed(
                (constraints.maxWidth - insetPx[0] - insetPx[2]).coerceAtLeast(0),
                (constraints.maxHeight - insetPx[1] - insetPx[3]).coerceAtLeast(0),
            ),
        )
        layout(constraints.maxWidth, constraints.maxHeight) {
            placeable.place(insetPx[0], insetPx[1])
        }
    }

/**
 * Nearest letter key, used only *after* a swipe has started so a finger in
 * the 4 dp gap between keys still contributes to the path.
 */
private fun nearestLetter(
    keyBounds: Map<String, Pair<KeyboardKey, Rect>>,
    root: Offset,
): Pair<KeyboardKey, Rect>? {
    var best: Pair<KeyboardKey, Rect>? = null
    var bestDistance = Float.MAX_VALUE
    for ((key, rect) in keyBounds.values) {
        if (!isLetterKey(key)) continue
        val dx = root.x - rect.center.x
        val dy = root.y - rect.center.y
        val distance = dx * dx + dy * dy
        if (distance < bestDistance) {
            bestDistance = distance
            best = key to rect
        }
    }
    return best
}

private fun gridPoint(hit: Pair<KeyboardKey, Rect>, root: Offset): SwipeLayout.XY? {
    val (key, rect) = hit
    val letter = key.output.lowercase()[0]
    val nx = if (rect.width == 0f) 0f else (root.x - rect.center.x) / rect.width
    val ny = if (rect.height == 0f) 0f else (root.y - rect.center.y) / rect.height
    return SwipeLayout.gridPoint(letter, nx, ny)
}

private fun addSample(samples: ArrayList<Float>, point: SwipeLayout.XY) {
    if (samples.size >= SwipeLayout.MAX_TRACE_POINTS * 2) return
    if (samples.size >= 2) {
        val dx = point.x - samples[samples.size - 2]
        val dy = point.y - samples[samples.size - 1]
        if (dx * dx + dy * dy < 0.0144f) return
    }
    samples.add(point.x)
    samples.add(point.y)
}

@Composable
private fun RowScope.KeyButton(
    key: KeyboardKey,
    shift: ShiftState,
    layer: KeyboardLayer,
    returnKey: ReturnKeyKind,
    cell: KeyCell,
    functionTone: Boolean = false,
    numberKeyHints: Boolean = false,
    longPressSymbols: Boolean = false,
    quickAccents: Boolean = false,
    numberRow: Boolean = false,
    tapSink: FloatArray? = null,
    feedback: KeyFeedback? = null,
    typingLayout: TypingLayout = KeyboardLanguages.ENGLISH,
    onLayoutSwipe: ((Int) -> Unit)? = null,
    onDeleteSlide: ((Int) -> Unit)? = null,
    swipeConsumed: MutableState<Boolean>? = null,
    onPress: () -> Unit,
    onHold: (Long) -> Unit = {},
    onCommitText: (String) -> Unit,
    onPreview: (KeyPreview?) -> Unit,
    onCursorMove: (Int, Int) -> Unit,
    onSpaceLongPress: () -> Unit = {},
    onPlaced: (drawn: Rect, touch: Rect) -> Unit = { _, _ -> },
    modifier: Modifier = Modifier,
) {
    val view = LocalView.current
    val currentOnPress = rememberUpdatedState(onPress)
    val currentOnHold = rememberUpdatedState(onHold)
    val currentOnCommitText = rememberUpdatedState(onCommitText)
    val currentOnCursorMove = rememberUpdatedState(onCursorMove)
    val currentOnSpaceLongPress = rememberUpdatedState(onSpaceLongPress)
    val currentOnPreview = rememberUpdatedState(onPreview)
    var pressed by remember(key.id) { mutableStateOf(false) }
    var accentIndex by remember(key.id) { mutableStateOf(-1) }
    val layout = remember(key.id) { arrayOfNulls<LayoutCoordinates>(1) }
    // How far the drawn key sits inside its touch rectangle (keyInset).
    val inset = remember(key.id) { IntArray(4) }
    val accents = remember(key.id, shift, longPressSymbols, numberRow, typingLayout.id) {
        KeyAccents.forKey(key, shift, longPressSymbols, numberRow, typingLayout)
    }
    val accentStart = rememberUpdatedState(
        KeyAccents.preselectIndex(key, accents, quickAccents, longPressSymbols, numberRow, typingLayout),
    )
    val currentOnLayoutSwipe = rememberUpdatedState(onLayoutSwipe)
    val isReturnAction = key.type == KeyboardKeyType.RETURN && returnKey != ReturnKeyKind.ENTER
    val activeShift = key.type == KeyboardKeyType.SHIFT && shift != ShiftState.OFF
    val darkKeys = MaterialTheme.colorScheme.surface.luminance() < 0.5f
    val background = when {
        isReturnAction -> MaterialTheme.colorScheme.primary
        // Shift that is on stands out the way the iPhone's does: the lightest
        // key on the board. A tinted fill was too close to the tinted keys
        // around it to tell on from off.
        activeShift -> if (darkKeys) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.surfaceContainerHighest
        !functionTone && (key.type == KeyboardKeyType.CHARACTER || key.type == KeyboardKeyType.SPACE) ->
            MaterialTheme.colorScheme.surfaceContainerHighest
        // Shift, delete, ?123 and the punctuation beside the space bar are
        // tinted, as Gboard's are.
        else -> MaterialTheme.colorScheme.secondaryContainer
    }
    val foreground = when {
        isReturnAction -> MaterialTheme.colorScheme.onPrimary
        activeShift && darkKeys -> MaterialTheme.colorScheme.surface
        activeShift -> MaterialTheme.colorScheme.onSurface
        functionTone || (key.type != KeyboardKeyType.CHARACTER && key.type != KeyboardKeyType.SPACE) ->
            MaterialTheme.colorScheme.onSecondaryContainer
        else -> MaterialTheme.colorScheme.onSurface
    }
    // A step toward the label's colour: darker in the light theme, lighter in
    // the dark one, as the system keyboard's keys go. This was the key at 72%
    // alpha, which on a light keyboard made a pressed key paler than the rest.
    val pressedBackground = remember(background, foreground) { lerp(background, foreground, PRESSED_TINT) }
    val previewLabel = if (
        key.type == KeyboardKeyType.CHARACTER &&
        layer == KeyboardLayer.LETTERS &&
        shift != ShiftState.OFF
    ) {
        key.label.uppercase(Locale.ROOT)
    } else {
        key.label
    }
    val publishPreview: (Boolean, Int) -> Unit = remember(key.id, previewLabel, accents) {
        { show, index ->
            if (!show || key.type != KeyboardKeyType.CHARACTER) {
                currentOnPreview.value(null)
            } else {
                val coords = layout[0]
                if (coords == null) {
                    currentOnPreview.value(null)
                } else {
                    val pos = coords.positionInWindow()
                    currentOnPreview.value(
                        KeyPreview(
                            label = previewLabel,
                            windowX = pos.x + coords.size.width / 2f,
                            windowY = pos.y,
                            accents = accents,
                            accentIndex = index,
                        ),
                    )
                }
            }
        }
    }
    val haptic = {
        if (feedback?.hapticsOn != false) {
            view.postOnAnimation {
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            }
        }
    }
    val longPressHaptic = {
        if (feedback?.hapticsOn != false) view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
    }
    // The key click, with the haptic, on the press only (not on cursor or
    // accent steps). One-way into the audio service, off the down frame.
    val click = {
        if (feedback?.soundOn == true) view.postOnAnimation { feedback.play(key.type) }
    }
    val gesture = when {
        key.type == KeyboardKeyType.SPACE -> Modifier.spacebarGesture(
            pointerKey = key.id,
            inset = inset,
            onTap = { currentOnPress.value() },
            onCursorMove = { positions, lines -> currentOnCursorMove.value(positions, lines) },
            cursorEnabled = { feedback?.spaceCursorOn != false },
            layoutSwipeEnabled = { feedback?.layoutSwipeOn == true && currentOnLayoutSwipe.value != null },
            onLayoutSwipe = { direction -> currentOnLayoutSwipe.value?.invoke(direction) },
            onArmed = { longPressHaptic() },
            onLongPress = {
                longPressHaptic()
                currentOnSpaceLongPress.value()
            },
            onPressedChange = {
                if (it && !pressed) click()
                pressed = it
            },
            onHaptic = haptic,
        )
        key.type == KeyboardKeyType.CHARACTER && accents.isNotEmpty() -> Modifier.accentGesture(
            pointerKey = key.id,
            inset = inset,
            variantCount = accents.size,
            swipeConsumed = swipeConsumed,
            keyLayout = layout,
            parentWidthPx = { view.width.toFloat() },
            windowOriginX = {
                val loc = IntArray(2)
                view.getLocationInWindow(loc)
                loc[0].toFloat()
            },
            onTap = { currentOnPress.value() },
            onVariant = { index -> currentOnCommitText.value(accents[index]) },
            startIndex = { accentStart.value },
            tapSink = tapSink,
            onPressedChange = { isPressed ->
                if (isPressed) click()
                pressed = isPressed
                publishPreview(isPressed, if (isPressed) accentIndex else -1)
            },
            onAccentIndex = { index ->
                accentIndex = index
                // Reset to -1 after lift used to call publishPreview(true, -1),
                // which put the balloon back after the finger had already gone.
                if (index >= 0) publishPreview(true, index)
            },
            onHaptic = haptic,
        )
        else -> Modifier.keyGesture(
            pointerKey = key.id,
            inset = inset,
            repeat = key.type == KeyboardKeyType.DELETE,
            onPress = { currentOnPress.value() },
            onHold = { currentOnHold.value(it) },
            tapSink = tapSink,
            onSlide = onDeleteSlide,
            onPressedChange = { isPressed ->
                if (isPressed) click()
                pressed = isPressed
                if (key.type == KeyboardKeyType.CHARACTER) {
                    publishPreview(isPressed, -1)
                }
            },
            onHaptic = haptic,
        )
    }

    Box(
        modifier = modifier
            .fillMaxHeight()
            // Before the inset, so the gesture has the whole touch rectangle.
            .then(gesture)
            .keyInset(cell, inset)
            .onGloballyPositioned { coords ->
                layout[0] = coords
                val origin = coords.positionInRoot()
                val drawn = Rect(
                    origin.x,
                    origin.y,
                    origin.x + coords.size.width,
                    origin.y + coords.size.height,
                )
                onPlaced(
                    drawn,
                    Rect(
                        drawn.left - inset[0],
                        drawn.top - inset[1],
                        drawn.right + inset[2],
                        drawn.bottom + inset[3],
                    ),
                )
            }
            .clip(KeyCorner)
            .background(if (pressed) pressedBackground else background)
            .semantics {
                role = Role.Button
                contentDescription = keyDescription(key, previewLabel, returnKey, shift)
                onClick {
                    currentOnPress.value()
                    true
                }
                if (key.type == KeyboardKeyType.SPACE) {
                    onLongClick(label = "Switch keyboard") {
                        currentOnSpaceLongPress.value()
                        true
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        KeyContent(
            key = key,
            displayLabel = previewLabel,
            shift = shift,
            returnKey = returnKey,
            tint = foreground,
            hint = KeyAccents.hint(
                key,
                numberKeyHints = numberKeyHints,
                longPressSymbols = longPressSymbols,
                numberRow = numberRow,
                layout = typingLayout,
            ),
        )
    }
}

/**
 * Where [down] landed on this key, from its centre, in key widths and heights,
 * into [tapSink] for [TapTrace]. Written before the press is handled.
 */
private fun androidx.compose.ui.input.pointer.PointerInputScope.recordTap(
    tapSink: FloatArray?,
    position: Offset,
    inset: IntArray,
) {
    // Against the drawn key, not the touch rectangle around it: beside a
    // short row that rectangle is half a key wider on one side.
    val width = size.width - inset[0] - inset[2]
    val height = size.height - inset[1] - inset[3]
    if (tapSink == null || width <= 0 || height <= 0) return
    tapSink[0] = (position.x - inset[0] - width / 2f) / width
    tapSink[1] = (position.y - inset[1] - height / 2f) / height
}

private fun Modifier.keyGesture(
    pointerKey: String,
    inset: IntArray,
    repeat: Boolean,
    onPress: () -> Unit,
    onHold: (Long) -> Unit = {},
    tapSink: FloatArray? = null,
    onSlide: ((Int) -> Unit)? = null,
    onPressedChange: (Boolean) -> Unit,
    onHaptic: () -> Unit,
) = pointerInput(pointerKey, repeat, onSlide != null) {
    coroutineScope {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            down.consume()
            onHaptic()
            val downAt = SystemClock.uptimeMillis()
            var repeatJob: Job? = null
            try {
                onPressedChange(true)
                recordTap(tapSink, down.position, inset)
                onPress()
                if (repeat) {
                    repeatJob = launch {
                        delay(DeleteHold.REPEAT_DELAY_MS)
                        while (isActive) {
                            val heldMs = SystemClock.uptimeMillis() - downAt
                            onHold(heldMs)
                            delay(DeleteHold.interval(heldMs))
                        }
                    }
                }
                if (onSlide == null) {
                    waitForUpOrCancellation()
                } else {
                    // Delete slid left deletes a word per key width
                    // (DeleteSlide); once it slides, holding stops repeating.
                    var sliding = false
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull { it.id == down.id } ?: break
                        if (!change.pressed) {
                            change.consume()
                            break
                        }
                        val steps = DeleteSlide.stepsFor(
                            down.position.x - change.position.x,
                            (size.width - inset[0] - inset[2]).toFloat(),
                        )
                        if (!sliding && steps >= 1) {
                            sliding = true
                            repeatJob?.cancel()
                        }
                        if (sliding) {
                            onSlide(steps)
                            change.consume()
                        }
                    }
                }
            } finally {
                repeatJob?.cancel()
                onPressedChange(false)
            }
        }
    }
}

/**
 * Tap commits a space on up, even one that slides. A still hold arms the
 * trackpad (a haptic); the finger then moves the cursor, by characters
 * sideways and by lines up and down, and lifting types nothing. Still for a
 * second and never moved, the system keyboard picker. See [SpacebarGesture].
 */
private fun Modifier.spacebarGesture(
    pointerKey: String,
    inset: IntArray,
    onTap: () -> Unit,
    onCursorMove: (Int, Int) -> Unit,
    cursorEnabled: () -> Boolean = { true },
    layoutSwipeEnabled: () -> Boolean = { false },
    onLayoutSwipe: (Int) -> Unit = {},
    onArmed: () -> Unit,
    onLongPress: () -> Unit,
    onPressedChange: (Boolean) -> Unit,
    onHaptic: () -> Unit,
) = pointerInput(pointerKey) {
    val step = SpacebarGesture.STEP_DP.dp.toPx()
    val lineStep = SpacebarGesture.LINE_STEP_DP.dp.toPx()
    val slop = viewConfiguration.touchSlop
    coroutineScope {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            down.consume()
            onPressedChange(true)
            onHaptic()
            val tracker = SpacebarGesture(
                stepPx = step,
                lineStepPx = lineStep,
                slopPx = slop,
                pxPerDp = density,
                downX = down.position.x,
                downY = down.position.y,
                downTimeMs = down.uptimeMillis,
                cursorEnabled = cursorEnabled(),
                layoutSwipePx = if (layoutSwipeEnabled()) {
                    SpacebarGesture.layoutSwipePx((size.width - inset[0] - inset[2]).toFloat(), density)
                } else {
                    0f
                },
            )
            val arm = launch {
                delay(SpacebarGesture.ARM_MS)
                if (tracker.armElapsed()) onArmed()
            }
            val picker = launch {
                delay(SpacebarGesture.PICKER_MS)
                if (tracker.pickerElapsed()) {
                    onPressedChange(false)
                    onLongPress()
                }
            }
            try {
                while (true) {
                    val event = awaitPointerEvent()
                    val change = event.changes.firstOrNull { it.id == down.id } ?: break
                    if (!change.pressed) {
                        change.consume()
                        break
                    }
                    val moved = tracker.move(change.position.x, change.position.y, change.uptimeMillis)
                    if (moved.layout != 0) {
                        onPressedChange(false)
                        onHaptic()
                        onLayoutSwipe(moved.layout)
                    } else if (!moved.isEmpty) {
                        onCursorMove(moved.characters, moved.lines)
                        onHaptic()
                    }
                    change.consume()
                }
            } finally {
                arm.cancel()
                picker.cancel()
                onPressedChange(false)
            }
            if (tracker.release()) onTap()
        }
    }
}

private fun Modifier.accentGesture(
    pointerKey: String,
    inset: IntArray,
    variantCount: Int,
    onTap: () -> Unit,
    onVariant: (Int) -> Unit,
    startIndex: () -> Int = { 0 },
    tapSink: FloatArray? = null,
    onPressedChange: (Boolean) -> Unit,
    onAccentIndex: (Int) -> Unit,
    onHaptic: () -> Unit,
    swipeConsumed: MutableState<Boolean>? = null,
    keyLayout: Array<LayoutCoordinates?>,
    parentWidthPx: () -> Float,
    windowOriginX: () -> Float,
) = pointerInput(pointerKey, variantCount) {
    val cellPx = AccentPicker.CELL_DP.dp.toPx()
    val slopSquared = viewConfiguration.touchSlop.let { it * it }
    coroutineScope {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            down.consume()
            onHaptic()
            var showing = false
            var index = 0
            var hold: Job? = null
            var leftKey = false
            // Where the finger was when the row appeared. The row starts on
            // [startIndex], and a finger that has not slid off that spot keeps it.
            var lastPosition = down.position
            var shownAt = down.position
            var slid = false
            fun abortHold() {
                leftKey = true
                hold?.cancel()
                if (showing) {
                    showing = false
                    onAccentIndex(-1)
                }
            }
            fun indexFor(position: Offset): Int {
                val coords = keyLayout[0] ?: return AccentPicker.indexAt(
                    x = position.x,
                    rowLeft = 0f,
                    cellPx = cellPx,
                    count = variantCount,
                )
                val origin = windowOriginX()
                // [keyLayout] is the drawn key; the finger is in the touch
                // rectangle around it.
                val fingerX = coords.localToWindow(
                    Offset(position.x - inset[0], position.y - inset[1]),
                ).x - origin
                val centerX = coords.localToWindow(
                    Offset(coords.size.width / 2f, 0f),
                ).x - origin
                val left = AccentPicker.rowLeft(
                    centerX = centerX,
                    count = variantCount,
                    cellPx = cellPx,
                    parentWidth = parentWidthPx(),
                )
                return AccentPicker.indexAt(fingerX, left, cellPx, variantCount)
            }
            try {
                onPressedChange(true)
                recordTap(tapSink, down.position, inset)
                onTap()
                hold = launch {
                    delay(AccentPicker.HOLD_MS)
                    if (leftKey || swipeConsumed?.value == true) return@launch
                    showing = true
                    shownAt = lastPosition
                    // "Quick accents" starts on the letter's main accent.
                    index = startIndex().coerceIn(0, (variantCount - 1).coerceAtLeast(0))
                    onAccentIndex(index)
                    onHaptic()
                }
                while (true) {
                    val event = awaitPointerEvent()
                    val change = event.changes.firstOrNull { it.id == down.id } ?: break
                    if (!change.pressed) {
                        change.consume()
                        break
                    }
                    if (swipeConsumed?.value == true) {
                        abortHold()
                        change.consume()
                        break
                    }
                    lastPosition = change.position
                    val dx = change.position.x - down.position.x
                    val dy = change.position.y - down.position.y
                    if (!showing && !leftKey && dx * dx + dy * dy > slopSquared) {
                        // Swipe or a flick off the key: do not let the hold
                        // pop the accent row over the trail.
                        abortHold()
                    }
                    if (showing && !slid && (change.position - shownAt).getDistanceSquared() > slopSquared) {
                        slid = true
                    }
                    if (showing && !slid) {
                        change.consume()
                    } else if (showing) {
                        val next = indexFor(change.position)
                        if (next != index) {
                            index = next
                            onAccentIndex(index)
                            onHaptic()
                        }
                        change.consume()
                    }
                }
            } finally {
                hold?.cancel()
                onPressedChange(false)
                onAccentIndex(-1)
            }
            if (swipeConsumed?.value != true && showing && !leftKey) {
                onVariant(index)
            }
        }
    }
}

@Composable
private fun KeyContent(
    key: KeyboardKey,
    displayLabel: String,
    shift: ShiftState,
    returnKey: ReturnKeyKind,
    tint: Color,
    hint: String? = null,
) {
    when (key.type) {
        KeyboardKeyType.SHIFT -> KeyboardIcon(
            if (shift == ShiftState.LOCKED) Glyph.CAPS_LOCK else Glyph.SHIFT,
            tint,
        )
        KeyboardKeyType.DELETE -> KeyboardIcon(Glyph.DELETE, tint)
        KeyboardKeyType.RETURN -> when (returnKey) {
            ReturnKeyKind.ENTER -> KeyboardIcon(Glyph.ENTER, tint)
            ReturnKeyKind.SEARCH -> KeyboardIcon(Glyph.SEARCH, tint)
            ReturnKeyKind.NEXT -> KeyboardIcon(Glyph.NEXT, tint)
            ReturnKeyKind.PREVIOUS -> KeyboardIcon(Glyph.PREVIOUS, tint)
            ReturnKeyKind.DONE -> KeyboardIcon(Glyph.DONE, tint)
            ReturnKeyKind.GO -> KeyLabel("Go", tint, utility = true)
            ReturnKeyKind.SEND -> KeyLabel("Send", tint, utility = true)
        }
        KeyboardKeyType.SPACE -> {
            // Unlabeled, same as the system space bar, unless several layouts
            // are on: then it names the one that is up, as Gboard and iOS do.
            key.caption?.let {
                Text(
                    text = it,
                    color = tint.copy(alpha = 0.6f),
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        KeyboardKeyType.LANGUAGE -> KeyboardIcon(Glyph.GLOBE, tint)
        // Drawn like the other function keys. The label was a ☺ character,
        // which most fonts render as a full-colour emoji: the one coloured
        // glyph on the keyboard, and not the colour of the keys around it.
        KeyboardKeyType.LAYER_SWITCH -> if (key.targetLayer == KeyboardLayer.EMOJI) {
            KeyboardIcon(Glyph.EMOJI, tint)
        } else {
            KeyLabel(displayLabel, tint, utility = true)
        }
        KeyboardKeyType.CHARACTER -> {
            if (key.caption != null) {
                // A dial pad's 2 with ABC under it.
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    KeyLabel(displayLabel, tint, utility = false, captioned = true)
                    Text(
                        text = key.caption,
                        color = tint.copy(alpha = 0.6f),
                        fontSize = with(LocalDensity.current) { 10.dp.toSp() },
                        lineHeight = with(LocalDensity.current) { 11.dp.toSp() },
                    )
                }
            } else if (hint == null) {
                KeyLabel(displayLabel, tint, utility = false)
            } else {
                Box(Modifier.fillMaxWidth().fillMaxHeight()) {
                    // Fixed size, not scaled with the font: at a large font
                    // the mark grew into the label it annotates.
                    Text(
                        text = hint,
                        color = tint.copy(alpha = 0.38f),
                        fontSize = with(LocalDensity.current) { 10.dp.toSp() },
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = 2.dp, end = 3.dp),
                    )
                    Box(Modifier.align(Alignment.Center)) {
                        KeyLabel(displayLabel, tint, utility = false)
                    }
                }
            }
        }
    }
}

@Composable
private fun KeyLabel(text: String, color: Color, utility: Boolean, captioned: Boolean = false) {
    Text(
        text = text,
        color = color,
        // Letters at Gboard's size, measured against it on the same screen
        // (its glyphs were a quarter taller than our 22 sp). A dial-pad key
        // also carries its letters under the digit, so it keeps the smaller
        // size: at 27 sp a Compact key at a large font had no room for them.
        fontSize = when {
            utility -> 13.sp
            captioned -> 22.sp
            else -> 27.sp
        },
        fontWeight = if (utility) FontWeight.Medium else FontWeight.Normal,
    )
}

private enum class Glyph {
    MIC,
    STOP,
    SHIFT,
    CAPS_LOCK,
    DELETE,
    GLOBE,
    ENTER,
    SEARCH,
    NEXT,
    PREVIOUS,
    DONE,
    CLIPBOARD,
    EMOJI,
}

@Composable
private fun KeyboardIcon(
    glyph: Glyph,
    tint: Color,
    modifier: Modifier = Modifier.size(23.dp),
) {
    Canvas(modifier) {
        val stroke = Stroke(
            width = 1.9.dp.toPx(),
            cap = StrokeCap.Round,
            join = StrokeJoin.Round,
        )
        val w = size.width
        val h = size.height
        when (glyph) {
            Glyph.MIC -> {
                drawRoundRect(
                    color = tint,
                    topLeft = Offset(w * 0.34f, h * 0.08f),
                    size = Size(w * 0.32f, h * 0.52f),
                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(w * 0.16f),
                    style = stroke,
                )
                drawArc(
                    color = tint,
                    startAngle = 0f,
                    sweepAngle = 180f,
                    useCenter = false,
                    topLeft = Offset(w * 0.2f, h * 0.3f),
                    size = Size(w * 0.6f, h * 0.45f),
                    style = stroke,
                )
                drawLine(tint, Offset(w * 0.5f, h * 0.75f), Offset(w * 0.5f, h * 0.91f), stroke.width)
                drawLine(tint, Offset(w * 0.34f, h * 0.91f), Offset(w * 0.66f, h * 0.91f), stroke.width)
            }
            Glyph.STOP -> drawRoundRect(
                color = tint,
                topLeft = Offset(w * 0.27f, h * 0.27f),
                size = Size(w * 0.46f, h * 0.46f),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(2.dp.toPx()),
            )
            Glyph.SHIFT, Glyph.CAPS_LOCK -> {
                val path = Path().apply {
                    moveTo(w * 0.16f, h * 0.48f)
                    lineTo(w * 0.5f, h * 0.13f)
                    lineTo(w * 0.84f, h * 0.48f)
                    lineTo(w * 0.65f, h * 0.48f)
                    lineTo(w * 0.65f, h * 0.83f)
                    lineTo(w * 0.35f, h * 0.83f)
                    lineTo(w * 0.35f, h * 0.48f)
                    close()
                }
                drawPath(path, tint, style = stroke)
                if (glyph == Glyph.CAPS_LOCK) {
                    drawLine(tint, Offset(w * 0.32f, h * 0.96f), Offset(w * 0.68f, h * 0.96f), stroke.width)
                }
            }
            Glyph.DELETE -> {
                val path = Path().apply {
                    moveTo(w * 0.08f, h * 0.5f)
                    lineTo(w * 0.3f, h * 0.22f)
                    lineTo(w * 0.9f, h * 0.22f)
                    lineTo(w * 0.9f, h * 0.78f)
                    lineTo(w * 0.3f, h * 0.78f)
                    close()
                }
                drawPath(path, tint, style = stroke)
                drawLine(tint, Offset(w * 0.48f, h * 0.38f), Offset(w * 0.72f, h * 0.62f), stroke.width)
                drawLine(tint, Offset(w * 0.72f, h * 0.38f), Offset(w * 0.48f, h * 0.62f), stroke.width)
            }
            Glyph.GLOBE -> {
                drawCircle(tint, radius = w * 0.4f, style = stroke)
                drawOval(tint, topLeft = Offset(w * 0.34f, h * 0.1f), size = Size(w * 0.32f, h * 0.8f), style = stroke)
                drawLine(tint, Offset(w * 0.12f, h * 0.5f), Offset(w * 0.88f, h * 0.5f), stroke.width)
            }
            Glyph.ENTER -> {
                drawLine(tint, Offset(w * 0.83f, h * 0.23f), Offset(w * 0.83f, h * 0.62f), stroke.width)
                drawLine(tint, Offset(w * 0.83f, h * 0.62f), Offset(w * 0.25f, h * 0.62f), stroke.width)
                drawLine(tint, Offset(w * 0.25f, h * 0.62f), Offset(w * 0.43f, h * 0.44f), stroke.width)
                drawLine(tint, Offset(w * 0.25f, h * 0.62f), Offset(w * 0.43f, h * 0.8f), stroke.width)
            }
            Glyph.SEARCH -> {
                drawCircle(tint, center = Offset(w * 0.44f, h * 0.42f), radius = w * 0.26f, style = stroke)
                drawLine(tint, Offset(w * 0.63f, h * 0.62f), Offset(w * 0.86f, h * 0.85f), stroke.width)
            }
            Glyph.NEXT, Glyph.PREVIOUS -> {
                val direction = if (glyph == Glyph.NEXT) 1f else -1f
                val start = if (direction > 0) w * 0.25f else w * 0.75f
                val end = if (direction > 0) w * 0.75f else w * 0.25f
                drawLine(tint, Offset(start, h * 0.5f), Offset(end, h * 0.5f), stroke.width)
                drawLine(tint, Offset(end, h * 0.5f), Offset(end - direction * w * 0.2f, h * 0.3f), stroke.width)
                drawLine(tint, Offset(end, h * 0.5f), Offset(end - direction * w * 0.2f, h * 0.7f), stroke.width)
            }
            Glyph.DONE -> {
                drawLine(tint, Offset(w * 0.15f, h * 0.52f), Offset(w * 0.42f, h * 0.78f), stroke.width)
                drawLine(tint, Offset(w * 0.42f, h * 0.78f), Offset(w * 0.86f, h * 0.26f), stroke.width)
            }
            Glyph.CLIPBOARD -> {
                drawRoundRect(
                    color = tint,
                    topLeft = Offset(w * 0.22f, h * 0.22f),
                    size = Size(w * 0.56f, h * 0.68f),
                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(2.dp.toPx()),
                    style = stroke,
                )
                drawRoundRect(
                    color = tint,
                    topLeft = Offset(w * 0.34f, h * 0.1f),
                    size = Size(w * 0.32f, h * 0.2f),
                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(1.5.dp.toPx()),
                    style = stroke,
                )
                drawLine(tint, Offset(w * 0.34f, h * 0.48f), Offset(w * 0.66f, h * 0.48f), stroke.width)
                drawLine(tint, Offset(w * 0.34f, h * 0.64f), Offset(w * 0.58f, h * 0.64f), stroke.width)
            }
            Glyph.EMOJI -> {
                drawCircle(tint, radius = w * 0.38f, style = stroke)
                drawCircle(tint, radius = w * 0.045f, center = Offset(w * 0.37f, h * 0.41f))
                drawCircle(tint, radius = w * 0.045f, center = Offset(w * 0.63f, h * 0.41f))
                drawArc(
                    color = tint,
                    startAngle = 25f,
                    sweepAngle = 130f,
                    useCenter = false,
                    topLeft = Offset(w * 0.32f, h * 0.36f),
                    size = Size(w * 0.36f, h * 0.3f),
                    style = stroke,
                )
            }
        }
    }
}

private fun keyDescription(
    key: KeyboardKey,
    displayLabel: String,
    returnKey: ReturnKeyKind,
    shift: ShiftState,
): String = when (key.type) {
    KeyboardKeyType.CHARACTER -> displayLabel
    KeyboardKeyType.SHIFT -> when (shift) {
        ShiftState.OFF -> "Shift"
        ShiftState.ONCE -> "Shift on"
        ShiftState.LOCKED -> "Caps lock on"
    }
    KeyboardKeyType.DELETE -> "Delete"
    KeyboardKeyType.LANGUAGE -> "Next language"
    KeyboardKeyType.SPACE ->
        "Space. Touch and hold, then slide to move the cursor. Keep holding to switch keyboards."
    KeyboardKeyType.RETURN -> when (returnKey) {
        ReturnKeyKind.ENTER -> "Enter"
        ReturnKeyKind.GO -> "Go"
        ReturnKeyKind.NEXT -> "Next"
        ReturnKeyKind.SEARCH -> "Search"
        ReturnKeyKind.SEND -> "Send"
        ReturnKeyKind.DONE -> "Done"
        ReturnKeyKind.PREVIOUS -> "Previous"
    }
    KeyboardKeyType.LAYER_SWITCH -> when (key.targetLayer) {
        KeyboardLayer.EMOJI -> "Show emoji keyboard"
        KeyboardLayer.LETTERS -> "Show letters keyboard"
        KeyboardLayer.NUMBERS -> "Show numbers keyboard"
        KeyboardLayer.PHONE -> "Show phone keypad"
        KeyboardLayer.NUMPAD -> "Show number pad"
        KeyboardLayer.SYMBOLS -> "Show symbols keyboard"
        null -> "Switch keyboard layer"
    }
}

private fun formatDuration(millis: Long): String = ElapsedTime.format(millis)
