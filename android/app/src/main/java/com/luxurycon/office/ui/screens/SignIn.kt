package com.luxurycon.office.ui.screens

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.data.ApiException
import com.luxurycon.office.data.OfflineException
import com.luxurycon.office.data.Repository
import com.luxurycon.office.data.str
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.ui.browse
import com.luxurycon.office.ui.components.BigButton
import com.luxurycon.office.ui.components.NoticeBox
import com.luxurycon.office.ui.components.TextInput
import com.luxurycon.office.ui.components.TextLink
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
fun Opening() = Box(Modifier.fillMaxSize().background(Chrome.base), Alignment.Center) {
    val glow by rememberInfiniteTransition(label = "open").animateFloat(0.55f, 1f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "open")
    Image(painterResource(R.drawable.emblem), "Luxurycon opens", Modifier.size(104.dp).alpha(glow))
}

fun saying(e: Throwable): String = if (e is ApiException || e is OfflineException) e.message!! else "This did not work. Try again."

/** Password, and the code of the authenticator app for whoever turned two-step sign-in on. */
@Composable
fun SignInScreen(repository: Repository, code: Boolean, entered: () -> Unit, signOut: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var email by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var digits by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun send() {
        if (busy) return
        if (!code && (email.isBlank() || password.isEmpty())) { error = "Enter your email address and password."; return }
        if (code && digits.filter(Char::isDigit).length != 6) { error = "Enter the 6 digits of your authenticator app."; return }
        busy = true
        error = null
        scope.launch {
            try {
                if (code) {
                    val factor = repository.api.factors().firstOrNull { it.str("status") == "verified" }?.str("id") ?: throw ApiException("No authenticator app is set up for this account.", 400)
                    repository.api.verifyCode(factor, digits.filter(Char::isDigit))
                    entered()
                } else repository.api.signIn(email.trim(), password)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = saying(e)
            } finally {
                busy = false
            }
        }
    }

    Box(Modifier.fillMaxSize().background(Chrome.base)) {
        Image(painterResource(R.drawable.hero), null, Modifier.fillMaxWidth().height(420.dp), contentScale = ContentScale.Crop)
        Box(Modifier.fillMaxWidth().height(420.dp).background(Brush.verticalGradient(listOf(Chrome.base.copy(alpha = 0.55f), Chrome.base.copy(alpha = 0.72f), Chrome.base))))
        Column(Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).statusBarsPadding().navigationBarsPadding().padding(horizontal = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Image(painterResource(R.drawable.emblem), null, Modifier.padding(top = 56.dp).size(84.dp))
            Text("Luxurycon", Modifier.padding(top = 14.dp), color = Color.White, style = MaterialTheme.typography.headlineMedium)
            Text("Your work, decisions and projects", Modifier.padding(top = 4.dp, bottom = 32.dp), color = Chrome.gold, style = MaterialTheme.typography.bodyLarge)
            Surface(Modifier.widthIn(max = 460.dp).fillMaxWidth(), RoundedCornerShape(26.dp), palette.paper, palette.ink) {
                Column(Modifier.padding(22.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    Text(if (code) "Enter your code" else "Sign in", style = MaterialTheme.typography.headlineSmall)
                    if (code) {
                        Text("Open your authenticator app and enter the 6 digits it shows for Luxurycon.", color = palette.muted, style = MaterialTheme.typography.bodyMedium)
                        TextInput("Code", digits, { digits = it.take(7); error = null }, type = KeyboardType.Number)
                    } else {
                        TextInput("Email address", email, { email = it; error = null }, type = KeyboardType.Email)
                        TextInput("Password", password, { password = it; error = null }, type = KeyboardType.Password, secret = true)
                    }
                    error?.let { NoticeBox(it, Tone.Danger) }
                    BigButton(if (code) "Continue" else "Sign in", ::send, Modifier.fillMaxWidth(), busy = busy)
                    if (code) TextLink("Use another account", signOut, Modifier.align(Alignment.CenterHorizontally))
                    else TextLink("Forgot your password?", { context.browse(repository.config.web + "/login") }, Modifier.align(Alignment.CenterHorizontally))
                }
            }
            Text("Only for people of Luxurycon. Management or the platform operator gives you access.", Modifier.padding(vertical = 24.dp, horizontal = 16.dp), color = Chrome.muted, style = MaterialTheme.typography.bodySmall)
        }
    }
}
