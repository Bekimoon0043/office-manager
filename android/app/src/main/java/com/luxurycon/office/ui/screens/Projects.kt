package com.luxurycon.office.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.data.Project
import com.luxurycon.office.data.flag
import com.luxurycon.office.data.int
import com.luxurycon.office.data.items
import com.luxurycon.office.data.num
import com.luxurycon.office.data.number
import com.luxurycon.office.data.obj
import com.luxurycon.office.data.percent
import com.luxurycon.office.data.showDate
import com.luxurycon.office.data.str
import com.luxurycon.office.domain.Label
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.domain.label
import com.luxurycon.office.ui.components.Badge
import com.luxurycon.office.ui.components.BarButton
import com.luxurycon.office.ui.components.BigButton
import com.luxurycon.office.ui.components.Building
import com.luxurycon.office.ui.components.ButtonKind
import com.luxurycon.office.ui.components.CardBox
import com.luxurycon.office.ui.components.Chips
import com.luxurycon.office.ui.components.Fact
import com.luxurycon.office.ui.components.Frame
import com.luxurycon.office.ui.components.GreenCard
import com.luxurycon.office.ui.components.ListCard
import com.luxurycon.office.ui.components.LocalSession
import com.luxurycon.office.ui.components.PageList
import com.luxurycon.office.ui.components.PlanBar
import com.luxurycon.office.ui.components.RecordRow
import com.luxurycon.office.ui.components.SectionTitle
import com.luxurycon.office.ui.components.Skyline
import com.luxurycon.office.ui.components.loaded
import com.luxurycon.office.ui.components.rememberPage
import com.luxurycon.office.ui.components.standing
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette

@Composable
fun ProjectsScreen() {
    val session = LocalSession.current
    var view by rememberSaveable { mutableStateOf("running") }
    val model = rememberPage("projects") { projects() }
    Frame("Projects", main = true, actions = { BarButton(R.drawable.ic_add, "Register a project on the website") { session.openWeb("/projects/new") } }) {
        Column {
            Chips(listOf("running" to "Running", "coming" to "Before start", "mine" to "Mine"), view, Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp)) { view = it }
            PageList(model) { all ->
                val list = when (view) { "running" -> all.filter { it.ongoing }; "coming" -> all.filter { !it.ongoing }; else -> all.filter { it.mine } }.sortedWith(compareBy({ !it.mine }, { -it.behind }, { it.name }))
                if (view == "running") item(key = "skyline") {
                    CardBox {
                        SectionTitle("Progress", list.size)
                        Skyline(list) { session.go("project/${it.id}") }
                        if (list.isNotEmpty()) Text("One floor is ten percent of accepted work. The gold line is the plan for today.", Modifier.padding(start = 18.dp, end = 18.dp, bottom = 16.dp), color = palette.muted, style = MaterialTheme.typography.bodySmall)
                    }
                }
                if (list.isEmpty() && view != "running") item { CardBox { Text(if (view == "mine") "You own no project." else "No project waits to begin.", Modifier.padding(20.dp), color = palette.muted) } }
                items(list.size, key = { list[it].id }) { i -> ProjectCard(list[i]) { session.go("project/${list[i].id}") } }
            }
        }
    }
}

@Composable
private fun ProjectCard(p: Project, onClick: () -> Unit) = CardBox(onClick = onClick) {
    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(listOfNotNull(p.ref, p.client).joinToString(" · "), color = palette.muted, style = MaterialTheme.typography.labelSmall)
        Text(p.name, style = MaterialTheme.typography.titleMedium)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { label("project", p.stage)?.let { Badge(it) }; if (p.ongoing) Badge(standing(p)) }
        if (p.ongoing && p.done != null) {
            PlanBar(p.done, p.plan)
            Text("${percent(p.done)} accepted" + (p.plan?.let { ", plan ${percent(it)}" } ?: ""), color = palette.muted, style = MaterialTheme.typography.bodySmall)
        }
        p.next?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
        Text(
            listOfNotNull(p.owner ?: "No owner", if (p.openTasks > 0) "${p.openTasks} open tasks" else null, if (p.decisions > 0) "${p.decisions} to decide" else null).joinToString(" · "), color = palette.muted, style = MaterialTheme.typography.bodySmall,
        )
        if (p.lateTasks > 0) Text("${p.lateTasks} late", color = palette.danger, style = MaterialTheme.typography.titleSmall)
    }
}

@Composable
fun ProjectScreen(id: String) {
    val session = LocalSession.current
    val model = rememberPage("project:$id") { project(id) }
    val head = loaded(model)?.obj("project")
    Frame(head?.str("name") ?: "Project", over = head?.str("ref"), actions = { BarButton(R.drawable.ic_web, "Open on the website") { session.openWeb("/projects/$id") } }) {
        PageList(model, bottom = 40) { d ->
            val p = d?.obj("project")
            if (d == null || p == null) { item { Missing() }; return@PageList }
            val progress = d.obj("progress")?.takeIf { it.str("status") == "ok" }
            val can = d.obj("can")
            val work = d.obj("task_summary")
            val packages = d.items("packages").filter { it.str("state") != "cancelled" }
            item(key = "head") {
                GreenCard {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { label("project", p.str("stage"))?.let { Badge(it) }; if (p.flag("is_paused")) Badge(Label("Paused", Tone.Danger)) }
                    Text(p.str("name").orEmpty(), Modifier.padding(top = 10.dp), style = MaterialTheme.typography.headlineSmall)
                    Text(listOfNotNull(p.str("client_name"), p.str("site_location")).joinToString(" · "), Modifier.padding(top = 4.dp), color = Chrome.muted, style = MaterialTheme.typography.bodyMedium)
                    d.obj("next")?.let { n ->
                        Text(n.str("text").orEmpty(), Modifier.padding(top = 14.dp), style = MaterialTheme.typography.titleSmall)
                        n.str("holder_names")?.let { Text("With $it", color = Chrome.muted, style = MaterialTheme.typography.bodySmall) }
                    }
                }
            }
            item(key = "actions") {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (can?.flag("submit_log") == true) BigButton("Daily log", { session.go("create/log?project=$id") }, Modifier.weight(1f), icon = R.drawable.ic_log)
                    if (can?.flag("assign_work") == true) BigButton("Assign work", { session.go("create/task?mode=assign&project=$id") }, Modifier.weight(1f), ButtonKind.Secondary, R.drawable.ic_user_add)
                    else if (p.str("stage") !in setOf("draft", "closed", "unsuccessful", "terminated")) BigButton("Request work", { session.go("create/task?mode=request&project=$id") }, Modifier.weight(1f), ButtonKind.Secondary, R.drawable.ic_send)
                }
            }
            item(key = "progress") {
                CardBox {
                    SectionTitle("Progress")
                    Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, bottom = 18.dp), horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
                        val done = progress?.num("accepted_pct")
                        val plan = progress?.num("planned_pct")
                        Building(done ?: 0.0, plan, Modifier.width(112.dp))
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            if (done == null) Text("No accepted plan yet. Progress is counted once the work packages are agreed.", color = palette.muted, style = MaterialTheme.typography.bodyMedium)
                            else Column { Text(percent(done), style = MaterialTheme.typography.headlineMedium); Text("accepted", color = palette.muted, style = MaterialTheme.typography.bodySmall) }
                            if (plan != null) Column { Text(percent(plan), color = palette.goldInk, style = MaterialTheme.typography.titleLarge); Text("planned for today", color = palette.muted, style = MaterialTheme.typography.bodySmall) }
                            Column {
                                Text("${work?.int("open") ?: 0} open tasks", style = MaterialTheme.typography.titleSmall)
                                val late = work?.int("overdue") ?: 0
                                if (late > 0) Text("$late late", color = palette.danger, style = MaterialTheme.typography.titleSmall)
                            }
                        }
                    }
                }
            }
            if (packages.isNotEmpty()) item(key = "packages") {
                ListCard("Work packages", packages, "", shown = 6) { w ->
                    Column(Modifier.padding(horizontal = 18.dp, vertical = 13.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        Row { Text("${w.str("code")} ${w.str("name")}", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall); Text(percent((w.num("fraction") ?: 0.0) * 100), style = MaterialTheme.typography.titleSmall) }
                        PlanBar((w.num("fraction") ?: 0.0) * 100, null)
                        Text(
                            listOfNotNull(
                                w.num("baseline_quantity")?.let { "${number(w.num("accepted_quantity") ?: 0.0, 2)} of ${number(it, 2)} ${w.str("unit").orEmpty()}".trim() }, w.num("weight")?.let { "weight ${number(it)}%" }, w.str("owner_name"), when (w.str("state")) { "planned" -> "not released"; "complete" -> "complete"; else -> null },
                            ).joinToString(" · "), color = palette.muted, style = MaterialTheme.typography.bodySmall,
                        )
                    }
                }
            }
            val requests = d.items("approvals")
            val open = requests.filter { it.str("state") == "open" }
            if (requests.isNotEmpty()) item(key = "decisions") {
                ListCard("Decisions", open + (requests - open.toSet()), "", shown = 3) { a ->
                    RecordRow(a.str("title").orEmpty(), over = a.str("ref"), meta = a.str("waiting_on")?.let { "With $it" }, badge = if (a.str("state") == "open") Label("Open", Tone.Warn) else label("gate", a.str("state")), onClick = { session.go("decision/${a.str("id")}") })
                }
            }
            item(key = "about") {
                CardBox {
                    SectionTitle("About the project")
                    Fact("Owner", p.str("owner_name") ?: "Not named"); Fact("Lead division", p.str("lead_division")); Fact("Purpose", p.str("purpose") ?: p.str("intended_result")); Fact("Deliverables", p.str("deliverables"))
                    Fact("Bid deadline", showDate(p.str("bid_deadline"))); Fact("Started", showDate(p.str("started_at"))); Fact("Contract", d.obj("agreement")?.str("agreement_ref")); Fact("Paused because", p.str("pause_reason"))
                    val team = d.items("team")
                    if (team.isNotEmpty()) { HorizontalDivider(Modifier.padding(top = 8.dp), color = palette.rule); Fact("Team", team.joinToString("\n") { "${it.str("name")} · ${com.luxurycon.office.domain.ROLE_NAMES[it.str("role")] ?: it.str("role").orEmpty()}" }) }
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        BigButton("Project stock", { session.openWeb("/projects/$id/stock") }, Modifier.fillMaxWidth(), ButtonKind.Secondary, R.drawable.ic_external)
                        BigButton("Engineering records", { session.openWeb("/projects/$id/engineering") }, Modifier.fillMaxWidth(), ButtonKind.Secondary, R.drawable.ic_external)
                    }
                }
            }
        }
    }
}
