package com.nextlevelbuilder.dewee.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.workspace.LiveRead
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.Problem
import com.nextlevelbuilder.dewee.workspace.WorkspaceSession

/**
 * One centred message with at most one next action. Scrolls so 200% font scale never clips, and
 * offers the request id so it can be copied into a support request.
 */
@Composable
fun StatusMessage(
    title: String,
    body: String,
    modifier: Modifier = Modifier,
    requestId: String? = null,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (title.isNotEmpty()) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleLarge,
                textAlign = TextAlign.Center,
                modifier = Modifier.semantics { heading() },
            )
        }
        Text(
            text = body,
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 480.dp),
        )
        if (requestId != null) {
            SelectionContainer {
                Text(
                    text = stringResource(R.string.state_request_id, requestId),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
            val label = stringResource(R.string.chat_copy_request_id)
            key(requestId) { CopyButton(label) { copyText(context, label, requestId) } }
        }
        if (actionLabel != null && onAction != null) {
            Button(onClick = onAction) { Text(actionLabel) }
        }
    }
}

@Composable
fun LoadingView(modifier: Modifier = Modifier) {
    Column(
        modifier = modifier.fillMaxSize(),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        CircularProgressIndicator()
        Text(stringResource(R.string.state_loading), modifier = Modifier.padding(top = 12.dp))
    }
}

/** A failed read as a whole screen. */
@Composable
fun ProblemMessage(problem: Problem, onRetry: () -> Unit) {
    StatusMessage(
        title = stringResource(problemTitle(problem)),
        body = stringResource(problemBody(problem)),
        requestId = problem.requestId,
        actionLabel = stringResource(R.string.action_retry),
        onAction = onRetry,
    )
}

/** The one sentence shown in place of a tab or screen whose capability is not `on`. */
@Composable
fun UnavailableMessage(state: FeatureState) {
    StatusMessage(stringResource(R.string.feature_unavailable_title), stringResource(unavailableReason(state)))
}

/**
 * Renders every state of [LoadState]; [content] draws the value. Content whose last read failed
 * stays, under a banner that says it may be out of date.
 */
@Composable
fun <T> LoadStateView(
    state: LoadState<T>,
    emptyTitle: String,
    emptyBody: String,
    onRetry: () -> Unit,
    content: @Composable (T) -> Unit,
) {
    when (state) {
        LoadState.Loading -> LoadingView()
        LoadState.Empty -> StatusMessage(emptyTitle, emptyBody, actionLabel = stringResource(R.string.action_check_again), onAction = onRetry)
        is LoadState.Offline -> ProblemMessage(state, onRetry)
        is LoadState.Failed -> ProblemMessage(state, onRetry)
        LoadState.SignedOut -> Unit
        is LoadState.Content -> Column(Modifier.fillMaxSize()) {
            state.problem?.let { problem ->
                FailureBanner(
                    message = stringResource(R.string.state_stale, stringResource(problemBody(problem))),
                    requestId = problem.requestId,
                    actionLabel = stringResource(R.string.action_retry),
                    onAction = onRetry,
                )
            }
            content(state.value)
        }
    }
}

/** A live read as a screen: starts it when first shown and offers it again on failure. */
@Composable
fun <T> LiveReadView(read: LiveRead<T>, emptyTitle: String, emptyBody: String, content: @Composable (T) -> Unit) {
    val state by read.state.collectAsStateWithLifecycle()
    LaunchedEffect(read) { read.ensureLoaded() }
    LoadStateView(state, emptyTitle, emptyBody, onRetry = read::refresh, content = content)
}

/** A [LiveRead] that lives as long as the screen that shows it, for a detail screen keyed by an id. */
@Composable
fun <T> rememberLiveRead(session: WorkspaceSession, id: Any, read: suspend () -> T): LiveRead<T> {
    val live = remember(session, id) { LiveRead(session, read = read) }
    DisposableEffect(live) { onDispose(live::close) }
    return live
}

/** The title of a screen opened on top of a tab, with the way back. */
@Composable
fun DetailHeader(title: String, onBack: () -> Unit, backLabel: String = stringResource(R.string.action_back)) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconButton(onClick = onBack) {
            Icon(painterResource(R.drawable.ic_arrow_back), contentDescription = backLabel)
        }
        if (title.isNotEmpty()) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleLarge,
                maxLines = titleLines(),
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).semantics { heading() },
            )
        }
    }
    HorizontalDivider()
}

/** One sentence, the request id to copy, at most one next action, and a cross to put it away. */
@Composable
fun FailureBanner(
    message: String,
    requestId: String?,
    actionLabel: String?,
    onAction: (() -> Unit)?,
    onDismiss: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    Surface(color = MaterialTheme.colorScheme.errorContainer, contentColor = MaterialTheme.colorScheme.onErrorContainer) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(verticalAlignment = Alignment.Top) {
                Text(
                    text = message,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
                )
                if (onDismiss != null) {
                    // Its touch area reaches into the banner's margin, so the cross ends where the text would.
                    IconButton(onClick = onDismiss, modifier = Modifier.offset(x = 12.dp, y = (-12).dp)) {
                        Icon(painterResource(R.drawable.ic_close), contentDescription = stringResource(R.string.chat_dismiss))
                    }
                }
            }
            // With large text the button to copy it is enough; the screen behind needs the room.
            if (requestId != null && !stacksPairs()) {
                SelectionContainer {
                    Text(stringResource(R.string.state_request_id, requestId), style = MaterialTheme.typography.bodySmall)
                }
            }
            val quiet = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onErrorContainer)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                val hasAction = actionLabel != null && onAction != null
                if (hasAction) Button(onClick = onAction) { Text(actionLabel) }
                if (requestId != null) {
                    val label = stringResource(R.string.chat_copy_request_id)
                    // Beside the button it keeps its place; on a line of its own its text lines up with the message.
                    val alignment = if (hasAction && !stacksPairs()) Modifier else Modifier.outdented()
                    key(requestId) { CopyButton(label, alignment, quiet) { copyText(context, label, requestId) } }
                }
            }
        }
    }
}
