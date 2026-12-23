package com.nextlevelbuilder.dewee.ui

import androidx.compose.foundation.clickable
import androidx.compose.material3.ListItemColors
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import com.nextlevelbuilder.dewee.navigation.AppRoute

/** The row whose screen is shown beside the list; null where a list fills the window by itself. */
val LocalOpenRow = staticCompositionLocalOf<AppRoute?> { null }

@Composable
internal fun isOpenRow(route: AppRoute): Boolean = LocalOpenRow.current == route

/** A row that opens [route]; one the app could not address stays readable but is no button. */
@Composable
internal fun Modifier.opens(route: AppRoute, clickLabel: String? = null, onOpen: (AppRoute) -> Unit): Modifier {
    if (!route.isValid) return this
    val open = if (isOpenRow(route)) semantics { selected = true } else this
    return open.clickable(onClickLabel = clickLabel, role = Role.Button) { onOpen(route) }
}

/** Marks the row whose screen is open beside the list. */
@Composable
internal fun openRowColors(route: AppRoute): ListItemColors =
    if (isOpenRow(route)) {
        ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.secondaryContainer)
    } else {
        ListItemDefaults.colors()
    }
