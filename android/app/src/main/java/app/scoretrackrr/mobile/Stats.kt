package app.scoretrackrr.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONObject
import java.time.format.TextStyle
import kotlin.math.roundToInt

private enum class StatsTab(val label: Int) {
    General(R.string.stats_overview), Opponents(R.string.stats_opponents), Progress(R.string.stats_progress)
}

@Composable
internal fun StatsScreen(view: JSONObject, store: Engine) {
    val primaryId = store.primaryPlayerId
    var teams by rememberSaveable { mutableStateOf(false) }
    var game by rememberSaveable { mutableStateOf("") }
    var selected by rememberSaveable { mutableStateOf(primaryId.orEmpty()) }
    val data = remember(view, teams, game, selected, primaryId) {
        statsData(view, teams, game, selected, primaryId)
    }
    val gameId = data.gameId
    var tab by rememberSaveable { mutableStateOf(StatsTab.General) }
    var period by rememberSaveable { mutableIntStateOf(6) }
    // Keep the month when drilling into a game or comparing another profile.
    var month by rememberSaveable(period) { mutableStateOf<String?>(null) }
    var report by rememberSaveable { mutableStateOf("") }
    when (report) {
        "seasons" -> return Seasons(store, gameId, teams) { report = "" }
        "darts" -> return DartsStatistics(store, if (teams) null else data.current) { report = "" }
    }
    val current = data.current
    // Discard incompatible restored IDs so they cannot reappear when a filter is removed.
    LaunchedEffect(game, selected, gameId, current) {
        game = gameId
        selected = current?.id.orEmpty()
    }
    val wide = screenWidth() >= 680.dp && LocalConfiguration.current.fontScale <= 1.3f
    val hasResults = data.rows.isNotEmpty() && (current == null || current !== data.unrankedPrimary)
    val general = tab == StatsTab.General
    val controls = @Composable {
        StatsControls(data, teams, wide && !(general && hasResults), changeScope = {
            if (teams != it) {
                teams = it
                selected = if (it) "" else primaryId.orEmpty()
            }
        }, changeGame = { game = it }, select = { selected = it })
        if (gameId.isNotEmpty()) TextButton({ game = "" }) {
            ButtonLabel(tr(R.string.stats_all_games), LineIcons.Close)
        }
    }
    val reports = @Composable {
        Shortcuts(listOf(
            Shortcut(tr(R.string.play_seasons), LineIcons.Star) { report = "seasons" },
            Shortcut(tr(R.string.lab_darts), LineIcons.Darts) { report = "darts" }
        ))
    }
    BackHandler(enabled = current != null) { selected = "" }
    key(teams, gameId, current?.id, tab) {
        Page {
            item { PageHeader(LineIcons.Stats, tr(R.string.stats_title)) }
            item {
                SectionTabs(StatsTab.entries.map { tr(it.label) }, tab.ordinal) { tab = StatsTab.entries[it] }
            }
            if (general && hasResults) {
                val summary = @Composable {
                    if (current == null) {
                        val counts = remember(view, teams, gameId) {
                            activityCounts(view.list("results"), teams, gameId, "")
                        }
                        Totals(data, teams, counts)
                    } else ProfileStats(current) { selected = "" }
                }
                if (wide) item {
                    Row(horizontalArrangement = spacing) {
                        Box(Modifier.weight(1f)) { summary() }
                        Column(Modifier.weight(1f), verticalArrangement = spacing) {
                            controls()
                            reports()
                        }
                    }
                } else {
                    item { summary() }
                    item { controls() }
                    item { reports() }
                }
            } else item { controls() }
            when {
                current != null && current === data.unrankedPrimary -> item {
                    Panel {
                        Section(LineIcons.Stats, tr(R.string.stats_empty))
                        Muted(tr(R.string.stats_empty_player, current.name))
                        OutlineButton(tr(R.string.stats_ranking), LineIcons.ArrowLeft) { selected = "" }
                    }
                }
                data.rows.isEmpty() -> item {
                    Panel {
                        Section(LineIcons.Stats, tr(if (teams) R.string.stats_no_teams else R.string.stats_empty))
                        Muted(tr(if (teams) R.string.stats_no_teams_hint else R.string.stats_empty_hint))
                    }
                }
                tab == StatsTab.Progress -> item {
                    val focus = month?.let(YearMonth::parse)
                    val zone = ZoneId.systemDefault()
                    val now = YearMonth.now(zone)
                    val results = remember(view) { view.list("results") }
                    val counts = remember(results, teams, gameId, current?.id, zone, now, period, focus) {
                        activityCounts(results, teams, gameId, current?.id.orEmpty(), zone, now, period, focus)
                    }
                    val activity = @Composable {
                        MonthChart(counts, current != null, period, focus, { period = it }, { month = it?.toString() })
                    }
                    val games = @Composable {
                        if (gameId.isEmpty() && counts.games.isNotEmpty()) {
                            GameChart(counts, current != null) { game = it }
                        }
                    }
                    if (wide && gameId.isEmpty() && counts.games.isNotEmpty()) {
                        Row(horizontalArrangement = spacing) {
                            Box(Modifier.weight(1f)) { activity() }
                            Box(Modifier.weight(1f)) { games() }
                        }
                    } else Column(verticalArrangement = spacing) {
                        activity()
                        games()
                    }
                }
                current == null -> {
                    if (tab == StatsTab.Opponents) item { Muted(tr(R.string.stats_select_opponents)) }
                    item { ScoreTable(data.rows, teams) { selected = it } }
                }
                tab == StatsTab.Opponents -> item { ScoreTable(current.list("opponents"), teams) }
            }
            if (general) {
                if (current != null && !teams && primaryId == current.id && gameId.isEmpty()) {
                    item("profile." + current.id) { PersonalDashboard(store, current.id, current.name) }
                }
                if (!hasResults) item { reports() }
                if (data.rows.isNotEmpty()) {
                    item { Muted((if (teams) "" else tr(R.string.stats_membership) + " ") + tr(R.string.stats_rule)) }
                }
            }
        }
    }
}

@Composable
private fun DartsStatistics(store: Engine, selectedPlayer: JSONObject?, close: () -> Unit) {
    BackHandler(onBack = close)
    var reports by remember(store.view) { mutableStateOf<List<JSONObject>?>(null) }
    var failed by remember(store.view) { mutableStateOf(false) }
    LaunchedEffect(store.view) {
        val result = store.dartsLab("stats", emptyMap(), "")
        reports = result?.list("reports")
        failed = result == null
    }
    Page {
        item { EventHeader(tr(R.string.lab_stats), close) }
        item {
            val rows = reports
            when {
                failed -> Text(tr(R.string.lab_stats_error), color = MaterialTheme.colorScheme.error)
                rows == null -> LinearProgressIndicator(Modifier.fillMaxWidth())
                else -> DartsReports(rows, selectedPlayer)
            }
        }
    }
}

@Composable
private fun StatsControls(data: StatsData, teams: Boolean, wide: Boolean, changeScope: (Boolean) -> Unit,
                          changeGame: (String) -> Unit, select: (String) -> Unit) {
    if (data.rows.isEmpty() && data.unrankedPrimary == null) {
        RosterTabs(teams, changeScope)
        return
    }
    val game = @Composable {
        Choice(tr(R.string.stats_game), data.gameId, listOf("" to tr(R.string.stats_all_games)) + data.games, changeGame)
    }
    val names = remember(data.rows, data.unrankedPrimary) {
        (data.rows + listOfNotNull(data.unrankedPrimary)).sortedBy { it.name }.map { it.id to it.name }
    }
    val person = @Composable {
        Choice(tr(if (teams) R.string.team else R.string.player), data.current?.id.orEmpty(),
            listOf("" to tr(if (teams) R.string.stats_all_teams else R.string.stats_all_players)) + names, select)
    }
    if (!wide && (LocalConfiguration.current.fontScale > 1.3f || screenWidth() < 360.dp)) {
        Column(verticalArrangement = spacing) {
            RosterTabs(teams, changeScope)
            if (data.games.isNotEmpty()) game()
            person()
        }
    } else Column(verticalArrangement = spacing) {
        if (!wide) RosterTabs(teams, changeScope)
        Row(horizontalArrangement = spacing, verticalAlignment = Alignment.Bottom) {
            if (wide) Box(Modifier.weight(1.3f)) { RosterTabs(teams, changeScope) }
            if (data.games.isNotEmpty()) Box(Modifier.weight(1f)) { game() }
            Box(Modifier.weight(1f)) { person() }
        }
    }
}

@Composable
private fun Totals(data: StatsData, teams: Boolean, counts: ActivityCounts) {
    Panel {
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly,
            verticalArrangement = spacing) {
            Metric(LineIcons.Matches, counts.played, tr(R.string.matches))
            Metric(if (teams) LineIcons.Teams else LineIcons.Player, data.rows.size,
                tr(if (teams) R.string.teams else R.string.players))
            Metric(LineIcons.Dice, counts.games.size, tr(R.string.games))
        }
    }
}

@Composable
private fun Metric(icon: ImageVector, count: Int, label: String) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
            Symbol(icon, 27)
            Text(count.toString(), fontSize = 27.sp, fontWeight = FontWeight.ExtraBold)
        }
        Text(label, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun JSONObject.rate() = optInt("wins").toFloat() / optInt("played").coerceAtLeast(1)
private fun JSONObject.percent() = (rate() * 100).roundToInt().toString() + "%"

@Composable
private fun ScoreTable(rows: List<JSONObject>, teams: Boolean, select: ((String) -> Unit)? = null) {
    val opponent = select == null
    var page by rememberSaveable { mutableIntStateOf(0) }
    val pageSize = 5
    val pages = (rows.size + pageSize - 1) / pageSize
    val index = page.coerceAtMost((pages - 1).coerceAtLeast(0))
    Panel {
        Section(if (opponent) LineIcons.Teams else LineIcons.Matches,
            tr(if (opponent) R.string.stats_duels else R.string.stats_ranking))
        if (opponent) Muted(tr(if (teams) R.string.stats_team_hint else R.string.stats_duel_hint))
        if (rows.isEmpty()) Muted(tr(R.string.stats_no_duels))
        else {
            Muted(listOf(R.string.stats_short_wins to R.string.won, R.string.stats_short_losses to R.string.lost,
                R.string.stats_short_draws to R.string.draws).map { (k, v) -> tr(k) + " · " + tr(v) }.joinToString("   "))
            val start = index * pageSize
            rows.subList(start, minOf(start + pageSize, rows.size)).forEachIndexed { offset, row ->
                if (offset > 0) HorizontalDivider()
                Standing(row, select)
            }
            if (pages > 1) MatchPager(index, pages, true) { page = it }
        }
    }
}

@Composable
private fun Standing(row: JSONObject, select: ((String) -> Unit)?) {
    val c = MaterialTheme.colorScheme
    val recent = if (select == null) row.recentOutcomes(5) else emptyList()
    val duels = if (recent.isEmpty()) "" else tr(R.string.stats_recent_duels) + " · "
    val spoken = recent.map { tr(when (it) {
        "wins" -> R.string.won
        "losses" -> R.string.lost
        else -> R.string.draws
    }) }
    val summary = listOf(row.name, tr(R.string.stats_played) + " " + row.optInt("played"),
        tr(R.string.won) + " " + row.optInt("wins"), tr(R.string.lost) + " " + row.optInt("losses"),
        tr(R.string.draws) + " " + row.optInt("draws"), tr(R.string.stats_rate) + " " + row.percent())
        .joinToString(", ") + if (recent.isEmpty()) "" else ", " + duels + spoken.joinToString(", ")
    Column(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .then(if (select != null) Modifier.clickable { select(row.id) } else Modifier)
        .clearAndSetSemantics { contentDescription = summary },
        verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(row.name, Modifier.weight(1f), fontSize = 15.sp, fontWeight = FontWeight.Bold)
            FieldLabel(row.percent())
            if (select != null) Icon(LineIcons.ArrowRight, null, Modifier.size(16.dp), tint = c.primary)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(tr(R.string.stats_played) + " · " + row.optInt("played"), color = c.onSurfaceVariant, fontSize = 13.sp)
            Text(row.optInt("wins").toString() + " " + tr(R.string.stats_short_wins), color = c.tertiary, fontSize = 13.sp)
            Text(row.optInt("losses").toString() + " " + tr(R.string.stats_short_losses), color = c.error, fontSize = 13.sp)
            Text(row.optInt("draws").toString() + " " + tr(R.string.stats_short_draws), color = c.onSurfaceVariant, fontSize = 13.sp)
        }
        LinearProgressIndicator({ row.rate() }, Modifier.fillMaxWidth().height(5.dp),
            trackColor = c.surfaceContainer, drawStopIndicator = {})
        if (recent.isNotEmpty()) {
            val outcomes = recent.map { tr(when (it) {
                "wins" -> R.string.stats_short_wins
                "losses" -> R.string.stats_short_losses
                else -> R.string.stats_short_draws
            }) }
            Text(duels + outcomes.joinToString("  "), color = c.onSurfaceVariant, fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun FormMetric(label: Int, value: String, tint: Color) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
        Muted(tr(label), Modifier.weight(1f))
        Text(value, fontWeight = FontWeight.Bold, color = tint)
    }
}

@Composable
private fun ProfileStats(row: JSONObject, reset: () -> Unit) {
    val c = MaterialTheme.colorScheme
    val largeText = LocalConfiguration.current.fontScale >= 1.5f
    val colors = mapOf("wins" to c.tertiary, "losses" to c.error, "draws" to c.warning)
    val labels = mapOf("wins" to R.string.won, "losses" to R.string.lost, "draws" to R.string.draws)
    val short = mapOf("wins" to R.string.stats_short_wins, "losses" to R.string.stats_short_losses, "draws" to R.string.stats_short_draws)
    Panel {
        val identity = @Composable {
            Column {
                Title(row.name)
                Muted(tr(R.string.stats_played) + " · " + row.optInt("played"))
            }
        }
        if (largeText) {
            identity()
            OutlineButton(tr(R.string.stats_ranking), LineIcons.ArrowLeft, onClick = reset)
        } else Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { identity() }
            OutlineButton(tr(R.string.stats_ranking), LineIcons.ArrowLeft, onClick = reset)
        }
        val ring = @Composable {
            Box(Modifier.size(if (largeText) 172.dp else 120.dp), contentAlignment = Alignment.Center) {
                Canvas(Modifier.fillMaxSize().padding(5.dp)) {
                    var start = -90f
                    colors.forEach { (key, color) ->
                        val sweep = 360f * row.optInt(key) / row.optInt("played").coerceAtLeast(1)
                        if (sweep > 0) drawArc(color, start, sweep, false, style = Stroke(width = 8.dp.toPx()))
                        start += sweep
                    }
                }
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(row.percent(), fontSize = 22.sp, fontWeight = FontWeight.ExtraBold)
                    Text(tr(R.string.stats_rate), fontSize = 11.sp, color = c.onSurfaceVariant,
                        textAlign = TextAlign.Center, modifier = Modifier.padding(horizontal = 12.dp))
                }
            }
        }
        val breakdown = @Composable {
            Column(verticalArrangement = spacing) {
                colors.forEach { (key, color) ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(8.dp).clip(controlShape).background(color))
                        Muted(tr(labels.getValue(key)), Modifier.weight(1f).padding(start = 7.dp))
                        FieldLabel(row.optInt(key).toString())
                    }
                }
            }
        }
        if (largeText) {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { ring() }
            breakdown()
        } else Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
            ring()
            Box(Modifier.weight(1f)) { breakdown() }
        }
        HorizontalDivider()
        val locale = LocalConfiguration.current.locales[0]
        remember(row, locale) { row.playerForm(locale) }?.let { form ->
            var expanded by rememberSaveable(row.id) { mutableStateOf(false) }
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { expanded = !expanded },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                Box(Modifier.weight(1f)) { FormMetric(R.string.stats_current_streak, form.current.toString(), c.tertiary) }
                Icon(if (expanded) LineIcons.ChevronUp else LineIcons.ChevronDown, null, tint = c.primary)
            }
            if (expanded) {
                FormMetric(R.string.stats_best_streak, form.best.toString(), c.primary)
                form.record?.let { FormMetric(R.string.stats_record, it, c.onSurface) }
                form.trend?.let { change ->
                    val value = if (change > 0) "+$change" else change.toString()
                    val color = when {
                        change > 0 -> c.tertiary
                        change < 0 -> c.error
                        else -> c.onSurface
                    }
                    FormMetric(R.string.stats_trend, tr(R.string.stats_change, value), color)
                }
            }
        }
        row.optJSONObject("form")?.let { form ->
            form.optJSONObject("rival")?.let { rival ->
                FormMetric(R.string.toughest_rival, rival.name + " · " + tr(R.string.lost) + " " +
                    rival.optInt("count") + "/" + rival.optInt("played"), c.onSurface)
            }
            form.optJSONObject("partner")?.let { partner ->
                FormMetric(R.string.best_teammate, partner.name + " · " + tr(R.string.won) + " " +
                    partner.optInt("count") + "/" + partner.optInt("played"), c.onSurface)
            }
        }
        Muted(tr(R.string.stats_form))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            row.recentOutcomes(10).forEach { key ->
                val color = colors.getValue(key)
                val outcome = tr(labels.getValue(key))
                Text(tr(short.getValue(key)), Modifier.clearAndSetSemantics { contentDescription = outcome }.clip(RoundedCornerShape(6.dp)).background(color.copy(alpha = .12f))
                    .padding(6.dp), color = color, fontWeight = FontWeight.Bold, fontSize = 12.sp)
            }
        }
    }
}

@Composable
private fun MonthChart(counts: ActivityCounts, detail: Boolean, period: Int, focus: YearMonth?,
                       setPeriod: (Int) -> Unit, select: (YearMonth?) -> Unit) {
    val locale = LocalConfiguration.current.locales[0]
    val full = DateTimeFormatter.ofPattern("LLLL yyyy", locale)
    val peak = counts.months.values.maxOrNull()?.coerceAtLeast(1) ?: 1
    val c = MaterialTheme.colorScheme
    val selected = focus?.takeIf { it in counts.months }
    Panel {
        Section(LineIcons.Stats, tr(R.string.stats_activity))
        val periods = listOf(3, 6, 12)
        val label = tr(R.string.stats_months_in_view)
        val range = if (period == 6) tr(R.string.stats_months) else pluralStringResource(R.plurals.stats_month_span, period, period)
        Box(Modifier.semantics {
            contentDescription = label
            stateDescription = range
        }) {
            SectionTabs(periods.map { pluralStringResource(R.plurals.stats_month_span, it, it) }, periods.indexOf(period)) {
                setPeriod(periods[it])
            }
        }
        key(period) {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val width = (maxWidth / period).coerceAtLeast(48.dp * LocalConfiguration.current.fontScale)
                val initial = with(LocalDensity.current) {
                    selected?.let { width.roundToPx() * counts.months.keys.indexOf(it) } ?: Int.MAX_VALUE
                }
                Row(Modifier.horizontalScroll(rememberScrollState(initial)),
                    verticalAlignment = Alignment.Bottom) {
                    counts.months.forEach { (month, total) ->
                        val active = month == selected
                        val description = month.format(full) + " · " + tr(R.string.stats_played) + " " + total
                        Column(Modifier.width(width).heightIn(min = 126.dp)
                            .selectable(active, role = Role.Button) { select(if (active) null else month) }
                            .clearAndSetSemantics { contentDescription = description },
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Bottom) {
                            FieldLabel(total.toString())
                            val tint = if (active) c.tertiary else c.primary.copy(alpha = if (selected == null) 1f else .45f)
                            Box(Modifier.padding(vertical = 5.dp).width(22.dp)
                                .height((82f * total / peak).coerceAtLeast(2f).dp)
                                .clip(RoundedCornerShape(4.dp)).background(tint))
                            Text(month.month.getDisplayName(TextStyle.SHORT, locale), fontSize = 11.sp,
                                color = c.onSurfaceVariant)
                        }
                    }
                }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Title(selected?.format(full) ?: tr(R.string.stats_all_months), Modifier.weight(1f))
            if (selected != null) IconButton({ select(null) }) {
                Icon(LineIcons.Close, tr(R.string.stats_all_months))
            }
        }
        FormMetric(R.string.stats_played, counts.played.toString(), c.primary)
        if (detail) FormMetric(R.string.won, counts.games.sumOf { it.wins }.toString(), c.tertiary)
    }
}

@Composable
private fun GameChart(counts: ActivityCounts, detail: Boolean, filter: (String) -> Unit) {
    val c = MaterialTheme.colorScheme
    var page by remember(counts.games) { mutableIntStateOf(0) }
    val pages = (counts.games.size + 4) / 5
    Panel {
        Section(LineIcons.Dice, tr(if (detail) R.string.stats_wins_by_game else R.string.stats_games))
        counts.games.drop(page * 5).take(5).forEach { game ->
            Row(Modifier.clickable { filter(game.id) }.heightIn(min = 48.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                GameArt(game.id, 32)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Row {
                        Text(game.name, Modifier.weight(1f), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        FieldLabel(if (detail) "${game.wins} / ${game.played}" else game.played.toString())
                    }
                    val rate = if (detail) game.wins.toFloat() / game.played else game.played.toFloat() / counts.played
                    LinearProgressIndicator({ rate }, Modifier.fillMaxWidth().height(6.dp), trackColor = c.surfaceContainer,
                        drawStopIndicator = {})
                }
                Icon(LineIcons.ArrowRight, null, Modifier.size(16.dp), tint = c.primary)
            }
        }
        if (pages > 1) MatchPager(page, pages, true) { page = it }
    }
}
