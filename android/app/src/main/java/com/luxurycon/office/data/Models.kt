package com.luxurycon.office.data

import kotlinx.serialization.json.JsonObject

data class Grant(val role: String, val scope: String)

data class Me(
    val id: String, val name: String, val email: String?, val ref: String?, val jobTitle: String?, val division: String?,
    val roles: List<Grant>, val isManager: Boolean, val isTechnical: Boolean, val isFinancial: Boolean, val isLead: Boolean,
    val isProjectOwner: Boolean, val isOperator: Boolean, val isAuditor: Boolean, val unread: Int, val twoStep: Boolean,
) {
    val first get() = name.substringBefore(" ")
    val administers get() = isManager || isOperator

    companion object {
        fun from(o: JsonObject): Me? {
            val p = o.obj("person") ?: return null
            return Me(
                id = p.str("id") ?: return null, name = p.str("name").orEmpty(), email = p.str("email"), ref = p.str("employee_ref"),
                jobTitle = p.str("job_title"), division = p.str("division"),
                roles = o.items("roles").map { Grant(it.str("role").orEmpty(), it.str("scope_type").orEmpty()) },
                isManager = o.flag("is_mgt"), isTechnical = o.flag("is_tec"), isFinancial = o.flag("is_fin"), isLead = o.flag("is_lead"),
                isProjectOwner = o.flag("is_pm"), isOperator = o.flag("is_it"), isAuditor = o.flag("is_aud"), unread = o.int("unread"), twoStep = o.flag("two_step"),
            )
        }
    }
}

/** Something that waits for this person, as the platform ranked it. */
data class Todo(
    val id: String, val type: String, val kind: String, val ref: String?, val title: String, val action: String, val detail: String?,
    val due: String?, val state: String?, val overdue: Boolean,
) {
    val decision get() = kind == "decision"
    val onHold get() = (type == "task" || type == "renewal_case") && kind != "follow_up" && state == "blocked"

    companion object {
        fun from(o: JsonObject) = Todo(
            o.str("id").orEmpty(), o.str("type").orEmpty(), o.str("kind").orEmpty(), o.str("ref"), o.str("title").orEmpty(), o.str("action").orEmpty(), o.str("detail"),
            o.str("due_at"), o.str("state"), o.flag("overdue") || (o.str("kind") == "decision" && isPast(o.str("due_at"))),
        )
    }
}

data class Task(
    val id: String, val ref: String, val title: String, val state: String, val kind: String, val due: String?, val owner: String?, val creator: String?, val project: String?, val priority: String?,
) {
    val working get() = state in setOf("assigned", "ready", "active", "blocked", "correction")
    val late get() = working && isPast(due)

    companion object {
        fun from(o: JsonObject) = Task(
            o.str("id").orEmpty(), o.str("ref").orEmpty(), o.str("title").orEmpty(), o.str("state").orEmpty(), o.str("kind").orEmpty(), o.str("due_at"),
            o.str("owner_id"), o.str("creator_id"), o.str("project_id"), o.str("priority"),
        )
    }
}

data class Project(
    val id: String, val ref: String?, val name: String, val stage: String, val owner: String?, val client: String?, val division: String?, val paused: Boolean, val mine: Boolean,
    val done: Double?, val plan: Double?, val openTasks: Int, val lateTasks: Int, val blockedTasks: Int, val decisions: Int, val next: String?, val nextHolder: String?,
) {
    val ongoing get() = stage in setOf("mobilizing", "executing", "testing", "aftercare")
    val behind get() = if (plan == null || done == null) 0.0 else plan - done

    companion object {
        fun from(o: JsonObject): Project {
            val progress = o.obj("progress")?.takeIf { it.str("status") == "ok" }
            val next = o.obj("next_step")
            return Project(
                o.str("id").orEmpty(), o.str("ref"), o.str("name").orEmpty(), o.str("stage").orEmpty(), o.str("owner"), o.str("client"), o.str("division"), o.flag("paused"), o.flag("mine"),
                progress?.num("accepted_pct"), o.num("planned_pct"), o.int("open_tasks"), o.int("overdue_tasks"), o.int("blocked_tasks"), o.int("pending_decisions"), next?.str("text"), next?.str("holder_names"),
            )
        }
    }
}

/** One request with all its steps that wait. */
data class Decision(val id: String, val ref: String, val title: String, val mine: Boolean, val held: Boolean, val overdue: Boolean, val due: String?, val steps: String, val holders: String) {
    companion object {
        fun group(gates: List<JsonObject>): List<Decision> = gates.groupBy { it.str("request_id").orEmpty() }.map { (id, all) ->
            val mine = all.filter { it.flag("mine") && it.str("state") == "pending" }
            val shown = mine.ifEmpty { all }
            Decision(
                id, all[0].str("ref").orEmpty(), all[0].str("title").orEmpty(), mine.isNotEmpty(), shown.any { it.str("state") == "held" }, shown.any { it.flag("overdue") },
                shown.mapNotNull { it.str("due_at") }.minOrNull(), shown.mapNotNull { it.str("label") ?: it.str("requirement") }.distinct().joinToString(", "),
                shown.mapNotNull { it.str("waiting_on") }.distinct().joinToString(", "),
            )
        }.sortedWith(compareBy({ !it.mine }, { it.due ?: "9" }, { it.ref }))
    }
}

data class PersonRole(val id: String, val role: String, val scope: String, val where: String?)

data class Employee(
    val id: String, val name: String, val ref: String?, val email: String?, val phone: String?, val jobTitle: String?, val status: String, val division: String?, val divisionId: String?,
    val hasLogin: Boolean, val openTasks: Int, val roles: List<PersonRole>,
) {
    val controls get() = roles.any { it.role in CONTROL_ROLES }

    companion object {
        fun from(o: JsonObject) = Employee(
            o.str("id").orEmpty(), o.str("name").orEmpty(), o.str("employee_ref"), o.str("email"), o.str("phone"), o.str("job_title"), o.str("status").orEmpty(), o.str("division"), o.str("division_id"),
            o.flag("has_login"), o.int("open_tasks"),
            o.items("roles").map { r -> PersonRole(r.str("id").orEmpty(), r.str("role").orEmpty(), r.str("scope_type").orEmpty(), r.str("division") ?: r.str("project") ?: r.str("process")) },
        )
    }
}

data class Notice(val id: String, val kind: String, val title: String, val body: String?, val type: String?, val subject: String?, val ref: String?, val hint: String?, val due: String?, val state: String, val at: String) {
    val fresh get() = state == "open"
    val dismissable get() = kind in setOf("info", "reminder", "escalation", "alert")

    companion object {
        fun from(o: JsonObject) = Notice(
            o.str("id").orEmpty(), o.str("kind").orEmpty(), o.str("title").orEmpty(), o.str("body"), o.str("subject_type"), o.str("subject_id"), o.str("subject_ref"), o.str("hint"), o.str("due_at"),
            o.str("state").orEmpty(), o.str("created_at").orEmpty(),
        )
    }
}

data class Choice(val value: String, val label: String)
data class Directory(val people: List<Choice>, val divisions: List<Choice>) {
    fun name(id: String?) = people.firstOrNull { it.value == id }?.label
}

class PickedFile(val name: String, val type: String, val bytes: ByteArray)

val CONTROL_ROLES = setOf("MGT", "IT", "SIGN", "AUD")
