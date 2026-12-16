package com.nextlevelbuilder.dewee.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.UriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.MarkdownBlock
import com.nextlevelbuilder.dewee.core.MarkdownInline

/**
 * Renders a reply: paragraphs and list items with inline Markdown, fenced code monospaced with a
 * copy action. Matches the iOS client's `MarkdownText`.
 *
 * Model output is untrusted. Nothing is rendered as HTML, and only `https`/`http` links open (in
 * the system browser); any other scheme keeps its text without a link. Text sizes come from the
 * theme's `sp` styles, so they follow the person's font scale. Parsing is remembered per text, so
 * a streaming reply re-parses only when a delta arrives.
 */
@Composable
fun MarkdownText(blocks: List<MarkdownBlock>, uriHandler: UriHandler, modifier: Modifier = Modifier) {
    val links = TextLinkStyles(SpanStyle(color = MaterialTheme.colorScheme.primary, textDecoration = TextDecoration.Underline))
    val codeBackground = MaterialTheme.colorScheme.surface
    val body = MaterialTheme.typography.bodyLarge
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        blocks.forEachIndexed { index, block ->
            key(index) {
                when (block) {
                    is MarkdownBlock.Paragraph -> {
                        val text = remember(block, links, codeBackground) { inline(block.text, links, codeBackground, uriHandler) }
                        Text(text, style = body)
                    }
                    is MarkdownBlock.ListItem -> Row(Modifier.padding(start = (16 * block.depth).dp)) {
                        Text(block.marker, style = body, modifier = Modifier.widthIn(min = 24.dp).padding(end = 4.dp))
                        val text = remember(block, links, codeBackground) { inline(block.text, links, codeBackground, uriHandler) }
                        Text(text, style = body)
                    }
                    is MarkdownBlock.Code -> CodeBlock(block)
                }
            }
        }
    }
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
                TextButton(onClick = { copyCode(context, label, block.code) }) { Text(label) }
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

fun copyCode(context: Context, label: String, code: String) {
    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(label, code))
}

/** Opens an `http`/`https` link in the system browser; a device without one leaves the reply as is. */
fun openSafeLink(uriHandler: UriHandler, address: String) {
    val safe = MarkdownInline.safeLink(address) ?: return
    try {
        uriHandler.openUri(safe)
    } catch (e: IllegalArgumentException) {
        // No app can open the link.
    } catch (e: android.content.ActivityNotFoundException) {
        // No app can open the link.
    }
}

/** The links of a reply, label and address, once each, for TalkBack's actions menu. */
fun markdownLinks(blocks: List<MarkdownBlock>): List<Pair<String, String>> = blocks
    .flatMap { block ->
        when (block) {
            is MarkdownBlock.Paragraph -> MarkdownInline.parse(block.text)
            is MarkdownBlock.ListItem -> MarkdownInline.parse(block.text)
            is MarkdownBlock.Code -> emptyList()
        }
    }
    .filter { it.link != null }
    .groupBy { it.link!! }
    .map { (address, runs) -> runs.joinToString("") { it.text } to address }

private fun inline(text: String, links: TextLinkStyles, codeBackground: Color, uriHandler: UriHandler): AnnotatedString =
    buildAnnotatedString {
        for (run in MarkdownInline.parse(text)) {
            val style = SpanStyle(
                fontWeight = if (run.bold) FontWeight.SemiBold else null,
                fontStyle = if (run.italic) FontStyle.Italic else null,
                fontFamily = if (run.code) FontFamily.Monospace else null,
                background = if (run.code) codeBackground else Color.Unspecified,
            )
            val address = run.link
            if (address == null) {
                withStyle(style) { append(run.text) }
            } else {
                withLink(LinkAnnotation.Url(address, links) { openSafeLink(uriHandler, address) }) {
                    withStyle(style) { append(run.text) }
                }
            }
        }
    }
