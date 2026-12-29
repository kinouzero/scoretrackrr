package app.scoretrackrr.mobile

import android.content.Context
import android.graphics.Paint
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.*

private val drills = mapOf(
    "clock" to (R.string.lab_clock to R.string.lab_clock_help),
    "doubles" to (R.string.lab_doubles to R.string.lab_doubles_help),
    "triples" to (R.string.lab_triples to R.string.lab_triples_help),
    "checkout" to (R.string.lab_checkout to R.string.lab_checkout_help),
    "sprint" to (R.string.lab_sprint to R.string.lab_sprint_help),
    "lights" to (R.string.lab_lights to R.string.lab_lights_help),
    "coach" to (R.string.lab_coach to R.string.lab_coach_help),
    "ghost" to (R.string.lab_ghost to R.string.lab_ghost_help),
    "x01" to (R.string.lab_x01 to R.string.lab_x01_help),
    "cricket" to (R.string.lab_cricket to R.string.lab_cricket_help)
)

// Serialize hardware frames, manual inputs and the clock against the latest saved session.
private class Practice(context: Context, private val store: Engine, private val scope: CoroutineScope) {
    private val saved = context.getSharedPreferences("dartsPractice", Context.MODE_PRIVATE)
    private val tones = DartsTones()
    private val queue = Mutex()
    val board = GranBoard(context) { _, frame -> send("board", mapOf("frame" to frame)) }
    var mode by mutableStateOf("clock")
    var session by mutableStateOf<JSONObject?>(null)
        private set
    var reports by mutableStateOf<List<JSONObject>>(emptyList())
        private set
    var ghosts by mutableStateOf<List<JSONObject>>(emptyList())
        private set
    var coaches by mutableStateOf<List<JSONObject>>(emptyList())
        private set
    var failed by mutableStateOf(false)
        private set
    var loading by mutableStateOf(true)
        private set

    fun load(stats: Boolean) {
        if (stats) {
            board.disconnect()
            send("stats")
        } else if (saved.contains("v1")) send("resume")
        else loading = false
    }

    fun send(action: String, values: Map<String, String> = emptyMap()) {
        val source = board.session
        scope.launch {
            queue.withLock {
                if (action == "board" && (!store.canDiagnose || !board.accepting || source !== board.session ||
                        !store.drive.foreground || session?.optString("status") != "active")) return@withLock
                if (action == "reset") {
                    saved.edit { remove("v1") }
                    session = null
                    failed = false
                    board.disconnect()
                    return@withLock
                }
                val result = store.dartsLab(action, values, saved.getString("v1", "") ?: "")
                loading = false
                failed = result == null
                if (result == null) return@withLock
                if (action == "stats") {
                    reports = result.list("reports")
                    return@withLock
                }
                if (action == "plans") {
                    ghosts = result.list("ghosts")
                    coaches = result.list("coaches")
                    return@withLock
                }
                val state = result.getJSONObject("session")
                saved.edit { putString("v1", result.getString("data")) }
                session = state
                mode = state.getString("mode")
                if (store.sound && result.has("sound")) tones.play(result.getString("sound"))
                if (source === board.session && board.accepting) {
                    val frames = result.optJSONArray("boardWrites")
                    if (state.optString("status") != "active") board.finish(frames)
                    else if (frames != null) board.write(frames)
                }
            }
        }
    }

    fun close() {
        board.disconnect()
        tones.close()
    }
}

@Composable
internal fun DartsLab(store: Engine, close: () -> Unit) {
    val context = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    val lab = remember(store) { Practice(context, store, scope) }
    var stats by rememberSaveable { mutableStateOf(false) }
    var confirm by remember { mutableStateOf(false) }
    val session = lab.session
    val active = session?.optString("status") == "active"
    val toggle = boardToggle(lab.board, "practice") { (active || session == null) && !stats && store.canDiagnose }
    val deadline = session?.optLong("deadline") ?: 0L
    var left by remember(deadline) { mutableLongStateOf(0L) }
    DisposableEffect(lab) { onDispose { lab.close() } }
    LaunchedEffect(stats) { lab.load(stats) }
    LaunchedEffect(store.canDiagnose) { if (!store.canDiagnose) lab.board.disconnect() }
    LaunchedEffect(deadline, active, stats) {
        if (deadline > 0 && active && !stats) {
            while (true) {
                val remaining = deadline - System.currentTimeMillis()
                left = (remaining.coerceAtLeast(0) + 999) / 1000
                if (remaining <= 0) break
                delay(remaining.coerceAtMost(500))
            }
            lab.send("resume")
        }
    }
    if (confirm) Confirm(tr(R.string.lab_confirm), { confirm = false }) { lab.send("reset") }
    val listState = rememberLazyListState()
    LaunchedEffect(stats, session?.optString("mode")) { listState.scrollToItem(0) }
    LazyColumn(Modifier.fillMaxSize(), state = listState, verticalArrangement = Arrangement.spacedBy(10.dp), contentPadding = bottomGap) {
        item {
            Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
                Title(tr(R.string.lab_title), Modifier.weight(1f))
                OutlineButton(tr(R.string.back), LineIcons.ArrowLeft, onClick = close)
            }
        }
        item {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                for (report in listOf(false, true)) {
                    SegmentedButton(selected = stats == report, onClick = { stats = report },
                        shape = SegmentedButtonDefaults.itemShape(if (report) 1 else 0, 2),
                        icon = { Icon(if (report) LineIcons.Stats else LineIcons.Darts, null, Modifier.size(18.dp)) }) {
                        Text(tr(if (report) R.string.lab_stats else R.string.lab_practice))
                    }
                }
            }
        }
        if (lab.failed) item { Text(tr(R.string.lab_invalid), color = MaterialTheme.colorScheme.error) }
        when {
            lab.loading -> item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
            stats -> item { Reports(lab.reports) }
            session == null -> item { Setup(lab, store.canDiagnose, toggle) }
            else -> {
                item { ScorePanel(session, left) }
                if (active) {
                    item { BoardControls(lab.board, store.canDiagnose, toggle) }
                    val linked = lab.board.connecting || lab.board.connected
                    if (session.optBoolean("waiting")) {
                        item {
                            if (linked) Title(tr(R.string.lab_button))
                            else Primary(tr(R.string.lab_next), LineIcons.ArrowRight) { lab.send("next") }
                        }
                    } else if (!linked) item { Pad(lab) }
                }
                item {
                    Row(horizontalArrangement = spacing) {
                        if (session.optInt("darts") > 0 && session.optString("status") != "expired")
                            OutlineButton(tr(R.string.lab_undo), LineIcons.Undo, Modifier.weight(1f)) { lab.send("undo") }
                        SoftButton(tr(R.string.lab_finish), LineIcons.Replay, Modifier.weight(1f)) {
                            if (active) confirm = true else lab.send("reset")
                        }
                    }
                }
                if (session.optInt("darts") > 0) {
                    if (session.optInt("goal") > 0 || lab.mode == "lights") item {
                        PairLine(R.string.lab_hit_rate, percent(session.getInt("hits"), session.getInt("darts")))
                    }
                    item { Heatmap(session) }
                }
            }
        }
    }
}

@Composable
private fun BoardControls(board: GranBoard, available: Boolean, toggle: (() -> Unit)?) {
    if (!available) return Muted(tr(R.string.lab_pause))
    val label = when {
        board.connected -> R.string.lab_disconnect
        board.connecting -> R.string.lab_connecting
        else -> R.string.lab_board
    }
    if (board.connected || board.connecting)
        Primary(tr(label), LineIcons.Bluetooth, toggle != null) { toggle?.invoke() }
    else OutlineButton(tr(label), LineIcons.Bluetooth, Modifier.fillMaxWidth(), toggle != null) { toggle?.invoke() }
    if (board.error) Text(tr(R.string.lab_connection_error), color = MaterialTheme.colorScheme.error)
}

@Composable
private fun Setup(lab: Practice, available: Boolean, toggle: (() -> Unit)?) {
    var seconds by rememberSaveable { mutableStateOf("0") }
    var level by rememberSaveable { mutableStateOf("2") }
    var finish by rememberSaveable { mutableStateOf("40") }
    var start by rememberSaveable { mutableStateOf("301") }
    var doubleOut by rememberSaveable { mutableStateOf(true) }
    val mode = lab.mode
    val bot = mode == "x01" || mode == "cricket"
    var ghostID by rememberSaveable { mutableStateOf("") }
    var coachID by rememberSaveable { mutableStateOf("") }
    val ghost = lab.ghosts.find { it.id == ghostID } ?: lab.ghosts.firstOrNull()
    val coach = lab.coaches.find { it.id == coachID } ?: lab.coaches.firstOrNull()
    val missing = (mode == "ghost" && ghost == null) || (mode == "coach" && coach == null)
    val timed = mode == "sprint" || mode == "lights"
    val time = if (bot || mode == "ghost") "0" else if (timed && seconds == "0") "60" else seconds
    LaunchedEffect(mode) {
        if (mode == "ghost" || mode == "coach") lab.send("plans")
    }
    Panel {
        Choice(tr(R.string.lab_challenge), mode, drills.map { (id, value) -> id to tr(value.first) }) {
            lab.mode = it
        }
        Muted(tr(drills.getValue(mode).second))
        if (mode == "ghost") {
            if (ghost == null) Muted(tr(R.string.lab_ghost_empty))
            else Recordings(lab.ghosts, ghost) { ghostID = it }
        }
        if (mode == "coach") {
            if (coach == null) Muted(tr(R.string.lab_coach_empty))
            else {
                Choice(tr(R.string.lab_report), coach.id, lab.coaches.map { it.id to it.name }) { coachID = it }
                PersonalPlan(coach)
            }
        }
        if (mode == "checkout") Choice(tr(R.string.lab_target), finish,
            listOf(24, 32, 40, 50, 62, 81, 87, 100, 121, 170).map { it.toString() to it.toString() }) { finish = it }
        if (mode == "x01") {
            Choice(tr(R.string.lab_start_score), start, (101..701 step 100).map {
                it.toString() to it.toString()
            }) { start = it }
            MatchToggle(tr(R.string.lab_double_out), doubleOut) { doubleOut = it }
        }
        if (bot) {
            Choice(tr(R.string.lab_level), level, listOf("1" to tr(R.string.lab_beginner),
                "2" to tr(R.string.lab_regular), "3" to tr(R.string.lab_expert))) { level = it }
        } else if (mode != "ghost" && !missing) {
            val options = listOf(0, 30, 60, 120, 180).filter { !timed || it > 0 }
            Choice(tr(R.string.lab_timer), time, options.map {
                it.toString() to if (it == 0) tr(R.string.lab_untimed) else "$it s"
            }) { seconds = it }
            if (time != "0") Muted(tr(R.string.lab_timer_help))
        }
        if (!missing || lab.board.session != null) BoardControls(lab.board, available, toggle)
        Primary(tr(R.string.lab_start), LineIcons.Play, !lab.board.connecting && !missing) {
            lab.send("start", mapOf("mode" to mode, "start" to if (mode == "checkout") finish else start,
                "ghost" to ghost?.id.orEmpty(), "coach" to coach?.id.orEmpty(),
                "level" to level, "doubleOut" to doubleOut.toString(), "seconds" to time))
        }
        Muted(tr(R.string.lab_notice))
    }
}

@Composable
private fun ghostRules(cricket: Boolean, points: Boolean, doubleOut: Boolean): String =
    if (cricket) tr(if (points) R.string.lab_points else R.string.lab_no_points)
    else tr(if (doubleOut) R.string.lab_double_out else R.string.lab_plain)

@Composable
private fun Recordings(legs: List<JSONObject>, ghost: JSONObject, pick: (String) -> Unit) {
    val locale = LocalConfiguration.current.locales[0]
    val options = remember(legs, locale) {
        val date = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT)
            .withLocale(locale).withZone(ZoneId.systemDefault())
        legs.map { leg ->
            val game = if (leg.getBoolean("cricket")) "Cricket" else leg.getString("start")
            val stamp = date.format(Instant.parse(leg.getString("date")))
            leg.id to (leg.name + " · $game #" + leg.getInt("leg") + " · $stamp")
        }
    }
    Choice(tr(R.string.lab_ghost_leg), ghost.id, options, pick)
    val rules = ghostRules(ghost.getBoolean("cricket"), ghost.getBoolean("points"), ghost.getBoolean("doubleOut"))
    Muted(rules + " · " + tr(R.string.lab_visits) + " · " + ghost.getInt("count"))
    if (ghost.getBoolean("points")) Muted(tr(R.string.lab_ghost_points))
}

@Composable
private fun PersonalPlan(coach: JSONObject) {
    val targets = coach.list("targets")
    for (factor in listOf(2, 1)) {
        val rows = targets.filter { it.getInt("multiplier") == factor }
        if (rows.isEmpty()) continue
        FieldLabel(tr(if (factor == 2) R.string.lab_double_misses else R.string.lab_weak))
        Row(horizontalArrangement = spacing) {
            rows.forEach { row ->
                val digit = row.getInt("sector")
                val name = if (digit == 25) tr(R.string.match_bull) else digit.toString()
                val label = if (factor == 2) row.getInt("missed").toString() + " / " + row.getInt("attempts")
                    else row.getInt("hits").toString() + " " + tr(R.string.lab_progress)
                Value(label, if (factor == 2) "D$name" else name)
            }
        }
    }
}

@Composable
private fun percent(count: Int, total: Int): String =
    NumberFormat.getPercentInstance(LocalConfiguration.current.locales[0]).apply { maximumFractionDigits = 1 }
        .format(count.toDouble() / total.coerceAtLeast(1))

@Composable
private fun ScorePanel(state: JSONObject, left: Long) {
    val mode = state.getString("mode")
    val game = state.getString("game")
    val goal = state.getInt("goal")
    val hits = state.getInt("hits")
    val darts = state.getInt("darts")
    val bot = game == "x01" || game == "cricket"
    val rival = if (mode == "ghost") state.getString("source") else tr(R.string.lab_computer)
    val status = when (state.optString("status")) {
        "won" -> R.string.lab_won
        "lost" -> if (mode == "ghost") R.string.lab_ghost_won else R.string.lab_lost
        "draw" -> R.string.lab_draw
        "limit" -> R.string.lab_limit
        "expired" -> R.string.lab_expired
        else -> null
    }
    Panel {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Title(tr(drills.getValue(mode).first), Modifier.weight(1f))
            if (status == null && state.has("deadline"))
                Tag(String.format(LocalConfiguration.current.locales[0], "%d:%02d", left / 60, left % 60), MaterialTheme.colorScheme.primary)
        }
        if (mode == "ghost") {
            val rules = ghostRules(game == "cricket", state.getBoolean("cricketPoints"), state.getBoolean("doubleOut"))
            val start = if (game == "x01") state.getString("start") + " · " else ""
            Muted(start + rules + " · " + tr(R.string.lab_visits) + " · " +
                state.getInt("visits") + "/" + state.getInt("visitCount"))
        } else if (mode == "coach") {
            Muted(state.getString("source"))
        } else if (bot) {
            val level = when (state.getInt("level")) {
                1 -> R.string.lab_beginner
                2 -> R.string.lab_regular
                else -> R.string.lab_expert
            }
            val start = if (mode == "x01") " · " + state.optString("start") else ""
            val out = if (mode == "x01" && state.optBoolean("doubleOut")) " · " + tr(R.string.lab_double_out) else ""
            Muted(tr(level) + start + out)
        }
        if (status != null) Section(LineIcons.Flag, tr(status))
        Row(horizontalArrangement = spacing) {
            if (goal > 0 || mode == "lights") {
                Value(tr(R.string.lab_target), state.optString("target").ifEmpty { if (status == R.string.lab_won) "✓" else "—" })
                Value(tr(R.string.lab_progress), if (mode == "lights") hits.toString() else "$hits/$goal")
            } else {
                Value(tr(if (bot) R.string.lab_you else R.string.lab_score), state.optString("score"))
                if (bot) Value(rival, state.optString("opponent"))
            }
            Value(tr(R.string.lab_darts), darts.toString())
        }
        if (game == "cricket") {
            CricketLine(listOf("20", "19", "18", "17", "16", "15", tr(R.string.match_bull)),
                MaterialTheme.colorScheme.onSurfaceVariant, "")
            CricketLine(state.strings("marks"), MaterialTheme.colorScheme.primary, tr(R.string.lab_you))
            CricketLine(state.strings("opponentMarks"), MaterialTheme.colorScheme.onSurface, rival)
        }
        // Reserve room from the first throw so rapid taps never move the keypad.
        if (status == null && (mode == "checkout" || game == "x01"))
            Section(LineIcons.Darts, state.strings("checkout").joinToString(" → ").ifEmpty { "—" })
        fun visit(key: String) = state.strings(key).joinToString(" · ").ifEmpty { "— · — · —" }
        val bust = state.optBoolean("bust")
        PairLine(if (bust) R.string.lab_bust else R.string.lab_you, visit("recent"), bust)
        if (bot) Row(horizontalArrangement = spacing) {
            Muted(rival, Modifier.weight(1f))
            FieldLabel(visit("reply"))
        }
    }
}

@Composable
private fun RowScope.Value(label: String, number: String) {
    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
        Muted(label)
        Text(number, fontSize = 25.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.primary)
    }
}

@Composable
private fun CricketLine(items: List<String>, tint: Color, label: String? = null) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (label != null) Text(label, Modifier.width(70.dp), color = tint, fontSize = 12.sp)
        items.forEach { Text(it, Modifier.weight(1f), color = tint, textAlign = TextAlign.Center, fontSize = 13.sp) }
    }
}

@Composable
private fun PairLine(label: Int, value: String, error: Boolean = false) {
    Row(horizontalArrangement = spacing) {
        val colors = MaterialTheme.colorScheme
        Text(tr(label), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium,
            color = if (error) colors.error else colors.onSurfaceVariant)
        FieldLabel(value)
    }
}

@Composable
private fun Pad(lab: Practice) {
    var factor by remember { mutableIntStateOf(1) }
    fun hit(sector: Int, multiplier: Int) {
        lab.send("throw", mapOf("sector" to sector.toString(), "multiplier" to multiplier.toString()))
        factor = 1
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf(R.string.lab_single, R.string.lab_double, R.string.lab_triple).forEachIndexed { index, label ->
                FilterChip(factor == index + 1, { factor = index + 1 }, { Text(tr(label)) }, Modifier.weight(1f))
            }
        }
        repeat(4) { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (n in (row * 5 + 1)..(row * 5 + 5)) {
                    val lit = lab.mode == "lights" && lab.session?.optString("target")?.filter { it.isDigit() } == n.toString()
                    TonalKey(n.toString(), lit) { hit(n, factor) }
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            TonalKey(tr(R.string.lab_miss)) { hit(0, 1) }
            TonalKey(tr(R.string.match_bull)) { hit(25, 1) }
            TonalKey(tr(R.string.diag_double_bull)) { hit(25, 2) }
        }
    }
}

@Composable
private fun RowScope.TonalKey(label: String, lit: Boolean = false, tap: () -> Unit) {
    val colors = if (lit) ButtonDefaults.buttonColors() else ButtonDefaults.filledTonalButtonColors()
    FilledTonalButton(tap, Modifier.weight(1f).heightIn(min = 45.dp).semantics { if (lit) selected = true },
        colors = colors, contentPadding = PaddingValues(4.dp)) {
        FieldLabel(label)
    }
}

@Composable
private fun Reports(players: List<JSONObject>) {
    if (players.isEmpty()) return Muted(tr(R.string.lab_empty))
    var id by rememberSaveable { mutableStateOf("") }
    val row = players.find { it.id == id } ?: players.first()
    val darts = row.getInt("darts")
    val chances = row.getInt("attempts")
    Column(verticalArrangement = spacing) {
        Choice(tr(R.string.lab_report), row.id, players.map { it.id to it.name }) { id = it }
        Panel {
            if (row.has("ppr")) {
                Trend(R.string.lab_ppr, row.getDouble("ppr"), row.strings("pprTrend"))
                PairLine(R.string.lab_best_visit, row.optString("bestVisit"))
                PairLine(R.string.lab_best_finish, row.optString("bestFinish"))
            }
            if (row.has("mpr")) Trend(R.string.lab_mpr, row.getDouble("mpr"), row.strings("mprTrend"))
            Muted(tr(R.string.lab_trend))
        }
        if (darts > 0) {
            Panel {
                PairLine(R.string.lab_darts, darts.toString())
                PairLine(R.string.lab_onboard, percent(darts - row.getInt("misses"), darts))
                PairLine(R.string.lab_doubles, row.optString("doubles") + " · " + percent(row.getInt("doubles"), darts))
                PairLine(R.string.lab_triples, row.optString("triples") + " · " + percent(row.getInt("triples"), darts))
                if (chances > 0) {
                    val finishes = row.getInt("finishes")
                    PairLine(R.string.lab_chances, "$finishes/$chances · " + percent(finishes, chances))
                    Muted(tr(R.string.lab_chance_help))
                }
            }
            Heatmap(row)
        } else Muted(tr(R.string.lab_nohits))
    }
}

@Composable
private fun Trend(label: Int, average: Double, recent: List<String>) {
    val locale = LocalConfiguration.current.locales[0]
    PairLine(label, String.format(locale, "%.2f", average))
    if (recent.size <= 1) return
    val numbers = recent.map { it.toDouble() }
    val peak = numbers.max().coerceAtLeast(.01)
    val formatter = NumberFormat.getNumberInstance(locale)
    Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        numbers.forEach { value ->
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(formatter.format(value), fontSize = 10.sp, maxLines = 1)
                Spacer(Modifier.fillMaxWidth().height((62 * value / peak).coerceAtLeast(2.0).dp)
                    .background(MaterialTheme.colorScheme.primary, MaterialTheme.shapes.extraSmall))
            }
        }
    }
}

private val around = listOf(20, 1, 18, 4, 13, 6, 10, 15, 2, 17, 3, 19, 7, 16, 8, 11, 14, 9, 12, 5)

@Composable
private fun Heatmap(row: JSONObject) {
    val rows = remember(row) {
        val matrix = row.getJSONArray("distribution")
        List(matrix.length()) { i -> List(3) { j -> matrix.getJSONArray(i).getInt(j) } }
    }
    val peak = rows.drop(1).flatten().max().coerceAtLeast(1)
    fun heat(count: Int, empty: Float): Color {
        if (count == 0) return Color(empty, empty, empty)
        val ratio = sqrt(count.toFloat() / peak)
        return Color(1f, 0.87f - 0.60f * ratio, 0.30f - 0.17f * ratio)
    }
    var details by remember { mutableStateOf(false) }
    Panel {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Title(tr(R.string.lab_heatmap), Modifier.weight(1f))
            Muted(tr(R.string.lab_miss) + " · " + rows[0][0])
        }
        Canvas(Modifier.align(Alignment.CenterHorizontally).widthIn(max = 380.dp).fillMaxWidth().aspectRatio(1f)) {
            val scale = size.minDimension * 0.45f
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = scale * .095f
                color = android.graphics.Color.WHITE
                isFakeBoldText = true
                textAlign = Paint.Align.CENTER
            }
            drawCircle(Color(0xFF171717), scale * 1.11f)
            around.forEachIndexed { index, digit ->
                val angle = index * 18f - 90f
                fun band(radius: Float, width: Float, column: Int) {
                    val shade = if ((index % 2 == 0) == (column == 0)) .21f else .32f
                    val r = radius * scale
                    drawArc(heat(rows[digit][column], shade), angle - 8.6f, 17.2f, false,
                        center - Offset(r, r), Size(2 * r, 2 * r), style = Stroke(width * scale))
                }
                band(.86f, .08f, 1)
                band(.68f, .26f, 0)
                band(.50f, .075f, 2)
                band(.30f, .30f, 0)
                val radians = angle * PI.toFloat() / 180f
                drawContext.canvas.nativeCanvas.drawText(digit.toString(), center.x + cos(radians) * scale,
                    center.y + sin(radians) * scale - (paint.ascent() + paint.descent()) / 2, paint)
            }
            drawCircle(heat(rows[21][0], .35f), scale * .14f)
            drawCircle(heat(rows[21][1], .18f), scale * .07f)
        }
        OutlineButton(tr(R.string.lab_hits), if (details) LineIcons.ChevronUp else LineIcons.ChevronDown,
            Modifier.fillMaxWidth()) { details = !details }
        if (details) {
            Muted(tr(R.string.lab_labels))
            for (i in 1..21) {
                CricketLine(listOf(if (i == 21) tr(R.string.match_bull) else i.toString()) + rows[i].mapIndexed { col, count ->
                    if (i == 21 && col == 2) "—" else count.toString()
                }, MaterialTheme.colorScheme.onSurface)
            }
        }
    }
}
