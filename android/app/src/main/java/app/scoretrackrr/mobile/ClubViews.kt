package app.scoretrackrr.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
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
private fun SelectionList(title: String, choices: List<JSONObject>, maximum: Int, initial: List<String>,
                          collection: Boolean, close: () -> Unit, apply: (List<String>) -> Unit) {
    var selected by rememberSaveable { mutableStateOf(initial) }
    var search by rememberSaveable { mutableStateOf("") }
    val term = search.searchKey()
    val matches = choices.filter { term in it.name.searchKey() }
    AlertDialog(onDismissRequest = close, title = { Text(title) }, text = {
        Column {
            if (collection) Muted(tr(R.string.collection_hint))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("${selected.size} / $maximum", Modifier.weight(1f))
                TextButton({ selected = emptyList() }, enabled = selected.isNotEmpty()) {
                    Text(tr(R.string.selection_clear))
                }
            }
            if (choices.size > 8) Search(search, Modifier.fillMaxWidth()) { search = it }
            if (matches.isEmpty()) Muted(tr(R.string.none_found))
            LazyColumn {
                items(matches, key = { it.id }) { row ->
                    val picked = row.id in selected
                    val enabled = picked || selected.size < maximum
                    Row(Modifier.fillMaxWidth().toggleable(picked, enabled, Role.Checkbox) {
                        selected = if (picked) selected - row.id else selected + row.id
                    }.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = spacing) {
                        Checkbox(picked, null, enabled = enabled)
                        Text(row.name)
                    }
                }
            }
        }
    }, dismissButton = { TextButton(close) { Text(tr(R.string.cancel)) } }, confirmButton = {
        TextButton({
            apply(choices.map { it.id }.filter { it in selected })
            close()
        }, enabled = collection || selected.size in 1..maximum) { Text(tr(R.string.match_apply)) }
    })
}

@Composable
internal fun FriendPicker(groups: List<JSONObject>, players: List<JSONObject>, maximum: Int,
                          current: List<String>, update: (List<String>) -> Unit) {
    val profiles = players.associateBy { it.id }
    val eligible = groups.filter { group -> group.strings("members").any { it in profiles } }
    if (eligible.isEmpty()) return
    var choosing by rememberSaveable { mutableStateOf<String?>(null) }
    var lastGroup by rememberSaveable { mutableStateOf<String?>(null) }
    LazyRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(eligible, key = { it.id }) { group ->
            val count = group.strings("members").count { it in profiles }
            OutlineButton(group.name + " · " + count, LineIcons.Teams) { choosing = group.id }
        }
    }
    eligible.firstOrNull { it.id == choosing }?.let { group ->
        val people = group.strings("members").mapNotNull { profiles[it] }
        val present = people.map { it.id }
        val selected = if (present.size <= maximum && lastGroup != group.id) present
            else present.filter { it in current }
        SelectionList(tr(R.string.selection_present) + " · " + group.name, people, minOf(maximum, people.size),
            selected, false, { choosing = null }) {
            lastGroup = group.id
            update(it)
        }
    }
}

@Composable
internal fun GameCollection(store: Engine, owned: Set<String>, changed: (Set<String>) -> Unit) {
    var visible by rememberSaveable { mutableStateOf(false) }
    val count = if (owned.isEmpty()) tr(R.string.collection_all) else owned.size.toString()
    OutlineButton(tr(R.string.collection_mine) + " · " + count, LineIcons.Dice, Modifier.fillMaxWidth()) {
        visible = true
    }
    if (visible) {
        val games = sortedByName(store.view, "games")
        SelectionList(tr(R.string.collection_mine), games, games.size, games.map { it.id }.filter { it in owned },
            true, { visible = false }) {
            store.setOwnedGames(it.toSet())
            changed(it.toSet())
        }
    }
}

@Composable
internal fun FriendsScreen(store: Engine, changeTab: (Int) -> Unit) {
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var name by rememberSaveable { mutableStateOf("") }
    var members by rememberSaveable { mutableStateOf(emptyList<String>()) }
    var deleting by rememberSaveable { mutableStateOf("") }
    var adding by rememberSaveable { mutableStateOf(false) }
    var search by rememberSaveable { mutableStateOf("") }
    val groups = store.view.list("friendGroups")
    val players = store.view.list("players")
    val profiles = players.associateBy { it.id }
    val duplicate = groups.any { it.id != editing && it.name.equals(name.trim(), ignoreCase = true) }
    fun back() {
        if (editing != null) editing = null else changeTab(0)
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
    if (editing != null || deleting.isNotEmpty()) BlockDriveEdits(store.drive)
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
        item {
            PageHeader(LineIcons.Teams, tr(R.string.club_groups)) {
                Primary(tr(R.string.club_add), LineIcons.Plus, groups.size < 128) { edit(null) }
            }
        }
        item { DirectoryTabs(2, changeTab) }
        if (groups.isEmpty()) item { Muted(tr(R.string.club_group_help)) }
        else item { Search(search, Modifier.fillMaxWidth(), R.string.group_query) { search = it } }
        val visible = matchingProfiles(groups, search, profiles.mapValues { it.value.name })
        if (groups.isNotEmpty() && visible.isEmpty()) item { Muted(tr(R.string.none_found)) }
        items(visible, key = { it.id }) { row ->
            SwipeProfile(Modifier.fillMaxWidth(), true, { deleting = row.id }) {
                Panel(Modifier.clickable(onClickLabel = tr(R.string.club_edit)) { edit(row) }) {
                    Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Title(row.name)
                            Muted(row.strings("members").mapNotNull { profiles[it]?.name }.joinToString(" · "))
                        }
                        IconButton({ deleting = row.id }) {
                            Icon(LineIcons.Trash, tr(R.string.score_delete, row.name), tint = MaterialTheme.colorScheme.error)
                        }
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
    var gameSearch by rememberSaveable { mutableStateOf("") }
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
            item { Search(gameSearch, Modifier.fillMaxWidth()) { gameSearch = it } }
            val term = gameSearch.searchKey()
            val visible = games.filter { term in it.name.searchKey() }
            if (visible.isEmpty()) item { Muted(tr(R.string.games_empty)) }
            items(visible, key = { it.id }) { row ->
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
