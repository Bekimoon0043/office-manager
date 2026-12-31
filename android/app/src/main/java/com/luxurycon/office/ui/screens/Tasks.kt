package com.luxurycon.office.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.mapSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.data.Choice
import com.luxurycon.office.data.CommandResult
import com.luxurycon.office.data.Directory
import com.luxurycon.office.data.Repository
import com.luxurycon.office.data.Task
import com.luxurycon.office.data.TaskView
import com.luxurycon.office.data.flag
import com.luxurycon.office.data.int
import com.luxurycon.office.data.items
import com.luxurycon.office.data.json
import com.luxurycon.office.data.num
import com.luxurycon.office.data.number
import com.luxurycon.office.data.obj
import com.luxurycon.office.data.percent
import com.luxurycon.office.data.relative
import com.luxurycon.office.data.showDate
import com.luxurycon.office.data.str
import com.luxurycon.office.domain.Label
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.domain.label
import com.luxurycon.office.ui.components.Act
import com.luxurycon.office.ui.components.ActButton
import com.luxurycon.office.ui.components.Badge
import com.luxurycon.office.ui.components.BarButton
import com.luxurycon.office.ui.components.BigButton
import com.luxurycon.office.ui.components.ButtonKind
import com.luxurycon.office.ui.components.CardBox
import com.luxurycon.office.ui.components.ChooseInput
import com.luxurycon.office.ui.components.Chips
import com.luxurycon.office.ui.components.Fact
import com.luxurycon.office.ui.components.Field
import com.luxurycon.office.ui.components.FieldInput
import com.luxurycon.office.ui.components.Filing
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
import com.luxurycon.office.ui.components.Session
import com.luxurycon.office.ui.components.TextInput
import com.luxurycon.office.ui.components.rememberPage
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject

@Composable
fun TasksScreen(asked: String?) {
    val session = LocalSession.current
    val leads = session.role.code in setOf("MGT", "LEAD", "AUD")
    var view by rememberSaveable { mutableStateOf((TaskView.entries.firstOrNull { it.name == asked } ?: if (leads) TaskView.Team else TaskView.Mine).name) }
    val chosen = TaskView.valueOf(view)
    val model = rememberPage("tasks:$view") { tasks(chosen, session.me) to runCatching { directory() }.getOrNull() }
    Frame("Tasks", main = true, actions = { BarButton(R.drawable.ic_add, "New task") { session.go("create/task?mode=${if (leads) "assign" else "request"}") } }) {
        Column {
            Chips((if (leads) listOf(TaskView.Team, TaskView.Mine, TaskView.Sent, TaskView.Finished) else TaskView.entries).map { it.name to it.label }, view, Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp)) { view = it }
            PageList(model) { (tasks, directory) ->
                val row: @Composable (Task) -> Unit = { t ->
                    RecordRow(
                        t.title, over = t.ref, meta = if (chosen == TaskView.Mine) null else t.owner?.let { directory?.name(it) } ?: "Not assigned", late = t.late, badge = label("task", t.state), end = t.due?.let { relative(it) },
                        onClick = { session.go("task/${t.id}") },
                    )
                }
                if (tasks.isEmpty()) item { CardBox { Message(if (chosen == TaskView.Finished) "Nothing finished yet" else "No open task", if (chosen == TaskView.Mine) "New work for you appears here." else "This list is empty.") } }
                else if (chosen == TaskView.Finished) item(key = "all") { ListCard("Finished", tasks, "", shown = 20, row = row) }
                else {
                    val late = tasks.filter { it.late }
                    val waiting = tasks.filter { !it.late && it.state in setOf("blocked", "correction") }
                    val review = tasks.filter { it.state in setOf("review", "approved", "requested", "draft") }
                    val rest = tasks - late.toSet() - waiting.toSet() - review.toSet()
                    listOf("Late" to late, "On hold or to correct" to waiting, "To do" to rest, (if (chosen == TaskView.Mine) "Handed in" else "Requested or in review") to review).filter { it.second.isNotEmpty() }.forEach { (title, list) ->
                        item(key = title) { ListCard(title, list, "", shown = 8, row = row) }
                    }
                }
            }
        }
    }
}

private val HOLD_REASONS = listOf(
    "information" to "Missing information", "decision" to "Waiting for a decision", "material" to "Material or equipment", "access" to "Site or system access", "predecessor" to "Earlier work not finished",
    "external" to "External party", "resource" to "People or capacity", "other" to "Other",
).map { Choice(it.first, it.second) }
private val AUTHORITIES = listOf(Choice("TEC", "Technical authority"), Choice("FIN", "Financial authority"), Choice("TEC_FIN", "Technical and financial authority"))
private val CLOSED = setOf("closed", "declined", "cancelled")

private class TaskPage(val data: JsonObject, val renewal: String?, val classes: List<Choice>)

private suspend fun Repository.taskPage(id: String): TaskPage? {
    val data = task(id) ?: return null
    val renewal = renewalOf(id)
    val submits = data.obj("can")?.flag("submit") == true && renewal == null
    return TaskPage(data, renewal, if (submits) filingClasses(data.obj("task")?.str("project_id") != null) else emptyList())
}

private fun reason(label: String = "Reason") = Field("reason", label, Kind.Long, required = true)

/** The one thing to do now, as in the web page of a task. */
private fun mainActs(t: JsonObject, can: (String) -> Boolean, page: TaskPage, say: (String) -> Unit): List<Act> {
    val base = json("task_id" to t.str("id"), "expected_version" to t.int("version"))
    val pack = t.obj("package")
    fun act(name: String, label: String, icon: Int, done: String, fields: List<Field> = emptyList(), text: String? = null, filing: Filing? = null, onDone: ((JsonObject) -> Unit)? = null) =
        if (can(name)) Act(label, "task.$name", base, fields, ButtonKind.Light, icon, text, filing, done, onDone = onDone) else null
    return listOfNotNull(
        act("acknowledge", "Acknowledge", R.drawable.ic_check, "You accepted this task"),
        act("start", "Start work", R.drawable.ic_play, "Work started"),
        act(
            "submit", "Submit for review", R.drawable.ic_send, "Sent for review",
            listOfNotNull(
                Field("summary", "What was completed", Kind.Long, required = true),
                when (pack?.str("measurement")) {
                    "quantity" -> Field("quantity_claimed", "Quantity completed" + (pack.str("unit")?.let { " ($it)" } ?: ""), Kind.Number, help = "Counts as progress only after the reviewer accepts it.")
                    "milestone" -> Field("fraction_claimed", "Milestone reached (%)", Kind.Number, scale = 0.01)
                    else -> null
                },
                Field("new_files", "Evidence", Kind.Files, required = t.flag("evidence_required"), help = "Photos or files that prove the result. To use a record that is already filed, submit on the website."),
                Field("unresolved_exceptions", "Known gaps or open points", Kind.Long),
            ),
            "The reviewer decides on exactly this submission. You cannot review your own work.", Filing(page.classes, t.str("project_id"), t.str("process_id"), t.str("ref").orEmpty()),
        ),
        act("personal_done", "Mark done", R.drawable.ic_check, "Done"),
        act("revise", "Start the correction", R.drawable.ic_undo, "Correction started"),
        act("resume", "Resume work", R.drawable.ic_play, "Work resumed"),
        act(
            "request", "Send request", R.drawable.ic_send, "Request sent", listOf(Field("confirm_not_duplicate", "Send it even if similar open work exists", Kind.Check)),
            "The receiving lead will accept it, ask for details or decline. A request does not set a deadline for another person.",
            // the platform answers without sending when the same work is already open
            onDone = { r -> if (r.str("status") == "similar_found") say("Not sent. Similar open work exists: ${r.items("similar").mapNotNull { it.str("ref") }.joinToString(", ")}. If yours is different, tick the box and send again.") },
        ),
        act(
            "assign", "Assign", R.drawable.ic_user_add, "Assigned",
            listOf(
                Field("owner_id", "Accountable owner", Kind.Person, required = true), Field("due_at", "Due", Kind.Moment, required = true),
                Field("acceptance_checklist", "Acceptance checklist", Kind.Long, required = t.str("acceptance_checklist") == null, initial = t.str("acceptance_checklist").orEmpty(), help = "How the reviewer will tell that the work is complete."),
                Field("reviewer_id", "Reviewer", Kind.Person, help = "Someone other than the owner. Left empty, the review goes to management."), Field("final_authority", "Final decision after review", Kind.Choose, choices = AUTHORITIES),
                Field("planned_start", "Planned start", Kind.Moment),
            ),
        ),
        act("close", "Close", R.drawable.ic_done, "Task closed"),
    )
}

private fun moreActs(t: JsonObject, can: (String) -> Boolean, moveTo: List<JsonObject>): List<Act> {
    val base = json("task_id" to t.str("id"), "expected_version" to t.int("version"))
    val id = json("task_id" to t.str("id"))
    val owner = setOfNotNull(t.str("owner_id"))
    fun act(name: String, label: String, icon: Int, vararg fields: Field, kind: ButtonKind = ButtonKind.Secondary, body: JsonObject = base, text: String? = null) = if (can(name)) Act(label, "task.$name", body, fields.toList(), kind, icon, text) else null
    return listOfNotNull(
        act("clarify", "Ask for details", R.drawable.ic_mail, Field("missing_details", "What is missing", Kind.Long, required = true)),
        act(
            "block", "Report a hold", R.drawable.ic_hold, Field("reason_code", "Cause", Kind.Choose, required = true, choices = HOLD_REASONS), Field("impact", "Effect on this work", Kind.Long, required = true), Field("explanation", "Explanation", Kind.Long, required = true),
            Field("follow_up_owner_id", "Who follows up", Kind.Person, required = true, help = "A Luxurycon employee, also when the cause is external."), Field("external_party", "External party"), Field("next_check_at", "Next check", Kind.Moment, required = true),
            text = "The original due time stays visible. Name who will clear the hold and when it is checked next.",
        ),
        act(
            "request_deadline", "Ask for a new due time", R.drawable.ic_calendar, Field("requested_due_at", "Requested due time", Kind.Moment, required = true), reason(), Field("impact", "Effect on other work", Kind.Long, required = true), Field("recovery_plan", "Recovery plan", Kind.Long), body = id,
        ),
        act("set_due", "Change due time", R.drawable.ic_calendar, Field("due_at", "New due time", Kind.Moment, required = true), reason()),
        act("set_reviewer", "Change reviewer", R.drawable.ic_people, Field("reviewer_id", "Reviewer", Kind.Person, required = true, without = owner), reason()),
        act("transfer", "Transfer", R.drawable.ic_share, Field("owner_id", "New owner", Kind.Person, required = true, without = owner), reason(), Field("handover", "Handover notes", Kind.Long, required = true, help = "Status, files and open points the new owner needs.")),
        if (moveTo.isEmpty()) null else Act("Move to another process", "case.transfer", id, listOf(Field("process_id", "New process", Kind.Choose, required = true, choices = moveTo.map { Choice(it.str("value").orEmpty(), it.str("label").orEmpty()) }), reason()), icon = R.drawable.ic_share, text = "The case keeps its number and history. Its new process owner is told."),
        act("dispute", "Dispute assignment", R.drawable.ic_warning, reason("Why this assignment should change")),
        act("reopen", "Reopen", R.drawable.ic_undo, Field("failed_criterion", "Criterion that failed", Kind.Long, required = true), Field("due_at", "New due time", Kind.Moment, required = true)),
        act("invalidate", "Withdraw the approval", R.drawable.ic_undo, reason(), Field("correction_due", "Correction due", Kind.Moment, required = true), kind = ButtonKind.Danger),
        act("decline", "Decline request", R.drawable.ic_close, reason(), kind = ButtonKind.Danger),
        act("withdraw", "Withdraw", R.drawable.ic_close, reason(), kind = ButtonKind.Danger),
        act("cancel", "Cancel task", R.drawable.ic_close, reason(), Field("impact", "Effect on dependent work", Kind.Long, required = t.str("kind") == "controlled"), Field("residual_obligations", "Duties that remain", Kind.Long, required = t.flag("has_commitment")), kind = ButtonKind.Danger),
    )
}

@Composable
fun TaskScreen(id: String) {
    val session = LocalSession.current
    // a list, because a page that reads null never stops loading
    val model = rememberPage("task:$id") { listOfNotNull(taskPage(id)) }
    val page = com.luxurycon.office.ui.components.loaded(model)?.firstOrNull()
    val head = page?.data?.obj("task")
    Frame(head?.str("title") ?: "Task", over = head?.str("ref"), actions = { BarButton(R.drawable.ic_web, "Open on the website") { session.openWeb("/tasks/$id") } }) {
        PageList(model, bottom = 40) { found ->
            val p = found.firstOrNull()
            if (p == null) { item { Missing() }; return@PageList }
            taskItems(p, session)
        }
    }
}

@Composable
fun Missing() = Message("Not found", "It does not exist, or you may not see it.", R.drawable.ic_search)

private fun androidx.compose.foundation.lazy.LazyListScope.taskItems(page: TaskPage, session: Session) {
    val data = page.data
    val t = data.obj("task") ?: return
    val allowed = data.obj("can")
    // work of a renewal is submitted, corrected and ended on the renewal case
    val can = { name: String -> allowed?.flag(name) == true && !(page.renewal != null && name in setOf("submit", "revise", "cancel", "reopen", "invalidate")) }
    val state = t.str("state").orEmpty()
    val review = data.obj("review")
    val decides = review?.obj("request")?.str("state") == "open" && review.items("gates").any { it.flag("can_decide") }
    val first = mainActs(t, can, page, session.say)
    val more = moreActs(t, can, data.items("move_to"))

    item(key = "head") {
        GreenCard {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                label("task", state)?.let { Badge(it) }
                if (t.flag("overdue")) Badge(Label("Late", Tone.Danger))
                t.str("priority")?.takeIf { it != "normal" }?.let { Badge(Label(it.replaceFirstChar(Char::uppercase) + " priority", Tone.Warn)) }
            }
            Text(t.str("title").orEmpty(), Modifier.padding(top = 10.dp), style = MaterialTheme.typography.headlineSmall)
            Text(listOfNotNull(t.str("owner_name") ?: "Not assigned", t.str("due_at")?.let { "due ${relative(it)}" }).joinToString(" · "), Modifier.padding(top = 4.dp), color = if (t.flag("overdue")) Chrome.alert else Chrome.muted, style = MaterialTheme.typography.bodyMedium)
            val next = if (decides) "Decide on the submitted work." else data.obj("next")?.str("text")
            if (next != null && state !in CLOSED) Text(next, Modifier.padding(top = 14.dp), color = Color.White, style = MaterialTheme.typography.titleSmall)
            Column(Modifier.padding(top = if (first.isEmpty() && page.renewal == null) 0.dp else 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (page.renewal != null) BigButton("Continue in the renewal case", { session.openWeb("/renewals/cases/${page.renewal}") }, Modifier.fillMaxWidth(), ButtonKind.Light, R.drawable.ic_external)
                first.forEachIndexed { i, act -> key(act.operation) { ActButton(if (i == 0) act else act.copy(kind = ButtonKind.Secondary), Modifier.fillMaxWidth()) } }
            }
        }
    }
    if (review != null && (state == "review" || decides)) approvalItems(review, session)
    t.str("clarification")?.takeIf { state == "draft" }?.let { text -> item(key = "clarify") { NoticeBox(text, Tone.Warn, title = "The receiving lead asks for details") } }
    if (t.str("dispute_at") != null) item(key = "dispute") {
        CardBox {
            SectionTitle("Assignment disputed")
            Fact("Reason", t.str("dispute_reason"))
            if (can("confirm_assignment")) ActButton(Act("Confirm the assignment", "task.confirm_assignment", json("task_id" to t.str("id"), "expected_version" to t.int("version")), listOf(reason("Decision and reason"))), Modifier.fillMaxWidth().padding(16.dp))
        }
    }
    val holds = data.items("blockers").sortedBy { it.str("state") != "open" }
    if (holds.isNotEmpty()) item(key = "holds") { ListCard("Holds", holds, "") { key(it.str("id")) { HoldRow(it) } } }

    item(key = "work") {
        CardBox {
            SectionTitle("The work")
            Fact("Intended result", t.str("intended_result")); Fact("Details", t.str("description")); Fact("Acceptance checklist", t.str("acceptance_checklist")); Fact("Why it is needed", t.str("request_reason"))
            Fact("Project", t.obj("project")?.let { "${it.str("ref")} ${it.str("name")}" }); Fact("Process", t.obj("process")?.str("name")); Fact("Work package", t.obj("package")?.let { "${it.str("code")} ${it.str("name")}" })
            Fact("Due", showDate(t.str("due_at"))); Fact("Correction due", showDate(t.str("correction_due_at")))
            if (t.str("kind") == "controlled") Fact("Reviewer", t.str("reviewer_name") ?: "Management (none named)")
            Fact("Requested by", t.str("creator_name")); Fact("Assigned by", t.str("assigner_name")); Fact("Receiving team", t.str("division")); Fact("Outcome", t.str("outcome_reason")); Fact("Remaining duties", t.str("residual_obligations"))
            t.str("project_id")?.let { project -> BigButton("Open the project", { session.go("project/$project") }, Modifier.fillMaxWidth().padding(16.dp), ButtonKind.Secondary, R.drawable.ic_projects) } ?: Column(Modifier.padding(6.dp)) {}
        }
    }
    val submissions = data.items("submissions")
    if (submissions.isNotEmpty()) item(key = "submissions") {
        ListCard("Submissions", submissions, "", shown = 2) { s ->
            Column {
                RecordRow(
                    s.str("summary").orEmpty(), over = "Submission ${s.int("revision_no")} · ${showDate(s.str("submitted_at"))}",
                    meta = listOfNotNull(
                        s.str("submitted_by_name"), s.num("quantity_claimed")?.let { "reported ${number(it, 2)}" + (s.num("quantity_accepted")?.let { a -> ", accepted ${number(a, 2)}" } ?: "") },
                        s.num("fraction_claimed")?.let { "reported ${percent(it * 100)}" }, s.str("failed_criteria") ?: s.str("decision_reason"),
                    ).joinToString(" · "),
                    badge = s.str("state")?.let { Label(it.replaceFirstChar(Char::uppercase), when (it) { "accepted" -> Tone.Ok; "submitted" -> Tone.Warn; "returned", "refused" -> Tone.Danger; else -> Tone.Neutral }) },
                )
                s.items("evidence_docs").forEach { d -> RecordRow(d.str("title").orEmpty(), over = d.str("ref"), onClick = { session.go("document/${d.str("document_id")}") }) }
            }
        }
    }
    val links = data.items("dependencies").mapNotNull { d -> d.obj("task")?.let { Triple(it, if (d.flag("satisfied")) Label("Met", Tone.Ok) else Label("Waiting", Tone.Warn), "This task waits for it") } } + data.items("dependents").map { Triple(it, null, "Needs this task") }
    if (links.isNotEmpty()) item(key = "links") { ListCard("Linked work", links, "") { (task, badge, text) -> RecordRow(task.str("title").orEmpty(), over = task.str("ref"), meta = text, badge = badge, onClick = { session.go("task/${task.str("id")}") }) } }
    val requests = data.items("deadline_requests")
    if (requests.isNotEmpty()) item(key = "deadlines") {
        ListCard("Due time requests", requests, "") { d ->
            Column {
                RecordRow("New due time ${showDate(d.str("requested_due_at"))}", over = d.str("requested_by_name"), meta = listOfNotNull(d.str("reason"), d.str("impact")?.let { "Effect: $it" }).joinToString(". "), badge = d.str("state")?.let { Label(it.replaceFirstChar(Char::uppercase), if (it == "approved") Tone.Ok else if (it == "pending") Tone.Warn else Tone.Neutral) })
                if (d.flag("can_decide")) key(d.str("id")) {
                    Buttons(
                        Act("Approve", "task.decide_deadline", json("deadline_request_id" to d.str("id"), "outcome" to "approve"), listOf(Field("reason", "Note", Kind.Long)), ButtonKind.Primary),
                        Act("Refuse", "task.decide_deadline", json("deadline_request_id" to d.str("id"), "outcome" to "refuse"), listOf(reason())),
                    )
                }
            }
        }
    }
    if (more.isNotEmpty() || can("edit_draft")) item(key = "more") {
        CardBox {
            SectionTitle("Other actions")
            Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (can("edit_draft")) BigButton("Edit draft on the website", { session.openWeb("/tasks/new?draft=${t.str("id")}") }, Modifier.fillMaxWidth(), ButtonKind.Secondary, R.drawable.ic_edit)
                more.forEach { key(it.operation) { ActButton(it, Modifier.fillMaxWidth()) } }
            }
        }
    }
}

/** Two answers beside each other. */
@Composable
fun Buttons(vararg acts: Act) = Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) { acts.forEach { ActButton(it, Modifier.weight(1f)) } }

@Composable
private fun HoldRow(b: JsonObject) = Column {
    val open = b.str("state") == "open"
    RecordRow(
        b.str("impact").orEmpty(), over = HOLD_REASONS.firstOrNull { it.value == b.str("reason_code") }?.label, badge = if (open) Label("Open", Tone.Danger) else Label("Cleared", Tone.Ok), end = if (open) "next check ${relative(b.str("next_check_at"))}" else null,
    )
    Fact("Explanation", b.str("explanation")); Fact("Follow-up", listOfNotNull(b.str("follow_up_owner_name"), b.str("external_party")?.let { "external: $it" }).joinToString(" · "))
    Fact("Reported", listOfNotNull(showDate(b.str("raised_at")), b.str("raised_by_name")).joinToString(" · ")); Fact("Last update", b.str("last_update"))
    if (!open) Fact("Cleared", listOfNotNull(showDate(b.str("resolved_at")), b.str("resolved_by_name"), b.str("resolution")).joinToString(" · "))
    when (b.str("checked_state")) {
        "confirmed" -> Fact("Confirmed by ${b.str("checked_by_name").orEmpty()}", listOfNotNull("${showDate(b.str("checked_from"))} to ${showDate(b.str("checked_to"))}", b.str("checked_note")).joinToString(". "))
        "refused" -> Fact("Not confirmed by ${b.str("checked_by_name").orEmpty()}", b.str("checked_note"))
    }
    val base = json("blocker_id" to b.str("id"))
    val acts = listOfNotNull(
        if (b.flag("can_resolve")) Act("Clear the hold", "task.blocker_resolve", base, listOf(Field("resolution", "What resolved it", Kind.Long, required = true)), ButtonKind.Primary) else null,
        if (b.flag("can_update")) Act("Post an update", "task.blocker_update", base, listOf(Field("update", "Update", Kind.Long, required = true), Field("next_check_at", "Next check", Kind.Moment, required = true))) else null,
        if (b.flag("can_check")) Act(
            "Confirm this hold", "task.check_hold", json("blocker_id" to b.str("id"), "outcome" to "confirm"),
            listOf(Field("from", "Stopped from", Kind.Moment, help = "Leave empty to keep the recorded time."), Field("to", "Stopped until", Kind.Moment), Field("note", "Note", Kind.Long, help = "Needed when you change a time.")), text = "Confirm only if this really stopped the work. The due time does not change.",
        ) else null,
        if (b.flag("can_check")) Act("Did not stop the work", "task.check_hold", json("blocker_id" to b.str("id"), "outcome" to "refuse"), listOf(Field("note", "Reason", Kind.Long, required = true))) else null,
    )
    acts.chunked(2).forEach { Buttons(*it.toTypedArray()) }
}

/** A reminder for oneself, a request to a team, or work given to a person. */
@Composable
fun NewTaskScreen(asked: String, project: String?) {
    val session = LocalSession.current
    val repository = session.repository
    val scope = rememberCoroutineScope()
    var mode by rememberSaveable { mutableStateOf(asked) }
    val v = rememberSaveable(saver = mapSaver<SnapshotStateMap<String, String>>({ it.toMap() }, { kept -> mutableStateMapOf<String, String>().apply { kept.forEach { (k, x) -> put(k, x as String) } } })) {
        mutableStateMapOf("scope" to "project", "priority" to "normal", "project_id" to project.orEmpty())
    }
    var directory by remember { mutableStateOf<Directory?>(null) }
    var projects by remember { mutableStateOf<List<Choice>>(emptyList()) }
    var processes by remember { mutableStateOf<List<Choice>>(emptyList()) }
    var packages by remember { mutableStateOf<List<Choice>>(emptyList()) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var similar by remember { mutableStateOf<List<JsonObject>?>(null) }
    // the draft is created once; a later attempt updates the same draft
    var draft by rememberSaveable { mutableStateOf<String?>(null) }
    var version by rememberSaveable { mutableIntStateOf(0) }
    var kept by rememberSaveable { mutableStateOf("") }
    val ids = rememberSaveable { mutableMapOf<String, Pair<String, String>>() }
    fun get(k: String) = v[k]?.trim()?.ifEmpty { null }

    LaunchedEffect(Unit) {
        try { directory = repository.directory(); projects = repository.projectChoices(); processes = repository.processChoices() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = saying(e) }
    }
    LaunchedEffect(v["project_id"]) {
        packages = emptyList()
        packages = v["project_id"]?.ifEmpty { null }?.let { p -> runCatching { repository.packages(p) }.getOrNull() }.orEmpty().map { Choice(it.str("id").orEmpty(), "${it.str("code")} ${it.str("name")}") }
    }

    suspend fun send(operation: String, body: JsonObject): JsonObject? {
        // the same content keeps its id, so a repeated press after a broken connection does nothing twice
        val id = ids[operation]?.takeIf { it.second == body.toString() }?.first ?: UUID.randomUUID().toString()
        ids[operation] = id to body.toString()
        return when (val r = repository.command(operation, body, id)) {
            is CommandResult.Done -> { ids.remove(operation); r.data }
            is CommandResult.Refused -> { ids.remove(operation); error = r.message; null }
            is CommandResult.Unknown -> { error = r.message; null }
        }
    }
    fun open(id: String?, text: String) { session.say(text); session.back(); session.go("task/$id") }

    fun submit(sure: Boolean = false) {
        if (busy) return
        val missing = when {
            get("title") == null -> "Title"
            mode == "personal" -> null
            get("scope") == "project" && get("project_id") == null -> "Project"
            get("scope") == "process" && get("process_id") == null -> "Process"
            mode == "assign" && get("owner_id") == null -> "Accountable owner"
            mode == "assign" && get("due_at") == null -> "Due"
            mode == "assign" && get("acceptance_checklist") == null -> "Acceptance checklist"
            mode != "assign" && get("intended_result") == null -> "Intended result"
            mode != "assign" && get("scope") == "project" && get("receiving_division_id") == null -> "Receiving team"
            else -> null
        }
        if (missing != null) { error = "$missing is required."; return }
        busy = true
        error = null
        scope.launch {
            try {
                if (mode == "personal") {
                    send("task.reminder_create", json("title" to get("title"), "description" to get("description"), "due_at" to get("reminder_due")))?.let { open(it.str("task_id"), "Reminder saved") }
                    return@launch
                }
                val inProject = get("scope") == "project"
                val body = json(
                    "kind" to "controlled", "title" to get("title"), "intended_result" to get("intended_result"), "description" to get("description"),
                    "acceptance_checklist" to get("acceptance_checklist"), "project_id" to if (inProject) get("project_id") else null, "process_id" to if (inProject) null else get("process_id"), "work_package_id" to if (inProject) get("work_package_id") else null,
                    "receiving_division_id" to get("receiving_division_id"), "priority" to get("priority"), "requested_date" to get("requested_date"), "request_reason" to get("request_reason"),
                )
                // an unchanged draft is not saved again: the second step then repeats with the same content and id
                if (draft == null || kept != body.toString()) {
                    val saved = send("task.save_draft", if (draft == null) body else JsonObject(body + json("task_id" to draft, "expected_version" to version))) ?: return@launch
                    draft = saved.str("task_id"); version = saved.int("version"); kept = body.toString()
                }
                val base = arrayOf("task_id" to draft, "expected_version" to version)
                val operation = if (mode == "assign") "task.assign" else "task.request"
                val next = if (mode == "assign") send(operation, json(*base, "owner_id" to get("owner_id"), "reviewer_id" to get("reviewer_id"), "due_at" to get("due_at"), "final_authority" to get("final_authority"), "acceptance_checklist" to get("acceptance_checklist")))
                else send(operation, json(*base, "confirm_not_duplicate" to sure))
                // while the id is kept, the answer is unknown and the work may already be sent
                if (next == null) { if (operation !in ids) error = "$error Your entry is saved as a draft."; return@launch }
                if (next.str("status") == "similar_found") { similar = next.items("similar"); return@launch }
                open(draft, next.str("workload_warning") ?: if (mode == "assign") "Assigned" else "Request sent")
            } finally {
                busy = false
            }
        }
    }

    Frame(when (mode) { "personal" -> "New reminder"; "assign" -> "Assign work"; else -> "Request work" }) {
        FormPage {
            Chips(listOf("request" to "Request work", "assign" to "Assign work", "personal" to "Reminder"), mode) { mode = it; error = null; similar = null }
            Text(
                when (mode) { "personal" -> "Only for yourself."; "assign" -> "For work you lead: name the owner and the due time now."; else -> "The receiving lead confirms priority, owner and due time." },
                color = palette.muted, style = MaterialTheme.typography.bodyMedium,
            )
            @Composable fun ask(f: Field) = FieldInput(f, v[f.name].orEmpty(), directory) { v[f.name] = it; if (f.name == "owner_id" && v["reviewer_id"] == it) v["reviewer_id"] = ""; error = null; similar = null }
            ask(Field("title", "Title", required = true, help = "The result in a few words."))
            if (mode == "personal") {
                ask(Field("description", "Note", Kind.Long)); ask(Field("reminder_due", "Due", Kind.Moment))
            } else {
                if (project == null) ask(Field("scope", "Belongs to", Kind.Choose, required = true, choices = listOf(Choice("project", "A project"), Choice("process", "A company process"))))
                if (v["scope"] == "project") {
                    ChooseInput(Field("project_id", "Project", Kind.Person, required = true), v["project_id"].orEmpty(), projects) { if (v["project_id"] != it) v["work_package_id"] = ""; v["project_id"] = it; error = null; similar = null }
                    if (packages.isNotEmpty()) ChooseInput(Field("work_package_id", "Work package", Kind.Person, help = "Needed for work that counts toward project progress."), v["work_package_id"].orEmpty(), packages) { v["work_package_id"] = it }
                } else ChooseInput(Field("process_id", "Process", Kind.Person, required = true), v["process_id"].orEmpty(), processes) { v["process_id"] = it; error = null; similar = null }
                if (mode == "assign") { ask(Field("owner_id", "Accountable owner", Kind.Person, required = true)); ask(Field("due_at", "Due", Kind.Moment, required = true)) }
                ask(Field("acceptance_checklist", "Acceptance checklist", Kind.Long, required = mode == "assign", help = "How the reviewer will tell that the work is complete."))
                ask(Field("intended_result", "Intended result", Kind.Long, required = mode != "assign")); ask(Field("description", "Details", Kind.Long))
                ask(Field("receiving_division_id", "Receiving team", Kind.Division, required = mode != "assign" && v["scope"] == "project", help = if (mode == "request") "Its lead decides on the request." else null))
                ask(Field("priority", "Priority", Kind.Choose, required = true, choices = listOf("low", "normal", "high", "urgent").map { Choice(it, it.replaceFirstChar(Char::uppercase)) }))
                if (mode == "assign") {
                    ask(Field("reviewer_id", "Reviewer", Kind.Person, without = setOfNotNull(get("owner_id")), help = "Left empty, the review goes to management.")); ask(Field("final_authority", "Final decision after review", Kind.Choose, choices = AUTHORITIES))
                } else { ask(Field("requested_date", "Needed by", Kind.Moment, help = "A request, not a deadline. The lead sets the due time.")); ask(Field("request_reason", "Why it is needed")) }
            }
            similar?.let { list ->
                CardBox {
                    SectionTitle("Similar open work exists", list.size)
                    list.forEach { HorizontalDivider(color = palette.rule); RecordRow(it.str("title").orEmpty(), over = it.str("ref"), meta = it.str("owner")) }
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        BigButton("This is different. Send it", { submit(sure = true) }, Modifier.fillMaxWidth(), busy = busy)
                        BigButton("Keep as draft", { open(draft, "Kept as a draft") }, Modifier.fillMaxWidth(), ButtonKind.Secondary, enabled = !busy)
                    }
                }
            }
            error?.let { NoticeBox(it, Tone.Danger) }
            if (similar == null) BigButton(when (mode) { "personal" -> "Save reminder"; "assign" -> "Assign"; else -> "Send request" }, { submit() }, Modifier.fillMaxWidth(), busy = busy)
        }
    }
}
