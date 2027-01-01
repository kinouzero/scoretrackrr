package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONObject

import android.app.Activity
import android.Manifest
import android.content.pm.PackageManager
import android.content.ClipData
import android.content.Intent
import android.provider.MediaStore
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.window.Dialog
import androidx.core.content.FileProvider
import kotlinx.coroutines.*
import java.io.File
import java.util.UUID

import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics

@Composable
private fun PhotoPicker(draft: AvatarDraft) {
    val context = LocalContext.current.applicationContext
    val directory = remember { File(context.cacheDir, "photos") }
    var pending by rememberSaveable { mutableStateOf<String?>(null) }
    val title = tr(R.string.change_photo)
    val choose = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val name = pending ?: return@rememberLauncherForActivityResult
        pending = null
        val file = File(directory, name)
        val uri = result.data?.data ?: result.data?.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
        if (result.resultCode == Activity.RESULT_OK) draft.load("photo") {
            try {
                runInterruptible(Dispatchers.IO) {
                    if (file.length() == 0L) {
                        require(uri != null && uri.scheme == "content")
                        requireNotNull(context.contentResolver.openInputStream(uri)).use { input ->
                            file.outputStream().use { input.copyBounded(it, SOURCE_PHOTO_BYTES) }
                        }
                    }
                    resizedPhoto(file)
                }
            } finally { file.delete() }
        } else file.delete()
    }
    fun launchPicker(withCamera: Boolean) {
        draft.cancel()
        val pick = Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE)
        val file = File(directory, UUID.randomUUID().toString() + ".jpg")
        try {
            check(directory.isDirectory || directory.mkdirs())
            pending = file.name
            if (!withCamera) {
                choose.launch(Intent.createChooser(pick, title))
                return
            }
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
            val camera = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
                .putExtra(MediaStore.EXTRA_OUTPUT, uri)
                .apply { clipData = ClipData.newRawUri(title, uri) }
                .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            choose.launch(Intent.createChooser(pick, title).putExtra(Intent.EXTRA_INITIAL_INTENTS, arrayOf(camera)))
        } catch (e: RuntimeException) {
            pending = null
            file.delete()
            draft.failed(if (e is SecurityException) R.string.photo_permission else R.string.bad_photo)
        }
    }
    // Declaring CAMERA for live scoring also makes ACTION_IMAGE_CAPTURE require that grant.
    val access = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { launchPicker(it) }
    TextButton({
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) launchPicker(false)
        else if (context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) launchPicker(true)
        else access.launch(Manifest.permission.CAMERA)
    }, enabled = pending == null) { Icon(LineIcons.Photo, null); Spacer(Modifier.width(6.dp)); Text(title) }
}

private const val PROFILE_RED = "#e52525"
private val profileColors = listOf("#2563eb", "#ea580c", "#059669", "#7c3aed", "#db2777", "#0891b2",
    "#b32940", "#153e35", PROFILE_RED)
private val playerSymbols = mapOf(
    "initials" to R.string.players_avatar_labels_initials, "sun" to R.string.players_avatar_labels_sun,
    "moon" to R.string.players_avatar_labels_moon, "star" to R.string.players_avatar_labels_star,
    "leaf" to R.string.players_avatar_labels_leaf, "dice" to R.string.players_avatar_labels_dice
)

private fun symbolIcon(symbol: String): ImageVector? = when (symbol) {
    "sun" -> LineIcons.Sun
    "moon" -> LineIcons.Moon
    "star" -> LineIcons.Star
    "leaf" -> LineIcons.Leaf
    "dice" -> LineIcons.Dice
    "flag" -> LineIcons.Flag
    "boules" -> LineIcons.Petanque
    else -> null
}

internal fun profileInitials(name: String): String = name.trim().split(Regex("\\s+")).take(2)
    .joinToString("") { if (it.isEmpty()) "" else String(Character.toChars(it.codePointAt(0))) }
    .uppercase().ifEmpty { "·" }

private val avatarDecoder = Dispatchers.Default.limitedParallelism(2)

@Composable
internal fun ProfileAvatar(name: String, data: String = "", size: Int = 42, symbol: String = "", tint: String = "") {
    val bitmap = key(data) {
        if (data.isEmpty()) null else produceState<ImageBitmap?>(null) {
            value = withContext(avatarDecoder) {
                try {
                    val bytes = Base64.decode(data.substringAfter(','), Base64.DEFAULT)
                    decodePhoto(bytes).asImageBitmap()
                } catch (_: IllegalArgumentException) { null }
            }
        }.value
    }
    val shape = RoundedCornerShape((size * .3f).dp)
    val color = tint.asColor() ?: MaterialTheme.colorScheme.primary
    val icon = symbolIcon(symbol)
    Box(Modifier.size(size.dp).clip(shape).background(MaterialTheme.colorScheme.surfaceContainer)
        .border(1.7.dp, color, shape), contentAlignment = Alignment.Center) {
        when {
            bitmap != null -> Image(bitmap, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            icon != null -> Icon(icon, null, Modifier.size((size * .53f).dp))
            else -> Text(profileInitials(name), fontSize = (size * .34f).sp, fontWeight = FontWeight.Bold,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun PersonIcon(row: JSONObject, size: Int = 42) {
    ProfileAvatar(row.name, row.optString("photo"), size,
        if (row.has("members")) "flag" else row.optString("avatar"), row.optString("color"))
}

internal fun matchingProfiles(rows: List<JSONObject>, search: String,
                              names: Map<String, String> = emptyMap()): List<JSONObject> {
    val term = search.searchKey()
    return if (term.isEmpty()) rows else rows.filter { row ->
        row.name.searchKey().contains(term) || row.optString("email").searchKey().contains(term) ||
            row.strings("members").any { names[it]?.searchKey()?.contains(term) == true }
    }
}

@Composable
internal fun SectionTabs(labels: List<String>, selected: Int, change: (Int) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val scale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    BoxWithConstraints(Modifier.widthIn(max = 680.dp).fillMaxWidth().clip(controlShape)
        .background(colors.surfaceContainer).padding(4.dp)) {
        val target = maxWidth / labels.size
        val scroll = if (target < 124.dp * scale) Modifier.horizontalScroll(rememberScrollState()) else Modifier
        Row(Modifier.fillMaxWidth().selectableGroup().then(scroll)) {
            labels.forEachIndexed { index, label ->
                val active = selected == index
                Box(Modifier.widthIn(min = target).heightIn(min = 48.dp).clip(controlShape)
                    .background(if (active) colors.surface else Color.Transparent)
                    .selectable(active, role = Role.RadioButton) { change(index) }.padding(horizontal = 6.dp),
                    contentAlignment = Alignment.Center) {
                    Text(label, color = if (active) colors.primary else colors.onSurfaceVariant,
                        fontWeight = FontWeight.SemiBold, fontSize = 14.sp, textAlign = TextAlign.Center)
                }
            }
        }
    }
}

@Composable
internal fun DirectoryTabs(selected: Int, change: (Int) -> Unit) {
    SectionTabs(listOf(tr(R.string.players), tr(R.string.teams), tr(R.string.directory_groups)), selected) {
        if (it != selected) change(it)
    }
}

@Composable
internal fun SwipeProfile(modifier: Modifier, enabled: Boolean, remove: () -> Unit, content: @Composable () -> Unit) {
    val state = rememberSwipeToDismissBoxState()
    LaunchedEffect(state.currentValue) {
        if (state.currentValue == SwipeToDismissBoxValue.EndToStart) {
            if (enabled) remove()
            state.reset()
        }
    }
    SwipeToDismissBox(state, modifier = modifier.clip(cardShape), enableDismissFromStartToEnd = false,
        enableDismissFromEndToStart = enabled, backgroundContent = {
            Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.errorContainer)
                .padding(end = 16.dp), contentAlignment = Alignment.CenterEnd) {
                Icon(LineIcons.Trash, null, tint = MaterialTheme.colorScheme.onErrorContainer)
            }
        }) { content() }
}

@Composable
internal fun RosterScreen(store: Engine) {
    var section by rememberSaveable { mutableIntStateOf(0) }
    val teams = section == 1
    var playerSearch by rememberSaveable { mutableStateOf("") }
    var teamSearch by rememberSaveable { mutableStateOf("") }
    val search = if (teams) teamSearch else playerSearch
    var edit by rememberSaveable { mutableStateOf<String?>(null) }
    var remove by rememberSaveable { mutableStateOf<String?>(null) }
    var selected by rememberSaveable { mutableStateOf(listOf<String>()) }
    var multi by rememberSaveable { mutableStateOf(false) }
    var merging by rememberSaveable { mutableStateOf(false) }
    var deleteMany by rememberSaveable { mutableStateOf(false) }
    var draw by rememberSaveable { mutableStateOf(false) }
    fun switch(index: Int) {
        section = index
        merging = false
        multi = false
        selected = emptyList()
    }
    if (section == 2) return FriendsScreen(store, ::switch)
    val people = sortedByName(store.view, "players")
    val all = if (teams) sortedByName(store.view, "teams") else people
    val editing = remember(edit, all) {
        edit?.let { id -> if (id.isEmpty()) JSONObject() else all.firstOrNull { it.id == id } }
    }
    val removing = remember(remove, all) { remove?.let { id -> all.firstOrNull { it.id == id } } }
    if (multi || editing != null || removing != null || draw) BlockDriveEdits(store.drive)
    val names = remember(people) { people.associate { it.id to it.name } }
    val rows = remember(all, search, names) { matchingProfiles(all, search, names) }
    val readableWidth = screenWidth() / LocalDensity.current.fontScale.coerceAtLeast(1f)
    val columns = ((readableWidth.value - 26) / if (teams) 330 else 390).toInt().coerceIn(1, if (teams) 3 else 2)
    val records = remember(store.view, teams) {
        store.view.list(if (teams) "teamStats" else "stats").associateBy { it.id }
    }
    Page {
        item {
            val title = tr(if (teams) R.string.teams else R.string.players)
            val icon = if (teams) LineIcons.Teams else LineIcons.Player
            if (multi) PageHeader(icon, title)
            else PageHeader(icon, title) {
                Primary(tr(if (teams) R.string.teams_add else R.string.add_player), LineIcons.Plus,
                    !teams || people.isNotEmpty()) { edit = "" }
            }
        }
        item { DirectoryTabs(section, ::switch) }
        if (all.isNotEmpty() || (teams && people.size >= 2)) item {
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                FieldLabel(tr(if (teams) R.string.teams_search else R.string.players_search))
                val stacked = readableWidth < if (teams) 560.dp else 360.dp
                val action = @Composable { modifier: Modifier ->
                    if (teams) OutlineButton(tr(R.string.teams_random), LineIcons.Shuffle, modifier,
                        enabled = people.size >= 2) { draw = true }
                    else OutlineButton(tr(if (multi) R.string.players_exit_selection_short else R.string.select),
                        if (multi) LineIcons.Close else LineIcons.Check, modifier) {
                        multi = !multi
                        selected = emptyList()
                    }
                }
                Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
                    Search(search, Modifier.weight(1f), if (teams) R.string.team_or_player_name else R.string.roster_search) {
                        if (teams) teamSearch = it else playerSearch = it
                    }
                    if (!stacked) action(Modifier.heightIn(min = 56.dp))
                }
                if (stacked) action(Modifier.fillMaxWidth())
            }
        }
        if (multi) item {
            Panel {
                SelectionSummary(selected.size) { selected = emptyList() }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    SoftButton(tr(R.string.teams_add), LineIcons.Teams, enabled = selected.size in 1..32) { edit = "" }
                    OutlineButton(tr(R.string.players_distribute_teams_short), LineIcons.Shuffle,
                        enabled = selected.size >= 2) { draw = true }
                    if (selected.size == 2) OutlineButton(tr(R.string.me_merge), LineIcons.Transfer) { merging = true }
                    IconButton({ deleteMany = true }, enabled = selected.isNotEmpty()) {
                        Icon(LineIcons.Trash, tr(R.string.delete), tint = MaterialTheme.colorScheme.error)
                    }
                }
            }
        }
        if (all.isEmpty()) item {
            Panel {
                Section(if (teams) LineIcons.Teams else LineIcons.Player, tr(when {
                    !teams -> R.string.players_empty
                    people.isEmpty() -> R.string.teams_no_players
                    else -> R.string.teams_empty
                }))
            }
        } else if (rows.isEmpty()) item {
            NoResults(tr(if (teams) R.string.teams_no_results else R.string.players_no_results)) {
                if (teams) teamSearch = "" else playerSearch = ""
            }
        } else if (search.isNotBlank()) item { Muted(tr(R.string.profile_count, rows.size)) }
        // Let wrapping team badges measure at their actual width, without an intrinsic pass.
        rows(rows, columns, equalHeight = !teams) { row, modifier ->
            val checked = row.id in selected
            fun choose() { selected = toggleMember(selected, row.id, 256) }
            val change = tr(R.string.score_change, row.name)
            SwipeProfile(modifier, !multi, { remove = row.id }) {
                CardFrame(Modifier.fillMaxSize().clip(cardShape)
                    .semantics { if (!multi) contentDescription = change }
                    .clickable { if (multi) choose() else edit = row.id }) {
                    Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        val members = row.strings("members")
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            PersonIcon(row)
                            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                                Text(row.name, fontSize = 15.sp, lineHeight = 19.sp, fontWeight = FontWeight.Bold)
                                if (!teams && row.id == store.primaryPlayerId) {
                                    Tag(tr(R.string.players_me), MaterialTheme.colorScheme.primary)
                                }
                                if (teams) Text(
                                    pluralStringResource(R.plurals.team_members_count, members.size, members.size),
                                    fontSize = 12.sp, lineHeight = 16.sp, color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                                val record = records[row.id]
                                Text(tr(R.string.stats_played) + " · " + (record?.optInt("played") ?: 0) +
                                    "   " + tr(R.string.won) + " · " + (record?.optInt("wins") ?: 0),
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                            }
                            if (multi) Checkbox(checked, { choose() }, enabled = checked || selected.size < 256)
                            else {
                                IconButton({ remove = row.id }) {
                                    Icon(LineIcons.Trash, tr(R.string.score_delete, row.name), Modifier.size(19.dp),
                                        tint = MaterialTheme.colorScheme.error)
                                }
                            }
                        }
                        if (teams) {
                            HorizontalDivider()
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp),
                                verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                members.mapNotNull { names[it] }.forEach { Tag(it) }
                            }
                            if (members.any { it !in names }) Muted(tr(R.string.team_missing))
                        }
                    }
                }
            }
        }
    }
    removing?.let { row ->
        Confirm(tr(R.string.delete_confirm, row.name), { remove = null }) {
            store.run(if (teams) "deleteTeam" else "deletePlayer", "id" to row.id)
        }
    }
    if (deleteMany) Confirm(tr(R.string.players_delete_many_detail), { deleteMany = false }) {
        store.run("deletePlayers", "members" to selected) { switch(0) }
    }
    editing?.let { row ->
        Editor(store, row, teams || multi, selected, { edit = null }) {
            edit = null
            if (!row.has("id")) {
                if (multi || teams) teamSearch = "" else playerSearch = ""
            }
            if (multi) switch(1)
        }
    }
    if (multi && merging && selected.size == 2) MergePlayers(store, selected, names, { merging = false }) {
        merging = false
        switch(0)
    }
    if (draw) TeamDraw(store, people, selected, { draw = false }) {
        draw = false
        teamSearch = ""
        switch(1)
    }
}

@Composable
internal fun EditorDialog(title: String, saveLabel: String, enabled: Boolean, dismiss: () -> Unit,
                         submit: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.widthIn(max = 570.dp).fillMaxWidth().padding(10.dp).imePadding(), shape = cardShape) {
            Column(Modifier.padding(16.dp), verticalArrangement = spacing) {
                Title(title)
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                    verticalArrangement = spacing, content = content)
                val size = LocalWindowInfo.current.containerSize
                if (size.width > size.height && LocalDensity.current.fontScale <= 1.3f) {
                    Row(horizontalArrangement = spacing) {
                        Box(Modifier.weight(1f)) { Primary(saveLabel, LineIcons.Save, enabled, submit) }
                        OutlineButton(tr(R.string.cancel), LineIcons.Close, Modifier.weight(1f), onClick = dismiss)
                    }
                } else {
                    Primary(saveLabel, LineIcons.Save, enabled, submit)
                    OutlineButton(tr(R.string.cancel), LineIcons.Close, Modifier.fillMaxWidth(), onClick = dismiss)
                }
            }
        }
    }
}

@Composable
private fun EditField(label: String, value: String, email: Boolean = false, next: Boolean = false,
                      change: (String) -> Unit) {
    val focus = LocalFocusManager.current
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        FieldLabel(label)
        OutlinedTextField(value, change, singleLine = true, shape = controlShape,
            modifier = Modifier.fillMaxWidth().semantics { contentDescription = label },
            keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
            keyboardOptions = KeyboardOptions(imeAction = if (next) ImeAction.Next else ImeAction.Done,
                keyboardType = if (email) KeyboardType.Email else KeyboardType.Text))
    }
}

internal fun toggleMember(members: List<String>, id: String, limit: Int): List<String> = when {
    id in members -> members - id
    members.size >= limit -> members
    else -> members + id
}

internal fun teamLineup(members: List<String>, players: Map<String, JSONObject>) =
    members.distinct().mapNotNull(players::get)

@Composable
private fun SelectionSummary(count: Int, clear: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Title(tr(R.string.selection_count, count), Modifier.weight(1f))
        TextButton(clear, enabled = count > 0) { Text(tr(R.string.players_clear_selection)) }
    }
}

@Composable
private fun MemberSearch(players: List<JSONObject>, pageSize: Int, content: @Composable (List<JSONObject>) -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var page by rememberSaveable(query) { mutableIntStateOf(0) }
    val matches = remember(players, query) { matchingProfiles(players, query) }
    val pages = (matches.size + pageSize - 1) / pageSize
    val current = page.coerceAtMost((pages - 1).coerceAtLeast(0))
    val offered = matches.subList(current * pageSize, minOf(matches.size, (current + 1) * pageSize))
    Search(query, Modifier.fillMaxWidth(), R.string.search_by_name) { query = it }
    content(offered)
    if (matches.isEmpty()) Muted(tr(R.string.players_no_results))
    if (pages > 1) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            IconButton({ page = current - 1 }, enabled = current > 0) {
                Icon(LineIcons.ArrowLeft, tr(R.string.previous))
            }
            Text("${current + 1} / $pages")
            IconButton({ page = current + 1 }, enabled = current + 1 < pages) {
                Icon(LineIcons.ArrowRight, tr(R.string.next))
            }
        }
    }
}

@Composable
private fun MemberPicker(players: List<JSONObject>, members: List<String>, limit: Int, toggle: (String) -> Unit) {
    FieldLabel(tr(R.string.teams_members))
    MemberSearch(players, 8) { offered ->
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (person in offered) {
                val checked = person.id in members
                val canChange = checked || members.size < limit
                Row(Modifier.widthIn(max = 220.dp).clip(controlShape)
                    .background(if (checked) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer)
                    .toggleable(checked, enabled = canChange, role = Role.Checkbox) { toggle(person.id) }
                    .padding(end = 11.dp), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked, null, Modifier.padding(12.dp), enabled = canChange)
                    PersonIcon(person, 28)
                    Text(person.name, Modifier.padding(start = 7.dp), maxLines = 2,
                        fontSize = 14.sp, lineHeight = 17.sp, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@Composable
internal fun Editor(store: Engine, row: JSONObject, team: Boolean, initial: List<String>,
                    dismiss: () -> Unit, saved: (String) -> Unit) {
    val players = sortedByName(store.view, "players")
    val id = row.optString("id").ifBlank { null }
    var primary by rememberSaveable(id) { mutableStateOf(!team && id != null && id == store.primaryPlayerId) }
    var name by rememberSaveable { mutableStateOf(row.optString("name")) }
    var email by rememberSaveable { mutableStateOf(row.optString("email")) }
    var color by rememberSaveable { mutableStateOf(row.optString("color").ifBlank { profileColor() }) }
    val key = rememberSaveable { UUID.randomUUID().toString() }
    val draft = remember(key) { store.avatarDraft(key, row) }
    val byId = remember(players, team) { if (team) players.associateBy { it.id } else emptyMap() }
    var members by rememberSaveable {
        val existing = if (row.has("members")) row.strings("members") else initial
        mutableStateOf(teamLineup(existing, byId).map { it.id })
    }
    val ordered = teamLineup(members, byId)
    fun close() {
        if (store.busy || draft.savedId != null) return
        store.releaseAvatar(draft)
        dismiss()
    }
    fun done(result: JSONObject) {
        val savedId = result.optString("savedId")
        if (!team) store.updatePrimaryPlayer(savedId, primary)
        draft.savedId = savedId
    }
    draft.savedId?.let { savedId ->
        LaunchedEffect(savedId) {
            store.releaseAvatar(draft)
            saved(savedId)
        }
        return
    }
    val title = when {
        team && id != null -> R.string.teams_edit_title
        team -> R.string.teams_create_title
        id != null -> R.string.players_edit_title
        else -> R.string.players_create_title
    }
    val saveEnabled = !store.busy && draft.loading == null && name.isNotBlank() && (!team || ordered.size in 1..32)
    EditorDialog(tr(title), tr(if (team) R.string.teams_save else R.string.players_save), saveEnabled, ::close, {
        val args = arrayOf("id" to id, "name" to name, "color" to color)
        if (team) store.run("team", *args, "members" to ordered.map { it.id }, done = ::done)
        else store.run("player", *args, "email" to email, "avatar" to draft.avatar,
            "photo" to draft.photo, done = ::done)
    }) {
        FieldLabel(tr(R.string.players_identity_title).uppercase())
        EditField(tr(if (team) R.string.teams_name else R.string.players_name), name, next = !team) { name = it.take(120) }
        if (team) {
            MemberPicker(players, members, 32) { members = toggleMember(members, it, 32) }
            Muted(tr(R.string.selection_count, members.size))
            if (ordered.isNotEmpty()) OrderRows(ordered, emptyMap()) { members = it }
        } else {
            EditField(tr(R.string.players_email), email, true) {
                val updated = it.take(254)
                if (!email.trim().equals(updated.trim(), ignoreCase = true)) draft.forgetGravatar()
                email = updated
            }
            Muted(tr(R.string.players_email_hint))
            Toggle(tr(R.string.players_primary), primary, enabled = !store.busy) { primary = it }
            Muted(tr(R.string.players_primary_hint))
        }
        HorizontalDivider()
        FieldLabel(tr(R.string.players_appearance_title).uppercase())
        Row(Modifier.fillMaxWidth().clip(controlShape).background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
            ProfileAvatar(name, draft.photo, 56, if (team) "flag" else draft.avatar, color)
            Title(name)
        }
        if (!team) {
            FieldLabel(tr(R.string.players_avatar))
            playerSymbols.entries.chunked(2).forEach { group ->
                Row(horizontalArrangement = spacing) {
                    for ((key, label) in group) {
                        val checked = draft.avatar == key
                        val c = MaterialTheme.colorScheme
                        Row(Modifier.weight(1f).clip(controlShape)
                            .background(if (checked) c.primaryContainer else c.surface)
                            .border(1.dp, if (checked) c.primary else c.outlineVariant, controlShape)
                            .clickable { draft.symbol(key) }
                            .padding(10.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            RadioButton(checked, null)
                            val icon = symbolIcon(key)
                            if (icon == null) FieldLabel("Aa") else Icon(icon, null, Modifier.size(18.dp))
                            Text(tr(label), fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
            PhotoPicker(draft)
            if (android.util.Patterns.EMAIL_ADDRESS.matcher(email.trim()).matches()) {
                OutlineButton(tr(R.string.load_gravatar), LineIcons.Globe, enabled = draft.loading != "gravatar") {
                    val address = email
                    draft.load("gravatar") { runInterruptible(Dispatchers.IO) { loadGravatar(address) } }
                }
                Muted(tr(R.string.gravatar_hint))
            }
            if (draft.loading != null) LinearProgressIndicator(Modifier.fillMaxWidth())
            if (draft.error != 0) Text(tr(draft.error), color = MaterialTheme.colorScheme.error)
            if (draft.photo.isNotBlank()) TextButton({ draft.symbol("initials") }) { Text(tr(R.string.remove_photo)) }
        }
        FieldLabel(tr(R.string.players_color))
        FlowRow {
            profileColors.forEachIndexed { index, value ->
                val ink = value.asColor()!!
                val label = if (value == PROFILE_RED) tr(R.string.players_color) + " · " + tr(R.string.accent_red)
                    else tr(R.string.choose_color, index + 1)
                IconToggleButton(color == value, { color = value }, Modifier.semantics { contentDescription = label }) {
                    Box(Modifier.size(33.dp).clip(CircleShape).background(ink), contentAlignment = Alignment.Center) {
                        if (color == value) Icon(LineIcons.Check, null, tint = if (ink.luminance() > .35f) Color.Black else Color.White)
                    }
                }
            }
        }
        CustomColorPicker(color.asColor() ?: MaterialTheme.colorScheme.primary) { color = it }
        if (store.error.isNotBlank()) Text(store.error, color = MaterialTheme.colorScheme.error)
    }
}

internal fun validDraw(count: Int, size: Int) =
    size in 1..32 && count in 2..256 && count % size == 0 && count / size in 2..32

@Composable
private fun DrawPlayers(players: List<JSONObject>, selected: List<String>, update: (List<String>) -> Unit) {
    val colors = MaterialTheme.colorScheme
    MemberSearch(players, 16) { offered ->
        SelectionSummary(selected.size) { update(emptyList()) }
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val columns = (maxWidth / (152.dp * LocalDensity.current.fontScale)).toInt().coerceIn(1, 4)
            MatchGrid(offered, columns, sameHeight = true) { person ->
                val checked = person.id in selected
                val enabled = checked || selected.size < 256
                Row(Modifier.fillMaxWidth().heightIn(min = 54.dp).clip(controlShape)
                    .background(if (checked) colors.primaryContainer else colors.surfaceContainer)
                    .border(1.dp, if (checked) colors.primary else colors.outlineVariant, controlShape)
                    .toggleable(checked, enabled = enabled, role = Role.Checkbox) {
                        update(toggleMember(selected, person.id, 256))
                    }.padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    PersonIcon(person, 30)
                    Text(person.name, Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold,
                        color = if (checked) colors.onPrimaryContainer else colors.onSurface)
                    Checkbox(checked, null, enabled = enabled)
                }
            }
        }
    }
}

@Composable
private fun DrawTeam(index: Int, name: String, color: String, players: List<JSONObject>, change: (String) -> Unit) {
    val tint = color.asColor() ?: MaterialTheme.colorScheme.primary
    val label = tr(R.string.teams_generated_label, index + 1)
    Surface(Modifier.fillMaxWidth(), shape = cardShape, border = BorderStroke(1.dp, tint.copy(alpha = .4f)),
        color = tint.copy(alpha = .06f), contentColor = MaterialTheme.colorScheme.onSurface) {
        Column(Modifier.padding(12.dp), verticalArrangement = spacing) {
            OutlinedTextField(name, change, singleLine = true, shape = controlShape,
                modifier = Modifier.fillMaxWidth().semantics { contentDescription = label },
                placeholder = { Text(label) }, trailingIcon = { Icon(LineIcons.Edit, null, Modifier.size(18.dp)) },
                leadingIcon = { ProfileAvatar(name, size = 30, symbol = "flag", tint = color) },
                textStyle = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Bold))
            for (player in players) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    PersonIcon(player, 28)
                    Text(player.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                }
            }
        }
    }
}

@Composable
private fun DrawSheet(preview: Boolean, dismiss: () -> Unit, edit: () -> Unit, action: @Composable () -> Unit,
                      content: @Composable (Dp) -> Unit) {
    Dialog(onDismissRequest = { if (preview) edit() else dismiss() },
        properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.widthIn(max = 680.dp).fillMaxWidth().padding(10.dp).imePadding(), shape = cardShape) {
            BoxWithConstraints(Modifier.padding(16.dp)) {
                val scale = LocalDensity.current.fontScale
                val width = maxWidth / scale
                // In landscape with the keyboard open the whole sheet must remain scrollable.
                val short = maxHeight < 320.dp * scale
                val scroll = Modifier.verticalScroll(key(preview, short) { rememberScrollState() })
                Column(if (short) scroll else Modifier, verticalArrangement = spacing) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Title(tr(if (preview) R.string.teams_preview else R.string.teams_draw_title), Modifier.weight(1f))
                        IconButton(dismiss) { Icon(LineIcons.Close, tr(R.string.cancel)) }
                    }
                    val middle = if (short) Modifier else Modifier.weight(1f, fill = false).then(scroll)
                    Column(middle.fillMaxWidth(), verticalArrangement = spacing) { content(width) }
                    action()
                }
            }
        }
    }
}

@Composable
private fun TeamDraw(store: Engine, players: List<JSONObject>, initial: List<String>, dismiss: () -> Unit, saved: () -> Unit) {
    var selected by rememberSaveable { mutableStateOf(initial) }
    var size by rememberSaveable { mutableStateOf("2") }
    val count = size.toIntOrNull() ?: 0
    var groups by rememberSaveable(selected, count) { mutableStateOf(listOf<List<String>>()) }
    val names = rememberSaveable(saver = formSaver) { mutableStateMapOf<String, String>() }
    val people = remember(players) { players.associateBy { it.id } }
    val resources = androidx.compose.ui.platform.LocalResources.current
    val preview = groups.isNotEmpty()
    val allowed = validDraw(selected.size, count)
    val initialHue = rememberSaveable { kotlin.random.Random.nextFloat() }
    fun teamColor(index: Int) = profileColor(initialHue, index)
    fun teamName(index: Int) = names[index.toString()] ?: resources.getString(R.string.teams_generated_name, index + 1)
    fun shuffle() { groups = selected.shuffled().chunked(count) }
    fun edit() { groups = emptyList() }

    DrawSheet(preview, dismiss, ::edit, action = {
        if (preview) {
            Primary(tr(R.string.teams_save_batch), LineIcons.Save,
                !store.busy && groups.indices.none { teamName(it).isBlank() }) {
                val rows = groups.mapIndexed { i, members ->
                    payload("name" to teamName(i), "color" to teamColor(i), "members" to members)
                }
                store.run("createTeams", "groups" to rows) { saved() }
            }
        } else Primary(tr(R.string.teams_draw), LineIcons.Shuffle, allowed, ::shuffle)
    }) { width ->
        if (preview) {
            if (width < 338.dp) {
                SoftButton(tr(R.string.play_attendees), LineIcons.Teams, Modifier.fillMaxWidth(), onClick = ::edit)
                OutlineButton(tr(R.string.shuffle), LineIcons.Shuffle, Modifier.fillMaxWidth(), onClick = ::shuffle)
            } else Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SoftButton(tr(R.string.play_attendees), LineIcons.Teams, Modifier.weight(1.55f), onClick = ::edit)
                OutlineButton(tr(R.string.shuffle), LineIcons.Shuffle, Modifier.weight(1f), onClick = ::shuffle)
            }
            MatchGrid(groups.indices.toList(), if (width >= 520.dp) 2 else 1) { index ->
                DrawTeam(index, teamName(index), teamColor(index), teamLineup(groups[index], people)) {
                    names[index.toString()] = it.take(120)
                }
            }
        } else {
            DrawPlayers(players, selected) { selected = it }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                val label = tr(R.string.teams_team_size)
                Text(label, Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
                Box(Modifier.width(100.dp)) {
                    ChoiceButton(label, size, (1..32).map { it.toString() to it.toString() }) { size = it }
                }
            }
            if (selected.isNotEmpty() && !allowed) Muted(tr(R.string.teams_invalid_distribution))
        }
        if (store.error.isNotBlank()) Text(store.error, color = MaterialTheme.colorScheme.error)
    }
}
