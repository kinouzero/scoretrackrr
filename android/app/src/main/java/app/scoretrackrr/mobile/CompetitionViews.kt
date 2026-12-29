package app.scoretrackrr.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.unit.dp
import org.json.JSONObject

@Composable
internal fun CompetitionButton(open: () -> Unit) {
    OutlineButton(tr(R.string.event_all), LineIcons.Flag, Modifier.fillMaxWidth(), onClick = open)
}

private fun stageTitle(stage: String) = when (stage) {
    "night" -> R.string.event_night
    "swiss" -> R.string.club_swiss
    "melee" -> R.string.club_melee
    "league" -> R.string.event_league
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
    "groups" -> R.string.event_groups_hint
    else -> R.string.event_knockout_hint
}

@Composable
internal fun CompetitionScreen(store: Engine, initial: String, close: () -> Unit, open: (JSONObject) -> Unit, started: () -> Unit) {
    val events = remember(store.view) { store.view.list("competitions") }
    var selected by rememberSaveable { mutableStateOf(initial) }
    var creating by rememberSaveable { mutableStateOf(false) }
    var setup by rememberSaveable { mutableStateOf("") }
    val event = events.find { it.id == selected }
    val game = store.view.list("games").find { it.id == setup }
    fun back() {
        if (store.busy) return
        when {
            setup.isNotEmpty() -> setup = ""
            creating -> creating = false
            event != null -> selected = ""
            else -> close()
        }
    }
    BackHandler { back() }
    when {
        event != null && game != null -> key(game.id) {
            SetupScreen(store, game, ::back, started, event)
        }
        creating -> NewCompetition(store, ::back) { selected = it; creating = false }
        event != null -> key(event.id) {
            CompetitionDetail(store, event, ::back, open, { setup = it })
        }
        else -> Page {
            item {
                EventHeader(tr(R.string.event_all), ::back)
                Primary(tr(R.string.event_new), LineIcons.Plus, !store.busy) { creating = true }
            }
            items(events, key = { it.id }) { row ->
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
internal fun EventHeader(title: String, back: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = back) { Icon(LineIcons.ArrowLeft, tr(R.string.back)) }
        Title(title, Modifier.weight(1f))
    }
}

@Composable
private fun NewCompetition(store: Engine, back: () -> Unit, created: (String) -> Unit) {
    var name by rememberSaveable { mutableStateOf("") }
    var format by rememberSaveable { mutableStateOf("night") }
    var teams by rememberSaveable { mutableStateOf(false) }
    var members by rememberSaveable { mutableStateOf(emptyList<String>()) }
    var game by rememberSaveable { mutableStateOf("") }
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
    Page {
        item { EventHeader(tr(R.string.event_new), back) }
        item {
            Panel {
                OutlinedTextField(name, { if (it.length <= 60) name = it }, Modifier.fillMaxWidth(),
                    singleLine = true, label = { Text(tr(R.string.event_name)) })
                Choice(tr(R.string.event_format), format, listOf("night", "league", "groups", "knockout", "swiss", "melee")
                    .map { it to tr(stageTitle(it)) }) {
                        format = it
                        if (it == "melee" && teams) { teams = false; members = emptyList(); game = "" }
                    }
                Muted(tr(formatHint(format)))
                if (!melee) RosterTabs(teams) {
                    if (teams != it) { teams = it; members = emptyList(); game = "" }
                }
                if (format != "night") Choice(tr(R.string.stats_game), selected?.id.orEmpty(),
                    games.map { it.id to it.name }) { game = it }
            }
        }
        item {
            Panel {
                SetupLineup(rows, players, teams, ordered, minimum, 16, { members = it }, ::select, store.view.list("friendGroups")) { edit = it }
                if (warning != null) Text(tr(warning), color = MaterialTheme.colorScheme.error)
                Primary(tr(R.string.event_save), LineIcons.Check, !store.busy && name.isNotBlank() &&
                    warning == null && ordered.size >= minimum && (format == "night" || selected != null)) {
                    store.run("competition", "format" to format, "name" to name, "teams" to teams,
                        "members" to members, "gameId" to if (format == "night") "" else selected?.id) {
                        created(it.getString("savedId"))
                    }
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
                              launch: (String) -> Unit) {
    var confirm by rememberSaveable { mutableStateOf("") }
    var page by rememberSaveable { mutableIntStateOf(0) }
    val matches = remember(store.view) { store.view.list("matches").associateBy { it.id } }
    val format = event.optString("format")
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
            NextFixture(store, next, event.optBoolean("teams"), launch)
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
                            Text(tr(stageTitle(round.optString("stage"))) + round.optString("round").let { if (it.isEmpty()) "" else " " + it } + " · " + round.name)
                            Muted(round.optString("summary"))
                        }
                    }
                }
                if (pages > 1) MatchPager(index, pages, !store.busy) { page = it }
            }
        }
        if (format == "night" && next != null && played.isNotEmpty()) item {
            SoftButton(tr(R.string.event_finish), LineIcons.Flag, Modifier.fillMaxWidth(), !store.busy) {
                confirm = "finishNight"
            }
        }
        item {
            OutlineButton(tr(R.string.event_delete), LineIcons.Trash, Modifier.fillMaxWidth(), !store.busy) {
                confirm = "deleteCompetition"
            }
        }
    }
    if (confirm.isNotEmpty()) {
        val delete = confirm == "deleteCompetition"
        Confirm(if (delete) tr(R.string.event_delete) + "\n" + tr(R.string.event_keep) else tr(R.string.event_end),
            { confirm = "" }) {
            val command = confirm
            confirm = ""
            store.run(command, "id" to event.id) { if (delete) back() }
        }
    }
}

@Composable
private fun NextFixture(store: Engine, next: JSONObject, teams: Boolean, launch: (String) -> Unit) {
    var selected by rememberSaveable { mutableStateOf("") }
    val games = sortedByName(store.view, "games").filter { it.id in next.strings("games") }
    val game = games.find { it.id == selected } ?: games.firstOrNull()
    val available = store.view.list(if (teams && !next.has("pairs")) "teams" else "players").map { it.id }.toSet()
    Panel {
        Title(tr(R.string.event_next) + " · " + tr(stageTitle(next.optString("stage"))))
        if (next.has("round")) Title(tr(R.string.club_round) + " " + next.getInt("round"))
        if (next.has("bye")) Muted(tr(R.string.club_bye) + " · " + next.getString("bye"))
        Text(next.strings("names").joinToString(" · "))
        if (game != null && available.containsAll(next.strings("ids"))) {
            if (games.size > 1) Choice(tr(R.string.stats_game), game.id, games.map { it.id to it.name }) { selected = it }
            Primary(tr(R.string.event_play) + " · " + game.name, LineIcons.Play, !store.busy) { launch(game.id) }
        } else Text(tr(R.string.event_missing), color = MaterialTheme.colorScheme.error)
    }
}
