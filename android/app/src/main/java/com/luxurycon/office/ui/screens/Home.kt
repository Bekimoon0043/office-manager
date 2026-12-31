package com.luxurycon.office.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.data.Decision
import com.luxurycon.office.data.Employee
import com.luxurycon.office.data.Me
import com.luxurycon.office.data.Project
import com.luxurycon.office.data.Repository
import com.luxurycon.office.data.Todo
import com.luxurycon.office.data.flag
import com.luxurycon.office.data.hourNow
import com.luxurycon.office.data.int
import com.luxurycon.office.data.items
import com.luxurycon.office.data.obj
import com.luxurycon.office.data.parseDay
import com.luxurycon.office.data.relative
import com.luxurycon.office.data.str
import com.luxurycon.office.domain.Area
import com.luxurycon.office.domain.Entry
import com.luxurycon.office.domain.Label
import com.luxurycon.office.domain.Panel
import com.luxurycon.office.domain.Quick
import com.luxurycon.office.domain.RoleProfile
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.domain.entries
import com.luxurycon.office.domain.label
import com.luxurycon.office.ui.components.BigButton
import com.luxurycon.office.ui.components.ButtonKind
import com.luxurycon.office.ui.components.CardBox
import com.luxurycon.office.ui.components.Day
import com.luxurycon.office.ui.components.DayBlocks
import com.luxurycon.office.ui.components.Frame
import com.luxurycon.office.ui.components.GreenCard
import com.luxurycon.office.ui.components.ListCard
import com.luxurycon.office.ui.components.LocalSession
import com.luxurycon.office.ui.components.NoticeBox
import com.luxurycon.office.ui.components.PageList
import com.luxurycon.office.ui.components.RecordRow
import com.luxurycon.office.ui.components.SectionTitle
import com.luxurycon.office.ui.components.Session
import com.luxurycon.office.ui.components.Skyline
import com.luxurycon.office.ui.components.Slice
import com.luxurycon.office.ui.components.TaskRing
import com.luxurycon.office.ui.components.WorkBar
import com.luxurycon.office.ui.components.opener
import com.luxurycon.office.ui.components.opensOutside
import com.luxurycon.office.ui.components.rememberPage
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.json.JsonObject

class HomeData(val work: JsonObject, val board: JsonObject, val brief: JsonObject?, val areas: Map<Area, JsonObject?>, val people: List<Employee>?) {
    val todo = work.items("next").map(Todo::from)
    val decisions = Decision.group(board.items("decisions"))
    val mine = decisions.filter { it.mine }
    val projects = board.items("projects").map(Project::from).filter { it.ongoing }
}

private suspend fun Repository.home(role: RoleProfile, me: Me): HomeData = coroutineScope {
    val work = async { work() }
    val board = async { dashboard() }
    // one part that cannot be read does not close the whole page
    val brief = async { orNull { brief() } }
    val areas = role.panels.filterIsInstance<Panel.Work>().map { it.area }.distinct().map { it to async { orNull { api.read(it.rpc) } } }
    val people = async { if (Panel.Accounts in role.panels && me.administers) orNull { employees() } else null }
    HomeData(work.await(), board.await(), brief.await(), areas.associate { (a, d) -> a to d.await() }, people.await())
}

private suspend fun <T> orNull(read: suspend () -> T): T? = try { read() } catch (e: CancellationException) { throw e } catch (_: Exception) { null }

@Composable
fun HomeScreen() {
    val session = LocalSession.current
    val role = session.role
    val me = session.me
    val model = rememberPage("home:${role.code}") { home(role, me) }
    Frame("Luxurycon", main = true) {
        PageList(model) { data ->
            item(key = "hero") { Hero(session, data) }
            if (session.roles.size > 1) item(key = "roles") { RoleSwitch(session) }
            item(key = "quick") { QuickActions(role.quick, session.go) }
            role.panels.forEach { panel -> item(key = if (panel is Panel.Work) "work-${panel.area}" else panel.toString()) { PanelCard(panel, data, session) } }
        }
    }
}

@Composable
private fun Hero(session: Session, data: HomeData) {
    val hour = hourNow()
    val first = data.todo.firstOrNull { !it.onHold }
    GreenCard(photo = true) {
        Text(session.role.name, color = Chrome.gold, style = MaterialTheme.typography.titleSmall)
        Text("${if (hour < 12) "Good morning" else if (hour < 17) "Good afternoon" else "Good evening"}, ${session.me.first}", Modifier.padding(top = 2.dp), style = MaterialTheme.typography.headlineMedium)
        Text(session.role.duty, Modifier.padding(top = 4.dp), color = Color.White.copy(alpha = 0.84f), style = MaterialTheme.typography.bodyMedium)
        Row(Modifier.fillMaxWidth().padding(top = 18.dp).clip(RoundedCornerShape(18.dp)).background(Color.White.copy(alpha = 0.10f))) {
            figures(session, data).forEach { Figure(it) }
        }
        if (first != null) Column(Modifier.fillMaxWidth().padding(top = 14.dp)) {
            Text("Start with", color = Chrome.muted, style = MaterialTheme.typography.labelMedium)
            Text(first.title, Modifier.padding(top = 2.dp), style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(listOfNotNull(first.action, first.due?.let { "due ${relative(it)}" }).joinToString(" · "), color = if (first.overdue) Chrome.alert else Chrome.muted, style = MaterialTheme.typography.bodySmall)
            session.opener(first.type, first.id)?.let { BigButton(if (first.decision) "Open and decide" else "Open", it, Modifier.fillMaxWidth().padding(top = 12.dp), ButtonKind.Light, if (opensOutside(first.type)) R.drawable.ic_external else R.drawable.ic_play) }
        } else Text("Nothing waits for you right now.", Modifier.padding(top = 14.dp), style = MaterialTheme.typography.titleSmall)
    }
}

private data class Figure(val value: Int, val name: String, val alert: Boolean = false, val onClick: (() -> Unit)?)

/** Three numbers a role acts on. The last one belongs to the job. */
private fun figures(session: Session, data: HomeData): List<Figure> {
    val area = session.role.panels.filterIsInstance<Panel.Work>().firstOrNull()
    val late = data.todo.count { it.overdue }
    val own = when (session.role.code) {
        "MGT", "LEAD", "AUD" -> Figure(data.brief?.obj("overdue_work")?.int("overdue") ?: 0, "Late tasks", true) { session.go("tasks?view=Team") }
        "IT" -> Figure(data.people?.count { it.status == "active" && !it.hasLogin } ?: 0, "Without login") { session.go("people") }
        "PM", "DEV", "ENG" -> Figure(data.projects.count { it.mine || session.role.code != "PM" }, if (session.role.code == "PM") "My projects" else "Projects") { session.go("projects") }
        "EMP", "DOC" -> Figure(late, "Late", true, null)
        else -> area?.let { a -> Figure(a.lanes.sumOf { key -> data.areas[a.area]?.items(key)?.size ?: 0 }, a.area.title.substringBefore(" ")) { session.go("area/${a.area.route}") } } ?: Figure(late, "Late", true, null)
    }
    return listOf(Figure(data.todo.size, "For you", onClick = null), Figure(data.mine.size, "To decide") { session.go("decisions") }, own)
}

@Composable
private fun RowScope.Figure(f: Figure) {
    Column(Modifier.weight(1f).then(if (f.onClick != null) Modifier.clickable(onClick = f.onClick) else Modifier).padding(vertical = 12.dp, horizontal = 14.dp)) {
        Text("${f.value}", color = if (f.alert && f.value > 0) Chrome.alert else Color.White, style = MaterialTheme.typography.headlineMedium)
        Text(f.name, color = Chrome.muted, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Somebody with several roles opens the page of the one they work in now. */
@Composable
private fun RoleSwitch(session: Session) = com.luxurycon.office.ui.components.Chips(session.roles.map { it.code to it.name }, session.role.code) { code -> session.workAs(session.roles.first { it.code == code }) }

@Composable
private fun QuickActions(quick: List<Quick>, go: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        quick.chunked(2).forEach { pair ->
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                pair.forEach { q ->
                    CardBox(Modifier.weight(1f), { go(q.route) }) {
                        Row(Modifier.heightIn(min = 68.dp).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(40.dp).background(palette.brandSoft, CircleShape), Alignment.Center) { Icon(painterResource(q.icon), null, Modifier.size(20.dp), palette.brand) }
                            Text(q.label, Modifier.padding(start = 11.dp), style = MaterialTheme.typography.titleSmall, maxLines = 2)
                        }
                    }
                }
                if (pair.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun PanelCard(panel: Panel, data: HomeData, session: Session) {
    val go = session.go
    // an answer that is missing must not read as "nothing is late"
    val unread = if (data.brief != null) null else when (panel) { Panel.TaskRing -> "Tasks"; Panel.Attention -> "Needs attention"; Panel.ReportDays -> "Complete daily reports"; else -> null }
    if (unread != null) Unread(unread) else when (panel) {
        Panel.Decisions -> ListCard("Your decisions", data.mine, "No request waits for your decision.", shown = 3, action = if (data.decisions.isEmpty()) null else "See all", onAction = { go("decisions") }) { DecisionRow(it) { go("decision/${it.id}") } }
        Panel.Todo -> {
            val open = data.todo.filter { !(it.decision && Panel.Decisions in session.role.panels) }
            ListCard("Waiting for you", open, "You are up to date.", shown = 5) { TodoRow(it, session) }
        }
        Panel.TaskRing -> CardBox {
            val s = data.brief?.obj("task_split")
            val p = palette
            SectionTitle(if (session.me.isManager || session.me.isAuditor) "Tasks of the company" else "Tasks you can see", action = "Open", onAction = { go("tasks") })
            TaskRing(
                listOf(
                    Slice("Late", s?.int("late") ?: 0, p.danger), Slice("On hold", s?.int("blocked") ?: 0, p.gold), Slice("In review", s?.int("review") ?: 0, p.info),
                    Slice("Being worked on", s?.int("working") ?: 0, p.chart), Slice("Not accepted yet", s?.int("to_accept") ?: 0, p.chartRest),
                ),
                "No task is open. New work appears here by its state.",
            )
        }
        Panel.Skyline -> CardBox {
            SectionTitle("Projects", data.projects.size, "See all") { go("projects") }
            Skyline(data.projects.sortedWith(compareBy({ !it.mine }, { -it.behind }))) { go("project/${it.id}") }
        }
        Panel.Attention -> ListCard("Needs attention", data.brief?.items("attention").orEmpty(), "Nothing is late, held or without an owner.") { a ->
            RecordRow(
                a.str("title").orEmpty(), over = listOfNotNull(a.str("ref"), a.str("project_name")).joinToString(" · "), meta = listOfNotNull(a.str("action"), a.str("holder")?.let { "With $it" }).joinToString(" · "),
                late = a.flag("late"), external = opensOutside(a.str("kind")), onClick = session.opener(a.str("kind"), a.str("id")),
            )
        }
        Panel.Team -> CardBox {
            val people = data.board.items("people").sortedWith(compareBy({ -it.int("overdue") }, { -it.int("open") })).filter { it.int("open") > 0 }
            SectionTitle("Who has what", people.size, "Team tasks") { go("tasks?view=Team") }
            val most = people.maxOfOrNull { it.int("open") } ?: 0
            if (people.isEmpty()) Text("Nobody in your view has open work.", Modifier.padding(start = 18.dp, end = 18.dp, bottom = 18.dp), color = palette.muted, style = MaterialTheme.typography.bodyMedium)
            people.take(6).forEach { WorkBar(it.str("name").orEmpty(), it.int("open"), it.int("overdue"), most) }
            if (people.isNotEmpty()) Spacer(Modifier.padding(bottom = 8.dp))
        }
        Panel.ReportDays -> CardBox {
            val days = data.brief?.items("coverage").orEmpty().sortedBy { it.str("business_date") }.takeLast(7)
            SectionTitle("Complete daily reports", action = "Open", onAction = { go("reports") })
            if (days.isEmpty()) Text("No daily report was produced yet. The first ones appear here the day after work begins.", Modifier.padding(start = 18.dp, end = 18.dp, bottom = 18.dp), color = palette.muted, style = MaterialTheme.typography.bodyMedium)
            else DayBlocks(days.map { d -> Day(parseDay(d.str("business_date"))?.let { "${it.dayOfMonth}/${it.monthValue}" }.orEmpty(), d.int("complete"), d.int("expected")) })
        }
        Panel.Accounts -> if (data.people == null) Unread("Accounts") else Accounts(data, session)
        Panel.Exceptions -> {
            val list = data.work.obj("management")?.items("exceptions").orEmpty()
            ListCard("What the platform could not settle", list, "No open exception.", action = if (list.isEmpty()) null else "Open list", onAction = { session.openWeb("/admin/exceptions") }) { x ->
                RecordRow(x.str("summary").orEmpty(), over = x.str("subject_ref"), meta = listOfNotNull(x.str("action_needed"), x.str("owner")?.let { "With $it" }).joinToString(" · "), external = opensOutside(x.str("subject_type")), onClick = session.opener(x.str("subject_type"), x.str("subject_id")))
            }
        }
        is Panel.Work -> {
            val read = data.areas[panel.area]
            val rows = read?.let { r -> panel.area.lanes.filter { it.key in panel.lanes }.sortedBy { panel.lanes.indexOf(it.key) }.flatMap { lane -> lane.entries(r).map { lane.title to it } } }
            if (rows == null) Unread(panel.area.title)
            else ListCard(panel.area.title, rows.sortedBy { !it.second.late }, "Nothing is open here.", action = "Open", onAction = { go("area/${panel.area.route}") }) { (lane, e) -> EntryRow(e, session, lane) }
        }
    }
}

@Composable
private fun Unread(title: String) = CardBox { SectionTitle(title); NoticeBox("This list could not be read. Pull down to try again.", Tone.Warn, Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp)) }

@Composable
private fun Accounts(data: HomeData, session: Session) = CardBox {
    val people = data.people.orEmpty()
    val waiting = people.filter { it.status == "active" && !it.hasLogin }
    val closed = people.count { it.status == "suspended" }
    val clock = data.board.obj("scheduler")
    SectionTitle("Accounts", people.size, "Open") { session.go("people") }
    HorizontalDivider(color = palette.rule)
    RecordRow(if (waiting.isEmpty()) "Everybody active can sign in" else "${waiting.size} active without a login", meta = waiting.take(3).joinToString(", ") { it.name }.ifEmpty { null }, badge = if (waiting.isEmpty()) null else Label("Give them a sign-in link", Tone.Warn), onClick = { session.go("people") })
    HorizontalDivider(color = palette.rule)
    RecordRow(if (closed == 0) "No account is suspended" else "$closed suspended", onClick = { session.go("people") })
    HorizontalDivider(color = palette.rule)
    val stale = clock == null || clock.flag("stale")
    RecordRow("Background service", meta = clock?.str("last_success_at")?.let { "Last run ${relative(it)}" } ?: "It has not run yet. Reminders and daily reports need it.", badge = if (stale) Label("Not running", Tone.Danger) else Label("Running", Tone.Ok))
}

@Composable
fun DecisionRow(d: Decision, onClick: () -> Unit) = RecordRow(
    d.title, over = d.ref, meta = if (d.mine) d.steps else "With ${d.holders.ifEmpty { "nobody yet" }}", late = d.overdue, badge = if (d.held) label("gate", "held") else null, end = d.due?.let { "review ${relative(it)}" }, onClick = onClick,
)

@Composable
fun TodoRow(t: Todo, session: Session) = RecordRow(
    t.title, over = listOfNotNull(t.ref, t.detail).joinToString(" · "), meta = t.action, late = t.overdue, badge = if (t.onHold) label("task", "blocked") else null, end = t.due?.let { relative(it) }, external = opensOutside(t.type), onClick = session.opener(t.type, t.id),
)

@Composable
fun EntryRow(e: Entry, session: Session, lane: String? = null) = RecordRow(
    e.title, over = listOfNotNull(e.ref, lane).joinToString(" · "), meta = e.meta, late = e.late, badge = e.label, end = listOfNotNull(e.amount, e.due?.let { "${if (e.type.isEmpty()) "until" else "due"} ${relative(it).replaceFirstChar(Char::lowercase)}" }).joinToString(" · "), external = opensOutside(e.type), onClick = session.opener(e.type.ifEmpty { null }, e.id),
)
