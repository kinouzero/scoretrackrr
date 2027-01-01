package app.scoretrackrr.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import org.json.JSONObject
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

private fun stageTitle(stage: String) = when (stage) {
    "night" -> R.string.event_night
    "swiss" -> R.string.club_swiss
    "melee" -> R.string.club_melee
    "league" -> R.string.event_league
    "championship" -> R.string.event_championship
    "groups" -> R.string.event_groups
    "A" -> R.string.event_group_a
    "B" -> R.string.event_group_b
    "semi" -> R.string.event_semi
    "final" -> R.string.event_final
    else -> R.string.event_knockout
}

private fun formatHint(format: String) = when (format) {
    "swiss" -> R.string.club_swiss_help
    "melee" -> R.string.club_melee_help
    "night" -> R.string.event_night_hint
    "league" -> R.string.event_league_hint
    "championship" -> R.string.event_championship_hint
    "groups" -> R.string.event_groups_hint
    else -> R.string.event_knockout_hint
}

@Composable
internal fun CompetitionScreen(store: Engine, initial: String, close: () -> Unit, open: (JSONObject) -> Unit, started: () -> Unit) {
    val events = remember(store.view) { store.view.list("competitions") }
    var selected by rememberSaveable { mutableStateOf(initial) }
    var search by rememberSaveable { mutableStateOf("") }
    val resources = androidx.compose.ui.platform.LocalResources.current
    var creating by rememberSaveable { mutableStateOf(events.isEmpty()) }
    var setup by rememberSaveable { mutableStateOf("") }
    val event = events.find { it.id == selected }
    val game = store.view.list("games").find { it.id == setup }
    fun back() {
        if (store.busy) return
        when {
            setup.isNotEmpty() -> setup = ""
            creating && events.isNotEmpty() -> creating = false
            event != null -> selected = ""
            else -> close()
        }
    }
    BackHandler { back() }
    when {
        event != null && game != null -> key(game.id) {
            SetupScreen(store, game, ::back, started, event)
        }
        creating -> NewCompetition(store, event, ::back) { selected = it; creating = false }
        event != null -> key(event.id) {
            CompetitionDetail(store, event, ::back, open, { setup = it }, { creating = true })
        }
        // Deleting the last saved event should return to the screen that opened this one.
        events.isEmpty() -> LaunchedEffect(Unit) { close() }
        else -> Page {
            item {
                EventHeader(tr(R.string.event_all), ::back)
                Primary(tr(R.string.event_new), LineIcons.Plus, !store.busy) { creating = true }
            }
            if (events.size > 5 || search.isNotEmpty()) item {
                Search(search, Modifier.fillMaxWidth()) { search = it }
            }
            val term = search.searchKey()
            val visible = events.filter {
                term in it.name.searchKey() || term in resources.getString(stageTitle(it.optString("format"))).searchKey()
            }
            if (visible.isEmpty()) item { Muted(tr(R.string.none_found)) }
            items(visible, key = { it.id }) { row ->
                Panel(Modifier.fillMaxWidth().clickable { selected = row.id }) {
                    Title(row.name)
                    val state = if (row.optBoolean("finished")) tr(R.string.state_finished)
                        else row.list("played").size.toString() + " " + tr(R.string.matches)
                    Muted(tr(stageTitle(row.optString("format"))) + " · " + state)
                }
            }
        }
    }
}

@Composable
internal fun EventHeader(title: String, back: () -> Unit) = EventHeader(title, back) {}

@Composable
private fun EventHeader(title: String, back: () -> Unit, action: @Composable () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = back) { Icon(LineIcons.ArrowLeft, tr(R.string.back)) }
        Title(title, Modifier.weight(1f))
        action()
    }
}

@Composable
private fun NewCompetition(store: Engine, template: JSONObject?, back: () -> Unit, created: (String) -> Unit) {
    var name by rememberSaveable { mutableStateOf(template?.name.orEmpty()) }
    var format by rememberSaveable { mutableStateOf(template?.optString("format") ?: "night") }
    val grouped = template?.optBoolean("teams") == true && template.optString("format") != "melee"
    var teams by rememberSaveable { mutableStateOf(grouped) }
    val initial = template?.strings("members").orEmpty()
    val eligible = store.view.list(if (grouped) "teams" else "players").map { it.id }.toSet()
    val present = initial.filter { it in eligible }
    var members by rememberSaveable { mutableStateOf(present) }
    var firstDay by rememberSaveable { mutableStateOf(LocalDate.now()) }
    var game by rememberSaveable { mutableStateOf(template?.optString("gameId").orEmpty()) }
    var edit by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val melee = format == "melee"
    val count = if (melee) maxOf(2, members.size / 2) else 2
    val games = sortedByName(store.view, "games").filter {
        count in it.optInt("min")..it.optInt("max") &&
            it.optString("teams") != (if (teams || melee) "none" else "only")
    }
    val selected = games.firstOrNull { it.id == game } ?: games.firstOrNull()
    val players = store.view.list("players")
    val rows = if (teams) store.view.list("teams") else players
    val ordered = teamLineup(members, rows.associateBy { it.id })
    val minimum = if (format in listOf("groups", "swiss", "melee")) 4 else 2
    val warning = lineupWarning(if (format == "night") "" else selected?.id.orEmpty(),
        teams, false, ordered, tournament = format != "night")
    fun select(id: String) {
        if (id.isNotBlank() && id !in members && members.size < 16) members = members + id
    }
    val focus = LocalFocusManager.current
    val canSave = !store.busy && name.isNotBlank() && warning == null && ordered.size >= minimum &&
        (format == "night" || selected != null)
    fun save() {
        focus.clearFocus()
        store.run("competition", "format" to format, "name" to name, "teams" to teams, "repeatId" to template?.id,
            "members" to members, "firstDay" to firstDay.toEpochDay(),
            "gameId" to if (format == "night") "" else selected?.id) {
            created(it.getString("savedId"))
        }
    }
    val configuration: @Composable () -> Unit = {
        Panel {
            val label = tr(R.string.event_name)
            OutlinedTextField(name, { if (it.length <= 60) name = it },
                Modifier.fillMaxWidth().semantics { contentDescription = label },
                singleLine = true, label = { Text(label) }, shape = controlShape,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }))
            Choice(tr(R.string.event_format), format, listOf("night", "league", "championship", "groups", "knockout", "swiss", "melee")
                .map { it to tr(stageTitle(it)) }) {
                    focus.clearFocus()
                    format = it
                    if (it == "melee" && teams) { teams = false; members = emptyList(); game = "" }
                }
            Muted(tr(formatHint(format)))
            if (format == "championship") DateChoice(tr(R.string.event_first_day), firstDay,
                minimum = LocalDate.ofEpochDay(0), maximum = LocalDate.of(2199, 12, 31)) { firstDay = it }
            if (!melee) RosterTabs(teams) {
                focus.clearFocus()
                if (teams != it) { teams = it; members = emptyList(); game = "" }
            }
            if (format != "night") Choice(tr(R.string.stats_game), selected?.id.orEmpty(),
                games.map { it.id to it.name }) { focus.clearFocus(); game = it }
        }
    }
    val lineup: @Composable () -> Unit = {
        Panel {
            if (present.size != initial.size) Muted(tr(R.string.selection_missing))
            SetupLineup(rows, players, teams, ordered, minimum, 16, { members = it },
                { focus.clearFocus(); select(it) }, store.view.list("friendGroups")) { focus.clearFocus(); edit = it }
            if (warning != null) Text(tr(warning), color = MaterialTheme.colorScheme.error)
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val scale = LocalDensity.current.fontScale.coerceAtLeast(1f)
        val split = maxWidth >= 760.dp * scale
        val pinned = maxHeight >= 240.dp * scale
        val compact = maxWidth < 300.dp * scale
        val header: @Composable () -> Unit = {
            EventHeader(tr(R.string.event_new), back) {
                if (compact) FilledIconButton(::save, enabled = canSave) {
                    Icon(LineIcons.Check, tr(R.string.event_save))
                } else SoftButton(tr(R.string.event_save), LineIcons.Check, enabled = canSave, onClick = ::save)
            }
        }
        Column(verticalArrangement = spacing) {
            if (pinned) header()
            LazyColumn(contentPadding = bottomGap, verticalArrangement = spacing) {
                // In landscape the keyboard can leave just one field's worth of height.
                if (!pinned) item("header") { header() }
                if (split) item("panels") {
                    Row(horizontalArrangement = spacing) {
                        Box(Modifier.weight(1f)) { configuration() }
                        Box(Modifier.weight(1.25f)) { lineup() }
                    }
                } else {
                    item("configuration") { configuration() }
                    item("lineup") { lineup() }
                }
            }
        }
    }
    edit?.let { team ->
        Editor(store, JSONObject(), team, emptyList(), { edit = null }) { savedId ->
            edit = null
            if (teams == team) select(savedId)
        }
    }
}

@Composable
private fun CompetitionDetail(store: Engine, event: JSONObject, back: () -> Unit, open: (JSONObject) -> Unit,
                              launch: (String) -> Unit, replay: () -> Unit) {
    var confirm by rememberSaveable { mutableStateOf("") }
    var page by rememberSaveable { mutableIntStateOf(0) }
    val matches = remember(store.view) { store.view.list("matches").associateBy { it.id } }
    val format = event.optString("format")
    val championship = format == "championship"
    val table = event.list("table")
    val played = event.list("played").asReversed()
    val pending = matches[event.optString("pending")]
    val next = event.optJSONObject("next")
    var tool by rememberSaveable(event.id) { mutableStateOf("") }
    if (tool.isNotEmpty()) {
        PlayTools(store, tool, { tool = "" }, event) { tool = "" }
        return
    }
    val pages = (played.size + 9) / 10
    val index = page.coerceIn(0, maxOf(0, pages - 1))
    Page {
        item { EventHeader(event.name, back) }
        if (pending != null) item {
            Primary(tr(R.string.resume) + " · " + pending.name, LineIcons.Play, !store.busy) { open(pending) }
        } else if (next != null) item {
            NextFixture(store, event, next, launch)
        }
        item {
            OutlineButton(tr(R.string.event_replay), LineIcons.Replay, Modifier.fillMaxWidth(), !store.busy, replay)
        }
        val schedule = event.list("schedule")
        if (schedule.isNotEmpty() && !event.optBoolean("finished")) item {
            ChampionshipSchedule(schedule)
        }
        if (format == "night" && next != null) item {
            OutlineButton(tr(R.string.play_attendees), LineIcons.Teams, Modifier.fillMaxWidth()) { tool = "night" }
        }
        if (format == "night" && table.any { it.optInt("played") > 0 }) item {
            OutlineButton(tr(R.string.play_recap), LineIcons.Star, Modifier.fillMaxWidth()) { tool = "recap" }
        }
        item {
            Panel {
                table.find { it.id == event.optString("champion") }?.let {
                    Section(LineIcons.StarFilled, tr(R.string.event_champion) + " · " + it.name)
                }
                Section(LineIcons.Stats, tr(R.string.stats_ranking) + " · " + tr(stageTitle(format)))
                table.forEach { row ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                        Title(row.optInt("rank").toString())
                        Column(Modifier.weight(1f)) {
                            val group = row.optString("group")
                            Text(if (group.isEmpty()) row.name else group + " · " + row.name)
                            Muted(tr(R.string.event_results, row.optInt("played"), row.optInt("wins")))
                        }
                        val points = row.optInt("points")
                        Title(points.toString() + " " + tr(if (points == 1) R.string.event_pt else R.string.event_pts))
                    }
                }
                Muted(tr(formatHint(format)))
            }
        }
        if (played.isNotEmpty()) item {
            Panel {
                Section(LineIcons.Matches, tr(R.string.matches))
                played.drop(index * 10).take(10).forEach { round ->
                    matches[round.id]?.let { match ->
                        Column(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(!store.busy) { open(match) }) {
                            val label = if (championship) R.string.event_match_day else stageTitle(round.optString("stage"))
                            Text(tr(label) + round.optString("round").let { if (it.isEmpty()) "" else " " + it } + " · " + round.name)
                            Muted(round.optString("summary"))
                        }
                    }
                }
                if (pages > 1) MatchPager(index, pages, !store.busy) { page = it }
            }
        }
        if ((format == "night" || championship) && next != null && played.isNotEmpty()) item {
            SoftButton(tr(if (championship) R.string.event_finish_championship else R.string.event_finish),
                LineIcons.Flag, Modifier.fillMaxWidth(), !store.busy) {
                confirm = if (championship) "finishChampionship" else "finishNight"
            }
        }
        item {
            OutlineButton(tr(R.string.event_delete), LineIcons.Trash, Modifier.fillMaxWidth(), !store.busy) {
                confirm = "deleteCompetition"
            }
        }
    }
    if (confirm.isNotEmpty()) {
        // Confirm dismisses the dialog before it calls the acceptance handler.
        val command = confirm
        val delete = command == "deleteCompetition"
        Confirm(if (delete) tr(R.string.event_delete) + "\n" + tr(R.string.event_keep)
            else tr(if (championship) R.string.event_end_championship else R.string.event_end),
            { confirm = "" }) {
            store.run(command, "id" to event.id)
        }
    }
}

@Composable
private fun NextFixture(store: Engine, event: JSONObject, next: JSONObject, launch: (String) -> Unit) {
    val teams = event.optBoolean("teams")
    val games = sortedByName(store.view, "games").filter { it.id in next.strings("games") }
    val available = store.view.list(if (teams && !next.has("pairs")) "teams" else "players").map { it.id }.toSet()
    val championship = event.optString("format") == "championship"
    Panel {
        Title(tr(R.string.event_next) + " · " + tr(stageTitle(next.optString("stage"))))
        if (next.has("round")) Title(tr(if (championship) R.string.event_match_day else R.string.club_round) + " " + next.getInt("round"))
        if (next.has("bye")) Muted(tr(R.string.club_bye) + " · " + next.getString("bye"))
        Text(next.strings("names").joinToString(" · "))
        if (games.isNotEmpty() && available.containsAll(next.strings("ids"))) {
            key(next.strings("ids")) { FixtureControls(store, event, next, games, launch) }
        } else Text(tr(R.string.event_missing), color = MaterialTheme.colorScheme.error)
    }
}

@Composable
private fun ChampionshipSchedule(days: List<JSONObject>) {
    val current = days.indexOfFirst { item -> item.list("fixtures").any { it.optBoolean("active") } }
    var page by rememberSaveable(days.first().getInt("round")) { mutableIntStateOf(-1) }
    val index = (if (page < 0) current else page).coerceIn(days.indices)
    val day = days[index]
    Panel {
        Section(LineIcons.Clock, tr(R.string.event_schedule) + " · " + tr(R.string.event_match_day) + " " + day.getInt("round"))
        Muted(LocalDate.ofEpochDay(day.getLong("day")).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)))
        day.list("fixtures").forEach { pair ->
            val names = pair.strings("names").joinToString(" · ")
            val label = pair.optString("summary").ifEmpty { names }
            val active = pair.optBoolean("active")
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                if (active) Icon(LineIcons.Play, tr(R.string.event_next), tint = MaterialTheme.colorScheme.primary)
                else if (pair.has("summary")) Icon(LineIcons.Check, tr(R.string.state_finished))
                Text(label, color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface)
            }
        }
        if (day.has("bye")) Muted(tr(R.string.club_bye) + " · " + day.getString("bye"))
        if (days.size > 1) MatchPager(index, days.size, true) { page = it }
    }
}

internal fun preferredGame(choices: List<JSONObject>, selected: String, presets: List<JSONObject>,
                           played: Int): JSONObject? {
    choices.firstOrNull { it.id == selected }?.let { return it }
    val allowed = choices.associateBy { it.id }
    val rotation = presets.mapNotNull { allowed[it.optString("gameId")] }
    return if (rotation.isEmpty()) choices.firstOrNull() else rotation[played % rotation.size]
}

@Composable
private fun FixtureControls(store: Engine, event: JSONObject, next: JSONObject,
                            games: List<JSONObject>, launch: (String) -> Unit) {
    val ids = next.strings("ids")
    val poll = next.optJSONObject("vote")
    var owned by remember { mutableStateOf(store.ownedGames()) }
    val ballot = games.filter { owned.isEmpty() || it.id in owned }
    val night = event.optString("format") == "night"
    val count = poll?.optInt("count") ?: 0
    var voting by rememberSaveable { mutableStateOf(false) }
    var selected by rememberSaveable(count) { mutableStateOf("") }
    fun submit(game: String) {
        store.run("voteNight", "id" to event.id, "expected" to event.list("played").size,
            "gameId" to game, "owner" to ids.getOrNull(count), "count" to count) {
            voting = false
            selected = ""
        }
    }
    if (night && ((poll == null && !voting) || (ballot.isEmpty() && count < ids.size))) {
        GameCollection(store, owned) { owned = it }
        if (ballot.isEmpty()) Muted(tr(R.string.collection_none))
    }
    if ((voting || poll != null) && count < ids.size) {
        Title(tr(R.string.event_pass_to) + " · " + next.strings("names")[count])
        Choice(tr(R.string.event_vote) + " " + (count + 1) + " / " + ids.size, selected,
            listOf("" to tr(R.string.event_choose_game)) + ballot.map { it.id to it.name }) { selected = it }
        Primary(tr(R.string.event_vote_confirm), LineIcons.Check, !store.busy && ballot.any { it.id == selected }) {
            submit(selected)
        }
    } else {
        val results = poll?.list("results").orEmpty()
        val leaders = results.takeWhile { it.getInt("count") == results.first().getInt("count") }.map { it.id }
        val choices = when {
            leaders.isNotEmpty() -> games.filter { it.id in leaders }
            night -> ballot
            else -> games
        }
        if (results.isNotEmpty()) {
            Title(tr(R.string.event_votes))
            results.forEach { item ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                    Text(games.first { it.id == item.id }.name, Modifier.weight(1f))
                    Title(item.getInt("count").toString())
                }
            }
            if (leaders.size > 1) Muted(tr(R.string.event_vote_tie))
        }
        preferredGame(choices, selected, next.list("presets"), event.list("played").size)?.let { game ->
            if (choices.size > 1) Choice(tr(R.string.stats_game), game.id, choices.map { it.id to it.name }) { selected = it }
            Primary(tr(R.string.event_play) + " · " + game.name, LineIcons.Play, !store.busy) { launch(game.id) }
        }
    }
    if (voting || poll != null) {
        OutlineButton(tr(R.string.event_vote_clear), LineIcons.Replay, Modifier.fillMaxWidth(), !store.busy) {
            if (count > 0) submit("") else voting = false
        }
    } else if (night && ballot.size > 1) {
        OutlineButton(tr(R.string.event_vote_start), LineIcons.Check, Modifier.fillMaxWidth(), !store.busy) {
            voting = true
            selected = ""
        }
    }
}
