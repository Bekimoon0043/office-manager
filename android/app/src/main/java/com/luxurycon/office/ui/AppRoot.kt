package com.luxurycon.office.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.luxurycon.office.R
import com.luxurycon.office.data.CodeNeeded
import com.luxurycon.office.data.Me
import com.luxurycon.office.data.NoAccess
import com.luxurycon.office.data.OfflineException
import com.luxurycon.office.data.Repository
import com.luxurycon.office.domain.Area
import com.luxurycon.office.domain.Page
import com.luxurycon.office.domain.rolesOf
import com.luxurycon.office.ui.components.LocalSession
import com.luxurycon.office.ui.components.Message
import com.luxurycon.office.ui.components.Session
import com.luxurycon.office.ui.screens.AccountScreen
import com.luxurycon.office.ui.screens.AreaScreen
import com.luxurycon.office.ui.screens.DecisionScreen
import com.luxurycon.office.ui.screens.DecisionsScreen
import com.luxurycon.office.ui.screens.DocumentScreen
import com.luxurycon.office.ui.screens.DocumentsScreen
import com.luxurycon.office.ui.screens.HomeScreen
import com.luxurycon.office.ui.screens.InboxScreen
import com.luxurycon.office.ui.screens.LogScreen
import com.luxurycon.office.ui.screens.MoreScreen
import com.luxurycon.office.ui.screens.NewLogScreen
import com.luxurycon.office.ui.screens.NewTaskScreen
import com.luxurycon.office.ui.screens.Opening
import com.luxurycon.office.ui.screens.PeopleScreen
import com.luxurycon.office.ui.screens.PersonScreen
import com.luxurycon.office.ui.screens.ProjectScreen
import com.luxurycon.office.ui.screens.ProjectsScreen
import com.luxurycon.office.ui.screens.ReportsScreen
import com.luxurycon.office.ui.screens.SignInScreen
import com.luxurycon.office.ui.screens.TaskScreen
import com.luxurycon.office.ui.screens.TasksScreen
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

sealed interface Gate {
    data object Opening : Gate
    data object SignedOut : Gate
    data object Code : Gate
    data class Closed(val title: String, val text: String, val offline: Boolean = false) : Gate
    data class Open(val me: Me) : Gate
}

/** Whether the platform is open, and for whom. */
class RootModel(private val repository: Repository) : ViewModel() {
    private val state = MutableStateFlow<Gate>(Gate.Opening)
    val gate: StateFlow<Gate> = state
    private var job: Job? = null

    init {
        viewModelScope.launch {
            repository.api.session.map { it?.userId }.distinctUntilChanged().collect { user ->
                repository.forget()
                if (user == null) { job?.cancel(); state.value = Gate.SignedOut } else enter()
            }
        }
        viewModelScope.launch { repository.changes.collect { repository.forget(); if (state.value is Gate.Open) enter(quiet = true) } }
    }

    fun enter(quiet: Boolean = false) {
        if (!quiet) state.value = Gate.Opening
        job?.cancel()
        job = viewModelScope.launch {
            val next = try {
                Gate.Open(repository.me())
            } catch (e: CancellationException) {
                throw e
            } catch (_: CodeNeeded) {
                Gate.Code
            } catch (_: NoAccess) {
                Gate.Closed("Your account is not active", "Ask management or the platform operator to activate it.")
            } catch (e: OfflineException) {
                if (quiet) return@launch else Gate.Closed("You are offline", e.message!!, offline = true)
            } catch (e: Exception) {
                if (quiet) return@launch else Gate.Closed("The platform did not open", e.message ?: "Try again.")
            }
            if (repository.api.session.value != null) state.value = next
        }
    }

    fun signOut() { viewModelScope.launch { repository.api.signOut() } }
}

fun Context.browse(address: String): Boolean = runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess

@Composable
fun AppRoot(repository: Repository) {
    val root: RootModel = viewModel(factory = viewModelFactory { initializer { RootModel(repository) } })
    val gate by root.gate.collectAsStateWithLifecycle()
    if (!repository.config.ready) return Notice { Message("The app is not set up", "It was built without the address of the platform. Ask for a new build.", R.drawable.ic_warning) }
    when (val g = gate) {
        Gate.Opening -> Opening()
        Gate.SignedOut -> SignInScreen(repository, code = false, entered = {}, signOut = root::signOut)
        Gate.Code -> SignInScreen(repository, code = true, entered = { root.enter() }, signOut = root::signOut)
        is Gate.Closed -> Notice {
            Message(g.title, g.text, if (g.offline) R.drawable.ic_offline else R.drawable.ic_lock, "Try again") { root.enter() }
            com.luxurycon.office.ui.components.TextLink("Sign out", root::signOut)
        }
        is Gate.Open -> key(g.me.id) { Shell(g.me, repository, root::signOut) }
    }
}

@Composable
private fun Notice(content: @Composable () -> Unit) = Column(Modifier.fillMaxSize().background(palette.ground)) {
    // the signs of the status bar are always light
    Spacer(Modifier.fillMaxWidth().background(Chrome.base).statusBarsPadding())
    Box(Modifier.weight(1f).fillMaxWidth().navigationBarsPadding(), Alignment.Center) { Column(Modifier.verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) { content() } }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Shell(me: Me, repository: Repository, signOut: () -> Unit) {
    val nav = rememberNavController()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val bar = remember { SnackbarHostState() }
    val roles = remember(me) { rolesOf(me) }
    var chosen by rememberSaveable { mutableStateOf<String?>(null) }
    val role = roles.firstOrNull { it.code == chosen } ?: roles.first()
    fun say(text: String) { scope.launch { bar.currentSnackbarData?.dismiss(); bar.showSnackbar(text) } }
    val session = remember(me, role) {
        Session(
            me, role, repository,
            go = { to ->
                // another record of the same kind gets its own page; a second touch on the same one does not
                val id = nav.currentBackStackEntry?.arguments?.getString("id")
                nav.navigate(to) { launchSingleTop = id == null || to.endsWith("/$id") }
            },
            back = { if (nav.previousBackStackEntry != null) nav.popBackStack() },
            openWeb = { if (!context.browse(repository.config.web + it)) say("No browser was found on this phone.") }, say = ::say, roles = roles, workAs = { chosen = it.code },
        )
    }
    val entry by nav.currentBackStackEntryAsState()
    val here = entry?.destination?.route?.substringBefore("?") ?: Page.Home.route
    val ime = WindowInsets.ime
    val density = LocalDensity.current
    val typing by remember(ime, density) { derivedStateOf { ime.getBottom(density) > 0 } }
    val tabbed = here in MAIN && !typing

    CompositionLocalProvider(LocalSession provides session) {
        Column(Modifier.fillMaxSize().background(palette.ground).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)).imePadding()) {
            Box(Modifier.weight(1f).then(if (tabbed) Modifier.consumeWindowInsets(WindowInsets.navigationBars) else Modifier)) {
                NavHost(
                    nav, "home", Modifier.fillMaxSize(),
                    enterTransition = { fadeIn(tween(180)) }, exitTransition = { fadeOut(tween(120)) }, popEnterTransition = { fadeIn(tween(180)) }, popExitTransition = { fadeOut(tween(120)) },
                ) {
                    composable("home") { HomeScreen() }
                    composable("more") { MoreScreen(signOut) }
                    composable("tasks?view={view}", listOf(navArgument("view") { nullable = true })) { TasksScreen(it.arguments?.getString("view")) }
                    composable("decisions") { DecisionsScreen() }
                    composable("projects") { ProjectsScreen() }
                    composable("reports") { ReportsScreen() }
                    composable("people?add={add}", listOf(navArgument("add") { type = NavType.BoolType; defaultValue = false })) { PeopleScreen(it.arguments?.getBoolean("add") == true) }
                    composable("documents") { DocumentsScreen() }
                    Area.entries.forEach { area -> composable("area/${area.route}") { AreaScreen(area) } }
                    composable("inbox") { InboxScreen() }
                    composable("account") { AccountScreen(signOut) }
                    listOf<Pair<String, @Composable (String) -> Unit>>(
                        "task" to { TaskScreen(it) }, "decision" to { DecisionScreen(it) }, "project" to { ProjectScreen(it) }, "document" to { DocumentScreen(it) }, "log" to { LogScreen(it) }, "person" to { PersonScreen(it) },
                    ).forEach { (route, page) ->
                        composable(
                            "$route/{id}", enterTransition = { slideIntoContainer(SlideDirection.Start, tween(240)) + fadeIn(tween(240)) }, popExitTransition = { slideOutOfContainer(SlideDirection.End, tween(220)) + fadeOut(tween(220)) },
                        ) { page(it.arguments?.getString("id").orEmpty()) }
                    }
                    composable("create/task?mode={mode}&project={project}", listOf(navArgument("mode") { nullable = true }, navArgument("project") { nullable = true })) {
                        NewTaskScreen(it.arguments?.getString("mode") ?: "request", it.arguments?.getString("project"))
                    }
                    composable("create/log?project={project}&process={process}", listOf(navArgument("project") { nullable = true }, navArgument("process") { nullable = true })) {
                        NewLogScreen(it.arguments?.getString("project"), it.arguments?.getString("process"))
                    }
                }
                SnackbarHost(bar, Modifier.align(Alignment.BottomCenter).navigationBarsPadding())
            }
            if (tabbed) BottomBar(role.tabs, here) { page ->
                when (page.route) {
                    here -> Unit
                    Page.Home.route -> nav.popBackStack("home", false)
                    // More always opens its menu, never the page that was last reached through it
                    else -> nav.navigate(page.route) { popUpTo(nav.graph.findStartDestination().id) { saveState = true }; launchSingleTop = true; restoreState = page != Page.More }
                }
            }
        }
    }
}

private val MAIN = Page.entries.map { it.route }.toSet()

@Composable
fun BottomBar(tabs: List<Page>, here: String?, onPick: (Page) -> Unit) {
    HorizontalDivider(color = palette.rule)
    NavigationBar(containerColor = palette.paper, tonalElevation = 0.dp) {
        // a page that is not on the bar was reached through More
        val current = tabs.firstOrNull { it.route == here } ?: Page.More
        tabs.forEach { page ->
            NavigationBarItem(
                page == current, { onPick(page) }, { Icon(painterResource(page.icon), null, Modifier.size(24.dp)) }, label = { Text(page.label, style = MaterialTheme.typography.labelMedium, maxLines = 1) },
                colors = NavigationBarItemDefaults.colors(palette.onBrand, palette.brand, palette.brand, palette.muted, palette.muted),
            )
        }
    }
}
