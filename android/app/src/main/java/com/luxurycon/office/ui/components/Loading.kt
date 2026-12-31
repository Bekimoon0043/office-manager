package com.luxurycon.office.ui.components

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.luxurycon.office.R
import com.luxurycon.office.data.ApiException
import com.luxurycon.office.data.Me
import com.luxurycon.office.data.OfflineException
import com.luxurycon.office.data.Repository
import com.luxurycon.office.domain.RoleProfile
import com.luxurycon.office.domain.Tone
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** What every page needs: who is signed in, the platform, and where to go. */
class Session(
    val me: Me, val role: RoleProfile, val repository: Repository, val go: (String) -> Unit, val back: () -> Unit, val openWeb: (String) -> Unit, val say: (String) -> Unit,
    val roles: List<RoleProfile> = listOf(role), val workAs: (RoleProfile) -> Unit = {},
)

val LocalSession = staticCompositionLocalOf<Session> { error("No session") }

/** Ready says that the page was read, also when the answer is that nothing exists. */
data class Loaded<T>(val data: T? = null, val ready: Boolean = false, val error: String? = null, val offline: Boolean = false, val refreshing: Boolean = false)

/** Reads one page, keeps it over a rotation, and reads again after anything was recorded. */
class PageModel<T>(private val changes: Repository, private val read: suspend () -> T) : ViewModel() {
    private val state = MutableStateFlow(Loaded<T>())
    val page: StateFlow<Loaded<T>> = state
    private var job: Job? = null
    private var readAt = 0L
    private var shown = false
    private var stale = false

    init {
        refresh()
        viewModelScope.launch { changes.changes.collect { if (shown) refresh() else stale = true } }
    }

    fun refresh() {
        job?.cancel()
        stale = false
        job = viewModelScope.launch {
            state.update { it.copy(refreshing = true) }
            try {
                val data = read()
                ensureActive()
                readAt = System.currentTimeMillis()
                state.value = Loaded(data, ready = true)
            } catch (e: CancellationException) {
                throw e
            } catch (e: OfflineException) {
                state.update { it.copy(error = e.message, offline = true, refreshing = false) }
            } catch (e: ApiException) {
                state.update { it.copy(error = e.message, offline = false, refreshing = false) }
            } catch (e: Exception) {
                state.update { it.copy(error = "This page could not be read. Try again.", offline = false, refreshing = false) }
            }
        }
    }

    /** Coming back to a page shows what is true now: after a while, after a change made elsewhere, or after a failed reading. */
    fun resumed() {
        shown = true
        if (stale || (state.value.error != null && !state.value.refreshing) || (readAt > 0 && System.currentTimeMillis() - readAt > 45_000)) refresh()
    }

    fun paused() { shown = false }
}

@Composable
fun <T> rememberPage(key: String, read: suspend Repository.() -> T): PageModel<T> {
    val session = LocalSession.current
    val model: PageModel<T> = viewModel(key = "${session.me.id}:$key", factory = viewModelFactory { initializer { PageModel(session.repository) { session.repository.read() } } })
    LifecycleResumeEffect(model) { model.resumed(); onPauseOrDispose { model.paused() } }
    return model
}

/** A scrolling page: its shape while it loads, a plain message when it fails, and pull to refresh. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun <T> PageList(model: PageModel<T>, modifier: Modifier = Modifier, bottom: Int = 24, content: LazyListScope.(T) -> Unit) {
    val page by model.page.collectAsStateWithLifecycle()
    PullToRefreshBox(page.refreshing && page.ready, model::refresh, modifier.fillMaxSize()) {
        when {
            page.ready -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp, 14.dp, 16.dp, bottom.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                page.error?.let { item(key = "old") { NoticeBox("$it You see what was read before.", Tone.Warn) } }
                @Suppress("UNCHECKED_CAST") content(page.data as T)
                item(key = "page-end") { Spacer(Modifier.navigationBarsPadding()) }
            }
            page.error != null && !page.refreshing -> LazyColumn(Modifier.fillMaxSize()) {
                item { Box(Modifier.padding(top = 60.dp)) { Message(if (page.offline) "You are offline" else "This did not work", page.error!!, if (page.offline) R.drawable.ic_offline else R.drawable.ic_warning, "Try again", model::refresh) } }
            }
            else -> LazyColumn(Modifier.fillMaxSize()) { item { Skeleton() } }
        }
    }
}

@Composable
fun <T> loaded(model: PageModel<T>): T? { val page by model.page.collectAsStateWithLifecycle(); return page.data }
