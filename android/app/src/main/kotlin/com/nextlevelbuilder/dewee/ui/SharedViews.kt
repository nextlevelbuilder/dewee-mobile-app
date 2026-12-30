package com.nextlevelbuilder.dewee.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.annotation.StringRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonColors
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import com.nextlevelbuilder.dewee.R

/** From this text size on, pairs that sit side by side are stacked instead. */
@Composable
internal fun stacksPairs(): Boolean = LocalDensity.current.fontScale >= 1.5f

/** Lines a title in a list or header may take: [usual], and as many as a long title needs with large text. */
@Composable
internal fun titleLines(usual: Int = 2): Int = if (stacksPairs()) 6 else usual

/**
 * Moves a text button so that its words, not its invisible edge, line up with the text above and
 * below it.
 */
internal fun Modifier.outdented(): Modifier = offset(x = -TEXT_BUTTON_PADDING)

/** The same for a text button at the end of its line. */
internal fun Modifier.outdentedEnd(): Modifier = offset(x = TEXT_BUTTON_PADDING)

/** What a text button keeps free on either side of its words. */
private val TEXT_BUTTON_PADDING = 12.dp

/** Between rows of chips: their touch areas already keep them apart until large text fills those. */
@Composable
internal fun chipRowSpacing(): Dp = if (stacksPairs()) 8.dp else 0.dp

/** Menus have the colour of the page in this theme, so an edge says where they end. */
@Composable
internal fun menuBorder(): BorderStroke = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)

/** One fact with its name, read by TalkBack as one item. Nothing is cut short. */
@Composable
internal fun Fact(@StringRes label: Int, value: String, modifier: Modifier = Modifier) = Fact(stringResource(label), value, modifier)

@Composable
internal fun Fact(label: String, value: String, modifier: Modifier = Modifier) {
    if (value.isBlank()) return
    Column(modifier.semantics(mergeDescendants = true) {}) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.bodyLarge)
    }
}

fun copyText(context: Context, label: String, text: String) {
    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(label, text))
}

/** Says that it copied, because older Android versions show nothing themselves. */
@Composable
internal fun CopyButton(
    label: String,
    modifier: Modifier = Modifier,
    colors: ButtonColors = ButtonDefaults.textButtonColors(),
    onCopy: () -> Unit,
) {
    var isCopied by remember { mutableStateOf(false) }
    TextButton(
        onClick = {
            onCopy()
            isCopied = true
        },
        modifier = modifier.semantics { liveRegion = LiveRegionMode.Polite },
        colors = colors,
    ) { Text(if (isCopied) stringResource(R.string.more_copied) else label) }
}

/** Identifiers a person only needs for support: closed until asked for, and copied as one text. */
@Composable
internal fun TechnicalDetails(text: String) {
    val context = LocalContext.current
    Folded { label ->
        SelectionContainer {
            Text(
                text = text,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        CopyButton(stringResource(R.string.more_copy), Modifier.outdented()) { copyText(context, label, text) }
    }
}

/** The same for named identifiers, each copied by itself; blank ones are left out. */
@Composable
internal fun TechnicalDetails(vararg details: Pair<Int, String?>) {
    val shown = details.filter { !it.second.isNullOrBlank() }
    if (shown.isEmpty()) return
    val context = LocalContext.current
    Folded {
        shown.forEach { (label, value) ->
            val name = stringResource(label)
            Fact(name, value.orEmpty())
            CopyButton(stringResource(R.string.decision_copy, name), Modifier.outdented()) { copyText(context, name, value.orEmpty()) }
        }
    }
}

@Composable
private fun Folded(content: @Composable ColumnScope.(label: String) -> Unit) {
    var isOpen by rememberSaveable { mutableStateOf(false) }
    val label = stringResource(R.string.more_technical_details)
    val state = stringResource(if (isOpen) R.string.more_expanded else R.string.more_collapsed)
    Column {
        TextButton(onClick = { isOpen = !isOpen }, modifier = Modifier.outdented().semantics { stateDescription = state }) { Text(label) }
        if (isOpen) content(label)
    }
}

/** What a dialog says about an attempt, with the request id to copy when there is one. */
internal data class DialogNote(val text: String, val requestId: String? = null)

/**
 * The last look before something that cannot simply be undone. The body names what is affected and
 * [exact] repeats what is decided, whole, in a fixed width when it is a command. Only a tap on the button confirms. While it is being sent
 * nothing can be pressed twice; leaving the dialog does not stop what was already sent. A [secure]
 * dialog is as closed to capture as the screen under it.
 */
@Composable
internal fun ConfirmDialog(
    title: String,
    paragraphs: List<String>,
    dismissLabel: String,
    onDismiss: () -> Unit,
    confirmLabel: String? = null,
    canConfirm: Boolean = true,
    canDismiss: Boolean = true,
    isDestructive: Boolean = true,
    note: DialogNote? = null,
    exact: String? = null,
    exactIsCommand: Boolean = false,
    secure: Boolean = false,
    onConfirm: () -> Unit = {},
    input: (@Composable ColumnScope.() -> Unit)? = null,
) {
    val context = LocalContext.current
    AlertDialog(
        onDismissRequest = onDismiss,
        modifier = if (input == null) Modifier else Modifier.padding(horizontal = 24.dp),
        properties = DialogProperties(
            dismissOnClickOutside = false,
            // A dialog window sized by the platform never settles around text fields at the largest
            // text, so a form sizes itself and keeps its own margin.
            usePlatformDefaultWidth = input == null,
            securePolicy = if (secure) SecureFlagPolicy.SecureOn else SecureFlagPolicy.Inherit,
        ),
        title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                note?.let { Text(it.text, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Assertive }) }
                paragraphs.forEach { Text(it) }
                if (!exact.isNullOrBlank()) {
                    Text(
                        text = exact,
                        style = MaterialTheme.typography.bodyMedium,
                        fontFamily = if (exactIsCommand) FontFamily.Monospace else null,
                        fontWeight = if (exactIsCommand) null else FontWeight.SemiBold,
                    )
                }
                input?.invoke(this)
                note?.requestId?.let { id ->
                    SelectionContainer { Text(stringResource(R.string.state_request_id, id), style = MaterialTheme.typography.bodySmall) }
                    val label = stringResource(R.string.chat_copy_request_id)
                    CopyButton(label, Modifier.outdented()) { copyText(context, label, id) }
                }
            }
        },
        confirmButton = {
            if (confirmLabel != null) {
                Button(
                    onClick = onConfirm,
                    enabled = canConfirm,
                    colors = if (isDestructive) {
                        ButtonDefaults.buttonColors(
                            containerColor = MaterialTheme.colorScheme.error,
                            contentColor = MaterialTheme.colorScheme.onError,
                        )
                    } else {
                        ButtonDefaults.buttonColors()
                    },
                ) { Text(confirmLabel) }
            }
        },
        dismissButton = { TextButton(onClick = onDismiss, enabled = canDismiss) { Text(dismissLabel) } },
    )
}

/** Signing in again removes what was not sent, so it is always confirmed first. */
@Composable
fun SignInAgainDialog(onDismiss: () -> Unit, onSignIn: () -> Unit) {
    ConfirmDialog(
        title = stringResource(R.string.more_sign_in_again_title),
        paragraphs = listOf(stringResource(R.string.more_sign_in_again_body), stringResource(R.string.more_sign_in_again_drafts)),
        dismissLabel = stringResource(R.string.more_not_now),
        onDismiss = onDismiss,
        confirmLabel = stringResource(R.string.signin_button),
        isDestructive = false,
        onConfirm = {
            onDismiss()
            onSignIn()
        },
    )
}
