package com.luxurycon.office.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.data.Directory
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
import com.luxurycon.office.domain.ROLE_NAMES
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.domain.decidedOnRecord
import com.luxurycon.office.domain.label
import com.luxurycon.office.domain.webPath
import com.luxurycon.office.ui.components.Act
import com.luxurycon.office.ui.components.ActButton
import com.luxurycon.office.ui.components.Badge
import com.luxurycon.office.ui.components.BarButton
import com.luxurycon.office.ui.components.BigButton
import com.luxurycon.office.ui.components.ButtonKind
import com.luxurycon.office.ui.components.CardBox
import com.luxurycon.office.ui.components.Chips
import com.luxurycon.office.ui.components.Fact
import com.luxurycon.office.ui.components.Field
import com.luxurycon.office.ui.components.Frame
import com.luxurycon.office.ui.components.GreenCard
import com.luxurycon.office.ui.components.Kind
import com.luxurycon.office.ui.components.LocalSession
import com.luxurycon.office.ui.components.Message
import com.luxurycon.office.ui.components.PageList
import com.luxurycon.office.ui.components.RecordRow
import com.luxurycon.office.ui.components.SectionTitle
import com.luxurycon.office.ui.components.Session
import com.luxurycon.office.ui.components.loaded
import com.luxurycon.office.ui.components.opener
import com.luxurycon.office.ui.components.opensOutside
import com.luxurycon.office.ui.components.rememberPage
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull

@Composable
fun DecisionsScreen() {
    val session = LocalSession.current
    var view by rememberSaveable { mutableStateOf("mine") }
    val model = rememberPage("decisions") { decisions() }
    val data = loaded(model)
    Frame("Decisions", main = true) {
        Column {
            Chips(listOf("mine" to "For you" + (data?.let { d -> " (${d.count { it.mine }})" } ?: ""), "all" to "With others" + (data?.let { d -> " (${d.count { !it.mine }})" } ?: "")), view, Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp)) { view = it }
            PageList(model) { all ->
                val list = all.filter { it.mine == (view == "mine") }
                if (list.isEmpty()) item { CardBox { Message(if (view == "mine") "Nothing to decide" else "Nothing is open", if (view == "mine") "No request waits for your answer." else "No request you may see waits for somebody else.") } }
                items(list.size, key = { list[it].id }) { i -> CardBox { DecisionRow(list[i]) { session.go("decision/${list[i].id}") } } }
            }
        }
    }
}

@Composable
fun DecisionScreen(id: String) {
    val session = LocalSession.current
    val model = rememberPage("decision:$id") { approval(id) to runCatching { directory() }.getOrNull() }
    val request = loaded(model)?.first?.obj("request")
    Frame(request?.str("title") ?: "Decision", over = request?.str("ref"), actions = { BarButton(R.drawable.ic_web, "Open on the website") { session.openWeb("/approvals/$id") } }) {
        PageList(model, bottom = 40) { (a, people) ->
            if (a == null) { item { Missing() }; return@PageList }
            val r = a.obj("request") ?: return@PageList
            val subject = a.obj("subject")
            val decides = r.str("state") == "open" && a.items("gates").any { it.flag("can_decide") }
            item(key = "head") {
                GreenCard {
                    Badge(if (r.str("state") == "open") Label(if (decides) "Waiting for you" else "Open", Tone.Warn) else Label(r.str("state").orEmpty().replaceFirstChar(Char::uppercase), if (r.str("state") == "approved") Tone.Ok else Tone.Neutral))
                    Text(r.str("title").orEmpty(), Modifier.padding(top = 10.dp), style = MaterialTheme.typography.headlineSmall)
                    Text(listOfNotNull(r.str("requested_by")?.let { "Asked by $it" }, showDate(r.str("requested_at"))).joinToString(" · "), Modifier.padding(top = 4.dp), color = Chrome.muted, style = MaterialTheme.typography.bodyMedium)
                    r.str("close_reason")?.let { Text(it, Modifier.padding(top = 10.dp), style = MaterialTheme.typography.bodyMedium) }
                }
            }
            approvalItems(a, session, people)
            if (subject != null) item(key = "subject") {
                CardBox {
                    SectionTitle("It concerns")
                    RecordRow(subject.str("name") ?: subject.str("ref") ?: "The record", over = subject.str("ref"), external = opensOutside(subject.str("type")), onClick = session.opener(subject.str("type"), subject.str("id")))
                }
            }
        }
    }
}

/** The words of the website for what a request proposes. Keys that are not listed are technical and stay out. */
private val PROPOSED = mapOf(
    "bid_deadline" to "Bid deadline", "effort_limit" to "Permitted effort", "deliverables" to "Deliverables", "funding_needed" to "Funding needed", "pursuit_allowance" to "Pursuit allowance", "currency" to "Currency", "outcome" to "Outcome",
    "reason" to "Reason", "resources" to "Resources", "milestone_due" to "First milestone due", "budget_amount" to "Budget", "amount" to "Amount", "note" to "Note", "basis" to "Basis", "client_evidence" to "Client evidence", "open_items" to "Open items",
    "handover_ref" to "Handover reference", "finance_reconciliation" to "Finance reconciliation", "unresolved_obligations" to "Unresolved obligations", "change_reason" to "Reason for change", "schedule_effect" to "Schedule effect",
    "cost_effect" to "Cost effect", "pursuit_cost" to "Pursuit cost", "zero_spend_confirmed" to "Zero spend confirmed", "approved_use" to "Approved use", "route" to "Review route", "key" to "Setting", "value" to "New value", "prior_value" to "Current value",
    "role_code" to "Role", "scope_type" to "Applies to", "test_scope" to "Test scope", "review_date" to "Review date", "technical_change" to "Technical scope changes", "cost_change" to "Cost changes", "mandate_ref" to "Mandate reference",
    "valid_until" to "Ends", "duties" to "Duties", "readiness_note" to "Readiness note", "resume" to "Resume",
)

private val PROPOSED_PEOPLE = mapOf(
    "pm_id" to "Proposed project owner", "person_id" to "Person", "residual_owner_id" to "Owner of what remains", "settlement_owner_id" to "Settlement owner", "sponsor_id" to "Sponsor", "reviewer_id" to "Reviewer", "owner_id" to "Owner",
)
private val ROUTING = mapOf(
    "mode" to "Change", "project" to "Project", "authority" to "Authority", "tec_holder" to "Technical authority", "fin_holder" to "Financial authority", "holder" to "Holder", "covered" to "Covers for", "starts_at" to "From", "ends_at" to "Until", "reason" to "Reason",
)
private val APPROVED_USES = mapOf(
    "fabrication" to "Fabrication", "installation" to "Installation", "fabrication_installation" to "Fabrication and installation", "as_built" to "As-built record", "information" to "Information only", "tender" to "Tender",
)

private fun shown(key: String, value: JsonElement?): String? {
    val p = value as? JsonPrimitive ?: return value?.toString()
    p.booleanOrNull?.let { if (!p.isString) return if (it) "Yes" else "No" }
    val text = p.contentOrNull?.ifBlank { null } ?: return null
    return when {
        key == "role_code" -> ROLE_NAMES[text] ?: text
        key == "approved_use" -> APPROVED_USES[text] ?: text
        key == "mode" -> text.replace('_', ' ').replaceFirstChar(Char::uppercase)
        !p.isString -> number(text.toDoubleOrNull() ?: return text, 6)
        Regex("^\\d{4}-\\d{2}-\\d{2}(T.*)?$").matches(text) -> showDate(text).ifBlank { text }
        else -> text
    }
}

/** What is asked, who answers, and the answers this person may give. */
fun LazyListScope.approvalItems(a: JsonObject, session: Session, people: Directory? = null) {
    val request = a.obj("request") ?: return
    val subject = a.obj("subject")
    val type = subject?.str("type")
    val open = request.str("state") == "open"
    val gates = a.items("gates")
    val decides = open && gates.any { it.flag("can_decide") }
    val elsewhere = if (decidedOnRecord(type)) webPath(type, subject?.str("id")) else null
    val delivered = subject?.obj("submission")
    val payload = a.obj("payload")

    if (delivered != null) item(key = "delivered") {
        CardBox {
            SectionTitle("Submitted work")
            Fact("What was completed", delivered.str("summary")); Fact("Open points", delivered.str("unresolved_exceptions"))
            Fact("Reported quantity", delivered.num("quantity_claimed")?.let { "${number(it, 2)} ${subject.str("unit").orEmpty()}".trim() }); Fact("Reported completion", delivered.num("fraction_claimed")?.let { percent(it * 100) })
            Fact("Acceptance checklist", subject.str("acceptance_checklist")); Fact("Submitted", showDate(delivered.str("submitted_at")))
            val evidence = delivered.items("evidence")
            if (evidence.isEmpty()) Fact("Evidence", "No evidence was attached.")
            evidence.forEach { e -> HorizontalDivider(color = palette.rule); RecordRow(e.str("title").orEmpty(), over = "Evidence · ${e.str("ref")}", onClick = { session.go("document/${e.str("document_id")}") }) }
        }
    }
    val routing = if (type == "routing_change") ROUTING.mapNotNull { (k, name) -> shown(k, subject?.get(k))?.let { name to it } } else emptyList()
    val facts = routing + PROPOSED_PEOPLE.mapNotNull { (k, name) -> people?.name(payload?.str(k))?.let { name to it } } +
        payload?.entries.orEmpty().mapNotNull { (k, v) -> PROPOSED[k]?.let { name -> shown(k, v)?.let { name to it } } }
    val packages = payload?.items("packages").orEmpty()
    if (facts.isNotEmpty() || packages.isNotEmpty()) item(key = "proposed") {
        CardBox {
            SectionTitle("What is proposed")
            facts.forEach { (k, v) -> Fact(k, v) }
            packages.forEach { p ->
                HorizontalDivider(color = palette.rule)
                RecordRow(p.str("name").orEmpty(), over = p.str("code"), meta = listOfNotNull(p.num("weight")?.let { "weight ${number(it)}%" }, p.num("baseline_quantity")?.let { "${number(it, 2)} ${p.str("unit").orEmpty()}" }, listOfNotNull(p.str("planned_start"), p.str("planned_finish")).joinToString(" to ") { showDate(it) }.ifEmpty { null }, if (p.flag("cancel")) "removed from scope" else null).joinToString(" · "))
            }
            Column(Modifier.padding(6.dp)) {}
        }
    }
    item(key = "gates") {
        CardBox {
            SectionTitle(if (decides) "Your decision" else "Who decides")
            if (elsewhere != null && decides) Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("This is decided beside its papers and figures, on the website.", color = palette.muted, style = MaterialTheme.typography.bodyMedium)
                BigButton("Open and decide", { session.openWeb(elsewhere) }, Modifier.fillMaxWidth(), icon = R.drawable.ic_external)
            }
            gates.forEach { g ->
                HorizontalDivider(color = palette.rule)
                val waits = g.str("state") in setOf("pending", "held")
                RecordRow(
                    g.str("label") ?: g.str("requirement").orEmpty(), badge = label("gate", g.str("state")), end = if (waits) g.str("due_at")?.let { "review ${relative(it)}" } else showDate(g.str("decided_at")),
                    meta = listOfNotNull(
                        g.str("decided_by")?.let { by -> by + (g.str("on_behalf_of")?.let { " for $it" } ?: "") }, if (g.str("state") == "held") g.str("hold_reason") else null,
                        if (waits && !g.flag("can_decide")) "With ${g.str("waiting_on") ?: "no eligible approver. Management has been alerted"}" else null, if (waits && open && !g.flag("can_decide")) g.str("why_not") else null,
                    ).joinToString("\n"),
                )
                Fact("Reason or note", g.str("reason"))
                if (g.flag("can_decide") && open && elsewhere == null) Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    // an open form belongs to this gate only, also when the page is read again
                    key(g.str("id")) { answers(request, g, subject, session.say).forEach { ActButton(it, Modifier.fillMaxWidth()) } }
                }
            }
        }
    }
}

private fun answers(request: JsonObject, gate: JsonObject, subject: JsonObject?, say: (String) -> Unit): List<Act> {
    val sub = subject?.obj("submission")
    val task = subject?.str("type") == "task"
    val revision = request.num("subject_revision")?.toInt()
    fun base(outcome: String) = json("gate_id" to gate.str("id"), "expected_revision" to revision, "outcome" to outcome)
    val accepted = if (!task) emptyList() else listOfNotNull(
        sub?.num("quantity_claimed")?.let { q -> Field("quantity_accepted", "Accepted quantity" + (subject?.str("unit")?.let { " ($it)" } ?: ""), Kind.Number, required = true, into = "extra", initial = plain(q), help = "Reported: ${number(q, 2)}. Only the accepted quantity counts as progress.") },
        sub?.num("fraction_claimed")?.let { q -> Field("fraction_accepted", "Accepted completion (%)", Kind.Number, required = true, into = "extra", scale = 0.01, initial = plain(q * 100), help = "Reported: ${percent(q * 100)}.") },
    )
    return listOf(
        Act("Approve", "approval.decide", base("approve"), accepted + Field("reason", "Conditions or note", Kind.Long), ButtonKind.Primary, R.drawable.ic_check, "Your decision applies to exactly this revision and is recorded under your name.", done = "Approved"),
        Act(
            "Return for correction", "approval.decide", base("return"),
            listOfNotNull(Field("reason", "What must be corrected", Kind.Long, required = true, help = "Name the criterion that was not met. The author sees this text."), if (task) Field("correction_due", "Correction due", Kind.Moment, required = true, into = "extra") else null),
            icon = R.drawable.ic_undo, done = "Returned",
        ),
        Act("Refuse", "approval.decide", base("refuse"), listOf(Field("reason", "Reason for refusal", Kind.Long, required = true)), ButtonKind.Danger, R.drawable.ic_close, "A refusal ends this request. Use Return for correction when the author can fix it.", done = "Refused"),
    ).map { act -> act.copy(onDone = { r -> if (r.str("status") == "held") say(r.str("message") ?: "Held for an independent decision.") }) }
}

private fun plain(v: Double): String = java.math.BigDecimal(v).setScale(4, java.math.RoundingMode.HALF_UP).stripTrailingZeros().toPlainString()
