package com.nextlevelbuilder.dewee.ui

import android.app.Activity
import android.os.Build
import android.view.WindowManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.staticCompositionLocalOf

/**
 * Keeps the app's content out of the app switcher, and out of screenshots where a screen asks.
 *
 * From Android 13 the switcher shows no snapshot while screenshots by the person still work.
 * Before that the only reliable way is the secure flag, so there it stays on for the whole app.
 */
class SecureWindow(private val activity: Activity) {
    private val hidesRecentsAlone = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
    private var holders = 0

    fun hideFromRecents() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.setRecentsScreenshotEnabled(false)
        } else {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    internal fun hold() {
        holders += 1
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    internal fun release() {
        holders -= 1
        if (holders == 0 && hidesRecentsAlone) activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}

val LocalSecureWindow = staticCompositionLocalOf<SecureWindow?> { null }

/** Call from a screen whose content must not be captured or cast at all, such as an approval. */
@Composable
fun SecureScreen() {
    val window = LocalSecureWindow.current ?: return
    DisposableEffect(window) {
        window.hold()
        onDispose(window::release)
    }
}
