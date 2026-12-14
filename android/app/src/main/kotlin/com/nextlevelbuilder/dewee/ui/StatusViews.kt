package com.nextlevelbuilder.dewee.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R

/**
 * One centred message with at most one next action. Scrolls so 200% font scale never clips, and
 * keeps the request id selectable so it can be copied into a support request.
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
    Column(
        modifier = modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.titleLarge,
            textAlign = TextAlign.Center,
            modifier = Modifier.semantics { heading() },
        )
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
                    color = MaterialTheme.colorScheme.outline,
                )
            }
        }
        if (actionLabel != null && onAction != null) {
            Button(onClick = onAction) { Text(actionLabel) }
        }
    }
}

/** Renders the non-content states of [LoadState]; [content] handles [LoadState.Content]. */
@Composable
fun <T> LoadStateView(
    state: LoadState<T>,
    emptyTitle: String,
    emptyBody: String,
    onRetry: () -> Unit,
    content: @Composable (T) -> Unit,
) {
    when (state) {
        LoadState.Loading -> Column(
            modifier = Modifier.fillMaxSize(),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            CircularProgressIndicator()
            Text(stringResource(R.string.state_loading), modifier = Modifier.padding(top = 12.dp))
        }
        LoadState.Empty -> StatusMessage(emptyTitle, emptyBody, actionLabel = stringResource(R.string.action_retry), onAction = onRetry)
        is LoadState.Offline -> StatusMessage(
            title = stringResource(R.string.state_offline_title),
            body = stringResource(R.string.state_offline_body),
            requestId = state.requestId,
            actionLabel = stringResource(R.string.action_retry),
            onAction = onRetry,
        )
        is LoadState.Failed -> StatusMessage(
            title = stringResource(R.string.state_error_title),
            body = stringResource(R.string.state_error_body, state.code),
            requestId = state.requestId,
            actionLabel = stringResource(R.string.action_retry),
            onAction = onRetry,
        )
        // The session flow switches to the sign-in screen; nothing to draw in between.
        LoadState.SignedOut -> Unit
        is LoadState.Content -> content(state.value)
    }
}
