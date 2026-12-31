package com.luxurycon.office.ui.screens

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.data.AppJson
import com.luxurycon.office.data.Choice
import com.luxurycon.office.data.CommandResult
import com.luxurycon.office.data.Directory
import com.luxurycon.office.data.Repository
import com.luxurycon.office.data.flag
import com.luxurycon.office.data.items
import com.luxurycon.office.data.json
import com.luxurycon.office.data.num
import com.luxurycon.office.data.number
import com.luxurycon.office.data.parseDay
import com.luxurycon.office.data.showDate
import com.luxurycon.office.data.showDay
import com.luxurycon.office.data.str
import com.luxurycon.office.data.today
import com.luxurycon.office.domain.Label
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.domain.label
import com.luxurycon.office.ui.components.Act
import com.luxurycon.office.ui.components.ActButton
import com.luxurycon.office.ui.components.Badge
import com.luxurycon.office.ui.components.BigButton
import com.luxurycon.office.ui.components.ButtonKind
import com.luxurycon.office.ui.components.CardBox
import com.luxurycon.office.ui.components.ChooseInput
import com.luxurycon.office.ui.components.Chips
import com.luxurycon.office.ui.components.Fact
import com.luxurycon.office.ui.components.Field
import com.luxurycon.office.ui.components.FieldInput
import com.luxurycon.office.ui.components.FormPage
import com.luxurycon.office.ui.components.Frame
import com.luxurycon.office.ui.components.GreenCard
import com.luxurycon.office.ui.components.Kind
import com.luxurycon.office.ui.components.ListCard
import com.luxurycon.office.ui.components.LocalSession
import com.luxurycon.office.ui.components.Message
import com.luxurycon.office.ui.components.NoticeBox
import com.luxurycon.office.ui.components.PageList
import com.luxurycon.office.ui.components.RecordRow
import com.luxurycon.office.ui.components.SectionTitle
import com.luxurycon.office.ui.components.loaded
import com.luxurycon.office.ui.components.rememberPage
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

@Composable
fun ReportsScreen() {
    val session = LocalSession.current
    var view by rememberSaveable { mutableStateOf("logs") }
    val logs = rememberPage("logs") { Triple(logs(), runCatching { directory() }.getOrNull(), projectNames()) }
    val days = rememberPage("reports") { api.read("reports_home") }
    Frame("Reports", main = true) {
        Column {
            Chips(listOf("logs" to "Daily logs", "reports" to "Daily reports"), view, Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp)) { view = it }
            if (view == "logs") PageList(logs) { (list, directory, names) ->
                item(key = "write") { BigButton("Write today's log", { session.go("create/log") }, Modifier.fillMaxWidth(), icon = R.drawable.ic_log) }
                if (list.isEmpty()) item { CardBox { Message("No log yet", "Write what was done today. The project owner reviews it.", R.drawable.ic_log) } }
                list.groupBy { it.str("report_date").orEmpty() }.forEach { (day, rows) ->
                    item(key = day) {
                        ListCard(parseDay(day)?.let(::showDay) ?: day, rows, "", shown = 6) { l ->
                            RecordRow(
                                if (l.flag("no_activity")) "No activity" else l.str("work_done") ?: "Daily log", over = names[l.str("project_id") ?: l.str("process_id")] ?: l.str("ref"), meta = directory?.name(l.str("author_id")), badge = label("log", l.str("state")),
                                onClick = { session.go("log/${l.str("id")}") },
                            )
                        }
                    }
                }
            } else PageList(days) { d ->
                val rows = d.items("reports")
                val word = parseDay(d.str("date"))?.let(::showDay).orEmpty()
                if (rows.isEmpty()) item { CardBox { Message("No daily report", "The reports of a day are produced after 18:00, once projects are running.", R.drawable.ic_reports) } }
                else item(key = "day") {
                    ListCard("Reports of $word", rows.sortedWith(compareBy({ !it.flag("mine_to_review") }, { it.str("status") == "complete" })), "", shown = 12) { r ->
                        RecordRow(
                            r.str("title").orEmpty(), over = r.str("ref"), badge = if (r.flag("produced")) label("report", r.str("status")) else Label("Not produced", Tone.Danger), external = true, onClick = { session.openWeb("/reports/${r.str("id")}") },
                            meta = listOfNotNull(r.num("accepted")?.let { "accepted ${number(it)}%" }, r.num("planned")?.let { "plan ${number(it)}%" }, r.str("reviewer")).joinToString(" · "),
                        )
                    }
                }
                val papers = d.items("papers").filter { it.str("on") == d.str("date") }
                if (papers.isNotEmpty()) item(key = "all") { BigButton("Open the ${papers.size} papers of that day", { session.openWeb("/reports?view=papers") }, Modifier.fillMaxWidth(), ButtonKind.Secondary, R.drawable.ic_external) }
            }
        }
    }
}

/** Project and process names by id. */
private suspend fun Repository.projectNames(): Map<String, String> =
    (api.select("projects", "select" to "id,ref,name", "limit" to "500").map { it.str("id").orEmpty() to "${it.str("ref").orEmpty()} ${it.str("name")}".trim() } + processChoices().map { it.value to it.label }).toMap()

private class LogPage(val log: JsonObject, val project: JsonObject?, val process: JsonObject?, val packages: List<JsonObject>, val directory: Directory)

@Composable
fun LogScreen(id: String) {
    val session = LocalSession.current
    val me = session.me
    val model = rememberPage("log:$id") {
        log(id)?.let { l -> LogPage(l, l.str("project_id")?.let { projectHead(it) }, l.str("process_id")?.let { processHead(it) }, l.str("project_id")?.let { packages(it) }.orEmpty(), directory()) }
    }
    Frame("Daily log", over = loaded(model)?.log?.str("ref")) {
        PageList(model, bottom = 40) { page ->
            if (page == null) { item { Missing() }; return@PageList }
            val l = page.log
            val owner = page.project?.str("pm_id") ?: page.process?.str("owner_id")
            val mine = l.str("author_id") == me.id
            val reviews = l.str("state") == "submitted" && !mine && (owner == me.id || page.process?.str("backup_id") == me.id || me.isManager)
            item(key = "head") {
                GreenCard {
                    label("log", l.str("state"))?.let { Badge(it) }
                    Text(page.project?.let { "${it.str("ref").orEmpty()} ${it.str("name")}".trim() } ?: page.process?.str("name") ?: "Daily log", Modifier.padding(top = 10.dp), style = MaterialTheme.typography.headlineSmall)
                    Text("${parseDay(l.str("report_date"))?.let(::showDay)} · ${page.directory.name(l.str("author_id")).orEmpty()}", Modifier.padding(top = 4.dp), color = Chrome.muted, style = MaterialTheme.typography.bodyMedium)
                    if (reviews) Column(Modifier.padding(top = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        ActButton(Act("Accept log", "log.review", json("log_id" to id, "outcome" to "accept"), kind = ButtonKind.Light, icon = R.drawable.ic_check, ask = true, text = "Accept this log as the record of the day? Quantities stay reported figures until the work is accepted.", done = "Accepted"), Modifier.fillMaxWidth())
                        ActButton(Act("Return", "log.review", json("log_id" to id, "outcome" to "return"), listOf(Field("note", "What must be corrected", Kind.Long, required = true)), icon = R.drawable.ic_undo, done = "Returned"), Modifier.fillMaxWidth())
                    } else if (mine && l.str("state") == "returned") BigButton("Write the corrected log", { session.go(l.str("project_id")?.let { "create/log?project=$it" } ?: "create/log?process=${l.str("process_id")}") }, Modifier.fillMaxWidth().padding(top = 16.dp), ButtonKind.Light, R.drawable.ic_edit)
                    else if (l.str("state") == "submitted") Text("Waiting for review by ${page.directory.name(owner) ?: "the owner"}.", Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleSmall)
                }
            }
            l.str("review_note")?.let { note -> item(key = "note") { NoticeBox(note, Tone.Warn, title = "Review note") } }
            item(key = "log") {
                CardBox {
                    SectionTitle("Log")
                    if (l.flag("no_activity")) Fact("The day", "No activity confirmed")
                    Fact("Work completed", l.str("work_done")); Fact("Equipment", l.str("equipment")); Fact("Materials", l.str("materials")); Fact("Problems and instructions", l.str("issues")); Fact("Next working day", l.str("tomorrow"))
                    Fact("Location", l.str("location")); Fact("Shift", l.str("shift")); Fact("People on site", l.num("crew_total")?.let { number(it, 0) }); Fact("Received", showDate(l.str("received_at")))
                    Column(Modifier.padding(6.dp)) {}
                }
            }
            val quantities = l.items("quantities")
            if (quantities.isNotEmpty()) item(key = "quantities") {
                ListCard("Reported quantities", quantities, "", shown = 10) { q ->
                    val w = page.packages.firstOrNull { it.str("id") == q.str("package_id") }
                    RecordRow(w?.let { "${it.str("code")} ${it.str("name")}" } ?: "Package", meta = "${number(q.num("quantity") ?: 0.0, 2)} ${w?.str("unit").orEmpty()}".trim(), badge = Label("Reported, not yet accepted", Tone.Neutral))
                }
            }
        }
    }
}

private val LOG_TYPES = listOf(Choice("site", "Site"), Choice("installation", "Installation"), Choice("production", "Production"), Choice("office", "Office"))

/** What was typed on site survives a lost connection or a closed app until it is sent. */
@Composable
fun NewLogScreen(project: String?, process: String?) {
    val session = LocalSession.current
    val repository = session.repository
    val scope = rememberCoroutineScope()
    val drafts = LocalContext.current.getSharedPreferences("drafts", Context.MODE_PRIVATE)
    val key = "log:${session.me.id}"
    val kept = remember { drafts.getString(key, null)?.let { runCatching { AppJson.parseToJsonElement(it).jsonObject.mapValues { (_, x) -> x.jsonPrimitive.contentOrNull.orEmpty() } }.getOrNull() }.orEmpty() }
    var day by rememberSaveable { mutableStateOf(today().toString()) }
    val v = remember {
        mutableStateMapOf("scope" to "project", "log_type" to "site").apply {
            putAll(kept); put("report_date", day)
            if (project != null) { put("scope", "project"); put("project_id", project) } else if (process != null) { put("scope", "process"); put("process_id", process) }
        }
    }
    var projects by remember { mutableStateOf<List<JsonObject>>(emptyList()) }
    var processes by remember { mutableStateOf<List<Choice>>(emptyList()) }
    // null until they are read, so that typed quantities are never dropped in silence
    var packages by remember { mutableStateOf<List<JsonObject>?>(null) }
    var tries by remember { mutableStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val attempt = remember { arrayOf(UUID.randomUUID().toString(), "", "") }
    fun get(k: String) = v[k]?.trim()?.ifEmpty { null }
    val inProject = v["scope"] == "project"
    val none = v["no_activity"] == "true"
    val mayConfirm = !inProject || projects.firstOrNull { it.str("id") == v["project_id"] }?.str("pm_id") == session.me.id

    LaunchedEffect(tries) { if (projects.isEmpty() || processes.isEmpty()) try { projects = repository.logProjects(); processes = repository.processChoices() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = saying(e) } }
    LaunchedEffect(v["project_id"]) { packages = null }
    LaunchedEffect(v["project_id"], tries) {
        val p = v["project_id"]?.ifEmpty { null }
        if (p != null && packages == null) try { packages = repository.packages(p).filter { it.str("measurement") == "quantity" && it.str("state") == "released" } } catch (e: CancellationException) { throw e } catch (e: Exception) { packages = null }
    }
    LaunchedEffect(v.toMap(), busy) { delay(400); if (busy) return@LaunchedEffect; if (v.any { (k, x) -> k !in setOf("scope", "log_type", "report_date", "project_id", "process_id", "no_activity") && x.isNotBlank() }) drafts.edit().putString(key, json(*v.toList().toTypedArray()).toString()).apply() else drafts.edit().remove(key).apply() }

    fun submit() {
        val nothing = none && mayConfirm
        val quantities = if (nothing || !inProject) emptyList() else packages.orEmpty().mapNotNull { w -> get("q-${w.str("id")}")?.let { w to it.replace(",", ".").toDoubleOrNull() } }
        error = when {
            inProject && get("project_id") == null -> "Choose the project."
            !inProject && get("process_id") == null -> "Choose the process."
            !nothing && get("work_done") == null -> "Write what was completed."
            !nothing && inProject && packages == null && v.any { (k, x) -> k.startsWith("q-") && x.isNotBlank() } -> "The work packages for your quantities could not be read yet. Try again in a moment."
            quantities.any { it.second == null } -> "The quantities must be numbers."
            get("crew_total") != null && get("crew_total")?.toIntOrNull() == null -> "People on site must be a number."
            else -> null
        }
        if (error != null) { tries++; return }
        fun text(k: String) = if (nothing) null else get(k)
        val body = json(
            "project_id" to if (inProject) get("project_id") else null, "process_id" to if (inProject) null else get("process_id"), "report_date" to get("report_date"), "log_type" to if (inProject) get("log_type") else "office", "no_activity" to nothing,
            "location" to text("location"), "shift" to text("shift"), "crew_total" to text("crew_total")?.toIntOrNull(), "work_done" to text("work_done"), "equipment" to text("equipment"), "materials" to text("materials"), "issues" to text("issues"), "tomorrow" to text("tomorrow"),
            "quantities" to quantities.map { mapOf("package_id" to it.first.str("id"), "quantity" to it.second) },
        )
        // the moment of the first attempt belongs to this content, so that a repeated press sends the same command
        if (attempt[1] != body.toString()) { attempt[0] = UUID.randomUUID().toString(); attempt[1] = body.toString(); attempt[2] = Instant.now().toString() }
        busy = true
        scope.launch {
            // leaving the page must not keep the draft of a log that arrived
            val r = withContext(NonCancellable) { repository.command("log.submit", JsonObject(body + json("captured_at" to attempt[2])), attempt[0]).also { if (it is CommandResult.Done) drafts.edit().remove(key).apply() } }
            ensureActive()
            when (r) {
                is CommandResult.Done -> { v.clear(); session.say("Log sent"); session.back(); r.data.str("log_id")?.let { session.go("log/$it") } }
                is CommandResult.Refused -> { attempt[1] = ""; error = r.message }
                is CommandResult.Unknown -> error = "${r.message} Your entry is kept on this phone."
            }
            busy = false
        }
    }

    Frame("Daily log", over = "What was done today") {
        FormPage {
            if (kept.isNotEmpty()) NoticeBox("An unsent entry was restored.", Tone.Info)
            @Composable fun ask(f: Field) = FieldInput(f, v[f.name].orEmpty(), null) { v[f.name] = it; error = null; if (f.name == "report_date") day = it }
            if (project == null && process == null) ask(Field("scope", "This log is for", Kind.Choose, required = true, choices = listOf(Choice("project", "A project"), Choice("process", "A company process"))))
            if (inProject) ChooseInput(Field("project_id", "Project", Kind.Person, required = true), v["project_id"].orEmpty(), projects.map { Choice(it.str("id").orEmpty(), "${it.str("ref").orEmpty()} ${it.str("name")}".trim()) }) { v["project_id"] = it; error = null }
            else ChooseInput(Field("process_id", "Company process", Kind.Person, required = true), v["process_id"].orEmpty(), processes) { v["process_id"] = it; error = null }
            ask(Field("report_date", "Day", Kind.Day, required = true))
            if (mayConfirm) ask(Field("no_activity", "No activity on this day", Kind.Check))
            if (!(none && mayConfirm)) {
                ask(Field("work_done", "Work completed", Kind.Long, required = true))
                if (inProject) {
                    ask(Field("log_type", "Type", Kind.Choose, required = true, choices = LOG_TYPES))
                    if (!packages.isNullOrEmpty()) {
                        Text("Quantities done today (reported, not yet accepted)", style = MaterialTheme.typography.titleSmall)
                        packages.orEmpty().forEach { w -> ask(Field("q-${w.str("id")}", "${w.str("code")} ${w.str("name")}" + (w.str("unit")?.let { ", $it" } ?: ""), Kind.Number)) }
                    }
                    ask(Field("crew_total", "People on site", Kind.Number)); ask(Field("location", "Location")); ask(Field("shift", "Shift")); ask(Field("equipment", "Equipment used", Kind.Long)); ask(Field("materials", "Materials received or used", Kind.Long))
                }
                ask(Field("issues", "Problems, delays and instructions", Kind.Long)); ask(Field("tomorrow", "Plan for the next working day", Kind.Long))
            }
            error?.let { NoticeBox(it, Tone.Danger) }
            BigButton("Submit log", ::submit, Modifier.fillMaxWidth(), icon = R.drawable.ic_send, busy = busy)
            Text("Quantities count as progress only after a reviewer accepts the work.", color = palette.muted, style = MaterialTheme.typography.bodySmall)
        }
    }
}
