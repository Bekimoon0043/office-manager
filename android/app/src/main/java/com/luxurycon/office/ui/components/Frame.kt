package com.luxurycon.office.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Badge as CountBadge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.domain.webPath
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette

/** The green bar and the page below it. A main page shows the emblem and the inbox; a record shows the way back. */
@Composable
fun Frame(title: String, over: String? = null, main: Boolean = false, actions: @Composable RowScope.() -> Unit = {}, foot: (@Composable ColumnScope.() -> Unit)? = null, content: @Composable () -> Unit) {
    val session = LocalSession.current
    Column(Modifier.fillMaxSize().background(palette.ground)) {
        Row(Modifier.fillMaxWidth().background(Chrome.base).statusBarsPadding().heightIn(min = 60.dp).padding(start = 6.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            if (main) Image(painterResource(R.drawable.emblem), null, Modifier.padding(start = 10.dp, end = 6.dp).size(34.dp))
            else IconButton(session.back, Modifier.size(48.dp)) { Icon(painterResource(R.drawable.ic_back), "Back", Modifier.size(24.dp), Color.White) }
            Column(Modifier.weight(1f).padding(horizontal = 6.dp, vertical = 8.dp)) {
                if (over != null) Text(over, color = Chrome.muted, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(title, Modifier.semantics { heading() }, color = Color.White, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            actions()
            if (main) Box(Modifier.size(60.dp, 48.dp).clickable(role = Role.Button) { session.go("inbox") }, Alignment.Center) {
                val unread = session.me.unread
                BadgedBox({ if (unread > 0) CountBadge(containerColor = Chrome.gold, contentColor = Chrome.base) { Text(if (unread > 99) "99+" else "$unread") } }) {
                    Icon(painterResource(R.drawable.ic_inbox), if (unread > 0) "Inbox, $unread not read" else "Inbox", Modifier.size(24.dp), Color.White)
                }
            }
        }
        Box(Modifier.weight(1f)) { content() }
        if (foot != null) Column(Modifier.fillMaxWidth().background(palette.paper).padding(horizontal = 16.dp, vertical = 12.dp).then(if (main) Modifier else Modifier.navigationBarsPadding()).imePadding(), verticalArrangement = Arrangement.spacedBy(10.dp), content = foot)
    }
}

@Composable
fun BarButton(@DrawableRes icon: Int, name: String, onClick: () -> Unit) =
    IconButton(onClick, Modifier.size(48.dp)) { Icon(painterResource(icon), name, Modifier.size(22.dp), Color.White) }

/** A page that is one form. */
@Composable
fun FormPage(content: @Composable ColumnScope.() -> Unit) =
    Column(Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(16.dp).navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(16.dp), content = content)

@Composable
fun Chips(names: List<Pair<String, String>>, current: String, modifier: Modifier = Modifier, onPick: (String) -> Unit) {
    Row(modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        names.forEach { (key, name) ->
            FilterChip(
                key == current, { onPick(key) }, { Text(name, Modifier.padding(vertical = 10.dp), style = MaterialTheme.typography.titleSmall) }, shape = MaterialTheme.shapes.medium,
                colors = FilterChipDefaults.filterChipColors(containerColor = palette.paper, labelColor = palette.ink, selectedContainerColor = palette.brand, selectedLabelColor = palette.onBrand),
                border = FilterChipDefaults.filterChipBorder(true, key == current, palette.control, Color.Transparent),
            )
        }
    }
}

private val NATIVE = mapOf("task" to "task/", "project" to "project/", "document" to "document/", "approval" to "decision/", "daily_log" to "log/", "log" to "log/")

fun opensOutside(type: String?) = type !in NATIVE

/** Opens a record in the app, or on the website when the app has no page for it. Null when there is nothing to open. */
fun Session.opener(type: String?, id: String?): (() -> Unit)? {
    if (type == null || id == null) return null
    NATIVE[type]?.let { return { go(it + id) } }
    if (type == "person") return if (me.administers) ({ go("person/$id") }) else null
    return webPath(type, id)?.let { path -> { openWeb(path) } }
}
