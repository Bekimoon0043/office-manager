package com.luxurycon.office.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.data.CompanyZone
import com.luxurycon.office.data.Notice
import com.luxurycon.office.data.flag
import com.luxurycon.office.data.isPast
import com.luxurycon.office.data.items
import com.luxurycon.office.data.json
import com.luxurycon.office.data.num
import com.luxurycon.office.data.number
import com.luxurycon.office.data.obj
import com.luxurycon.office.data.parseInstant
import com.luxurycon.office.data.relative
import com.luxurycon.office.data.showDate
import com.luxurycon.office.data.showDay
import com.luxurycon.office.data.str
import com.luxurycon.office.domain.Area
import com.luxurycon.office.domain.Label
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.domain.entries
import com.luxurycon.office.domain.webPath
import com.luxurycon.office.ui.browse
import com.luxurycon.office.ui.components.Act
import com.luxurycon.office.ui.components.ActButton
import com.luxurycon.office.ui.components.Badge
import com.luxurycon.office.ui.components.BarButton
import com.luxurycon.office.ui.components.BigButton
import com.luxurycon.office.ui.components.ButtonKind
import com.luxurycon.office.ui.components.CardBox
import com.luxurycon.office.ui.components.Fact
import com.luxurycon.office.ui.components.Frame
import com.luxurycon.office.ui.components.GreenCard
import com.luxurycon.office.ui.components.ListCard
import com.luxurycon.office.ui.components.LocalSession
import com.luxurycon.office.ui.components.Message
import com.luxurycon.office.ui.components.PageList
import com.luxurycon.office.ui.components.RecordRow
import com.luxurycon.office.ui.components.SectionTitle
import com.luxurycon.office.ui.components.Session
import com.luxurycon.office.ui.components.TextInput
import com.luxurycon.office.ui.components.TextLink
import com.luxurycon.office.ui.components.loaded
import com.luxurycon.office.ui.components.opener
import com.luxurycon.office.ui.components.opensOutside
import com.luxurycon.office.ui.components.rememberPage
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Stock, purchasing, contracts, quality, renewals and office: what is open, in the order of the work. */
@Composable
fun AreaScreen(area: Area) {
    val session = LocalSession.current
    val model = rememberPage("area:${area.route}") { api.read(area.rpc) }
    Frame(area.title, main = true, actions = { BarButton(R.drawable.ic_web, "Open on the website") { session.openWeb(area.web) } }) {
        PageList(model) { data ->
            val lanes = area.lanes.map { it to it.entries(data) }
            val urgent = lanes.sumOf { (lane, rows) -> if (lane.urgent) rows.size else rows.count { it.late } }
            val late = lanes.sumOf { l -> l.second.count { it.late } }
            item(key = "head") {
                GreenCard {
                    Text(if (lanes.all { it.second.isEmpty() }) "Nothing is open" else if (urgent == 0) "Nothing is urgent" else "$urgent to look at first", style = MaterialTheme.typography.headlineSmall)
                    Text(area.note, Modifier.padding(top = 4.dp), color = Chrome.muted, style = MaterialTheme.typography.bodyMedium)
                    if (late > 0) Text("$late late", Modifier.padding(top = 8.dp), color = Chrome.alert, style = MaterialTheme.typography.titleSmall)
                    BigButton("New entry on the website", { session.openWeb(area.web) }, Modifier.fillMaxWidth().padding(top = 16.dp), ButtonKind.Light, R.drawable.ic_external)
                }
            }
            lanes.filter { it.second.isNotEmpty() }.forEach { (lane, rows) ->
                item(key = lane.key) { ListCard(lane.title, rows.sortedBy { !it.late }, "", shown = 5) { EntryRow(it, session) } }
            }
            if (lanes.all { it.second.isEmpty() }) item { CardBox { Message("All clear", "New work of this area appears here as soon as it is recorded.") } }
        }
    }
}

private val NOTICE = mapOf(
    "action" to (Label("Action", Tone.Gold) to R.drawable.ic_tasks), "decision" to (Label("Decision", Tone.Gold) to R.drawable.ic_decisions), "alert" to (Label("Alert", Tone.Danger) to R.drawable.ic_warning),
    "escalation" to (Label("Escalation", Tone.Danger) to R.drawable.ic_warning), "reminder" to (Label("Reminder", Tone.Warn) to R.drawable.ic_calendar), "info" to (Label("For information", Tone.Neutral) to R.drawable.ic_inbox),
)

@Composable
fun InboxScreen() {
    val session = LocalSession.current
    val model = rememberPage("inbox") { notices(session.me) }
    Frame("Inbox", over = "Notices about your work") {
        PageList(model, bottom = 40) { all ->
            if (all.isEmpty()) { item { CardBox { Message("Your inbox is empty", "Notices about work and decisions appear here.", R.drawable.ic_inbox) } }; return@PageList }
            if (all.any { it.fresh }) item(key = "read") { ActButton(Act("Mark all as read", "inbox.mark", json("state" to "read"), icon = R.drawable.ic_check, done = "All read"), Modifier.fillMaxWidth()) }
            // one matter can bring the same notice for each of its steps: it is shown once and dismissed together
            fun day(n: Notice) = parseInstant(n.at)?.atZone(CompanyZone)?.toLocalDate()
            all.groupBy(::day).forEach { (day, list) ->
                item(key = day.toString()) {
                    ListCard(day?.let(::showDay).orEmpty(), list.groupBy { listOf(it.kind, it.title, it.body, it.type, it.subject, it.due) }.values.toList(), "", shown = 12) { NoticeRow(it, session) }
                }
            }
        }
    }
}

@Composable
private fun NoticeRow(same: List<Notice>, session: Session) {
    val scope = rememberCoroutineScope()
    val n = same.first()
    val fresh = same.any { it.fresh }
    val (name, icon) = NOTICE[n.kind] ?: NOTICE.getValue("info")
    val (ink, soft) = palette.of(if (fresh) name.tone else Tone.Neutral)
    val open: (() -> Unit)? = when {
        n.type == "blocker" && n.hint?.startsWith("task:") == true -> ({ session.go("task/${n.hint.removePrefix("task:")}") })
        n.type == "project" && n.hint == "impact" -> webPath("engineering_impacts", n.subject)?.let { { session.openWeb(it) } }
        else -> session.opener(n.type, n.subject)
    }
    val outside = n.type != "blocker" && n.type != "person" && (opensOutside(n.type) || (n.type == "project" && n.hint == "impact"))
    val ids = same.map { it.id }
    Column(
        Modifier.fillMaxWidth().then(
            if (open == null) Modifier else Modifier.clickable {
                // the page closes at once, the mark must still arrive
                if (fresh) scope.launch { withContext(NonCancellable) { session.repository.command("inbox.mark", json("ids" to ids, "state" to "read")) } }
                open()
            },
        ).padding(start = 16.dp, end = 10.dp, top = 14.dp, bottom = 6.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(40.dp).background(soft, CircleShape), Alignment.Center) { Icon(painterResource(icon), null, Modifier.size(20.dp), ink) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(listOfNotNull(name.text, n.ref, relative(n.at), if (fresh) "new" else null).joinToString(" · "), color = if (fresh) ink else palette.muted, style = MaterialTheme.typography.labelMedium)
                Text(n.title, fontWeight = if (fresh) FontWeight.SemiBold else FontWeight.Normal, style = MaterialTheme.typography.bodyLarge)
                n.body?.let { Text(it, color = palette.muted, style = MaterialTheme.typography.bodyMedium) }
                n.due?.let { Text("Due ${relative(it)}", color = if (isPast(it)) palette.danger else palette.muted, style = MaterialTheme.typography.labelMedium) }
            }
            if (open != null) Icon(painterResource(if (outside) R.drawable.ic_external else R.drawable.ic_next), null, Modifier.padding(top = 10.dp).size(20.dp), palette.muted)
        }
        if (n.dismissable) TextLink("Dismiss", { scope.launch { session.repository.command("inbox.mark", json("ids" to ids, "state" to "resolved")) } }, Modifier.align(Alignment.End))
        else Box(Modifier.size(8.dp))
    }
}

@Composable
fun DocumentsScreen() {
    val session = LocalSession.current
    var typed by rememberSaveable { mutableStateOf("") }
    var search by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(typed) { delay(350); search = typed.trim() }
    val model = rememberPage("documents:$search") { documents(search) }
    Frame("Documents", main = true, actions = { BarButton(R.drawable.ic_add, "Register a document on the website") { session.openWeb("/documents/new") } }) {
        Column {
            TextInput("Search by title or number", typed, { typed = it }, Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp))
            PageList(model) { list ->
                if (list.isEmpty()) item { CardBox { Message(if (search.isEmpty()) "No documents yet" else "Nothing found", if (search.isEmpty()) "Registered files appear here." else "Try fewer words or the document number.", R.drawable.ic_documents) } }
                else item(key = "list") {
                    ListCard(if (search.isEmpty()) "Newest" else "Found", list, "", shown = 20) { d -> RecordRow(d.str("title").orEmpty(), over = d.str("ref"), meta = showDate(d.str("created_at")), onClick = { session.go("document/${d.str("id")}") }) }
                }
            }
        }
    }
}

private val REVISION = mapOf(
    "draft" to Label("Draft", Tone.Neutral), "submitted" to Label("In review", Tone.Warn), "returned" to Label("Returned", Tone.Danger), "approved" to Label("Approved", Tone.Ok), "registered" to Label("Registered", Tone.Info), "refused" to Label("Refused", Tone.Danger),
)

@Composable
fun DocumentScreen(id: String) {
    val session = LocalSession.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var opening by remember { mutableStateOf<String?>(null) }
    val model = rememberPage("document:$id") { document(id) }
    val head = loaded(model)?.obj("document")
    fun open(file: String) = scope.launch {
        opening = file
        try { if (!context.browse(session.repository.fileUrl(file))) session.say("No app on this phone opens this file.") } catch (e: CancellationException) { throw e } catch (e: Exception) { session.say(saying(e)) }
        opening = null
    }
    Frame(head?.str("title") ?: "Document", over = head?.str("ref"), actions = { BarButton(R.drawable.ic_web, "Open on the website") { session.openWeb("/documents/$id") } }) {
        PageList(model, bottom = 40) { data ->
            val d = data?.obj("document")
            if (data == null || d == null) { item { Missing() }; return@PageList }
            val revisions = data.items("revisions")
            val current = revisions.firstOrNull { it.flag("is_current") }
            val receipts = data.items("issues").filter { it.str("status") == "current" }.flatMap { i -> i.items("recipients").filter { it.flag("is_me") && it.flag("ack_required") && it.str("acknowledged_at") == null }.map { i to it } }
            item(key = "head") {
                GreenCard {
                    Badge(if (d.str("status") == "archived") Label("Archived", Tone.Neutral) else current?.str("state")?.let { REVISION[it] ?: Label(it, Tone.Neutral) } ?: Label("Not yet approved", Tone.Warn))
                    Text(d.str("title").orEmpty(), Modifier.padding(top = 10.dp), style = MaterialTheme.typography.headlineSmall)
                    Text(listOfNotNull(d.obj("class")?.str("label"), current?.str("label")).joinToString(" · "), Modifier.padding(top = 4.dp), color = Chrome.muted, style = MaterialTheme.typography.bodyMedium)
                    val file = current?.items("files")?.firstOrNull()?.str("id")
                    if (file != null) BigButton("Open the file", { open(file) }, Modifier.fillMaxWidth().padding(top = 16.dp), ButtonKind.Light, R.drawable.ic_file, busy = opening == file)
                    receipts.forEach { (issue, r) ->
                        ActButton(Act("Acknowledge ${issue.str("ref").orEmpty()}", "document.acknowledge", json("recipient_id" to r.str("id")), icon = R.drawable.ic_check, ask = true, text = "Confirm that you received ${issue.str("revision_label") ?: "this revision"}.", done = "Receipt confirmed"), Modifier.fillMaxWidth().padding(top = 10.dp))
                    }
                }
            }
            item(key = "files") {
                ListCard("Revisions and files", revisions.flatMap { r -> r.items("files").map { r to it } }, "No file is attached.") { (r, f) ->
                    RecordRow(
                        f.str("filename").orEmpty(), over = listOfNotNull(r.str("label"), r.str("author_name"), showDate(r.str("created_at"))).joinToString(" · "), meta = f.num("size_bytes")?.let { if (it > 1048576) "${number(it / 1048576)} MB" else "${number(maxOf(1.0, it / 1024), 0)} KB" },
                        badge = r.str("state")?.let { REVISION[it] }, onClick = { open(f.str("id").orEmpty()) },
                    )
                }
            }
            item(key = "about") {
                CardBox {
                    SectionTitle("Details")
                    Fact("Filed under", d.obj("class")?.str("label")); Fact("Owner", d.str("owner_name")); Fact("From", d.str("originating_party")); Fact("Their reference", d.str("external_ref")); Fact("Registered", showDate(d.str("created_at"))); Fact("Process", d.obj("process")?.str("name"))
                    d.obj("project")?.let { p -> RecordRow(p.str("name").orEmpty(), over = "Project ${p.str("ref")}", onClick = { session.go("project/${p.str("id")}") }) }
                }
            }
            val links = data.items("links")
            if (links.isNotEmpty()) item(key = "links") {
                ListCard("Used in", links, "") { l ->
                    val type = l.str("entity_type")
                    RecordRow(l.str("label")?.takeIf { it != type } ?: type.orEmpty().substringAfter("_").replaceFirstChar(Char::uppercase), meta = l.str("purpose")?.replaceFirstChar(Char::uppercase), external = opensOutside(type), onClick = if (webPath(type, "x") == null) null else session.opener(type, l.str("entity_id")))
                }
            }
        }
    }
}
