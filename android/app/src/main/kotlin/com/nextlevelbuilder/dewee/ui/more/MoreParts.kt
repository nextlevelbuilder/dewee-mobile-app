package com.nextlevelbuilder.dewee.ui.more

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.ui.DetailHeader
import com.nextlevelbuilder.dewee.ui.chipRowSpacing
import com.nextlevelbuilder.dewee.ui.openSafeLink
import com.nextlevelbuilder.dewee.ui.stacksPairs

/** A screen opened from More: its title, the way back, and what it shows. */
@Composable
internal fun MoreDetail(title: String, onBack: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize()) {
        DetailHeader(title, onBack)
        content()
    }
}

/** Scrolls as one, with room around the text. */
@Composable
internal fun ScrollingText(content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        content = content,
    )
}

/** A row of a list: a name, what it is, and what tapping it does. Inside [ScrollingText], which has its own margin, [inset] is 0. [isOpen] marks the row whose screen is shown beside it. */
@Composable
internal fun MoreRow(title: String, body: String? = null, inset: Dp = 16.dp, isOpen: Boolean = false, onClick: (() -> Unit)? = null) =
    MoreRowText(AnnotatedString(title), body?.let(::AnnotatedString), inset, isOpen, onClick)

@Composable
internal fun MoreRowText(title: AnnotatedString, body: AnnotatedString?, inset: Dp = 16.dp, isOpen: Boolean = false, onClick: (() -> Unit)?) {
    val action = if (onClick == null) Modifier.semantics(mergeDescendants = true) {} else Modifier.clickable(role = Role.Button, onClick = onClick)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .then(if (isOpen) Modifier.background(MaterialTheme.colorScheme.secondaryContainer).semantics { selected = true } else Modifier)
            .then(action)
            .heightIn(min = 56.dp)
            .padding(horizontal = inset, vertical = 10.dp),
        verticalArrangement = Arrangement.Center,
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        if (!body.isNullOrBlank()) {
            Text(body, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
internal fun Supporting(text: String, modifier: Modifier = Modifier) {
    Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = modifier)
}

@Composable
internal fun Subheading(text: String) {
    Text(text, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
}

/** A name and its value, one sentence to TalkBack; under each other with large text. */
@Composable
internal fun ValueRow(label: String, value: String) {
    if (stacksPairs()) {
        Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
            Supporting(label)
            Text(value, style = MaterialTheme.typography.bodyLarge)
        }
        return
    }
    Row(
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Supporting(label, Modifier.weight(1f).alignByBaseline())
        Text(value, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.alignByBaseline())
    }
}

/** One choice out of a few; wraps instead of scrolling sideways. */
@Composable
internal fun <T> Choices(options: List<Pair<T, String>>, selected: T, modifier: Modifier = Modifier, onSelect: (T) -> Unit) {
    FlowRow(modifier.selectableGroup(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(chipRowSpacing())) {
        options.forEach { (option, label) ->
            FilterChip(
                selected = option == selected,
                onClick = { onSelect(option) },
                label = { Text(label) },
                modifier = Modifier.semantics { role = Role.RadioButton },
            )
        }
    }
}

/** A page on the web, inside [ScrollingText]. The address is shown, so the person knows where the link goes before opening it. */
@Composable
internal fun WebLinkRow(label: String, address: String) {
    val uriHandler = LocalUriHandler.current
    MoreRow(label, address.removePrefix("https://"), inset = 0.dp) { openSafeLink(uriHandler, address) }
}
