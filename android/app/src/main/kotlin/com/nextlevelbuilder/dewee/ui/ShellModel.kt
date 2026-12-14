package com.nextlevelbuilder.dewee.ui

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.core.CapabilityGroup
import com.nextlevelbuilder.dewee.core.FeatureState
import com.nextlevelbuilder.dewee.core.WorkspaceCapabilities
import com.nextlevelbuilder.dewee.network.RelayError

/** The four primary destinations, in order. */
enum class ShellTab(@StringRes val label: Int, @DrawableRes val icon: Int, val capability: String?) {
    CHATS(R.string.tab_chats, R.drawable.ic_tab_chats, CapabilityGroup.CHAT),
    INBOX(R.string.tab_inbox, R.drawable.ic_tab_inbox, CapabilityGroup.WORK),
    TASKS(R.string.tab_tasks, R.drawable.ic_tab_tasks, CapabilityGroup.WORK),
    MORE(R.string.tab_more, R.drawable.ic_tab_more, null),
}

enum class NavigationLayout { BOTTOM_BAR, RAIL }

/** Phones in portrait get a bottom bar; anything wider (tablet, foldable, landscape) a rail. */
fun navigationLayoutFor(width: WindowWidthSizeClass): NavigationLayout =
    if (width == WindowWidthSizeClass.Compact) NavigationLayout.BOTTOM_BAR else NavigationLayout.RAIL

/** What a screen shows. Every failure keeps the request id the person can copy. */
sealed interface LoadState<out T> {
    data object Loading : LoadState<Nothing>

    data object Empty : LoadState<Nothing>

    data class Content<T>(val value: T) : LoadState<T>

    data class Offline(val requestId: String?) : LoadState<Nothing>

    data class Failed(val code: String, val requestId: String?) : LoadState<Nothing>

    data object SignedOut : LoadState<Nothing>
}

fun <T> loadStateOf(result: Result<T>, isEmpty: (T) -> Boolean): LoadState<T> =
    result.fold(
        onSuccess = { if (isEmpty(it)) LoadState.Empty else LoadState.Content(it) },
        onFailure = { error ->
            when (error) {
                is RelayError.Network -> LoadState.Offline(error.requestId)
                is RelayError.SignedOut -> LoadState.SignedOut
                is RelayError.Server -> LoadState.Failed(error.code, error.requestId)
                is RelayError.Malformed -> LoadState.Failed("unreadable_response", error.requestId)
                else -> throw error
            }
        },
    )

/**
 * Whether a tab's capability group is usable in this workspace. The Gateway decides; a group the
 * answer does not mention or a state this build does not know reads as unavailable.
 */
fun tabGate(tab: ShellTab, capabilities: WorkspaceCapabilities): FeatureState? {
    val group = tab.capability ?: return null
    val state = capabilities.feature(group).state
    return if (state == FeatureState.ON) null else state
}

@StringRes
fun unavailableReason(state: FeatureState): Int = when (state) {
    FeatureState.OFF -> R.string.feature_reason_off
    FeatureState.SCOPE_REQUIRED -> R.string.feature_reason_scope
    FeatureState.FORBIDDEN -> R.string.feature_reason_forbidden
    FeatureState.UNSUPPORTED, FeatureState.UNKNOWN, FeatureState.ON -> R.string.feature_reason_unsupported
}
