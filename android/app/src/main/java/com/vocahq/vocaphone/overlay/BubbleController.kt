package com.vocahq.vocaphone.overlay

import android.annotation.SuppressLint
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.PixelFormat
import android.os.SystemClock
import android.provider.Settings
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.ImageButton
import android.widget.TextView
import android.widget.Toast
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat.AccessibilityActionCompat
import com.vocahq.vocaphone.R
import com.vocahq.vocaphone.core.DictationPhase
import com.vocahq.vocaphone.core.DictationState
import com.vocahq.vocaphone.core.ElapsedTime
import com.vocahq.vocaphone.dictation.DictationController
import com.vocahq.vocaphone.dictation.DictationService
import com.vocahq.vocaphone.dictation.DictationSource
import kotlin.math.abs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.launch

/**
 * The floating dictation bubble. It never takes focus, so the user's own
 * keyboard stays active and ordinary typing is unaffected.
 */
class BubbleController(
    private val context: Context,
    private val dictation: DictationController,
) {
    private val windowManager = context.getSystemService(WindowManager::class.java)
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private val longPressTimeout = ViewConfiguration.getLongPressTimeout().toLong()
    private val overlayNotice = OverlayPermissionNotice(context)

    private var root: View? = null
    private var status: TextView? = null
    private var mic: ImageButton? = null
    private var finish: ImageButton? = null
    private var cancel: ImageButton? = null
    private var copy: TextView? = null

    private var scope: CoroutineScope? = null
    private var snoozedUntilElapsed = 0L
    private var pushToTalkActive = false

    /** Set by a tap on ✕; cleared when the keyboard closes or the app changes. */
    private var dismissed = false
    private var imeWasVisible = false

    val isSnoozed: Boolean
        get() = SystemClock.elapsedRealtime() < snoozedUntilElapsed

    val isDismissed: Boolean
        get() = dismissed

    /**
     * A ✕ dismissal means "not for this typing session", so it lasts exactly
     * until the keyboard goes away. Closing and reopening the keyboard brings
     * the bubble back — matching what reopening it looks like to the user.
     */
    fun onImeVisibility(visible: Boolean) {
        if (imeWasVisible && !visible) dismissed = false
        imeWasVisible = visible
    }

    /**
     * A new foreground app ends the typing session too: the keyboard often
     * stays open across apps, so IME-close alone could hold a dismissal —
     * and the bubble — for an arbitrarily long run of field switches.
     */
    fun onFocusedPackageChanged() {
        dismissed = false
    }

    private val layoutParams = WindowManager.LayoutParams(
        WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        // No FLAG_LAYOUT_NO_LIMITS: the bubble grows when its status text appears,
        // and being allowed past the screen edge is what clipped it there.
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,
        PixelFormat.TRANSLUCENT,
    ).apply {
        // Anchored by its right edge: the bubble grows and shrinks with its
        // status text, and an END anchor makes that growth extend leftward and
        // collapse back to the same spot instead of walking across the screen.
        gravity = Gravity.TOP or Gravity.END
        x = 0
        y = 0
    }

    fun attach(scope: CoroutineScope) {
        this.scope = scope
        dictation.state
            .onEach(::render)
            .launchIn(scope)
    }

    fun detach() {
        // The service is unbinding, so the busy rule in hide() cannot apply:
        // an overlay left up now would have nobody owning it.
        forceHide()
    }

    // An overlay has no parent view; its layout parameters come from the
    // WindowManager below, so a null root is the only option here.
    @SuppressLint("InflateParams")
    fun show() {
        if (root != null) return
        if (isSnoozed || dismissed) return
        // The one failure the user cannot see from here: they are typing in
        // another app, so the only way to explain the missing bubble is to
        // notify. See OverlayNoticePolicy.
        if (!Settings.canDrawOverlays(context)) {
            overlayNotice.onBubbleBlocked()
            return
        }
        overlayNotice.onOverlayAvailable()

        val view = LayoutInflater.from(context).inflate(R.layout.view_bubble, null, false)
        status = view.findViewById(R.id.bubble_status)
        mic = view.findViewById(R.id.bubble_mic)
        finish = view.findViewById(R.id.bubble_finish)
        cancel = view.findViewById(R.id.bubble_cancel)
        copy = view.findViewById(R.id.bubble_copy)

        if (layoutParams.y == 0) {
            // First show: flush against the right edge, halfway down. With END
            // gravity, x is the distance in from the right edge.
            layoutParams.y = windowManager.currentWindowMetrics.bounds.height() / 2
        }

        mic?.setOnTouchListener(MicTouchListener())
        finish?.setOnClickListener { DictationService.send(context, DictationService.ACTION_FINISH) }
        cancel?.setOnClickListener { onCancelTapped() }
        copy?.setOnClickListener { copyTranscript() }
        cancel?.setOnLongClickListener {
            snooze()
            true
        }
        // The long-press hides the bubble for a quarter of an hour, which
        // nothing on screen said. TalkBack names it as an action, and the
        // snooze itself says so with a toast.
        cancel?.let {
            ViewCompat.replaceAccessibilityAction(
                it,
                AccessibilityActionCompat.ACTION_LONG_CLICK,
                SNOOZE_LABEL,
                null,
            )
        }

        runCatching { windowManager.addView(view, layoutParams) }
            .onSuccess { root = view }
        render(dictation.state.value)
    }

    fun hide() {
        val view = root ?: return
        // Never pull the bubble out from under a dictation in progress.
        if (dictation.state.value.phase.isBusy) return
        runCatching { windowManager.removeView(view) }
        root = null
        status = null
        mic = null
        finish = null
        cancel = null
        copy = null
    }

    /** Long-press only: gets out of the way without turning the feature off. */
    private fun snooze() {
        snoozedUntilElapsed = SystemClock.elapsedRealtime() + SNOOZE_MILLIS
        if (dictation.state.value.phase.isBusy) {
            DictationService.send(context, DictationService.ACTION_CANCEL)
        }
        dictation.clearTransient()
        forceHide()
        Toast.makeText(context, "Dictation bubble hidden for 15 minutes", Toast.LENGTH_SHORT).show()
    }

    private fun forceHide() {
        val view = root ?: return
        runCatching { windowManager.removeView(view) }
        root = null
        status = null
        mic = null
        finish = null
        cancel = null
        copy = null
    }

    private fun onCancelTapped() {
        val phase = dictation.state.value.phase
        when {
            // Mid-dictation, ✕ cancels the dictation; the bubble stays.
            phase.isBusy -> DictationService.send(context, DictationService.ACTION_CANCEL)
            // A failure or leftover result: first tap clears it back to idle.
            phase != DictationPhase.IDLE -> dictation.clearTransient()
            // Idle: dismiss for this typing session only, not for 15 minutes.
            else -> {
                dismissed = true
                forceHide()
            }
        }
    }

    private fun render(state: DictationState) {
        val view = root ?: return
        // Streaming partials are deliberately not shown here. They rewrite
        // themselves as the model catches up and only settle after the gateway's
        // post-processing, so a live preview next to the text field the user is
        // dictating into is noise — and wrong often enough to be distracting.
        // Level updates arrive ten times a second; the text changes once.
        // setText relays out the overlay even for the same string.
        val line = bubbleStatusLine(state)
        if (status?.text?.toString() != line) status?.text = line
        status?.visibility = if (state.phase == DictationPhase.IDLE) View.GONE else View.VISIBLE
        // FLAG_KEEP_SCREEN_ON on the overlay's own window, for as long as it
        // is attached: the screen sleeping mid-dictation lost it (#403).
        view.keepScreenOn = state.phase.keepsScreenOn
        finish?.visibility = if (state.phase.holdsMicrophone) View.VISIBLE else View.GONE
        copy?.visibility = if (bubbleOffersCopy(state)) View.VISIBLE else View.GONE
        mic?.isSelected = state.phase.holdsMicrophone
        // Retry only for a failure that kept its recording: for any other, a
        // tap starts a new dictation, and a retry arrow promised otherwise.
        mic?.setImageResource(
            when {
                state.canRetry -> R.drawable.ic_retry
                state.phase == DictationPhase.PERMISSION_REPAIR -> R.drawable.ic_warning
                else -> R.drawable.ic_dictation
            }
        )
        // The mic said "Dictate" whatever it was about to do.
        mic?.contentDescription = bubbleMicLabel(state)
        view.contentDescription = state.statusText
        // Showing or hiding the status text changes the bubble's width, so its
        // position has to be re-checked against the screen every time.
        clampToScreen()
    }

    /** Keeps the whole bubble on screen after a resize or a drag. */
    private fun clampToScreen() {
        val view = root ?: return
        view.post {
            val current = root ?: return@post
            val width = current.width
            val height = current.height
            if (width <= 0 || height <= 0) return@post

            val bounds = windowManager.currentWindowMetrics.bounds
            val x = layoutParams.x.coerceIn(0, (bounds.width() - width).coerceAtLeast(0))
            val y = layoutParams.y.coerceIn(0, (bounds.height() - height).coerceAtLeast(0))
            if (x == layoutParams.x && y == layoutParams.y) return@post

            layoutParams.x = x
            layoutParams.y = y
            runCatching { windowManager.updateViewLayout(current, layoutParams) }
        }
    }

    private fun toggle() {
        val phase = dictation.state.value.phase
        when {
            phase.holdsMicrophone -> DictationService.send(context, DictationService.ACTION_FINISH)
            dictation.state.value.canRetry -> {
                dictation.state.value.sessionId?.let {
                    dictation.retry(it.toString(), DictationSource.FLOATING)
                }
            }

            // Same re-check as the keyboard: a permission granted since the
            // repair appeared starts the dictation instead of opening the app.
            phase == DictationPhase.PERMISSION_REPAIR -> {
                val owner = scope
                if (owner == null) {
                    openCompanionApp(dictation.state.value.repairPage)
                } else {
                    owner.launch {
                        if (dictation.recheckRepair(DictationSource.FLOATING)) {
                            DictationService.start(context, DictationSource.FLOATING)
                        } else {
                            openCompanionApp(dictation.state.value.repairPage)
                        }
                    }
                }
            }
            phase.isBusy -> Unit
            else -> {
                dictation.clearTransient()
                DictationService.start(context, DictationSource.FLOATING)
            }
        }
    }

    /**
     * The one way a transcript reaches the clipboard from the bubble: the
     * user tapped Copy. Never on its own, and never pasted (#476). History
     * already holds it either way.
     */
    private fun copyTranscript() {
        val state = dictation.state.value
        if (!bubbleOffersCopy(state)) return
        val transcript = state.transcript ?: return
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
        runCatching { clipboard.setPrimaryClip(ClipData.newPlainText("VocaPhone dictation", transcript)) }
            .onSuccess { dictation.clearTransient() }
    }

    private fun openCompanionApp(page: String? = null) {
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
        launch.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
        if (!page.isNullOrEmpty()) {
            // Delivered to an app that is already open, not just raised.
            launch.addFlags(
                android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP or android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
            launch.putExtra(com.vocahq.vocaphone.ui.MainActivity.EXTRA_OPEN_SETTINGS, true)
            launch.putExtra(com.vocahq.vocaphone.ui.MainActivity.EXTRA_SETTINGS_PAGE, page)
        }
        context.startActivity(launch)
    }

    /**
     * Tap to start and tap to finish, hold for push-to-talk, drag to move. All
     * three share one listener because they are the same gesture until the user
     * commits to one.
     */
    private inner class MicTouchListener : View.OnTouchListener {
        private var downX = 0f
        private var downY = 0f
        private var originX = 0
        private var originY = 0
        private var dragging = false
        private var pushToTalkArm: Runnable? = null

        private fun disarmPushToTalk(view: View) {
            pushToTalkArm?.let(view::removeCallbacks)
            pushToTalkArm = null
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouch(view: View, event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    originX = layoutParams.x
                    originY = layoutParams.y
                    dragging = false
                    pushToTalkActive = false
                    // Push-to-talk starts on the long-press timeout itself, not
                    // on a MOVE: a finger held still produces none, so waiting
                    // for movement turned stationary holds into taps.
                    pushToTalkArm = Runnable {
                        if (!dragging && !pushToTalkActive &&
                            !dictation.state.value.phase.isBusy
                        ) {
                            pushToTalkActive = true
                            dictation.clearTransient()
                            DictationService.start(context, DictationSource.FLOATING)
                        }
                    }.also { view.postDelayed(it, longPressTimeout) }
                    return true
                }

                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (!dragging && (abs(dx) > touchSlop || abs(dy) > touchSlop)) {
                        dragging = true
                        disarmPushToTalk(view)
                    }
                    if (dragging) {
                        // END gravity: x measures in from the right edge, so a
                        // rightward finger movement shrinks it.
                        layoutParams.x = originX - dx.toInt()
                        layoutParams.y = originY + dy.toInt()
                        root?.let { runCatching { windowManager.updateViewLayout(it, layoutParams) } }
                        return true
                    }
                    return true
                }

                MotionEvent.ACTION_UP -> {
                    disarmPushToTalk(view)
                    when {
                        // First: a hold that started dictating can also have
                        // slid into a drag, and letting go still ends the take.
                        pushToTalkActive -> {
                            clampToScreen()
                            DictationService.send(context, DictationService.ACTION_FINISH)
                        }
                        dragging -> clampToScreen()
                        else -> {
                            view.performClick()
                            toggle()
                        }
                    }
                    pushToTalkActive = false
                    return true
                }

                MotionEvent.ACTION_CANCEL -> {
                    disarmPushToTalk(view)
                    if (pushToTalkActive) DictationService.send(context, DictationService.ACTION_CANCEL)
                    pushToTalkActive = false
                    return true
                }
            }
            return false
        }
    }

    private companion object {
        const val SNOOZE_MILLIS = 15 * 60 * 1000L
        const val SNOOZE_LABEL = "Hide the bubble for 15 minutes"
    }
}

/**
 * The line beside the bubble's mic. While recording it carries the elapsed
 * time, as the keyboard's bar does; the bubble's TalkBack label stays the phase
 * alone so a screen reader is not read a clock every second.
 */
internal fun bubbleStatusLine(state: DictationState): String = when {
    state.phase == DictationPhase.LISTENING && state.approachingLimit ->
        "${ElapsedTime.format(state.recordedMillis)} · one minute left"
    state.phase == DictationPhase.LISTENING ->
        "Listening · ${ElapsedTime.format(state.recordedMillis)}"
    else -> bubbleStatus(state)
}

/**
 * Copy is offered for a transcript that is not in the field: the editor
 * dropped it, or automatic insertion is off. Nothing else has text to copy.
 */
internal fun bubbleOffersCopy(state: DictationState): Boolean =
    state.phase == DictationPhase.READY_TO_INSERT && !state.transcript.isNullOrBlank()

/**
 * The bubble's status line. "Ready to insert" read as if a tap would insert
 * it, and the bubble had no way to: say where the words are instead.
 */
internal fun bubbleStatus(state: DictationState): String =
    if (bubbleOffersCopy(state)) "Not inserted. In History" else state.statusText

/** What the bubble's mic says it will do, for TalkBack. */
internal fun bubbleMicLabel(state: DictationState): String = when {
    state.phase.holdsMicrophone -> "Finish dictation"
    state.phase.isBusy -> state.statusText
    state.canRetry -> "Retry dictation"
    state.phase == DictationPhase.PERMISSION_REPAIR -> "${state.repairTitle}. Open VocaPhone"
    else -> "Dictate"
}
