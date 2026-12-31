package com.luxurycon.office.ui.screens

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.PersistableBundle
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.data.CONTROL_ROLES
import com.luxurycon.office.data.Choice
import com.luxurycon.office.data.Employee
import com.luxurycon.office.data.Me
import com.luxurycon.office.data.PersonRole
import com.luxurycon.office.data.json
import com.luxurycon.office.domain.ROLE_NAMES
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.domain.label
import com.luxurycon.office.ui.components.Act
import com.luxurycon.office.ui.components.ActButton
import com.luxurycon.office.ui.components.ActSheet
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
import com.luxurycon.office.ui.components.NoticeBox
import com.luxurycon.office.ui.components.PageList
import com.luxurycon.office.ui.components.SectionTitle
import com.luxurycon.office.ui.components.TextInput
import com.luxurycon.office.ui.components.loaded
import com.luxurycon.office.ui.components.rememberPage
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private val GRANTABLE = listOf("LEAD", "PM", "ENG", "REV", "ACC", "BUY", "PROC", "STORE", "HOLD", "DOC", "DEV", "MGT", "IT", "SIGN", "AUD")
private val REACH = listOf(Choice("company", "The company"), Choice("division", "Their division only"))

/** Management may give every role; roles that control the company also need another manager. */
private fun roleChoices(me: Me) = listOf(Choice("EMP", "Employee, normal access")) +
    GRANTABLE.filter { it !in CONTROL_ROLES || me.isManager }.map { Choice(it, ROLE_NAMES.getValue(it) + if (it in CONTROL_ROLES) " (another manager approves)" else "") }

private fun mandate(me: Me) = if (me.isManager) listOf(Field("mandate_ref", "Mandate reference and limits", required = true, onlyIf = "role_code" to "SIGN")) else emptyList()

private fun addUser(me: Me) = Act(
    "Add user", "person.add", json(),
    listOf(
        Field("full_name", "Full name", required = true), Field("email", "Email (sign-in name)", Kind.Email, required = true), Field("role_code", "Role", Kind.Choose, required = true, choices = roleChoices(me), initial = "EMP"),
        Field("scope_type", "The role applies to", Kind.Choose, required = true, choices = REACH, initial = "company"), Field("primary_division_id", "Division", Kind.Division), Field("job_title", "Job title"), Field("phone", "Phone"),
    ) + mandate(me),
    ButtonKind.Primary, text = "They are active at once. Then open the person and create the sign-in link.", done = "User added",
)

@Composable
fun PeopleScreen(add: Boolean) {
    val session = LocalSession.current
    var adding by rememberSaveable { mutableStateOf(add) }
    var search by rememberSaveable { mutableStateOf("") }
    var view by rememberSaveable { mutableStateOf("all") }
    val model = rememberPage("people") { employees() }
    Frame("People", main = true, actions = { BarButton(R.drawable.ic_user_add, "Add user") { adding = true } }) {
        Column {
            TextInput("Search by name, job or role", search, { search = it }, Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp))
            Chips(listOf("all" to "All", "login" to "No login", "closed" to "Suspended"), view, Modifier.padding(start = 16.dp, end = 16.dp, top = 6.dp)) { view = it }
            PageList(model) { all ->
                val list = all.filter { p ->
                    (when (view) { "login" -> p.status == "active" && !p.hasLogin; "closed" -> p.status == "suspended"; else -> true }) &&
                        (search.isBlank() || listOfNotNull(p.name, p.jobTitle, p.email, p.ref, p.division).plus(p.roles.map { ROLE_NAMES[it.role].orEmpty() }).any { it.contains(search.trim(), ignoreCase = true) })
                }
                if (list.isEmpty()) item { CardBox { Message("Nobody here", if (search.isBlank()) "No employee is in this list." else "Try another name.", R.drawable.ic_people) } }
                items(list.size, key = { list[it].id }) { i -> PersonCard(list[i]) { session.go("person/${list[i].id}") } }
            }
        }
    }
    if (adding) ActSheet(addUser(session.me).copy(onDone = { r -> (r["person_id"] as? kotlinx.serialization.json.JsonPrimitive)?.content?.let { session.go("person/$it") } }), { adding = false }, session.say)
}

private fun initials(name: String) = name.split(" ").filter { it.isNotBlank() }.take(2).joinToString("") { it.first().uppercase() }

@Composable
fun Initials(name: String, size: Int = 46) = Box(Modifier.size(size.dp).background(palette.brandSoft, CircleShape), Alignment.Center) { Text(initials(name), color = palette.brand, style = MaterialTheme.typography.titleMedium) }

@Composable
private fun PersonCard(p: Employee, onClick: () -> Unit) = CardBox(onClick = onClick) {
    Row(Modifier.heightIn(min = 76.dp).padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(13.dp)) {
        Initials(p.name)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(p.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(p.roles.map { ROLE_NAMES[it.role] ?: it.role }.distinct().joinToString(", ").ifEmpty { "Employee" }, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(listOfNotNull(p.jobTitle, p.division).joinToString(" · ").ifEmpty { p.ref.orEmpty() }, color = palette.muted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (p.status != "active") label("person", p.status)?.let { Badge(it, Modifier.padding(top = 4.dp)) }
            else if (!p.hasLogin) Badge(com.luxurycon.office.domain.Label("No login", Tone.Warn), Modifier.padding(top = 4.dp))
        }
        Icon(painterResource(R.drawable.ic_next), null, Modifier.size(20.dp), palette.muted)
    }
}

/** Everything the database lets this administrator do with one account. */
@Composable
fun PersonScreen(id: String) {
    val session = LocalSession.current
    val me = session.me
    val model = rememberPage("person:$id") { employees().firstOrNull { it.id == id } }
    Frame(loaded(model)?.name ?: "Person", over = loaded(model)?.ref) {
        PageList(model, bottom = 40) { p ->
            if (p == null) { item { Missing() }; return@PageList }
            val manages = p.id != me.id && (me.isManager || !p.controls)
            val base = json("person_id" to p.id)
            item(key = "head") {
                GreenCard {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        Initials(p.name, 58)
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(p.name, style = MaterialTheme.typography.headlineSmall)
                            Text(listOfNotNull(p.jobTitle, p.division).joinToString(" · ").ifEmpty { "No job title recorded" }, color = Chrome.muted, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                    Row(Modifier.padding(top = 14.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        label("person", p.status)?.let { Badge(it) }
                        Badge(if (p.hasLogin) com.luxurycon.office.domain.Label("Has login", Tone.Info) else com.luxurycon.office.domain.Label("No login", Tone.Warn))
                    }
                    if (manages && p.status == "active") ActButton(
                        Act(
                            "Change role", "person.change_role", base,
                            listOf(
                                Field("role_code", "New role", Kind.Choose, required = true, choices = roleChoices(me), initial = p.roles.firstOrNull { it.scope in setOf("company", "division") && (me.isManager || it.role !in CONTROL_ROLES) }?.role ?: "EMP"),
                                Field("scope_type", "The role applies to", Kind.Choose, required = true, choices = REACH, initial = "company"),
                            ) + mandate(me) + Field("reason", "Reason", Kind.Long, required = true),
                            ButtonKind.Light, R.drawable.ic_role, "It replaces their present company and division roles at once. Roles in one project or process stay.", done = "Role changed",
                        ),
                        Modifier.fillMaxWidth().padding(top = 16.dp),
                    )
                }
            }
            item(key = "roles") {
                CardBox {
                    SectionTitle("Roles", p.roles.size)
                    if (p.roles.isEmpty()) Fact("Access", "Employee access only")
                    p.roles.forEach { r -> HorizontalDivider(color = palette.rule); RoleRow(r, if (manages) p else null) }
                    Column(Modifier.padding(4.dp)) {}
                }
            }
            if (manages && (p.status == "active" || p.hasLogin)) item(key = "login") { LoginCard(p) }
            item(key = "details") {
                CardBox {
                    SectionTitle("Details")
                    Fact("Email", p.email); Fact("Phone", p.phone); Fact("Division", p.division); Fact("Open tasks", "${p.openTasks}")
                    if (me.isManager || manages) ActButton(
                        Act(
                            "Edit details", "person.save", if (p.hasLogin || !me.isManager) json("person_id" to p.id, "email" to p.email) else base,
                            listOfNotNull(
                                Field("full_name", "Full name", required = true, initial = p.name), if (p.hasLogin || !me.isManager) null else Field("email", "Email (sign-in name)", Kind.Email, initial = p.email.orEmpty()), Field("phone", "Phone", initial = p.phone.orEmpty()),
                                Field("job_title", "Job title", initial = p.jobTitle.orEmpty()), Field("primary_division_id", "Division", Kind.Division, initial = p.divisionId.orEmpty()), if (me.isManager) Field("employee_ref", "Employee reference", initial = p.ref.orEmpty()) else null,
                            ),
                            icon = R.drawable.ic_edit, done = "Saved",
                        ),
                        Modifier.fillMaxWidth().padding(16.dp),
                    )
                }
            }
            if (manages && (me.isManager || p.status != "departed")) item(key = "status") {
                CardBox {
                    SectionTitle("Account")
                    Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        fun status(to: String, name: String, icon: Int, text: String, kind: ButtonKind, done: String) = Act(
                            name, "person.set_status", json("person_id" to p.id, "status" to to), if (to == "active") emptyList() else listOf(Field("reason", "Reason", Kind.Long, required = true)), kind, icon, text, done = done, ask = true,
                        )
                        if (p.status == "active") {
                            ActButton(status("suspended", "Suspend", R.drawable.ic_hold, "Access stops at once. Their open work is listed as exceptions for reassignment.", ButtonKind.Danger, "Suspended"), Modifier.fillMaxWidth())
                            if (me.isManager) ActButton(status("departed", "Mark as left", R.drawable.ic_user_off, "Access stops at once. Their history stays. Their open work is listed for reassignment.", ButtonKind.Danger, "Marked as left"), Modifier.fillMaxWidth())
                        } else ActButton(status("active", "Activate", R.drawable.ic_check, "They can sign in once they have a login.", ButtonKind.Primary, "Activated"), Modifier.fillMaxWidth())
                    }
                }
            }
            if (p.id == me.id) item(key = "self") { NoticeBox("This is your own account. Another administrator changes your role. You change your password under My account.", Tone.Info) }
            else if (!manages) item(key = "no") { NoticeBox("This account controls the company. Only management changes it.", Tone.Info) }
        }
    }
}

@Composable
private fun RoleRow(r: PersonRole, person: Employee?) {
    val session = LocalSession.current
    var asking by rememberSaveable(r.id) { mutableStateOf(false) }
    val name = ROLE_NAMES[r.role] ?: r.role
    Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(start = 18.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(name, style = MaterialTheme.typography.titleSmall)
            Text(if (r.scope == "company") "In the company" else r.where ?: r.scope, color = palette.muted, style = MaterialTheme.typography.bodySmall)
        }
        if (person != null) com.luxurycon.office.ui.components.TextLink("Remove", { asking = true }, color = palette.danger)
    }
    if (asking && person != null) ActSheet(
        Act("Remove role", "role.revoke", json("role_assignment_id" to r.id), listOf(Field("reason", "Reason", Kind.Long, required = true)), ButtonKind.Danger, text = "$name of ${person.name} ends. Open decisions routed through it are given to somebody else or flagged.", done = "Role removed"),
        { asking = false }, session.say,
    )
}

private fun Context.copySecret(text: String) {
    val clip = ClipData.newPlainText("Sign-in link", text)
    // keeps the link out of the preview the phone shows after copying
    clip.description.extras = PersistableBundle().apply { putBoolean(if (android.os.Build.VERSION.SDK_INT >= 33) ClipDescription.EXTRA_IS_SENSITIVE else "android.content.extra.IS_SENSITIVE", true) }
    getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}

/** The service key stays on the website's server: the app only asks it. */
@Composable
private fun LoginCard(p: Employee) {
    val session = LocalSession.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf<String?>(null) }
    var link by remember { mutableStateOf<String?>(null) }
    var answer by remember { mutableStateOf<Pair<Boolean, String>?>(null) }
    var asking by rememberSaveable { mutableStateOf<String?>(null) }
    var email by rememberSaveable(p.email) { mutableStateOf(p.email.orEmpty()) }
    fun run(name: String, work: suspend () -> Pair<Boolean, String>) = scope.launch {
        busy = name
        answer = null
        answer = try { work() } catch (e: CancellationException) { throw e } catch (e: Exception) { false to saying(e) }
        if (answer?.first == true) asking = null
        busy = null
    }
    CardBox {
        SectionTitle("Sign-in")
        Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (p.status == "active") BigButton(
                if (p.hasLogin) "New sign-in link" else "Create login",
                { link = null; run("link") { val (made, text) = session.repository.loginLink(p.id); link = made; if (made != null) true to "Send this link to ${p.name} only. It opens their account once, and they choose a password." else false to text } },
                Modifier.fillMaxWidth(), if (p.hasLogin) ButtonKind.Secondary else ButtonKind.Primary, R.drawable.ic_key, busy == "link",
            )
            link?.let { made ->
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    BigButton("Share", { context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, made), "Send the sign-in link")) }, Modifier.weight(1f), icon = R.drawable.ic_share)
                    BigButton("Copy", { context.copySecret(made); session.say("Link copied") }, Modifier.weight(1f), ButtonKind.Secondary, R.drawable.ic_copy)
                }
            }
            if (p.hasLogin) {
                if (asking == "email") {
                    TextInput("New sign-in email", email, { email = it }, type = KeyboardType.Email)
                    BigButton("Change email", { run("email") { session.repository.changeEmail(p.id, email.trim()).let { it.first to it.second.ifEmpty { "The sign-in email was changed." } } } }, Modifier.fillMaxWidth(), busy = busy == "email")
                } else BigButton("Change sign-in email", { asking = "email" }, Modifier.fillMaxWidth(), ButtonKind.Secondary, R.drawable.ic_mail)
                if (asking == "step") {
                    Text("Do this only when ${p.name} lost their phone and you are sure it is them. Their password alone opens the account until they set it up again.", color = palette.muted, style = MaterialTheme.typography.bodyMedium)
                    BigButton("Yes, remove it", { run("step") { session.repository.removeTwoStep(p.id).let { it.first to it.second.ifEmpty { "Two-step sign-in was removed." } } } }, Modifier.fillMaxWidth(), ButtonKind.Danger, busy = busy == "step")
                } else BigButton("Remove two-step sign-in", { asking = "step" }, Modifier.fillMaxWidth(), ButtonKind.Secondary, R.drawable.ic_phone)
            }
            answer?.let { (ok, text) -> NoticeBox(text, if (ok) Tone.Ok else Tone.Danger) }
        }
    }
}
