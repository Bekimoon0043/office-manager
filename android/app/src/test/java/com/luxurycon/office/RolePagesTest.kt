package com.luxurycon.office

import android.os.Looper
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import com.github.takahirom.roborazzi.captureRoboImage
import com.luxurycon.office.data.ApiConfig
import com.luxurycon.office.data.Repository
import com.luxurycon.office.data.Session
import com.luxurycon.office.data.SessionStore
import com.luxurycon.office.data.SupabaseApi
import com.luxurycon.office.ui.AppRoot
import com.luxurycon.office.ui.theme.LuxuryTheme
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URI
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestDispatcher
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Signs in as each role on the local stand-in (npm run dev:local) and opens its pages.
 * Without the stand-in these tests are skipped. Pictures: ./gradlew recordRoborazziDebug, in app/build/pages.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], application = android.app.Application::class, qualifiers = "w393dp-h852dp-xhdpi")
@OptIn(ExperimentalTestApi::class, ExperimentalCoroutinesApi::class)
abstract class OnTheStack(dispatcher: TestDispatcher) {
    @get:Rule val rule = createComposeRule(dispatcher)
    protected lateinit var config: ApiConfig

    protected class Memory : SessionStore {
        var kept: Session? = null
        override fun read() = kept
        override fun write(session: Session?) { kept = session }
    }

    @Before
    fun stack() {
        val file = File("../../tests/local-stack/.env.stack")
        assumeTrue("the local stand-in was never started", file.exists())
        val env = file.readLines().filter { "=" in it }.associate { it.substringBefore("=") to it.substringAfter("=").trim() }
        config = ApiConfig(env.getValue("NEXT_PUBLIC_SUPABASE_URL"), env.getValue("NEXT_PUBLIC_SUPABASE_ANON_KEY"), "http://127.0.0.1:3100")
        val address = URI(config.url)
        assumeTrue("the local stand-in is not running", runCatching { Socket().use { it.connect(InetSocketAddress(address.host, address.port), 1000) } }.isSuccess)
    }

    protected fun wait(what: String, seconds: Int = 30, done: () -> Boolean) {
        val end = System.currentTimeMillis() + seconds * 1000
        while (System.currentTimeMillis() < end) {
            shadowOf(Looper.getMainLooper()).idle()
            rule.mainClock.advanceTimeBy(100)
            if (runCatching(done).getOrDefault(false)) return
            Thread.sleep(25)
        }
        picture("failed-${what.filter(Char::isLetterOrDigit)}")
        throw AssertionError("Waited for: $what")
    }

    protected fun shows(text: String) = rule.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty()
    protected fun see(text: String) = wait(text) { shows(text) }
    protected fun tap(text: String, last: Boolean = false): SemanticsNodeInteraction {
        see(text)
        val all = rule.onAllNodesWithText(text)
        return all[if (last) all.fetchSemanticsNodes().size - 1 else 0].also { it.performClick() }
    }
    protected fun settle() { repeat(25) { shadowOf(Looper.getMainLooper()).idle(); rule.mainClock.advanceTimeBy(100); Thread.sleep(20) } }
    protected fun picture(name: String) { settle(); rule.onAllNodes(isRoot()).let { it[it.fetchSemanticsNodes().size - 1] }.captureRoboImage("build/pages/$name.png") }

    protected fun open(who: String, dark: Boolean = false) {
        val repository = Repository(SupabaseApi(config, Memory()), config)
        rule.setContent { LuxuryTheme(dark) { AppRoot(repository) } }
        see("Forgot your password?")
        val fields = rule.onAllNodes(hasSetTextAction())
        fields[0].performTextInput("$who@example.test")
        fields[1].performTextInput(if (who == "dev") System.getenv("DEV_PASSWORD") ?: "local-stack-only-1" else "local-stack-only-1")
        rule.onAllNodesWithText("Sign in").let { it[it.fetchSemanticsNodes().size - 1] }.performScrollTo().performClick()
        wait("the home page of $who") { shows("Good ") && rule.onAllNodes(hasText("For you")).fetchSemanticsNodes().isNotEmpty() }
    }

}

@OptIn(ExperimentalCoroutinesApi::class)
class RolePagesTest : OnTheStack(UnconfinedTestDispatcher()) {
    /** Every tab of the bottom bar opens and reads without an error. */
    private fun walk(who: String, vararg tabs: Pair<String, String>) {
        open(who)
        picture("$who-0-home")
        tabs.forEachIndexed { i, (tab, expected) ->
            tap(tab, last = true)
            wait("$expected on $tab of $who") { shows(expected) }
            settle()
            assertTrue("$tab of $who failed to load", !shows("This did not work") && !shows("could not be read") && !shows("You are offline"))
            picture("$who-${i + 1}-${tab.lowercase()}")
        }
    }

    @Test fun signIn() {
        val repository = Repository(SupabaseApi(config, Memory()), config)
        rule.setContent { LuxuryTheme { AppRoot(repository) } }
        see("Forgot your password?")
        picture("sign-in")
        rule.onAllNodes(hasSetTextAction()).let { it[0].performTextInput("pm@example.test"); it[1].performTextInput("not the password") }
        rule.onAllNodesWithText("Sign in").let { it[it.fetchSemanticsNodes().size - 1] }.performScrollTo().performClick()
        see("The email address or password is not correct.")
    }

    @Test fun management() = walk("burook", "Decisions" to "For you (", "Projects" to "Running", "People" to "Management", "More" to "All pages")
    @Test fun operator() = walk("ops", "People" to "Management", "Tasks" to "Mine", "Office" to "People and office", "More" to "Sign out")
    @Test fun lead() = walk("lead", "Tasks" to "Team", "Projects" to "Running", "Reports" to "Write today's log")
    @Test fun projectOwner() = walk("pm", "Projects" to "Running", "Tasks" to "Mine", "Reports" to "Write today's log")
    @Test fun engineer() = walk("eng", "Tasks" to "Mine", "Projects" to "Running", "Quality" to "Inspections and defects")
    @Test fun reviewer() = walk("rev", "Decisions" to "For you (", "Quality" to "Inspections and defects", "Documents" to "Newest")
    @Test fun accountant() = walk("acc", "Buying" to "From the need", "Contracts" to "Deadlines, notices", "Tasks" to "Mine")
    @Test fun buyer() = walk("buy", "Buying" to "From the need", "Stock" to "Receive, check", "Tasks" to "Mine")
    @Test fun storekeeper() = walk("keep", "Stock" to "Receive, check", "Buying" to "From the need", "Tasks" to "Mine")
    @Test fun processor() = walk("proc", "Renewals" to "Licences, permits", "Tasks" to "Mine", "Buying" to "From the need")
    @Test fun documentController() = walk("doc", "Documents" to "Newest", "Tasks" to "Mine", "Renewals" to "Licences, permits")
    @Test fun signatory() = walk("sign", "Decisions" to "For you (", "Contracts" to "Deadlines, notices", "Documents" to "Newest")
    @Test fun employee() = walk("emp", "Tasks" to "Mine", "Reports" to "Write today's log", "Documents" to "Newest")

    @Test @Config(qualifiers = "w393dp-h2600dp-xhdpi") fun managementWhole() { open("burook"); picture("tall-burook") }
    @Test @Config(qualifiers = "w393dp-h2600dp-xhdpi") fun storekeeperWhole() { open("keep"); picture("tall-keep") }
    @Test @Config(qualifiers = "w393dp-h2600dp-xhdpi") fun operatorWhole() { open("ops"); picture("tall-ops") }
    @Test fun dark() { open("pm", dark = true); picture("dark-pm") }

    @Test @Config(qualifiers = "w393dp-h1700dp-xhdpi") fun records() {
        open("burook")
        tap("Projects", last = true); see("One floor is ten percent")
        rule.onAllNodesWithText("Sample fountain", substring = true).let { it[it.fetchSemanticsNodes().size - 1] }.performClick()
        see("About the project"); picture("record-project")
        rule.onNodeWithContentDescription("Back").performClick()
        tap("People", last = true); see("Sample")
        rule.onAllNodesWithText("Sample", substring = true)[0].performClick()
        see("Change sign-in email"); picture("record-person")
        tap("Change role"); wait("the role form") { rule.onAllNodes(hasContentDescription("New role", substring = true)).fetchSemanticsNodes().isNotEmpty() }; picture("form-role")
        tap("Cancel"); wait("the closed form") { !shows("It replaces their present") }
    }

    @Test @Config(qualifiers = "w393dp-h1700dp-xhdpi") fun account() {
        open("emp")
        tap("More", last = true); see("Password and two-step sign-in"); tap("Password and two-step sign-in")
        see("Repeat the new password"); picture("account")
    }
}

/** Answers are handled on the main thread, as on a phone: a page can only be changed there. */
@OptIn(ExperimentalCoroutinesApi::class)
class WritingTest : OnTheStack(StandardTestDispatcher()) {
    /** A reminder is written, opened and finished: reading, writing and the reload after it work together. */
    @Test @Config(qualifiers = "w393dp-h1700dp-xhdpi") fun reminder() {
        open("emp")
        tap("New reminder"); see("Save reminder")
        val title = "Phone test ${System.currentTimeMillis()}"
        rule.onAllNodes(hasSetTextAction())[0].performTextInput(title)
        tap("Tomorrow 17:00"); picture("form-reminder")
        tap("Save reminder")
        see("Mark done"); picture("record-task")
        tap("Mark done")
        wait("the finished reminder") { shows("Closed") }
    }
}
