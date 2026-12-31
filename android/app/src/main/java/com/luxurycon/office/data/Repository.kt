package com.luxurycon.office.data

import java.security.MessageDigest
import java.util.UUID
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject

/** A step still missing before the platform opens. */
class CodeNeeded : Exception()
class NoAccess : Exception()

sealed interface CommandResult {
    data class Done(val data: JsonObject) : CommandResult
    data class Refused(val message: String) : CommandResult
    /** The connection broke: the same id must be sent again, so that nothing happens twice. */
    data class Unknown(val message: String) : CommandResult
}

/** Reads and commands of the platform. The database checks every one of them again. */
class Repository(val api: SupabaseApi, val config: ApiConfig) {
    private val changed = MutableSharedFlow<Unit>(extraBufferCapacity = 8)
    /** Something was recorded: open screens read again. */
    val changes: SharedFlow<Unit> = changed
    private var directory: Directory? = null

    suspend fun me(): Me {
        val who = api.read("whoami")
        return Me.from(who) ?: throw if (who.flag("needs_code")) CodeNeeded() else NoAccess()
    }

    fun forget() { directory = null }
    /** Two-step sign-in changed: who I am is read again. */
    fun accountChanged() { changed.tryEmit(Unit) }

    suspend fun command(operation: String, payload: JsonObject, id: String = UUID.randomUUID().toString(), quiet: Boolean = false): CommandResult = try {
        val r = api.read("command", json("p_command_id" to id, "p_operation" to operation, "p_payload" to payload))
        when {
            r.flag("ok") -> { if (operation.startsWith("person.")) forget(); if (!quiet) changed.tryEmit(Unit); CommandResult.Done(r) }
            r.str("code") == "unavailable" -> CommandResult.Unknown(r.str("message") ?: "Try again.")
            else -> CommandResult.Refused(r.str("message") ?: "The action was refused.")
        }
    } catch (e: OfflineException) {
        CommandResult.Unknown(e.message!!)
    } catch (e: ApiException) {
        if (e.status >= 500) CommandResult.Unknown(e.message!!) else CommandResult.Refused(e.message!!)
    }

    suspend fun work(): JsonObject = api.read("my_work")
    suspend fun dashboard(): JsonObject = api.read("dashboard")
    suspend fun brief(): JsonObject = api.read("dashboard_brief")
    suspend fun projects(): List<Project> = dashboard().items("projects").map(Project::from)
    suspend fun decisions(): List<Decision> = Decision.group(dashboard().items("decisions"))
    suspend fun approval(id: String): JsonObject? = api.rpc("get_approval", json("p_id" to id)) as? JsonObject
    suspend fun task(id: String): JsonObject? = api.rpc("get_task", json("p_id" to id)) as? JsonObject
    suspend fun project(id: String): JsonObject? = api.rpc("get_project", json("p_id" to id)) as? JsonObject
    suspend fun document(id: String): JsonObject? = api.rpc("get_document", json("p_id" to id)) as? JsonObject
    suspend fun employees(): List<Employee> = api.rpc("admin_people").objects().map(Employee::from)

    suspend fun tasks(view: TaskView, me: Me): List<Task> {
        val open = "in.(assigned,ready,active,blocked,correction,review,approved)"
        val columns = "select" to "id,ref,title,state,kind,due_at,owner_id,creator_id,project_id,priority"
        val limit = "limit" to "200"
        return when (view) {
            TaskView.Mine -> api.select("tasks", columns, "owner_id" to "eq.${me.id}", "state" to open, "order" to "due_at.asc.nullslast", limit)
            TaskView.Sent -> api.select("tasks", columns, "creator_id" to "eq.${me.id}", "kind" to "neq.personal", "state" to "in.(draft,requested,assigned,ready,active,blocked,correction,review,approved)", "order" to "updated_at.desc", limit)
            TaskView.Team -> api.select("tasks", columns, "kind" to "eq.controlled", "state" to "in.(requested,assigned,ready,active,blocked,correction,review,approved)", "order" to "due_at.asc.nullslast", limit)
            TaskView.Finished -> api.select("tasks", columns, "state" to "in.(closed,declined,cancelled)", "order" to "updated_at.desc", limit)
        }.map(Task::from)
    }

    /** Work of a renewal is submitted, corrected and ended on its own case, not on the task. */
    suspend fun renewalOf(task: String): String? = api.select("renewal_cases", "select" to "id", "task_id" to "eq.$task").firstOrNull()?.str("id")

    suspend fun notices(me: Me): List<Notice> = api.select(
        "inbox_items", "select" to "id,kind,title,body,subject_type,subject_id,subject_ref,hint,due_at,state,created_at",
        "recipient_id" to "eq.${me.id}", "state" to "in.(open,read)", "order" to "created_at.desc", "limit" to "150",
    ).map(Notice::from)

    suspend fun documents(search: String): List<JsonObject> {
        val text = search.trim().replace(Regex("[*,()\"\\\\%]"), " ")
        val filter = if (text.isBlank()) emptyArray() else arrayOf("or" to "(title.ilike.*$text*,ref.ilike.*$text*)")
        return api.select("documents", "select" to "id,ref,title,filing_class_code,created_at,project_id", "status" to "eq.active", *filter, "order" to "created_at.desc", "limit" to "80")
    }

    suspend fun logs(): List<JsonObject> = api.select("daily_logs", "select" to "*", "order" to "report_date.desc,received_at.desc", "limit" to "60")
    suspend fun log(id: String): JsonObject? = api.select("daily_logs", "select" to "*", "id" to "eq.$id").firstOrNull()
    suspend fun packages(project: String): List<JsonObject> = api.select("work_packages", "select" to "id,code,name,unit,measurement,state", "project_id" to "eq.$project", "state" to "neq.cancelled", "order" to "code")
    suspend fun logProjects(): List<JsonObject> = api.select(
        "projects", "select" to "id,ref,name,pm_id", "stage" to "in.(pursuit,submitted,awarded,mobilizing,executing,testing,aftercare)", "order" to "updated_at.desc", "limit" to "200",
    )
    suspend fun projectHead(id: String): JsonObject? = api.select("projects", "select" to "id,ref,name,pm_id", "id" to "eq.$id").firstOrNull()
    suspend fun processHead(id: String): JsonObject? = api.select("processes", "select" to "id,name,owner_id,backup_id", "id" to "eq.$id").firstOrNull()

    suspend fun projectChoices(): List<Choice> = api.select("projects", "select" to "id,ref,name", "stage" to "not.in.(draft,closed,unsuccessful)", "order" to "updated_at.desc", "limit" to "300")
        .map { Choice(it.str("id").orEmpty(), listOfNotNull(it.str("ref"), it.str("name")).joinToString(" ")) }
    suspend fun processChoices(): List<Choice> = api.select("processes", "select" to "id,name", "is_active" to "eq.true", "order" to "name").map { Choice(it.str("id").orEmpty(), it.str("name").orEmpty()) }

    suspend fun filingClasses(forProject: Boolean): List<Choice> = api.select(
        "filing_classes", "select" to "code,short_code,label", "scope_kind" to if (forProject) "in.(proposal,active)" else "eq.company", "order" to "code",
    ).map { Choice(it.str("code").orEmpty(), "${it.str("short_code")} · ${it.str("label")}") }

    suspend fun directory(): Directory = directory ?: Directory(
        api.select("people", "select" to "id,full_name", "status" to "eq.active", "is_service_account" to "eq.false", "order" to "full_name").map { Choice(it.str("id").orEmpty(), it.str("full_name").orEmpty()) },
        api.select("divisions", "select" to "id,name", "is_active" to "eq.true", "order" to "name").map { Choice(it.str("id").orEmpty(), it.str("name").orEmpty()) },
    ).also { directory = it }

    /** Stores a file and registers it as a received record, so that it can be cited as evidence. */
    suspend fun registerEvidence(file: PickedFile, filingClass: String, project: String?, process: String?, prefix: String): Pair<String, String> {
        fun need(r: CommandResult) = when (r) {
            is CommandResult.Done -> r.data
            is CommandResult.Refused -> throw ApiException("${file.name}: ${r.message}", 400)
            is CommandResult.Unknown -> throw ApiException("${file.name}: ${r.message}", 503)
        }
        val hash = MessageDigest.getInstance("SHA-256").digest(file.bytes).joinToString("") { "%02x".format(it) }
        val begun = need(command("document.begin_upload", json("filename" to file.name, "size_bytes" to file.bytes.size, "mime_type" to file.type, "sha256" to hash), quiet = true))
        api.upload(begun.str("bucket")!!, begun.str("path")!!, file.bytes, file.type)
        val kept = need(
            command(
                "document.register",
                json("title" to "$prefix ${file.name}".trim().take(200), "filing_class" to filingClass, "kind" to "incoming", "project_id" to project, "process_id" to process, "file_ids" to listOf(begun.str("file_id"))),
                quiet = true,
            ),
        )
        return kept.str("document_id")!! to kept.str("revision_id")!!
    }

    suspend fun fileUrl(id: String): String {
        val r = api.read("open_file", json("p_file" to id))
        if (!r.flag("ok")) throw ApiException(r.str("message") ?: "This file is unavailable.", 400)
        return api.signedUrl(r.str("bucket")!!, r.str("path")!!)
    }

    suspend fun changePassword(present: String, new: String) {
        if (!api.passwordIsRight(present)) throw ApiException("The present password is not correct.", 400)
        // a changed password is always recorded, also when the page is left
        withContext(NonCancellable) {
            api.changePassword(new)
            command("person.password_changed", EmptyObject)
        }
    }

    suspend fun loginLink(person: String): Pair<String?, String> = login("link", person).let { (if (it.flag("ok")) it.str("link") else null) to (it.str("message") ?: it.str("email").orEmpty()) }
    suspend fun changeEmail(person: String, email: String): Pair<Boolean, String> = login("change_email", person, email).let { it.flag("ok") to it.str("message").orEmpty() }
    suspend fun removeTwoStep(person: String): Pair<Boolean, String> = login("remove_two_step", person).let { it.flag("ok") to it.str("message").orEmpty() }
    private suspend fun login(action: String, person: String, email: String? = null): JsonObject =
        api.loginAdministration(json("action" to action, "person_id" to person, "email" to email)).also { if (it.flag("ok")) changed.tryEmit(Unit) }
}

enum class TaskView(val label: String) { Mine("Mine"), Team("Team"), Sent("Sent by me"), Finished("Finished") }
