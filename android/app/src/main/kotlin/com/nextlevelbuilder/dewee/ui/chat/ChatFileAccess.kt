package com.nextlevelbuilder.dewee.ui.chat

import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.FileProvider
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.chat.ChatFileOpener
import com.nextlevelbuilder.dewee.chat.FileOpenProblem
import com.nextlevelbuilder.dewee.chat.LocalChatFile
import com.nextlevelbuilder.dewee.chat.PickedFile
import com.nextlevelbuilder.dewee.chat.readAtMost
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A file from a system picker, read through the grant that came with it. */
class PickedUri private constructor(
    private val resolver: ContentResolver,
    private val uri: Uri,
    override val name: String,
    override val mimeType: String?,
    override val size: Long?,
) : PickedFile {
    override suspend fun read(limit: Long): ByteArray? = withContext(Dispatchers.IO) {
        provider {
            val stream = resolver.openInputStream(uri) ?: throw IOException("The file can't be read.")
            stream.use { it.readAtMost(limit) }
        }
    }

    companion object {
        /**
         * Names and sizes of what was picked. Another app answers for these addresses, so only
         * `content:` ones are taken, and never one of this app's own files.
         */
        suspend fun describe(context: Context, uris: List<Uri>): List<PickedFile> = withContext(Dispatchers.IO) {
            val resolver = context.applicationContext.contentResolver
            uris.filter { isForeignContent(it.scheme, it.authority, context.packageName) }.map { uri ->
                val (name, size) = orNull { describe(resolver, uri) } ?: (null to null)
                PickedUri(resolver, uri, name ?: uri.lastPathSegment.orEmpty(), orNull { resolver.getType(uri) }, size)
            }
        }

        private fun describe(resolver: ContentResolver, uri: Uri): Pair<String?, Long?> = provider {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { row ->
                if (!row.moveToFirst()) return@use null
                val name = row.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 && !row.isNull(it) }
                val size = row.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 && !row.isNull(it) }
                name?.let(row::getString) to size?.let(row::getLong)
            }
        } ?: (null to null)

        /** A name, size or type that can't be had is left out; reading the file then tells what is wrong. */
        private fun <T> orNull(call: () -> T): T? = try {
            provider(call)
        } catch (e: IOException) {
            null
        }
    }
}

/** Whatever another app's provider throws means one thing here: the file can't be used. */
private fun <T> provider(call: () -> T): T = try {
    call()
} catch (e: RuntimeException) {
    throw IOException("The file can't be used.", e)
}

/** Whether a picked address belongs to another app's content, so a picker can't name this app's own files. */
fun isForeignContent(scheme: String?, authority: String?, packageName: String): Boolean =
    scheme == ContentResolver.SCHEME_CONTENT && !authority.isNullOrEmpty() &&
        authority.substringAfter('@').let { it != packageName && !it.startsWith("$packageName.") }

/** Hands a downloaded file over once: to the app the person views it in, or to the place they save it to. */
@Composable
fun FileHandOver(opener: ChatFileOpener, state: ChatFileOpener.State) {
    val context = LocalContext.current
    // Kept while the picker is open, also when the device turns. After a relaunch the file itself is
    // gone, and saving it says so.
    var saving by rememberSaveable(stateSaver = LocalChatFileSaver) { mutableStateOf(null) }
    val save = rememberLauncherForActivityResult(CreateChatFile()) { target ->
        val file = saving
        saving = null
        if (target == null) return@rememberLauncherForActivityResult
        val app = context.applicationContext
        val onDone: (Boolean) -> Unit = { saved ->
            if (!saved) deleteQuietly(app, target)
            Toast.makeText(app, if (saved) R.string.chat_file_saved else R.string.chat_file_save_failed, Toast.LENGTH_LONG).show()
        }
        if (file == null) {
            onDone(false)
        } else {
            opener.save(file, target = { provider { app.contentResolver.openOutputStream(target, "wt") } }, onDone)
        }
    }
    LaunchedEffect(state) {
        val ready = state as? ChatFileOpener.State.Ready ?: return@LaunchedEffect
        opener.close()
        if (!ready.toSave && view(context, ready.file)) return@LaunchedEffect
        saving = ready.file
        try {
            save.launch(ready.file)
        } catch (e: ActivityNotFoundException) {
            saving = null
            Toast.makeText(context.applicationContext, R.string.chat_file_no_app, Toast.LENGTH_LONG).show()
        }
    }
}

private val LocalChatFileSaver = listSaver<LocalChatFile?, String>(
    save = { file -> if (file == null) emptyList() else listOf(file.file.path, file.name, file.contentType) },
    restore = { (path, name, contentType) -> LocalChatFile(File(path), name, contentType) },
)

/** Creates a document with the file's own type, so the saved copy opens in the right app. */
private class CreateChatFile : androidx.activity.result.contract.ActivityResultContract<LocalChatFile, Uri?>() {
    override fun createIntent(context: Context, input: LocalChatFile): Intent =
        ActivityResultContracts.CreateDocument(input.contentType).createIntent(context, input.name)

    override fun parseResult(resultCode: Int, intent: Intent?): Uri? =
        intent.takeIf { resultCode == android.app.Activity.RESULT_OK }?.data
}

/** Opens [file] read-only in another app. False when none can show it. */
private fun view(context: Context, file: LocalChatFile): Boolean {
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file.file)
    val intent = Intent(Intent.ACTION_VIEW)
        .setDataAndType(uri, file.contentType)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    return try {
        context.startActivity(intent)
        true
    } catch (e: ActivityNotFoundException) {
        false
    } catch (e: SecurityException) {
        // The app that answers for this type does not let others start it.
        false
    }
}

/** A copy that broke off is removed again; a provider that can't do that leaves it to the person. */
private fun deleteQuietly(context: Context, uri: Uri) {
    try {
        DocumentsContract.deleteDocument(context.contentResolver, uri)
    } catch (e: Exception) {
        // The message already says that the file was not saved.
    }
}

@StringRes
fun fileProblem(problem: FileOpenProblem): Int = when (problem) {
    FileOpenProblem.DENIED -> R.string.chat_file_denied
    FileOpenProblem.GONE -> R.string.chat_file_gone
    FileOpenProblem.TOO_LARGE -> R.string.chat_file_too_large
    FileOpenProblem.NOT_AVAILABLE -> R.string.chat_file_not_available
    FileOpenProblem.SIGN_IN -> R.string.chat_file_sign_in
    FileOpenProblem.RATE_LIMITED -> R.string.chat_file_rate_limited
    FileOpenProblem.OFFLINE -> R.string.chat_file_offline
    FileOpenProblem.FAILED -> R.string.chat_file_failed
}

fun canRetryFile(problem: FileOpenProblem): Boolean =
    problem == FileOpenProblem.OFFLINE || problem == FileOpenProblem.RATE_LIMITED || problem == FileOpenProblem.FAILED
