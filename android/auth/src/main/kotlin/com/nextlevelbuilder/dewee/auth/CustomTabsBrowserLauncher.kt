package com.nextlevelbuilder.dewee.auth

import android.content.Context
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import okhttp3.HttpUrl

/** Opens sign-in in a Custom Tab, which shares the system browser's session; never a WebView. */
class CustomTabsBrowserLauncher(private val context: Context) : BrowserLauncher {
    override fun open(url: HttpUrl) {
        CustomTabsIntent.Builder()
            .setShareState(CustomTabsIntent.SHARE_STATE_OFF)
            .build()
            .launchUrl(context, Uri.parse(url.toString()))
    }
}
