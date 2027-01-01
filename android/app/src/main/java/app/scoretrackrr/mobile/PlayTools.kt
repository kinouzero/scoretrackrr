package app.scoretrackrr.mobile

import android.app.DatePickerDialog
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import org.json.JSONObject

internal fun playingTime(seconds: Int) = if (seconds >= 3600) {
    String.format(Locale.ROOT, "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
} else String.format(Locale.ROOT, "%d:%02d", seconds / 60, seconds % 60)

@Composable
internal fun PlayTools(store: Engine, tool: String, close: () -> Unit, event: JSONObject? = null, initial: List<String> = emptyList(), started: () -> Unit) {
    BackHandler { if (!store.busy) close() }
    if (event == null) BlockDriveEdits(store.drive)
    when {
        tool == "recap" && event != null -> NightRecap(store, event, close)
        else -> PlayPicker(store, event, initial, close, started)
    }
}

@Composable
private fun PlayPicker(store: Engine, event: JSONObject?, initial: List<String>, close: () -> Unit, started: () -> Unit) {
    var owned by remember { mutableStateOf(store.ownedGames()) }
    var teams by rememberSaveable { mutableStateOf(event?.optBoolean("teams") == true) }
    var members by rememberSaveable { mutableStateOf(event?.optJSONObject("next")?.strings("ids") ?: initial) }
    var minutes by rememberSaveable { mutableStateOf("60") }
    var count by rememberSaveable { mutableIntStateOf(2) }
    var action by rememberSaveable { mutableStateOf("") }
    var selected by rememberSaveable { mutableStateOf("") }
    var edit by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val games = remember(store.view) { store.view.list("games").associateBy { it.id } }
    val players = store.view.list("players")
    val rows = if (teams) store.view.list("teams") else players
    val ordered = teamLineup(members, rows.associateBy { it.id })
    val min = if (event == null) 1 else 2
    val max = if (event == null) 64 else 16
    fun select(id: String) {
        if (id.isNotBlank() && id !in members && members.size < max) members = members + id
    }
    fun back() {
        if (store.busy) return
        when {
            selected.isNotBlank() -> selected = ""
            action.isNotBlank() -> action = ""
            else -> close()
        }
    }
    BackHandler { back() }
    val choice = games[selected]
    if (choice != null) {
        SetupScreen(store, choice, ::back, started, initial = members, grouped = teams)
    } else if (action.isNotBlank()) {
        PlayResults(store, games, players, action, members, teams, minutes.toInt(), count, ::back, close,
            owned, { owned = it }) { selected = it }
    } else {
        Page {
            item { EventHeader(tr(if (event == null) R.string.play_ask else R.string.play_attendees), ::back) }
            if (event == null) item {
                Panel {
                    GameCollection(store, owned) { owned = it }
                    RosterTabs(teams) {
                        if (teams != it) { teams = it; members = emptyList(); count = 2 }
                    }
                    Choice(tr(R.string.play_time), minutes, listOf(15, 30, 45, 60, 90, 120, 180, 240).map {
                        it.toString() to it.toString() + " min"
                    }) { minutes = it }
                }
            }
            item {
                Panel {
                    SetupLineup(rows, players, teams, ordered, min, max, {
                        members = it
                        count = count.coerceAtMost(maxOf(2, it.size / 2))
                    }, ::select, store.view.list("friendGroups")) { edit = it }
                    val valid = ordered.size == members.size && ordered.size >= min && !store.busy
                    if (event != null) {
                        Primary(tr(R.string.event_save), LineIcons.Save, valid) {
                            store.run("changeNight", "id" to event.id, "expected" to event.list("played").size,
                                "members" to members) { close() }
                        }
                    } else {
                        Primary(tr(R.string.play_suggest), LineIcons.Dice, valid) { action = "suggest" }
                        if (!teams && members.size >= 4) {
                            Choice(tr(R.string.play_team_count), count.toString(),
                                (2..minOf(16, members.size / 2)).map { it.toString() to it.toString() }) { count = it.toInt() }
                            SoftButton(tr(R.string.play_balance), LineIcons.Teams, Modifier.fillMaxWidth(), valid) {
                                action = "balance"
                            }
                        }
                    }
                }
            }
        }
        edit?.let { team ->
            Editor(store, JSONObject(), team, emptyList(), { edit = null }) { saved ->
                edit = null
                if (team == teams) select(saved)
            }
        }
    }
}

@Composable
private fun PlayResults(store: Engine, games: Map<String, JSONObject>, players: List<JSONObject>,
                        action: String, members: List<String>, teams: Boolean, minutes: Int, count: Int,
                        back: () -> Unit, close: () -> Unit, owned: Set<String>,
                        changeCollection: (Set<String>) -> Unit, choose: (String) -> Unit) {
    var report by remember { mutableStateOf<JSONObject?>(null) }
    val team = tr(R.string.play_team)
    var names by rememberSaveable(count) { mutableStateOf(List(count) { team + " " + (it + 1) }) }
    LaunchedEffect(action, members, minutes, count) {
        report = store.insights("action" to action, "teams" to teams, "members" to members, "minutes" to minutes, "count" to count)
        if (report == null) { store.message = R.string.play_failure; back() }
    }
    Page {
        item { EventHeader(tr(if (action == "balance") R.string.play_balance else R.string.play_ask), back) }
        val value = report
        if (value == null) item { CircularProgressIndicator() }
        else if (action == "balance") {
            val groups = value.getJSONArray("groups")
            val people = players.associate { it.id to it.name }
            items(groups.length()) { index ->
                Panel {
                    OutlinedTextField(names[index], { text ->
                        if (text.length <= 120) names = names.toMutableList().apply { set(index, text) }
                    }, Modifier.fillMaxWidth(), singleLine = true, label = { Text(team) })
                    val ids = groups.getJSONArray(index)
                    Text((0 until ids.length()).mapNotNull { people[ids.getString(it)] }.joinToString(" · "))
                }
            }
            item {
                Primary(tr(R.string.play_save), LineIcons.Save, !store.busy && names.none { it.isBlank() }) {
                    val data = names.mapIndexed { i, name -> payload("name" to name, "members" to groups.getJSONArray(i)) }
                    store.run("createTeams", "groups" to data) { close() }
                }
            }
        } else {
            item { GameCollection(store, owned, changeCollection) }
            val candidates = value.list("suggestions")
            val suggestions = candidates.filter { owned.isEmpty() || it.id in owned }
            if (suggestions.isEmpty()) item {
                Muted(tr(if (candidates.isEmpty()) R.string.play_none else R.string.collection_none))
            }
            items(suggestions, key = { it.id }) { row ->
                val game = games[row.id] ?: return@items
                val label = tr(if (row.optInt("samples") > 0) R.string.play_average else R.string.play_estimate)
                OutlineButton(game.name + " · " + label + " " + row.getInt("minutes") + " min",
                    LineIcons.Play, Modifier.fillMaxWidth()) { choose(row.id) }
            }
        }
    }
}

@Composable
private fun DialogPage(content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) {
    Box(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 16.dp)) { Page(content = content) }
}

@Composable
internal fun SecretBids(fields: List<JSONObject>, values: MutableMap<String, String>) {
    var opened by remember { mutableStateOf(false) }
    OutlineButton(tr(R.string.play_secret), LineIcons.Shield, Modifier.fillMaxWidth()) { opened = true }
    if (!opened) return
    // Keep unrevealed bids out of drafts, durable state, and screenshots.
    val bids = remember { mutableStateMapOf<String, String>() }
    var ready by remember { mutableStateOf(false) }
    Dialog({ opened = false }, DialogProperties(usePlatformDefaultWidth = false, securePolicy = SecureFlagPolicy.SecureOn)) {
        Surface(Modifier.fillMaxSize()) {
            DialogPage {
                item { EventHeader(tr(R.string.play_secret)) { opened = false } }
                item {
                    Panel {
                        if (bids.size == fields.size) {
                            Primary(tr(R.string.play_reveal), LineIcons.Eye) {
                                values.putAll(bids)
                                opened = false
                            }
                        } else {
                            val field = fields[bids.size]
                            Muted((bids.size + 1).toString() + " / " + fields.size)
                            if (!ready) Text(tr(R.string.play_pass))
                            Title(field.label)
                            if (ready) {
                                MatchGrid((field.optInt("min")..field.optInt("max")).toList(), 3) { number ->
                                    SoftButton(number.toString(), LineIcons.Check, Modifier.fillMaxWidth()) {
                                        ready = false
                                        bids[field.id] = number.toString()
                                    }
                                }
                            } else Primary(tr(R.string.play_bid), LineIcons.Edit) { ready = true }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun NightRecap(store: Engine, event: JSONObject, close: () -> Unit) {
    var result by remember { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(event) {
        result = store.insights("action" to "recap", "id" to event.id)?.optJSONObject("recap")
        if (result == null) { store.message = R.string.play_failure; close() }
    }
    Page {
        item { EventHeader(tr(R.string.play_recap), close) }
        val report = result ?: return@Page
        item {
            Panel {
                Title(event.name)
                val header = tr(R.string.play_match_count) + " · " + report.optInt("count") + "   " +
                    tr(R.string.play_total) + " · " + playingTime(report.optInt("seconds"))
                Text(header)
                val podium = event.list("table").filter { it.optInt("rank") <= 3 && it.optInt("played") > 0 }
                val rows = podium.map {
                    ResultRow("#" + it.optInt("rank") + "  " + it.name, it.optInt("points").toString(),
                        it.optInt("rank") == 1, null, null)
                }.toMutableList()
                for (name in report.strings("top")) rows.add(ResultRow(tr(R.string.play_best) + " · " + name, "", false, null, null))
                if (report.optInt("comeback") > 0) {
                    rows.add(ResultRow(tr(R.string.play_comeback) + " · " + report.optString("player"),
                        "+" + report.optInt("comeback"), false, null, null))
                }
                rows.forEach { row -> Text(row.name + "  " + row.score) }
                if (rows.isNotEmpty()) ShareScores(store, event.name, header, rows, tr(R.string.play_share))
            }
        }
    }
}

private val periods = listOf(R.string.play_all, R.string.play_month, R.string.play_year, R.string.play_custom)
private val awards = mapOf("first" to R.string.play_first, "streak" to R.string.play_streak,
    "veteran" to R.string.play_veteran, "maximum" to R.string.play_maximum, "yams" to R.string.play_yams,
    "complete" to R.string.play_complete)

@Composable
internal fun DateChoice(label: String, date: LocalDate, minimum: LocalDate? = null,
                        maximum: LocalDate? = null, change: (LocalDate) -> Unit) {
    val context = LocalContext.current
    val text = date.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
    OutlineButton(label + " · " + text, LineIcons.Clock, Modifier.fillMaxWidth()) {
        val picker = DatePickerDialog(context, { _, y, m, d -> change(LocalDate.of(y, m + 1, d)) },
            date.year, date.monthValue - 1, date.dayOfMonth)
        if (minimum != null) picker.datePicker.minDate = minimum.atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        if (maximum != null) picker.datePicker.maxDate = maximum.atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        picker.show()
    }
}

@Composable
internal fun Seasons(store: Engine, gameId: String, grouped: Boolean, close: () -> Unit) {
    BackHandler { close() }
    val view = store.view
    val games = sortedByName(view, "games")
    var game by rememberSaveable {
        mutableStateOf(gameId.ifEmpty { view.list("results").firstOrNull()?.optString("gameId") ?: games.first().id })
    }
    var teams by rememberSaveable { mutableStateOf(grouped) }
    var period by rememberSaveable { mutableIntStateOf(0) }
    var start by rememberSaveable { mutableStateOf(LocalDate.now()) }
    var end by rememberSaveable { mutableStateOf(start) }
    var report by remember(view, game, teams, period, start, end) { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(view, game, teams, period, start, end) {
        fun LocalDate.epoch() = atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val range = when (period) {
            1 -> start.withDayOfMonth(1).let { it to it.plusMonths(1) }
            2 -> start.withDayOfYear(1).let { it to it.plusYears(1) }
            3 -> start to end.plusDays(1)
            else -> null
        }
        report = store.insights("action" to "season", "gameId" to game, "teams" to teams,
            "from" to range?.first?.epoch(), "to" to range?.second?.epoch())?.optJSONObject("season")
        if (report == null) { store.message = R.string.play_failure; close() }
    }
    Page {
        item { EventHeader(tr(R.string.play_seasons), close) }
        item {
            Panel {
                RosterTabs(teams) { teams = it }
                Choice(tr(R.string.stats_game), game, games.map { it.id to it.name }) { game = it }
                Choice(tr(R.string.play_period), period.toString(), periods.mapIndexed { i, label ->
                    i.toString() to tr(label)
                }) { period = it.toInt() }
                if (period != 0) DateChoice(tr(if (period == 3) R.string.play_from else R.string.play_anchor), start) {
                    start = it
                    if (end < it) end = it
                }
                if (period == 3) DateChoice(tr(R.string.play_to), end, start) { end = it }
            }
        }
        val value = report ?: return@Page
        val hasResults = value.getInt("count") > 0
        item { EloHeader(hasResults) }
        if (!hasResults) item { Muted(tr(R.string.play_empty)) }
        else {
            items(value.list("rows"), key = { it.id }) { row -> EloRow(row) }
            item {
                Panel {
                    SeasonMetric(R.string.play_match_count, value.getInt("count").toString())
                    SeasonMetric(R.string.play_total, playingTime(value.getInt("seconds")))
                    SeasonMetric(R.string.play_average, playingTime(value.getInt("average")))
                }
            }
        }
    }
}

@Composable
private fun SeasonMetric(label: Int, value: String) {
    Row(horizontalArrangement = spacing) {
        Muted(tr(label), Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun EloHeader(hasResults: Boolean) {
    var showHelp by rememberSaveable { mutableStateOf(false) }
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Title(tr(R.string.play_elo), Modifier.weight(1f))
            IconToggleButton(checked = showHelp, onCheckedChange = { showHelp = it }) {
                Icon(LineIcons.Info, tr(R.string.play_elo_help), tint = MaterialTheme.colorScheme.primary)
            }
        }
        if (showHelp) {
            Panel {
                Title(tr(R.string.play_elo_help))
                Text(tr(R.string.play_elo_start))
                Text(tr(R.string.play_elo_example))
                Text(tr(R.string.play_elo_result))
                Text(tr(R.string.play_elo_order))
            }
            Spacer(Modifier.height(8.dp))
        }
        if (hasResults) Muted(tr(R.string.play_elo_last))
    }
}

@Composable
private fun EloChange(points: Int) {
    val c = MaterialTheme.colorScheme
    when {
        points > 0 -> Tag("+$points", c.tertiary)
        points < 0 -> Tag("−${-points}", c.error)
        else -> Tag("0")
    }
}

@Composable
private fun EloScore(row: JSONObject, last: Int, stacked: Boolean) {
    Column(horizontalAlignment = if (stacked) Alignment.Start else Alignment.End,
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Title(row.getInt("rating").toString() + " Elo")
        EloChange(last)
    }
}

@Composable
private fun EloRow(row: JSONObject) {
    var expanded by rememberSaveable(row.id) { mutableStateOf(false) }
    val c = MaterialTheme.colorScheme
    val rank = row.getInt("rank")
    val rankLabel = tr(R.string.play_elo_rank) + " " + rank
    val changes = row.getJSONArray("recentChanges")
    val last = changes.getInt(changes.length() - 1)
    val stacked = screenWidth() < 340.dp * LocalDensity.current.fontScale
    Panel {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { expanded = !expanded },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
            Box(Modifier.semantics { contentDescription = rankLabel }) { Tag("#$rank", c.primary) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Title(row.name)
                Muted(tr(R.string.play_wins) + " · " + row.getInt("wins") + "/" + row.getInt("played"))
                if (stacked) EloScore(row, last, true)
            }
            if (!stacked) EloScore(row, last, false)
            Icon(if (expanded) LineIcons.ChevronUp else LineIcons.ChevronDown, null, tint = c.primary)
        }
        if (expanded) {
            HorizontalDivider()
            Muted(tr(R.string.play_elo_recent))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                repeat(changes.length()) { EloChange(changes.getInt(it)) }
            }
            SeasonMetric(R.string.play_run, row.getInt("run").toString())
            SeasonMetric(R.string.play_total, playingTime(row.getInt("seconds")))
            val badges = row.strings("badges").mapNotNull { awards[it] }.map { tr(it) }
            if (badges.isNotEmpty()) Section(LineIcons.Star, badges.joinToString(" · "))
        }
    }
}

@Composable
internal fun TimelineButton(store: Engine, match: JSONObject) {
    var open by rememberSaveable(match.id) { mutableStateOf(false) }
    OutlineButton(tr(R.string.play_chart), LineIcons.Stats, Modifier.fillMaxWidth()) { open = true }
    if (!open) return
    var data by remember { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(match.optString("revision")) {
        data = store.insights("action" to "chart", "id" to match.id)?.optJSONObject("chart")
        if (data == null) { open = false; store.message = R.string.play_failure }
    }
    Dialog({ open = false }, DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            DialogPage {
                item { EventHeader(tr(R.string.play_chart)) { open = false } }
                val report = data ?: return@DialogPage
                if (report.getJSONArray("turns").length() > 1) item { ScorePlot(report) }
                item {
                    Panel {
                        Section(LineIcons.Clock, tr(R.string.play_total) + " · " + playingTime(report.getInt("seconds")))
                        if (report.optInt("samples") > 0) Text(tr(R.string.play_average) + " · " + playingTime(report.getInt("average")))
                        if (report.optInt("remaining") > 0) Text(tr(R.string.play_remaining) + " · " + playingTime(report.getInt("remaining")))
                    }
                }
                item { Section(LineIcons.Flag, tr(R.string.play_lead) + " · " + report.getInt("changeCount")) }
                items(report.list("changes")) { change ->
                    Text(tr(R.string.play_action) + " " + change.getInt("turn") + " · " + change.name)
                }
            }
        }
    }
}

@Composable
private fun ScorePlot(report: JSONObject) {
    val turns = report.getJSONArray("turns")
    val lines = report.list("lines")
    val points = remember(report) {
        lines.map { line ->
            val series = line.getJSONArray("values")
            List(series.length()) { series.getDouble(it).toFloat() }
        }
    }
    val dark = MaterialTheme.colorScheme.surface.luminance() < 0.4f
    val axis = MaterialTheme.colorScheme.outlineVariant
    val colors = lines.indices.map { Color.hsl((215f + it * 137f) % 360f, .74f, if (dark) .65f else .39f) }
    val low = minOf(0f, points.minOf { it.min() })
    val high = maxOf(1f, points.maxOf { it.max() })
    val last = turns.getInt(turns.length() - 1)
    Panel {
        Text(tr(if (report.optBoolean("marks")) R.string.play_marks else R.string.play_score) + "   " + high.toInt())
        Canvas(Modifier.fillMaxWidth().height(180.dp)) {
            for (i in 0..4) {
                val y = i * size.height / 4
                drawLine(axis, Offset(0f, y), Offset(size.width, y), 1.dp.toPx())
            }
            points.forEachIndexed { index, values ->
                fun at(i: Int) = Offset(size.width * turns.getInt(i) / last,
                    size.height * (high - values[i]) / (high - low))
                for (i in 1 until values.size) drawLine(colors[index], at(i - 1), at(i), 2.dp.toPx())
                drawCircle(colors[index], 4.dp.toPx(), at(values.lastIndex))
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(low.toInt().toString())
            Muted(tr(R.string.play_action) + "  0 – " + last)
        }
        lines.forEachIndexed { i, line ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                Canvas(Modifier.size(12.dp)) { drawCircle(colors[i]) }
                Text(line.name + "   " + points[i].first().toInt() + " → " + points[i].last().toInt())
            }
        }
    }
}
