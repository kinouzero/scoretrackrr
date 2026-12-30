package app.scoretrackrr.mobile

import android.content.Intent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import kotlinx.coroutines.delay
import org.json.JSONObject
import java.time.LocalDate
import kotlin.math.roundToInt

@Composable
internal fun MergePlayers(store: Engine, ids: List<String>, names: Map<String, String>,
                          dismiss: () -> Unit, saved: () -> Unit) {
    var keep by rememberSaveable(ids) { mutableStateOf(store.primaryPlayerId?.takeIf { it in ids } ?: ids.first()) }
    val source = ids.first { it != keep }
    var confirm by rememberSaveable(keep) { mutableStateOf(false) }
    var checked by remember(store.view, keep) { mutableStateOf(false) }
    var report by remember(store.view, keep) { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(store.view, keep) {
        report = store.insights("action" to "previewMerge", "id" to keep, "owner" to source)?.optJSONObject("merge")
        checked = true
    }
    val preview = report
    val enabled = preview != null && !preview.optBoolean("conflict") && !preview.optBoolean("busy") && !store.busy
    EditorDialog(tr(R.string.me_merge_title), tr(R.string.me_merge), enabled, dismiss, { confirm = true }) {
        Choice(tr(R.string.me_keep), keep, ids.map { it to names[it].orEmpty() }) { keep = it }
        when {
            !checked -> LinearProgressIndicator(Modifier.fillMaxWidth())
            preview == null -> Muted(tr(R.string.me_merge_error))
            preview.has("competition") -> Muted(tr(R.string.me_merge_competition, preview.getString("competition")))
            preview.optBoolean("conflict") -> Muted(tr(R.string.me_merge_block))
            preview.optBoolean("busy") -> Muted(tr(R.string.me_merge_busy))
            else -> {
                Text(tr(R.string.me_merge_info, names[source].orEmpty()))
                MetricLine(tr(R.string.me_matches), preview.optInt("matches"))
                MetricLine(tr(R.string.me_teams), preview.optInt("teams"))
            }
        }
    }
    if (confirm && enabled) Confirm(tr(R.string.me_merge_info, names[source].orEmpty()), { confirm = false }) {
        confirm = false
        store.run("mergePlayers", "id" to keep, "owner" to source) { saved() }
    }
}

@Composable
private fun MetricLine(title: String, value: Any) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
        Text(title, Modifier.weight(1f))
        Text(value.toString(), style = MaterialTheme.typography.titleMedium, modifier = Modifier.widthIn(max = 160.dp))
    }
}

private fun JSONObject.rate() = if (optInt("played") == 0) 0 else
    (optInt("wins") * 100.0 / optInt("played")).roundToInt()

@Composable
internal fun PersonalDashboard(store: Engine, id: String, name: String) {
    var day by remember { mutableStateOf(LocalDate.now()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000)
            day = LocalDate.now()
        }
    }
    var board by remember(id) { mutableStateOf<JSONObject?>(null) }
    var failed by remember(id) { mutableStateOf(false) }
    LaunchedEffect(store.view, id, day) {
        board = store.insights("action" to "personal", "id" to id)?.optJSONObject("personal")?.optJSONObject("dashboard")
        failed = board == null
    }
    var expanded by rememberSaveable(id) { mutableStateOf(false) }
    var annual by rememberSaveable(id) { mutableStateOf(false) }
    var goal by rememberSaveable(id) { mutableIntStateOf(store.matchGoal(id)) }
    if (failed) Muted(tr(R.string.me_unavailable))
    val data = board ?: return
    val task = data.getJSONObject("daily")
    val title = when (task.getString("kind")) {
        "win" -> R.string.me_win
        "twice" -> R.string.me_twice
        "variety" -> R.string.me_variety
        "team" -> R.string.me_team
        else -> R.string.me_finish
    }
    val years = data.list("years")
    Panel {
        Section(if (task.optInt("progress") == task.optInt("target")) LineIcons.Check else LineIcons.Flag, tr(R.string.me_daily))
        MetricLine(tr(title), task.optInt("progress").toString() + " / " + task.optInt("target"))
        MetricLine(tr(R.string.me_daily_streak), task.optInt("days"))
        OutlineButton(tr(R.string.me_progress), if (expanded) LineIcons.ChevronUp else LineIcons.ChevronDown,
            Modifier.fillMaxWidth()) { expanded = !expanded }
        if (expanded) {
            val current = data.getJSONObject("current")
            Period(tr(R.string.me_period), current)
            Period(tr(R.string.me_prior), data.getJSONObject("prior"))
            FieldLabel(tr(R.string.me_goal))
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton({ goal--; store.setMatchGoal(id, goal) }, enabled = goal > 1) {
                    Icon(LineIcons.Minus, tr(R.string.me_goal) + " −")
                }
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Title(current.optInt("played").toString() + " / " + goal)
                }
                IconButton({ goal++; store.setMatchGoal(id, goal) }, enabled = goal < 100) {
                    Icon(LineIcons.Plus, tr(R.string.me_goal) + " +")
                }
            }
            LinearProgressIndicator({ (current.optInt("played").toFloat() / goal).coerceIn(0f,1f) }, Modifier.fillMaxWidth())
            MetricLine(tr(R.string.me_streak), data.getJSONObject("overall").optInt("best"))
        }
        if (years.isNotEmpty()) OutlineButton(tr(R.string.me_annual), LineIcons.Star,
            Modifier.fillMaxWidth()) { annual = true }
    }
    if (annual && years.isNotEmpty()) YearCard(store, years, name) { annual = false }
}

@Composable
private fun Period(label: String, data: JSONObject) {
    val played = data.optInt("played")
    Title(label)
    val ratio = if (played == 0) "—" else data.rate().toString() + "%"
    MetricLine(tr(R.string.me_wins) + " / " + tr(R.string.me_matches), data.optInt("wins").toString() + " / " + played + " · " + ratio)
    LinearProgressIndicator({ data.rate() / 100f }, Modifier.fillMaxWidth())
}

@Composable
private fun YearCard(store: Engine, years: List<JSONObject>, name: String, dismiss: () -> Unit) {
    var selected by rememberSaveable { mutableStateOf(years.first().optString("year")) }
    val entry = years.firstOrNull { it.optString("year") == selected } ?: years.first()
    val summary = entry.getJSONObject("summary")
    val year = entry.optString("year")
    val game = store.view.list("games").firstOrNull { it.id == summary.optString("favorite") }?.name ?: "—"
    val context = LocalContext.current
    val lines = listOf(tr(R.string.me_matches) to summary.optString("played"), tr(R.string.me_wins) to summary.optString("wins"),
        tr(R.string.me_games) to summary.optString("games"), tr(R.string.me_favorite) to (game + " × " + summary.optInt("favoriteCount")),
        tr(R.string.me_streak) to summary.optString("best"))
    val header = "$name · $year"
    Dialog(onDismissRequest = dismiss) {
        Surface(shape = MaterialTheme.shapes.extraLarge) {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(18.dp), verticalArrangement = spacing) {
                if (years.size > 1) Choice(tr(R.string.me_annual), year,
                    years.map { it.optString("year").let { code -> code to code } }) { selected = it }
                Title(header)
                Text(summary.rate().toString() + "%", style = MaterialTheme.typography.displaySmall,
                    color = MaterialTheme.colorScheme.primary)
                Muted(tr(R.string.me_ratio))
                for ((label, value) in lines) MetricLine(label, value)
                Primary(tr(R.string.me_annual_share), LineIcons.Upload) {
                    val text = "Scoretrackrr · $header\n" + lines.joinToString("\n") { it.first + " · " + it.second }
                    val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
                    context.startActivity(Intent.createChooser(intent, null))
                }
                OutlineButton(tr(R.string.cancel), LineIcons.Close, Modifier.fillMaxWidth(), onClick = dismiss)
            }
        }
    }
}

@Composable
internal fun PersonalResult(store: Engine, id: String, matchId: String) {
    var report by remember(id, matchId) { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(id, matchId, store.view) {
        report = store.insights("action" to "personal", "id" to id, "matchId" to matchId)
            ?.optJSONObject("personal")?.optJSONObject("debrief")
    }
    val data = report ?: return
    val prior = data.getJSONObject("previous")
    Panel {
        Section(LineIcons.Stats, tr(R.string.me_debrief))
        if (data.optBoolean("record") || data.optBoolean("newStreak")) {
            Surface(shape = controlShape, color = MaterialTheme.colorScheme.primaryContainer) {
                Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = spacing) {
                    if (data.optBoolean("record")) Section(LineIcons.Star, tr(R.string.me_record))
                    if (data.optBoolean("newStreak")) Section(LineIcons.Sparkle, tr(R.string.me_new_streak) + " × " + data.optInt("streak"))
                }
            }
        }
        if (prior.optInt("played") == 0) Muted(tr(R.string.me_first))
        else {
            val wins = prior.optInt("wins") + if (data.optBoolean("win")) 1 else 0
            val after = (100.0 * wins / (prior.optInt("played") + 1)).roundToInt()
            MetricLine(tr(R.string.me_compare), prior.rate().toString() + "% → " + after + "%")
        }
        if (data.has("average") && data.has("points"))
            MetricLine(tr(R.string.me_score), data.optString("points") + " / " + data.optString("average"))
    }
}
