package com.nextlevelbuilder.dewee.ui

import androidx.annotation.StringRes
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.UriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.MarkdownBlock
import com.nextlevelbuilder.dewee.core.MarkdownCallout
import com.nextlevelbuilder.dewee.core.MarkdownInline
import com.nextlevelbuilder.dewee.core.MarkdownRun

/**
 * Renders a reply: paragraphs, headings, list items and tables with inline Markdown, fenced code monospaced with a
 * copy action.
 *
 * Model output is untrusted. Nothing is rendered as HTML, and only `https`/`http` links open (in
 * the system browser); any other scheme keeps its text without a link. Text sizes come from the
 * theme's `sp` styles, so they follow the person's font scale. Parsing is remembered per text, so
 * a streaming reply re-parses only when a delta arrives.
 *
 * [onLink] receives the words of a link and its address, so a link whose words name another site
 * can be questioned first. Spoilers stay covered until [onReveal] turned [revealed] on.
 */
@Composable
fun MarkdownText(
    blocks: List<MarkdownBlock>,
    onLink: (label: String, address: String) -> Unit,
    modifier: Modifier = Modifier,
    revealed: Boolean = true,
    onReveal: () -> Unit = {},
) {
    val links = TextLinkStyles(SpanStyle(color = MaterialTheme.colorScheme.primary, textDecoration = TextDecoration.Underline))
    val style = InlineStyle(
        links = links,
        codeBackground = MaterialTheme.colorScheme.surface,
        cover = MaterialTheme.colorScheme.outline,
        revealed = revealed,
    )
    val body = MaterialTheme.typography.bodyLarge
    val words: @Composable (String) -> AnnotatedString = { text -> remember(text, style) { inline(text, style, onLink, onReveal) } }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        blocks.forEachIndexed { index, block ->
            key(index) {
                when (block) {
                    is MarkdownBlock.Paragraph -> Text(words(block.text), style = body)
                    is MarkdownBlock.Heading -> Text(
                        words(block.text),
                        style = if (block.level <= 2) MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleMedium,
                        modifier = Modifier.semantics { heading() },
                    )
                    is MarkdownBlock.Table -> TableBlock(block, words)
                    is MarkdownBlock.ListItem -> Row(Modifier.padding(start = (16 * block.depth).dp)) {
                        Text(block.marker, style = body, modifier = Modifier.widthIn(min = 24.dp).padding(end = 4.dp))
                        Text(words(block.text), style = body)
                    }
                    is MarkdownBlock.Code -> CodeBlock(block)
                    is MarkdownBlock.Quote -> QuoteBlock(block.callout, block.title?.let { words(it) }) {
                        MarkdownText(block.blocks, onLink, revealed = revealed, onReveal = onReveal)
                    }
                }
            }
        }
    }
}

/**
 * Columns side by side while they have room. With large text or many columns each row becomes a
 * short list that names its columns, so nothing is squeezed or has to be scrolled sideways.
 */
@Composable
private fun TableBlock(table: MarkdownBlock.Table, words: @Composable (String) -> AnnotatedString) {
    val body = MaterialTheme.typography.bodyMedium
    val strong = MaterialTheme.typography.labelLarge
    Column(Modifier.fillMaxWidth()) {
        if (stacksPairs() || table.header.size > WIDEST_TABLE) {
            table.rows.forEach { row ->
                HorizontalDivider()
                Column(Modifier.padding(vertical = 6.dp)) {
                    Text(words(row.first()), style = strong)
                    row.drop(1).forEachIndexed { index, cell ->
                        if (cell.isNotEmpty()) {
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(words(table.header[index + 1] + ":"), style = body)
                                Text(words(cell), style = body)
                            }
                        }
                    }
                }
            }
        } else {
            (listOf(table.header) + table.rows).forEachIndexed { index, row ->
                if (index > 0) HorizontalDivider()
                Row(Modifier.padding(vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    row.forEachIndexed { column, cell ->
                        Text(
                            words(cell),
                            style = if (index == 0) strong else body,
                            textAlign = if (table.alignEnd[column]) TextAlign.End else TextAlign.Start,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }
    }
}

private const val WIDEST_TABLE = 3

/** A quote behind a line at its side; a callout also names its kind, so colour is never the only sign. */
@Composable
private fun QuoteBlock(callout: MarkdownCallout?, title: AnnotatedString?, content: @Composable () -> Unit) {
    val line = when (callout) {
        null -> MaterialTheme.colorScheme.outline
        MarkdownCallout.WARNING, MarkdownCallout.CAUTION -> MaterialTheme.colorScheme.error
        MarkdownCallout.NOTE, MarkdownCallout.TIP, MarkdownCallout.IMPORTANT -> MaterialTheme.colorScheme.primary
    }
    Column(
        modifier = Modifier
            .drawBehind {
                val x = if (layoutDirection == LayoutDirection.Ltr) 1.5.dp.toPx() else size.width - 1.5.dp.toPx()
                drawLine(line, Offset(x, 0f), Offset(x, size.height), strokeWidth = 3.dp.toPx())
            }
            .padding(start = 12.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (callout != null) {
            Text(stringResource(calloutName(callout)), style = MaterialTheme.typography.labelLarge, color = line)
        }
        if (title != null) Text(title, style = MaterialTheme.typography.titleSmall)
        content()
    }
}

@StringRes
fun calloutName(callout: MarkdownCallout): Int = when (callout) {
    MarkdownCallout.NOTE -> R.string.chat_callout_note
    MarkdownCallout.TIP -> R.string.chat_callout_tip
    MarkdownCallout.IMPORTANT -> R.string.chat_callout_important
    MarkdownCallout.WARNING -> R.string.chat_callout_warning
    MarkdownCallout.CAUTION -> R.string.chat_callout_caution
}

@Composable
private fun CodeBlock(block: MarkdownBlock.Code) {
    val context = LocalContext.current
    Surface(color = MaterialTheme.colorScheme.surface, shape = MaterialTheme.shapes.small, modifier = Modifier.fillMaxWidth()) {
        Column {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(start = 12.dp)) {
                Text(
                    block.language ?: stringResource(R.string.chat_code),
                    style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.weight(1f))
                val label = stringResource(R.string.chat_copy_code)
                TextButton(onClick = { copyText(context, label, block.code) }) { Text(label) }
            }
            Text(
                block.code,
                style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                color = MaterialTheme.colorScheme.onSurface,
                softWrap = false,
                modifier = Modifier.horizontalScroll(rememberScrollState()).padding(start = 12.dp, end = 12.dp, bottom = 12.dp),
            )
        }
    }
}

/** Opens an `http`/`https` link in the system browser. False: not a link the app opens, or no browser. */
fun openSafeLink(uriHandler: UriHandler, address: String): Boolean {
    val safe = MarkdownInline.safeLink(address) ?: return false
    return try {
        uriHandler.openUri(safe)
        true
    } catch (e: IllegalArgumentException) {
        false
    } catch (e: android.content.ActivityNotFoundException) {
        false
    }
}

/** The links of a reply, label and address, once each, for TalkBack's actions menu. A covered one is left out. */
fun markdownLinks(blocks: List<MarkdownBlock>, revealed: Boolean): List<Pair<String, String>> = MarkdownBlock.inlineTexts(blocks)
    .flatMap { text -> linkRuns(MarkdownInline.parse(text).filter { revealed || !it.spoiler }) }
    .distinct()

/** Whether a reply hides anything until the person reveals it. */
fun hasSpoiler(blocks: List<MarkdownBlock>): Boolean =
    MarkdownBlock.inlineTexts(blocks).any { text -> MarkdownInline.parse(text).any { it.spoiler } }

/** Neighbouring runs of one link are one link to the person, so their words are judged together. */
private fun linkRuns(runs: List<MarkdownRun>): List<Pair<String, String>> {
    val links = mutableListOf<Pair<String, String>>()
    var previous: String? = null
    for (run in runs) {
        val address = run.link
        if (address != null) {
            if (address == previous) {
                links[links.lastIndex] = links.last().first + run.text to address
            } else {
                links += run.text to address
            }
        }
        previous = address
    }
    return links
}

private data class InlineStyle(val links: TextLinkStyles, val codeBackground: Color, val cover: Color, val revealed: Boolean)

private fun inline(
    text: String,
    style: InlineStyle,
    onLink: (String, String) -> Unit,
    onReveal: () -> Unit,
): AnnotatedString = buildAnnotatedString {
    val runs = MarkdownInline.parse(text)
    val labels = linkRuns(runs).groupBy({ it.second }, { it.first })
    for (run in runs) {
        val covered = run.spoiler && !style.revealed
        val span = SpanStyle(
            color = if (covered) style.cover else Color.Unspecified,
            fontWeight = if (run.bold) FontWeight.SemiBold else null,
            fontStyle = if (run.italic) FontStyle.Italic else null,
            fontFamily = if (run.code) FontFamily.Monospace else null,
            background = if (covered) style.cover else if (run.code) style.codeBackground else Color.Unspecified,
        )
        val address = run.link
        when {
            // The cover wins over a link: the first tap only reveals.
            covered -> withLink(LinkAnnotation.Clickable("spoiler") { onReveal() }) { withStyle(span) { append(run.text) } }
            address == null -> withStyle(span) { append(run.text) }
            else -> withLink(
                LinkAnnotation.Url(address, style.links) { onLink(labels[address].orEmpty().joinToString(" "), address) },
            ) { withStyle(span) { append(run.text) } }
        }
    }
}
