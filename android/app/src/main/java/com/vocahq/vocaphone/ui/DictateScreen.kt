package com.vocahq.vocaphone.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AssistChip
import androidx.compose.material3.AssistChipDefaults
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.vocahq.vocaphone.BuildConfig
import com.vocahq.vocaphone.R
import com.vocahq.vocaphone.core.DictationPhase
import com.vocahq.vocaphone.core.DictationState
import com.vocahq.vocaphone.core.MissingPermission
import com.vocahq.vocaphone.local.LocalModelState
import com.vocahq.vocaphone.core.TextInsertion
import com.vocahq.vocaphone.local.LocalModelCatalog
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import com.vocahq.vocaphone.telemetry.TelemetryInspectPayload

internal object DictateCopy {
    const val DICTATE = "Dictate"
    const val CLEAR = "Clear"
    const val LANGUAGE = "Language"
    const val STYLE = "Writing style"
    const val MODEL = "Model"
    const val GATEWAY = "Gateway"
    const val NO_MODEL = "No model"
    const val DOWNLOADING = "Downloading…"
    const val COPY = "Copy"
    const val SHARE = "Share"
    const val SPEECH = "Speech"

    /**
     * One line. It used to be four rules, two of them about cancelling, and
     * "Nothing here is uploaded" was false for anyone using a gateway.
     */
    const val HINT = "Tap Dictate and start talking."
}

/**
 * In-app dictation. The transcript lands in a scratchpad the user can edit.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun DictateScreen(
    state: DictationState,
    settings: VocaPhoneSettings,
    setup: SetupStatus,
    localModels: LocalModelState,
    onCancelLocalModelDownload: () -> Unit,
    onStart: () -> Unit,
    onFinish: () -> Unit,
    onCancel: () -> Unit,
    onRetry: (String) -> Unit,
    onDismiss: () -> Unit,
    onOpenGateway: () -> Unit,
    onRefreshSetup: () -> Unit,
    onOpenLanguage: () -> Unit,
    onOpenStyle: () -> Unit,
    onOpenModel: () -> Unit,
    onTelemetryDecision: (Boolean) -> Unit,
    telemetryInspect: () -> TelemetryInspectPayload,
    telemetryPendingCount: () -> Int,
    telemetryDeliveryStatus: () -> String,
    modifier: Modifier = Modifier,
    /** X build only: the prominent accessibility disclosure's "I understand" action. */
    onAcceptDisclosure: () -> Unit = {},
) {
    var scratchpad by remember { mutableStateOf(TextFieldValue()) }
    val context = LocalContext.current
    val imeVisible = WindowInsets.isImeVisible

    // A finished in-app dictation is spliced at the scratchpad cursor.
    LaunchedEffect(state.transcript, state.phase) {
        val transcript = state.transcript
        if (transcript != null && state.phase == DictationPhase.READY_TO_INSERT) {
            val text = scratchpad.text
            val selection = scratchpad.selection
            val plan = TextInsertion.plan(
                text,
                selection.start,
                selection.end,
                transcript,
                keepsEdgeBreaks = settings.spokenPunctuation,
            )
            if (plan != null) {
                scratchpad = TextFieldValue(
                    text = plan.updatedText,
                    selection = androidx.compose.ui.text.TextRange(plan.cursor),
                )
            }
            onDismiss()
        }
    }

    // Guided setup asks once, at its end -- but only people who go through
    // setup ever reach that screen. Everyone upgrading from an earlier beta
    // already has onboardingComplete set, so SetupScreen never renders for
    // them and they would never be asked at all. Asking here covers them, in
    // the same dialog rather than a card in this column: the column does not
    // scroll, so a card that tall hid both answers off the bottom of the phone.
    if (BuildConfig.TELEMETRY && settings.onboardingComplete && !settings.telemetryAsked) {
        UsageReportingDialog(
            onDecision = onTelemetryDecision,
            inspect = telemetryInspect,
            pendingCount = telemetryPendingCount,
            deliveryStatus = telemetryDeliveryStatus,
        )
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .wrapContentWidth(Alignment.CenterHorizontally)
            .widthIn(max = AppContentMaxWidth)
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
        ) {
            // The scratchpad takes whatever height the chips, status and
            // repair notices above it leave, so its Copy / Share / Clear row
            // ends on screen. Only when that would squeeze it under
            // ScratchpadMinHeight (landscape, a large font scale, a long
            // repair list) does the region grow past the screen and scroll.
            // It used to be the region's height less a fixed 64 dp, which two
            // rows of chips already exceeded on an ordinary 1080 x 2400 phone.
            val showHint = showScratchpadHint(scratchpad.text, state.phase)
            val fieldColors = TextFieldDefaults.colors(
                // The card behind the field draws the fill, so the actions
                // row can share it without sitting on top of the text.
                focusedContainerColor = Color.Transparent,
                unfocusedContainerColor = Color.Transparent,
                disabledContainerColor = Color.Transparent,
                focusedIndicatorColor = Color.Transparent,
                unfocusedIndicatorColor = Color.Transparent,
                disabledIndicatorColor = Color.Transparent,
                // An empty focused pad would otherwise put a caret on the
                // first bullet.
                cursorColor = if (showHint) {
                    Color.Transparent
                } else {
                    MaterialTheme.colorScheme.primary
                },
            )
            HeaderAndFill(
                available = maxHeight,
                minFill = ScratchpadMinHeight,
                spacing = 12.dp,
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                header = {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        // Setup can finish while the model is still downloading, and
                        // this is where someone who left early sees where it got to.
                        if (settings.localTranscriptionEnabled && localModels.downloading != null) {
                            ModelDownloadCard(state = localModels, onCancelDownload = onCancelLocalModelDownload)
                        }
                        FlowRow(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            DictateAssistChip(
                                icon = R.drawable.ic_language,
                                label = settings.effectiveLanguage.displayName,
                                contentDescription = "${DictateCopy.LANGUAGE}, ${settings.effectiveLanguage.displayName}",
                                onClick = onOpenLanguage,
                            )
                            DictateAssistChip(
                                icon = R.drawable.ic_style,
                                label = settings.style.displayName,
                                contentDescription = "${DictateCopy.STYLE}, ${settings.style.displayName}",
                                onClick = onOpenStyle,
                            )
                            val modelLabel = dictateModelChipLabel(settings, localModels.downloading)
                            DictateAssistChip(
                                icon = if (settings.localTranscriptionEnabled) {
                                    R.drawable.ic_models
                                } else {
                                    R.drawable.ic_connection
                                },
                                label = compactModelChipLabel(modelLabel),
                                // "Gateway" names where speech goes, not a model.
                                contentDescription = if (settings.localTranscriptionEnabled) {
                                    "${DictateCopy.MODEL}, $modelLabel"
                                } else {
                                    "${DictateCopy.SPEECH}, $modelLabel"
                                },
                                onClick = onOpenModel,
                            )
                        }

                        if (
                            showDictateStatus(state.phase) ||
                            state.isRecording ||
                            state.phase == DictationPhase.FAILED
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                if (showDictateStatus(state.phase)) {
                                    Text(state.statusText, style = MaterialTheme.typography.bodyLarge)
                                }
                                if (state.isRecording) {
                                    LinearProgressIndicator(
                                        progress = { state.level.coerceIn(0f, 1f) },
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                    // Time and microphone: what someone dictating can use.
                                    // Streaming versus batch upload is the engine's business.
                                    Text(
                                        "${state.recordedMillis / 1000}s" +
                                            (state.inputRouteLabel?.let { " · $it" } ?: ""),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                    if (state.approachingLimit) {
                                        Text(
                                            "One minute left before this recording stops.",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.error,
                                        )
                                    }
                                    if (state.partialTranscript.isNotEmpty()) {
                                        Text(
                                            state.partialTranscript,
                                            style = MaterialTheme.typography.bodyMedium,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                }
                                if (state.phase == DictationPhase.FAILED) {
                                    Text(
                                        state.failure?.message.orEmpty(),
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = MaterialTheme.colorScheme.error,
                                    )
                                }
                            }
                        }

                        SetupRepair(
                            status = setup,
                            onOpenGateway = onOpenGateway,
                            onRefreshSetup = onRefreshSetup,
                            onDevice = settings.localTranscriptionEnabled,
                            onOpenModel = onOpenModel,
                            onAcceptDisclosure = onAcceptDisclosure,
                        )
                        // A model still downloading is not a setup step to repair —
                        // SetupRepair has nothing to show for it — so a tap on Dictate
                        // used to do nothing visible at all. Say the same thing the
                        // keyboard says.
                        if (state.phase == DictationPhase.PERMISSION_REPAIR && state.missingPermissions.any {
                                it == MissingPermission.MODEL_DOWNLOADING || it == MissingPermission.LOCAL_MODEL_UNAVAILABLE
                            }
                        ) {
                            Notice { Text(state.repairHint) }
                        }
                    }
                },
                fill = {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(MaterialTheme.colorScheme.surfaceContainerLow, MaterialTheme.shapes.large),
                    ) {
                        TextField(
                            value = scratchpad,
                            onValueChange = { scratchpad = it },
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f),
                            placeholder = if (showHint) {
                                { ScratchpadHint() }
                            } else {
                                null
                            },
                            shape = MaterialTheme.shapes.large,
                            colors = fieldColors,
                        )
                        // The pad is for getting text somewhere else, so Copy and
                        // Share sit with it; Clear is the quiet third. A row of
                        // its own under the text, so the buttons never cover the
                        // last lines or the cursor.
                        if (scratchpad.text.isNotEmpty()) {
                            Row(
                                modifier = Modifier
                                    .align(Alignment.End)
                                    .padding(end = 8.dp, bottom = 8.dp),
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                ScratchpadAction(R.drawable.ic_copy, DictateCopy.COPY) {
                                    context.copyScratchpad(scratchpad.text)
                                }
                                ScratchpadAction(R.drawable.ic_share, DictateCopy.SHARE) {
                                    context.shareScratchpad(scratchpad.text)
                                }
                                ScratchpadAction(R.drawable.ic_delete, DictateCopy.CLEAR) {
                                    scratchpad = TextFieldValue()
                                }
                            }
                        }
                    }
                },
            )
        }

        DictateActionRow(
            state = state,
            setup = setup,
            imeVisible = imeVisible,
            onStart = onStart,
            onFinish = onFinish,
            onCancel = onCancel,
            onRetry = onRetry,
            onDismiss = onDismiss,
        )
    }
}

@Composable
private fun DictateActionRow(
    state: DictationState,
    setup: SetupStatus,
    imeVisible: Boolean,
    onStart: () -> Unit,
    onFinish: () -> Unit,
    onCancel: () -> Unit,
    onRetry: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    when {
        state.isRecording -> ResponsiveActionRow(
            leading = { item -> SecondaryButton("Cancel", onClick = onCancel, modifier = item) },
            trailing = { item -> PrimaryButton("Finish", onClick = onFinish, modifier = item) },
            trailingWeight = 2f,
        )
        state.phase.isBusy -> SecondaryButton(
            "Cancel",
            onClick = onCancel,
            modifier = Modifier.fillMaxWidth(),
        )
        state.canRetry -> ResponsiveActionRow(
            leading = { item -> SecondaryButton("Dismiss", onClick = onDismiss, modifier = item) },
            trailing = { item ->
                PrimaryButton(
                    text = "Retry",
                    onClick = { state.sessionId?.let { onRetry(it.toString()) } },
                    modifier = item,
                )
            },
            trailingWeight = 2f,
        )
        // Not ready: the repair card above lists each missing step with its
        // own button, so a greyed-out Dictate beside it was a second answer
        // that could not be pressed.
        // With the pad focused, the VocaPhone keyboard's own mic sits right
        // under this button; two mics on one screen is one too many.
        imeVisible -> Unit
        setup.isReadyToDictate -> PrimaryButton(
            text = DictateCopy.DICTATE,
            onClick = onStart,
            modifier = Modifier.fillMaxWidth(),
        )
        else -> Unit
    }
}

@Composable
private fun DictateAssistChip(
    @DrawableRes icon: Int,
    label: String,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    AssistChip(
        onClick = onClick,
        modifier = modifier.semantics { this.contentDescription = contentDescription },
        label = {
            Text(
                text = label,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        },
        leadingIcon = {
            Icon(
                painter = painterResource(icon),
                contentDescription = null,
                modifier = Modifier.size(18.dp),
            )
        },
        border = AssistChipDefaults.assistChipBorder(
            enabled = true,
            borderColor = MaterialTheme.colorScheme.outlineVariant,
        ),
        colors = AssistChipDefaults.assistChipColors(
            containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
            labelColor = MaterialTheme.colorScheme.onSurface,
            leadingIconContentColor = MaterialTheme.colorScheme.onSurfaceVariant,
        ),
    )
}

internal fun dictateModelChipLabel(
    settings: VocaPhoneSettings,
    downloading: String? = null,
): String =
    if (settings.localTranscriptionEnabled) {
        LocalModelCatalog.find(settings.localModelId)?.displayName
            // The id is written when the file lands, so while it is on its way
            // the chip would otherwise say "No model" next to a progress bar.
            ?: downloading?.let { DictateCopy.DOWNLOADING }
            ?: DictateCopy.NO_MODEL
    } else {
        DictateCopy.GATEWAY
    }

/** Language already has its own chip, so drop a trailing English from the model. */
internal fun compactModelChipLabel(label: String): String = label.removeSuffix(" English")

internal fun showDictateStatus(phase: DictationPhase): Boolean =
    phase != DictationPhase.IDLE &&
        phase != DictationPhase.FAILED &&
        phase != DictationPhase.PERMISSION_REPAIR

/** Hint lives in the pad and leaves as soon as there is text or a recording. */
internal fun showScratchpadHint(text: String, phase: DictationPhase): Boolean =
    text.isEmpty() && !phase.isBusy

@Composable
private fun ScratchpadHint() {
    Text(DictateCopy.HINT, style = MaterialTheme.typography.bodyLarge)
}

@Composable
private fun ScratchpadAction(@DrawableRes icon: Int, label: String, onClick: () -> Unit) {
    FilledTonalIconButton(onClick = onClick) {
        Icon(painter = painterResource(icon), contentDescription = label)
    }
}

private fun Context.copyScratchpad(text: String) {
    val clipboard = getSystemService(ClipboardManager::class.java) ?: return
    clipboard.setPrimaryClip(ClipData.newPlainText("VocaPhone dictation", text))
}

private fun Context.shareScratchpad(text: String) {
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, text)
    }
    runCatching { startActivity(Intent.createChooser(send, null)) }
}

/** The least the scratchpad shrinks to before the Dictate column scrolls instead. */
internal val ScratchpadMinHeight = 180.dp

/**
 * [header] on top, then [fill] given whatever is left of [available] after
 * the header and [spacing], but never less than [minFill]. When the header is
 * too tall for that, the layout is taller than [available] and a scrolling
 * parent takes over; otherwise the two together end exactly at [available].
 *
 * A weighted child cannot do this inside a vertical scroll: the scroll hands
 * its content an unbounded height, so there is nothing for a weight to fill,
 * and a fixed "screen height minus a guess" overflowed as soon as the guess
 * was wrong.
 */
@Composable
private fun HeaderAndFill(
    available: Dp,
    minFill: Dp,
    spacing: Dp,
    modifier: Modifier = Modifier,
    header: @Composable () -> Unit,
    fill: @Composable () -> Unit,
) {
    Layout(contents = listOf(header, fill), modifier = modifier) { (headerParts, fillParts), constraints ->
        val width = constraints.maxWidth
        val headers = headerParts.map { it.measure(Constraints(maxWidth = width)) }
        val plan = headerAndFillPlan(
            viewport = available.roundToPx(),
            header = headers.sumOf { it.height },
            spacing = spacing.roundToPx(),
            minimumFill = minFill.roundToPx(),
        )
        val fills = fillParts.map { it.measure(Constraints.fixed(width, plan.fillHeight)) }
        layout(width, plan.totalHeight) {
            var y = 0
            headers.forEach { placeable ->
                placeable.place(0, y)
                y += placeable.height
            }
            fills.forEach { it.place(0, plan.fillTop) }
        }
    }
}

/**
 * Where [HeaderAndFill] puts the scratchpad, in pixels, from the top of its
 * scrolling content. Kept apart from the Layout so the arithmetic that decides
 * whether the pad's action row ends on screen is testable on the JVM.
 */
internal data class HeaderAndFillPlan(
    /** The pad's height: what the header leaves, never less than the minimum. */
    val fillHeight: Int,
    /** The pad's top edge: the header, then the gap when there is a header. */
    val fillTop: Int,
    /** The content's height. More than the viewport means the column scrolls. */
    val totalHeight: Int,
) {
    /** Where the pad, and the action row along its bottom, ends. */
    val fillBottom: Int get() = fillTop + fillHeight

    fun scrolls(viewport: Int): Boolean = totalHeight > viewport
}

internal fun headerAndFillPlan(viewport: Int, header: Int, spacing: Int, minimumFill: Int): HeaderAndFillPlan {
    val fillTop = header + if (header > 0) spacing else 0
    val fillHeight = (viewport - fillTop).coerceAtLeast(minimumFill)
    return HeaderAndFillPlan(fillHeight = fillHeight, fillTop = fillTop, totalHeight = fillTop + fillHeight)
}
