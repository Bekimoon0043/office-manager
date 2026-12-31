package com.luxurycon.office.ui.components

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.DrawableRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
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
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.LocalPinnableContainer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.luxurycon.office.R
import com.luxurycon.office.data.ApiException
import com.luxurycon.office.data.Choice
import com.luxurycon.office.data.CommandResult
import com.luxurycon.office.data.Directory
import com.luxurycon.office.data.OfflineException
import com.luxurycon.office.data.PickedFile
import com.luxurycon.office.data.Repository
import com.luxurycon.office.data.json
import com.luxurycon.office.data.showDate
import com.luxurycon.office.data.showMoment
import com.luxurycon.office.data.str
import com.luxurycon.office.data.toIso
import com.luxurycon.office.data.today
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.ui.theme.palette
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject

enum class Kind { Text, Long, Number, Email, Choose, Person, Division, Moment, Day, Check, Files }

/** One question of a form, sent as payload[name]. */
data class Field(
    val name: String, val label: String, val kind: Kind = Kind.Text, val required: Boolean = false, val help: String? = null, val choices: List<Choice> = emptyList(), val initial: String = "",
    /** put the answer under payload[into][name] */
    val into: String? = null, val scale: Double = 1.0, val without: Set<String> = emptySet(),
    val onlyIf: Pair<String, String>? = null,
)

/** Where the files of a form are filed as evidence. */
data class Filing(val classes: List<Choice>, val project: String?, val process: String?, val prefix: String)

/** Something a person can do with a record. It becomes a button, and a sheet with its questions. */
data class Act(
    val label: String, val operation: String, val base: JsonObject, val fields: List<Field> = emptyList(), val kind: ButtonKind = ButtonKind.Secondary, @DrawableRes val icon: Int? = null,
    val text: String? = null, val filing: Filing? = null, val done: String? = null, val ask: Boolean = false, val onDone: ((JsonObject) -> Unit)? = null,
)

/** The same act on the same record, also after the record has a newer version. */
private val Act.who get() = "$operation:$label:${base - "expected_version"}"

/** What an act holds beyond a rotation: its files, and the command it sends. */
private class FormModel : ViewModel() {
    val files = mutableStateListOf<PickedFile>()
    // files that are already stored are not sent again when the form is corrected
    val stored = mutableMapOf<PickedFile, Pair<String, String>>()
    var busy by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    var done by mutableStateOf<JsonObject?>(null)
    private var id = ""
    private var sent = ""

    fun send(repository: Repository, operation: String, content: suspend () -> JsonObject) {
        if (busy) return
        busy = true
        error = null
        viewModelScope.launch {
            try {
                val body = content()
                // the same content after a broken connection repeats the same command, it never acts twice
                if (sent != body.toString()) { id = UUID.randomUUID().toString(); sent = body.toString() }
                when (val r = withContext(NonCancellable) { repository.command(operation, body, id) }) {
                    is CommandResult.Done -> { sent = ""; done = r.data }
                    is CommandResult.Refused -> { sent = ""; error = r.message }
                    is CommandResult.Unknown -> error = r.message
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = if (e is ApiException || e is OfflineException) e.message else "This could not be sent. Try again."
            } finally {
                busy = false
            }
        }
    }

    fun clear() { files.clear(); stored.clear(); error = null }
}

@Composable
private fun formOf(act: Act): FormModel = viewModel(key = "form:${act.who}") { FormModel() }

/** Keeps a list from dropping the row that an open sheet or a running command belongs to. */
@Composable
private fun KeepRow(on: Boolean) {
    val row = LocalPinnableContainer.current
    if (on) DisposableEffect(row) { val pin = row?.pin(); onDispose { pin?.release() } }
}

private val Answers = mapSaver<SnapshotStateMap<String, String>>({ it.toMap() }, { kept -> mutableStateMapOf<String, String>().apply { kept.forEach { (k, v) -> put(k, v as String) } } })

private val THOUSANDS = Regex("[1-9]\\d{0,2}(,\\d{3})+(\\.\\d+)?")
private fun amount(text: String): Double? = (if (THOUSANDS.matches(text)) text.replace(",", "") else text.replace(",", ".")).toDoubleOrNull()

/** The buttons of a record. An act without questions runs at once; all others open the sheet. */
@Composable
fun ActButton(act: Act, modifier: Modifier = Modifier) {
    val session = LocalSession.current
    val onMessage = session.say
    val haptic = LocalHapticFeedback.current
    val form = formOf(act)
    var open by rememberSaveable(act.who) { mutableStateOf(false) }
    val direct = act.fields.isEmpty() && !act.ask
    if (direct) {
        KeepRow(form.busy)
        LaunchedEffect(form.done, form.error) {
            form.done?.let { r -> form.done = null; haptic.performHapticFeedback(HapticFeedbackType.LongPress); onMessage(r.str("warning") ?: act.done ?: "Done"); act.onDone?.invoke(r) }
            form.error?.let { form.error = null; onMessage(it) }
        }
    }
    BigButton(act.label, { if (direct) form.send(session.repository, act.operation) { act.base } else open = true }, modifier, act.kind, act.icon, direct && form.busy)
    if (open) ActSheet(act, { open = false }, onMessage)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ActSheet(act: Act, onClose: () -> Unit, onMessage: (String) -> Unit) {
    val form = formOf(act)
    val scope = rememberCoroutineScope()
    // the sheet stays while it sends, so that the result is always seen
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = remember(form) { { to: SheetValue -> to != SheetValue.Hidden || !form.busy } })
    val close = { form.clear(); onClose() }
    KeepRow(true)
    ModalBottomSheet(
        { if (form.busy) scope.launch { state.show() } else close() }, sheetState = state, containerColor = palette.paper, contentColor = palette.ink, properties = ModalBottomSheetProperties(shouldDismissOnBackPress = !form.busy),
    ) { ActForm(act, close, onMessage) }
}

@Composable
fun ActForm(act: Act, onClose: () -> Unit, onMessage: (String) -> Unit) {
    val session = LocalSession.current
    val haptic = LocalHapticFeedback.current
    val form = formOf(act)
    val files = form.files
    val values = rememberSaveable(act.who, saver = Answers) { mutableStateMapOf<String, String>().apply { act.fields.forEach { put(it.name, it.initial) } } }
    var filingClass by rememberSaveable { mutableStateOf("") }
    var directory by remember { mutableStateOf<Directory?>(null) }
    LaunchedEffect(Unit) {
        if (act.fields.any { it.kind == Kind.Person || it.kind == Kind.Division }) for (attempt in 1..5) {
            directory = try { session.repository.directory() } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
            if (directory != null) break
            form.error = "The list of names could not be read. Check your internet."
            delay(4000)
        }
    }
    LaunchedEffect(form.done) {
        form.done?.let { r -> form.done = null; haptic.performHapticFeedback(HapticFeedbackType.LongPress); onMessage(r.str("workload_warning") ?: r.str("warning") ?: act.done ?: "Done"); onClose(); act.onDone?.invoke(r) }
    }
    val shown = act.fields.filter { f -> f.onlyIf == null || values[f.onlyIf.first] == f.onlyIf.second }

    fun send() {
        val missing = shown.firstOrNull { it.required && (if (it.kind == Kind.Files) files.isEmpty() else values[it.name].isNullOrBlank()) }
        if (missing != null) { form.error = "${missing.label} is required."; return }
        if (files.isNotEmpty() && filingClass.isBlank()) { form.error = "Choose where the new files are filed."; return }
        val chosen = files.toList()
        val folder = filingClass
        form.send(session.repository, act.operation) {
            val payload = act.base.toMutableMap<String, Any?>()
            shown.filter { it.kind != Kind.Files }.forEach { f ->
                val text = values[f.name].orEmpty().trim()
                val value: Any? = when {
                    f.kind == Kind.Check -> text == "true"
                    text.isEmpty() -> return@forEach
                    f.kind == Kind.Number -> Math.round((amount(text) ?: throw ApiException("${f.label} must be a number.", 400)) * f.scale * 1e6) / 1e6
                    else -> text
                }
                if (f.into == null) payload[f.name] = value
                else payload[f.into] = (payload[f.into] as? Map<*, *>).orEmpty() + (f.name to value)
            }
            if (chosen.isNotEmpty() && act.filing != null) payload["evidence"] = chosen.map { file ->
                val (document, revision) = form.stored[file] ?: session.repository.registerEvidence(file, folder, act.filing.project, act.filing.process, act.filing.prefix).also { form.stored[file] = it }
                mapOf("document_id" to document, "revision_id" to revision)
            }
            json(*payload.toList().toTypedArray())
        }
    }

    Column(Modifier.fillMaxWidth().imePadding().navigationBarsPadding()) {
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(act.label, style = MaterialTheme.typography.headlineSmall)
            act.text?.let { Text(it, color = palette.muted, style = MaterialTheme.typography.bodyMedium) }
            shown.forEach { f ->
                if (f.kind == Kind.Files) FilesField(f, files, act.filing?.classes.orEmpty(), filingClass) { if (it != filingClass) form.stored.clear(); filingClass = it; form.error = null }
                else FieldInput(f, values[f.name].orEmpty(), directory) { values[f.name] = it; form.error = null }
            }
        }
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            form.error?.let { NoticeBox(it, Tone.Danger) }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                BigButton("Cancel", onClose, kind = ButtonKind.Secondary, enabled = !form.busy)
                BigButton(act.label, ::send, Modifier.weight(1f), if (act.kind == ButtonKind.Danger) ButtonKind.Danger else ButtonKind.Primary, busy = form.busy)
            }
        }
    }
}

@Composable
fun fieldColors() = OutlinedTextFieldDefaults.colors(
    unfocusedBorderColor = palette.control, focusedBorderColor = palette.brand, unfocusedContainerColor = palette.paper, focusedContainerColor = palette.paper, disabledTextColor = palette.ink, disabledBorderColor = palette.control,
    disabledLabelColor = palette.muted, disabledContainerColor = palette.paper, disabledTrailingIconColor = palette.muted, disabledSupportingTextColor = palette.muted,
)

@Composable
fun TextInput(
    label: String, value: String, onChange: (String) -> Unit, modifier: Modifier = Modifier, help: String? = null, lines: Int = 1, type: KeyboardType = KeyboardType.Text, secret: Boolean = false, optional: Boolean = false,
) {
    var visible by rememberSaveable { mutableStateOf(false) }
    OutlinedTextField(
        value, onChange, modifier.fillMaxWidth(), label = { Text(if (optional) "$label (optional)" else label) }, supportingText = help?.let { { Text(it) } }, minLines = lines, singleLine = lines == 1, shape = MaterialTheme.shapes.medium, colors = fieldColors(),
        keyboardOptions = KeyboardOptions(keyboardType = type, capitalization = if (type == KeyboardType.Text) KeyboardCapitalization.Sentences else KeyboardCapitalization.None, autoCorrectEnabled = type == KeyboardType.Text),
        visualTransformation = if (secret && !visible) PasswordVisualTransformation() else VisualTransformation.None,
        trailingIcon = if (!secret) null else ({ IconButton({ visible = !visible }) { Icon(painterResource(if (visible) R.drawable.ic_eye_off else R.drawable.ic_eye), if (visible) "Hide" else "Show", Modifier.size(22.dp)) } }),
    )
}

@Composable
fun FieldInput(f: Field, value: String, directory: Directory?, onChange: (String) -> Unit) = when (f.kind) {
    Kind.Text -> TextInput(f.label, value, onChange, help = f.help, optional = !f.required)
    Kind.Email -> TextInput(f.label, value, onChange, help = f.help, type = KeyboardType.Email, optional = !f.required)
    Kind.Long -> TextInput(f.label, value, onChange, help = f.help, lines = 3, optional = !f.required)
    Kind.Number -> TextInput(f.label, value, onChange, help = f.help, type = KeyboardType.Decimal, optional = !f.required)
    Kind.Choose -> ChooseInput(f, value, f.choices, onChange)
    Kind.Person -> ChooseInput(f, value, directory?.people.orEmpty().filter { it.value !in f.without }, onChange)
    Kind.Division -> ChooseInput(f, value, directory?.divisions.orEmpty(), onChange)
    Kind.Moment -> MomentInput(f, value, onChange)
    Kind.Day -> DayInput(f, value, onChange)
    Kind.Check -> Row(Modifier.fillMaxWidth().toggleable(value == "true", role = Role.Checkbox) { onChange(if (it) "true" else "") }.heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
        Checkbox(value == "true", null, Modifier.padding(12.dp))
        Text(f.label, Modifier.padding(start = 2.dp), style = MaterialTheme.typography.bodyLarge)
    }
    Kind.Files -> Unit
}

/** Looks like a text field and opens a picker. */
@Composable
private fun PickBox(label: String, value: String, help: String?, @DrawableRes icon: Int, onClick: () -> Unit) {
    Box {
        OutlinedTextField(value, {}, Modifier.fillMaxWidth().clearAndSetSemantics {}, enabled = false, label = { Text(label) }, supportingText = help?.let { { Text(it) } }, trailingIcon = { Icon(painterResource(icon), null, Modifier.size(20.dp)) }, shape = MaterialTheme.shapes.medium, colors = fieldColors())
        Box(Modifier.matchParentSize().padding(top = 8.dp).clickable(role = Role.Button, onClick = onClick).semantics { contentDescription = listOfNotNull("$label: $value", help).joinToString(". ") })
    }
}

/** Few choices are chips to touch; many open a list that can be searched. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChooseInput(f: Field, value: String, choices: List<Choice>, onChange: (String) -> Unit) {
    val name = if (f.required) f.label else "${f.label} (optional)"
    if (choices.size in 1..4 && f.kind == Kind.Choose) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(name, style = MaterialTheme.typography.titleSmall)
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                choices.forEach { c -> FilterChip(c.value == value, { onChange(if (c.value == value && !f.required) "" else c.value) }, { Text(c.label, Modifier.padding(vertical = 10.dp)) }, shape = MaterialTheme.shapes.medium) }
            }
            f.help?.let { Text(it, color = palette.muted, style = MaterialTheme.typography.bodySmall) }
        }
        return
    }
    var open by remember { mutableStateOf(false) }
    PickBox(name, choices.firstOrNull { it.value == value }?.label ?: "Choose…", f.help, R.drawable.ic_down) { open = true }
    if (open) ModalBottomSheet({ open = false }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = palette.paper) {
        var search by remember { mutableStateOf("") }
        val found = choices.filter { search.isBlank() || it.label.contains(search.trim(), ignoreCase = true) }.distinctBy { it.value }
        Column(Modifier.padding(horizontal = 20.dp).imePadding().navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(f.label, style = MaterialTheme.typography.titleLarge)
            if (choices.size > 8) TextInput("Search", search, { search = it })
            LazyColumn(Modifier.weight(1f, fill = false)) {
                if (!f.required) item { ChoiceRow("None", value.isEmpty()) { onChange(""); open = false } }
                items(found, key = { it.value }) { c -> ChoiceRow(c.label, c.value == value) { onChange(c.value); open = false } }
                if (found.isEmpty()) item { Text("Nothing found.", Modifier.padding(vertical = 20.dp), color = palette.muted) }
            }
        }
    }
}

@Composable
private fun ChoiceRow(text: String, chosen: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 54.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f), style = if (chosen) MaterialTheme.typography.titleMedium else MaterialTheme.typography.bodyLarge)
        if (chosen) Icon(painterResource(R.drawable.ic_check), "Chosen", Modifier.size(22.dp), tint = palette.brand)
    }
}

private fun LocalDate.millis() = atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DayDialog(start: LocalDate, onClose: () -> Unit, onPick: (LocalDate) -> Unit) {
    val state = rememberDatePickerState(start.millis())
    DatePickerDialog(onClose, { TextButton({ state.selectedDateMillis?.let { onPick(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) } }) { Text("Choose") } }, dismissButton = { TextButton(onClose) { Text("Cancel") } }) { DatePicker(state) }
}

/** The usual answers are one touch away; any other moment opens the calendar, then the clock. The value is an ISO moment. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MomentInput(f: Field, value: String, onChange: (String) -> Unit) {
    val at = showDate(value)
    var day by remember { mutableStateOf<LocalDate?>(null) }
    var picking by remember { mutableStateOf(false) }
    fun set(t: LocalDateTime) = onChange(t.toIso())
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        PickBox(if (f.required) f.label else "${f.label} (optional)", if (value.isBlank()) "Choose…" else at, f.help, R.drawable.ic_calendar) { picking = true }
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("Tomorrow 17:00" to 1L, "In 3 days" to 3L, "In a week" to 7L, "In a month" to 30L).forEach { (name, days) ->
                val moment = today().plusDays(days).atTime(17, 0)
                FilterChip(value.isNotBlank() && at == showMoment(moment), { set(moment) }, { Text(name, Modifier.padding(vertical = 8.dp)) }, shape = MaterialTheme.shapes.medium)
            }
        }
    }
    if (picking) DayDialog(today(), { picking = false }) { day = it; picking = false }
    day?.let { chosen ->
        val clock = rememberTimePickerState(17, 0, true)
        AlertDialog({ day = null }, { TextButton({ set(chosen.atTime(clock.hour, clock.minute)); day = null }) { Text("Choose") } }, dismissButton = { TextButton({ day = null }) { Text("Cancel") } }, text = { TimePicker(clock) }, containerColor = palette.paper)
    }
}

@Composable
fun DayInput(f: Field, value: String, onChange: (String) -> Unit) {
    var picking by remember { mutableStateOf(false) }
    PickBox(if (f.required) f.label else "${f.label} (optional)", showDate(value).ifBlank { "Choose…" }, f.help, R.drawable.ic_calendar) { picking = true }
    if (picking) DayDialog(com.luxurycon.office.data.parseDay(value) ?: today(), { picking = false }) { onChange(it.toString()); picking = false }
}

private const val LARGEST = 25L * 1024 * 1024

private fun Context.readPicked(uri: Uri): PickedFile {
    var name = "photo.jpg"
    var size = 0L
    contentResolver.query(uri, null, null, null, null)?.use { c ->
        if (c.moveToFirst()) {
            c.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let { name = c.getString(it) ?: name }
            c.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 }?.let { size = c.getLong(it) }
        }
    }
    if (size > LARGEST) throw ApiException("$name is larger than 25 MB.", 400)
    val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: throw ApiException("$name could not be read.", 400)
    if (bytes.size > LARGEST) throw ApiException("$name is larger than 25 MB.", 400)
    return PickedFile(name, contentResolver.getType(uri) ?: "application/octet-stream", bytes)
}

@Composable
private fun FilesField(f: Field, files: MutableList<PickedFile>, classes: List<Choice>, filingClass: String, onClass: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var problem by remember { mutableStateOf<String?>(null) }
    var photo by rememberSaveable { mutableStateOf<String?>(null) }
    fun add(uris: List<Uri>) = scope.launch {
        problem = null
        uris.forEach { uri -> runCatching { withContext(Dispatchers.IO) { context.readPicked(uri) } }.onSuccess { files += it }.onFailure { problem = (it as? ApiException)?.message ?: "This file could not be read." } }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.GetMultipleContents()) { add(it) }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { taken -> if (taken) photo?.let { add(listOf(Uri.parse(it))) } }
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(f.label, style = MaterialTheme.typography.titleSmall)
        f.help?.let { Text(it, color = palette.muted, style = MaterialTheme.typography.bodySmall) }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            BigButton("Take photo", {
                runCatching {
                    val file = File(File(context.cacheDir, "photos").apply { mkdirs() }, "photo-${System.currentTimeMillis()}.jpg")
                    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
                    photo = uri.toString()
                    camera.launch(uri)
                }.onFailure { problem = "No camera app was found." }
            }, Modifier.weight(1f), ButtonKind.Secondary, R.drawable.ic_camera)
            BigButton("Add file", { pick.launch("*/*") }, Modifier.weight(1f), ButtonKind.Secondary, R.drawable.ic_file)
        }
        files.toList().forEach { file ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(R.drawable.ic_file), null, Modifier.size(18.dp), tint = palette.muted)
                Text(file.name, Modifier.weight(1f).padding(horizontal = 10.dp), style = MaterialTheme.typography.bodyMedium, maxLines = 1)
                IconButton({ files -= file }) { Icon(painterResource(R.drawable.ic_close), "Remove ${file.name}", Modifier.size(20.dp)) }
            }
        }
        problem?.let { NoticeBox(it, Tone.Danger) }
        if (files.isNotEmpty()) ChooseInput(Field("class", "File them under", Kind.Choose, true), filingClass, classes, onClass)
    }
}
