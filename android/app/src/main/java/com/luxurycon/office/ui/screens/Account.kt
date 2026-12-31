package com.luxurycon.office.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.luxurycon.office.BuildConfig
import com.luxurycon.office.R
import com.luxurycon.office.data.obj
import com.luxurycon.office.data.str
import com.luxurycon.office.domain.Page
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.ui.browse
import com.luxurycon.office.ui.components.BigButton
import com.luxurycon.office.ui.components.ButtonKind
import com.luxurycon.office.ui.components.CardBox
import com.luxurycon.office.ui.components.FormPage
import com.luxurycon.office.ui.components.Frame
import com.luxurycon.office.ui.components.GreenCard
import com.luxurycon.office.ui.components.LocalSession
import com.luxurycon.office.ui.components.NoticeBox
import com.luxurycon.office.ui.components.SectionTitle
import com.luxurycon.office.ui.components.TextInput
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject

@Composable
fun MoreScreen(signOut: () -> Unit) {
    val session = LocalSession.current
    val me = session.me
    Frame("More", main = true) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CardBox(onClick = { session.go("account") }) {
                Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Initials(me.name, 54)
                    Column(Modifier.weight(1f)) {
                        Text(me.name, style = MaterialTheme.typography.titleLarge)
                        Text(session.roles.joinToString(", ") { it.name }, color = palette.muted, style = MaterialTheme.typography.bodyMedium)
                        Text("Password and two-step sign-in", Modifier.padding(top = 3.dp), color = palette.brand, style = MaterialTheme.typography.titleSmall)
                    }
                    Icon(painterResource(R.drawable.ic_next), null, Modifier.size(20.dp), palette.muted)
                }
            }
            val pages = Page.entries.filter { it !in session.role.tabs && (it != Page.People || me.administers) }
            CardBox {
                SectionTitle("All pages")
                pages.forEach { HorizontalDivider(color = palette.rule); MenuRow(it.icon, if (it == Page.Office) "People and office" else it.label) { session.go(it.route) } }
            }
            CardBox {
                SectionTitle("On the website")
                listOfNotNull(
                    Triple(R.drawable.ic_web, "Open the full platform", "/"), Triple(R.drawable.ic_search, "Search everything", "/search"), if (me.isManager || me.isOperator) Triple(R.drawable.ic_role, "Administration", "/admin") else null,
                ).forEach { (icon, name, path) -> HorizontalDivider(color = palette.rule); MenuRow(icon, name, R.drawable.ic_external) { session.openWeb(path) } }
            }
            BigButton("Sign out", signOut, Modifier.fillMaxWidth(), ButtonKind.Danger, R.drawable.ic_signout)
            Text("Luxurycon for Android ${BuildConfig.VERSION_NAME}", Modifier.align(Alignment.CenterHorizontally).padding(bottom = 10.dp), color = palette.muted, style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun MenuRow(icon: Int, name: String, end: Int = R.drawable.ic_next, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 60.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(38.dp).background(palette.brandSoft, CircleShape), Alignment.Center) { Icon(painterResource(icon), null, Modifier.size(19.dp), palette.brand) }
        Text(name, Modifier.weight(1f).padding(start = 13.dp), style = MaterialTheme.typography.titleMedium)
        Icon(painterResource(end), null, Modifier.size(20.dp), palette.muted)
    }
}

@Composable
fun AccountScreen(signOut: () -> Unit) {
    val session = LocalSession.current
    val me = session.me
    Frame("My account") {
        FormPage {
            GreenCard {
                Text(me.name, style = MaterialTheme.typography.headlineSmall)
                Text(listOfNotNull(me.jobTitle, me.division, me.ref).joinToString(" · "), Modifier.padding(top = 3.dp), color = Chrome.muted, style = MaterialTheme.typography.bodyMedium)
                me.email?.let { Text(it, Modifier.padding(top = 3.dp), color = Color.White, style = MaterialTheme.typography.bodyMedium) }
                Text(session.roles.joinToString(", ") { it.name }, Modifier.padding(top = 10.dp), color = Chrome.gold, style = MaterialTheme.typography.titleSmall)
            }
            PasswordCard()
            TwoStepCard()
            BigButton("Sign out", signOut, Modifier.fillMaxWidth(), ButtonKind.Danger, R.drawable.ic_signout)
        }
    }
}

@Composable
private fun PasswordCard() {
    val session = LocalSession.current
    val scope = rememberCoroutineScope()
    var present by remember { mutableStateOf("") }
    var new by remember { mutableStateOf("") }
    var again by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var done by remember { mutableStateOf(false) }
    CardBox {
        SectionTitle("Change password")
        Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Other phones and computers are signed out. This phone stays signed in.", color = palette.muted, style = MaterialTheme.typography.bodyMedium)
            TextInput("Present password", present, { present = it; error = null }, type = KeyboardType.Password, secret = true)
            TextInput("New password", new, { new = it; error = null; done = false }, type = KeyboardType.Password, secret = true, help = "At least 10 characters.")
            TextInput("Repeat the new password", again, { again = it; error = null }, type = KeyboardType.Password, secret = true)
            error?.let { NoticeBox(it, Tone.Danger) }
            if (done) NoticeBox("Your password was changed.", Tone.Ok)
            BigButton("Change password", {
                error = when {
                    present.isEmpty() -> "Enter your present password."
                    new.length < 10 -> "The new password needs at least 10 characters."
                    new != again -> "The two new passwords are not the same."
                    new == present -> "Choose a password you do not use now."
                    else -> null
                }
                if (error == null) scope.launch {
                    busy = true
                    try {
                        session.repository.changePassword(present, new)
                        present = ""; new = ""; again = ""; done = true
                    } catch (e: CancellationException) { throw e } catch (e: Exception) { error = saying(e) } finally { busy = false }
                }
            }, Modifier.fillMaxWidth(), icon = R.drawable.ic_key, busy = busy)
        }
    }
}

@Composable
private fun TwoStepCard() {
    val session = LocalSession.current
    val api = session.repository.api
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var on by remember { mutableStateOf(session.me.twoStep) }
    var setup by remember { mutableStateOf<JsonObject?>(null) }
    var code by remember { mutableStateOf("") }
    var asking by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    fun run(work: suspend () -> Unit) = scope.launch {
        busy = true
        error = null
        try { work() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = saying(e) } finally { busy = false }
    }
    CardBox {
        SectionTitle("Two-step sign-in")
        Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            val start = setup
            when {
                on -> {
                    NoticeBox("It is on. Each sign-in asks for your password and a code from your authenticator app.", Tone.Ok)
                    if (!asking) BigButton("Move to a new phone", { asking = true }, Modifier.fillMaxWidth(), ButtonKind.Secondary, R.drawable.ic_phone)
                    else {
                        Text("Turn it off only to move to a new phone, then set it up again at once.", color = palette.muted, style = MaterialTheme.typography.bodyMedium)
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            BigButton("Keep it on", { asking = false }, Modifier.weight(1f), ButtonKind.Secondary)
                            BigButton("Turn it off", { run { api.factors().forEach { api.removeFactor(it.str("id")!!) }; on = false; asking = false; api.renew(); session.repository.accountChanged() } }, Modifier.weight(1f), ButtonKind.Danger, busy = busy)
                        }
                    }
                }
                start == null -> {
                    Text("It is off. Your password alone opens your account and your decisions. You need an authenticator app, for example Google Authenticator.", color = palette.muted, style = MaterialTheme.typography.bodyMedium)
                    BigButton("Set up two-step sign-in", { run { setup = api.enrol() } }, Modifier.fillMaxWidth(), icon = R.drawable.ic_lock, busy = busy)
                }
                else -> {
                    val totp = start.obj("totp")
                    Text("1. Add Luxurycon to your authenticator app.", style = MaterialTheme.typography.titleSmall)
                    BigButton("Open the authenticator app", { if (totp?.str("uri")?.let { context.browse(it) } != true) error = "No authenticator app was found. Install one, or enter the key below in the app of another phone." }, Modifier.fillMaxWidth(), ButtonKind.Secondary, R.drawable.ic_external)
                    Text("Or enter this key by hand:", color = palette.muted, style = MaterialTheme.typography.bodySmall)
                    SelectionContainer { Text(totp?.str("secret").orEmpty().chunked(4).joinToString(" "), style = MaterialTheme.typography.titleMedium) }
                    Text("2. Enter the 6 digits it shows.", style = MaterialTheme.typography.titleSmall)
                    TextInput("Code", code, { code = it.take(7); error = null }, type = KeyboardType.Number)
                    BigButton("Turn on", {
                        val digits = code.filter(Char::isDigit)
                        if (digits.length != 6) error = "Enter all 6 digits." else run { api.verifyCode(start.str("id")!!, digits); on = true; setup = null; code = ""; session.repository.accountChanged() }
                    }, Modifier.fillMaxWidth(), busy = busy)
                }
            }
            error?.let { NoticeBox(it, Tone.Danger) }
            Spacer(Modifier.size(0.dp))
        }
    }
}
