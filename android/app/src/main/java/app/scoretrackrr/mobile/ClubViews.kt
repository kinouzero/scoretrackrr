package app.scoretrackrr.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import org.json.JSONObject

@Composable
internal fun FriendPicker(groups: List<JSONObject>, players: List<JSONObject>, maximum: Int,
                          update: (List<String>) -> Unit) {
    val ids = players.map { it.id }.toSet()
    val eligible = groups.filter { group ->
        group.strings("members").let { it.size <= maximum && ids.containsAll(it) }
    }
    if (eligible.isEmpty()) return
    var expanded by remember { mutableStateOf(false) }
    Box {
        OutlineButton(tr(R.string.club_select), LineIcons.Teams, Modifier.fillMaxWidth()) { expanded = true }
        DropdownMenu(expanded, { expanded = false }) {
            eligible.forEach { group ->
                val lineup = group.strings("members")
                DropdownMenuItem(text = { Text(group.name + " · " + lineup.size) }, onClick = {
                    expanded = false
                    update(lineup)
                })
            }
        }
    }
}

@Composable
internal fun FriendsScreen(store: Engine, close: () -> Unit) {
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var name by rememberSaveable { mutableStateOf("") }
    var members by rememberSaveable { mutableStateOf(emptyList<String>()) }
    var deleting by rememberSaveable { mutableStateOf("") }
    var adding by rememberSaveable { mutableStateOf(false) }
    val groups = store.view.list("friendGroups")
    val players = store.view.list("players")
    val profiles = players.associateBy { it.id }
    val duplicate = groups.any { it.id != editing && it.name.equals(name.trim(), ignoreCase = true) }
    fun back() {
        if (editing != null) editing = null else close()
    }
    fun edit(group: JSONObject?) {
        editing = group?.id.orEmpty()
        name = group?.name.orEmpty()
        members = group?.strings("members").orEmpty()
    }
    fun add(id: String) {
        if (id.isNotBlank() && id !in members && members.size < 16) members = members + id
    }
    BackHandler { back() }
    if (editing != null) {
        Page {
            item { EventHeader(tr(if (editing == "") R.string.club_add else R.string.club_edit), ::back) }
            item {
                Panel {
                    OutlinedTextField(name, { if (it.length <= 60) name = it }, Modifier.fillMaxWidth(),
                        singleLine = true, label = { Text(tr(R.string.club_group_name)) })
                    if (duplicate) Text(tr(R.string.club_duplicate), color = MaterialTheme.colorScheme.error)
                    SetupLineup(players, players, false, teamLineup(members, profiles), 1, 16, { members = it }, ::add) {
                        adding = true
                    }
                    Primary(tr(R.string.event_save), LineIcons.Save,
                        !store.busy && members.isNotEmpty() && name.isNotBlank() && !duplicate) {
                        store.run("friendGroup", "id" to editing, "name" to name.trim(), "members" to members) {
                            editing = null
                        }
                    }
                }
            }
        }
        if (adding) Editor(store, JSONObject(), false, emptyList(), { adding = false }) {
            adding = false
            add(it)
        }
        return
    }
    Page {
        item { EventHeader(tr(R.string.club_groups), ::back) }
        item { Muted(tr(R.string.club_group_help)) }
        item { Primary(tr(R.string.club_add), LineIcons.Plus, groups.size < 128) { edit(null) } }
        items(groups, key = { it.id }) { row ->
            Panel {
                Title(row.name)
                Muted(row.strings("members").mapNotNull { profiles[it]?.name }.joinToString(" · "))
                Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
                    SoftButton(tr(R.string.club_edit), LineIcons.Edit, Modifier.weight(1f)) { edit(row) }
                    IconButton(onClick = { deleting = row.id }) {
                        Icon(LineIcons.Trash, tr(R.string.club_remove), tint = MaterialTheme.colorScheme.error)
                    }
                }
            }
        }
    }
    groups.firstOrNull { it.id == deleting }?.let { row ->
        AlertDialog(onDismissRequest = { deleting = "" }, title = { Text(tr(R.string.club_remove)) },
            text = { Text(row.name) }, dismissButton = {
                TextButton(onClick = { deleting = "" }) { Text(tr(R.string.cancel)) }
            }, confirmButton = {
                TextButton(onClick = { store.run("deleteGroup", "id" to row.id) { deleting = "" } }) {
                    Text(tr(R.string.delete))
                }
            })
    }
}

@Composable
internal fun TablesButton(store: Engine, tables: () -> Unit, name: String? = null) {
    val count = store.view.list("playTables").size
    val detail = name ?: count.takeIf { it > 0 }?.toString()
    OutlineButton(tr(R.string.club_tables) + (detail?.let { " · " + it } ?: ""),
        LineIcons.Matches, Modifier.fillMaxWidth(), onClick = tables)
}

@Composable
private fun TableTimer(deadline: Long) {
    var seconds by remember(deadline) { mutableLongStateOf(0L) }
    LaunchedEffect(deadline) {
        do {
            seconds = (deadline - System.currentTimeMillis() + 999L) / 1000L
            if (seconds > 0) delay(1000)
        } while (seconds > 0)
    }
    Section(LineIcons.Clock, if (seconds > 0) seconds.toString() + " s" else tr(R.string.club_clock))
}

@Composable
private fun TableCard(row: JSONObject, record: JSONObject, open: () -> Unit, release: () -> Unit) {
    Panel {
        Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
            Title(row.name, Modifier.weight(1f))
            StatusBadge(record.getString("status"))
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
            GameArt(record.getString("gameId"), 32)
            Title(record.name)
        }
        Muted(record.getString("participants"))
        Text(record.getString("summary"))
        if (record.has("liveDeadline")) TableTimer(record.getLong("liveDeadline"))
        SoftButton(tr(R.string.club_play), LineIcons.Play, Modifier.fillMaxWidth(), onClick = open)
        OutlineButton(tr(R.string.club_release), LineIcons.Close, Modifier.fillMaxWidth(), onClick = release)
    }
}

@Composable
internal fun TablesScreen(store: Engine, close: () -> Unit, open: (JSONObject) -> Unit, started: () -> Unit) {
    val tables = store.view.list("playTables")
    val matches = store.view.list("matches").associateBy { it.id }
    val seated = tables.flatMap { it.strings("members") }.toSet()
    val players = store.view.list("players").filterNot { it.id in seated }
    var name by rememberSaveable { mutableStateOf("") }
    var creating by rememberSaveable { mutableStateOf(false) }
    var selected by rememberSaveable { mutableStateOf("") }
    var closing by rememberSaveable { mutableStateOf("") }
    val games = sortedByName(store.view, "games")
    val game = games.firstOrNull { it.id == selected }
    val duplicate = tables.any { it.name.equals(name.trim(), ignoreCase = true) }
    fun back() {
        when {
            store.busy -> return
            selected.isNotEmpty() -> selected = ""
            creating -> creating = false
            else -> close()
        }
    }
    BackHandler { back() }
    if (game != null) {
        SetupScreen(store, game, ::back, started, tableName = name.trim())
        return
    }
    if (creating) {
        Page {
            item { EventHeader(tr(R.string.club_new_table), ::back) }
            item {
                OutlinedTextField(name, { if (it.length <= 60) name = it }, Modifier.fillMaxWidth(),
                    singleLine = true, label = { Text(tr(R.string.club_table_name)) })
                if (duplicate) Text(tr(R.string.club_duplicate), color = MaterialTheme.colorScheme.error)
            }
            item { Title(tr(R.string.club_pick)) }
            items(games, key = { it.id }) { row ->
                OutlinedButton(onClick = { selected = row.id }, enabled = name.isNotBlank() && !duplicate,
                    modifier = Modifier.fillMaxWidth()) {
                    GameArt(row.id, 32)
                    Spacer(Modifier.width(10.dp))
                    Text(row.name)
                }
            }
        }
        return
    }
    val columns = if (wideScreen()) 2 else 1
    Page {
        item { EventHeader(tr(R.string.club_tables), ::back) }
        item {
            Primary(tr(R.string.club_new_table), LineIcons.Plus, tables.size < 16) {
                name = ""
                creating = true
            }
        }
        items(tables.chunked(columns)) { chunk ->
            Row(horizontalArrangement = spacing) {
                chunk.forEach { table ->
                    val id = table.getString("matchId")
                    matches[id]?.let { record ->
                        Box(Modifier.weight(1f)) {
                            TableCard(table, record, { open(record) }, { closing = id })
                        }
                    }
                }
                if (chunk.size < columns) Spacer(Modifier.weight(1f))
            }
        }
        item {
            Panel {
                Title(tr(R.string.club_free) + " · " + players.size)
                if (players.isNotEmpty()) Text(players.joinToString(" · ") { it.name })
                Muted(tr(R.string.club_table_help))
            }
        }
    }
    tables.firstOrNull { it.optString("matchId") == closing }?.let { row ->
        AlertDialog(onDismissRequest = { closing = "" }, title = { Text(tr(R.string.club_release)) },
            text = { Text(row.name + "\n" + tr(R.string.club_table_help)) },
            dismissButton = { TextButton(onClick = { closing = "" }) { Text(tr(R.string.cancel)) } },
            confirmButton = {
                TextButton(onClick = { store.run("closeTable", "id" to closing, "matchId" to store.current?.id?.takeUnless { it == closing }) { closing = "" } }) {
                    Text(tr(R.string.club_release))
                }
            })
    }
}
