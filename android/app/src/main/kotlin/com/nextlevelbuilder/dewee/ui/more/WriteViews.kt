package com.nextlevelbuilder.dewee.ui.more

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.integrations.BrowserStep
import com.nextlevelbuilder.dewee.ui.FailureBanner
import com.nextlevelbuilder.dewee.ui.openSafeLink
import com.nextlevelbuilder.dewee.workspace.WriteProblem

@StringRes
internal fun writeProblemText(problem: WriteProblem): Int = when (problem) {
    WriteProblem.UNCONFIRMED -> R.string.write_unconfirmed
    WriteProblem.NOT_SENT -> R.string.write_not_sent
    WriteProblem.RATE_LIMITED -> R.string.write_rate_limited
    WriteProblem.IN_PROGRESS, WriteProblem.CONFLICT -> R.string.write_conflict
    WriteProblem.DENIED -> R.string.write_denied
    WriteProblem.SIGNED_OUT -> R.string.write_signed_out
    WriteProblem.NEEDS_SIGN_IN -> R.string.write_needs_sign_in
    WriteProblem.GONE -> R.string.write_gone
    WriteProblem.UNAVAILABLE -> R.string.write_unavailable
    WriteProblem.UNSAFE_LINK -> R.string.write_unsafe_link
    WriteProblem.REFUSED -> R.string.write_refused
}

@Composable
internal fun Busy(text: String) {
    LinearProgressIndicator(Modifier.fillMaxWidth())
    Status(text)
}

/** Text TalkBack reads when it appears. */
@Composable
internal fun Status(text: String) {
    Text(text, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
}

/**
 * The part of a [BrowserStep] a person sees: that it is busy, what went wrong, and the sign-in page,
 * which opens once by itself and can be opened again.
 */
@Composable
internal fun BrowserStepView(step: BrowserStep, finishText: String, onOpened: () -> Unit, onDismiss: (() -> Unit)? = null) {
    val uriHandler = LocalUriHandler.current
    LaunchedEffect(step.page, step.opens) {
        val page = step.page
        if (step.opens && page != null) {
            onOpened()
            openSafeLink(uriHandler, page)
        }
    }
    if (step.isBusy) Busy(stringResource(R.string.write_busy))
    step.problem?.let {
        FailureBanner(stringResource(writeProblemText(it)), step.requestId, actionLabel = null, onAction = null, onDismiss = onDismiss)
    }
    step.page?.let { page ->
        Status(finishText)
        OutlinedButton(onClick = { openSafeLink(uriHandler, page) }) { Text(stringResource(R.string.write_open_page)) }
    }
}
