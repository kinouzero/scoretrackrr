package app.scoretrackrr.mobile

import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import org.json.JSONObject

internal fun secondsLeft(deadline: Long, now: Long, maximum: Int): Int =
    ((deadline - now + 999) / 1000).coerceIn(0L, maximum.toLong()).toInt()

@Composable
internal fun MatchScreen(store: Engine, match: JSONObject, tables: () -> Unit, standings: (String) -> Unit) {
    val gameId = match.getString("gameId")
    val game = store.view.list("games").find { it.id == gameId }
    val state = match.getString("status")
    val live = state == "in_progress"
    val darts = gameId == "darts" || gameId == "cricket"
    val board = store.board
    var cancelRevision by rememberSaveable(match.id) { mutableStateOf<String?>(null) }
    var awake by rememberSaveable { mutableStateOf(false) }
    val screen = LocalView.current
    DisposableEffect(screen, live, awake) {
        screen.keepScreenOn = live && awake
        onDispose { screen.keepScreenOn = false }
    }
    val usingBoard = board.session?.matchId == match.id
    val actions = match.list("actions").filterNot { usingBoard && it.id.manualBoardAction() }
    val history = rememberHistory(match, store.locale)
    val list = rememberLazyListState()
    val players = match.scoreRows()
    val active = players.firstOrNull { it.optBoolean("active") }
    val complete = state == "finished"
    val deadline = match.optLong("deadline")
    // Refresh the available timer actions even if the clock scrolls outside the viewport.
    LaunchedEffect(match.id, deadline) {
        if (deadline > 0 && match.optInt("timer") > 0) {
            delay((deadline - System.currentTimeMillis()).coerceAtLeast(0) + 10)
            snapshotFlow { store.busy }.first { !it }
            store.refreshClock(match.id, deadline)
        }
    }
    val wide = wideScreen()
    val connected = usingBoard && board.connected
    val manualDarts = live && darts && actions.any { it.id == "dart" || it.id == "visit" }
    val splitDarts = manualDarts && wide && LocalDensity.current.fontScale <= 1.3f
    val turn = if (darts) dartsTurn(match, players, connected) else null
    val liveGrid = live && gameId == "yams"
    val countdown = live && gameId == "times-up" && match.optInt("timer") > 0
    LaunchedEffect(countdown) { if (countdown) list.scrollToItem(0) }
    Column(Modifier.fillMaxSize()) {
        if (manualDarts && turn != null) DartEntryHeader(match, turn, store.gameTheme)
        if (liveGrid) YamsTotals(match)
        LazyColumn(state = list, contentPadding = bottomGap, verticalArrangement = spacing) {
            if (!countdown) item("match-head") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (!live) IconButton({ store.run("view") }) { Icon(LineIcons.ArrowLeft, tr(R.string.back)) }
                        GameArt(gameId, 38)
                        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text(match.name, Modifier.weight(1f, fill = false), fontWeight = FontWeight.ExtraBold,
                                fontSize = 23.sp, lineHeight = 27.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            StatusBadge(state)
                        }
                        if (live) {
                            VoiceButton(store, match, usingBoard)
                            FilledTonalIconToggleButton(awake, { awake = it }, shape = controlShape) {
                                Icon(LineIcons.Screen, tr(R.string.awake))
                            }
                        }
                    }
                    store.view.list("playTables").firstOrNull { it.optString("matchId") == match.id }?.let {
                        OutlineButton(tr(R.string.club_tables) + " · " + it.name, LineIcons.Tables,
                            Modifier.fillMaxWidth()) {
                            if (complete && usingBoard) board.disconnect()
                            tables()
                        }
                    }
                    match.optJSONObject("series")?.let { series ->
                        val wins = series.list("standings").joinToString(" · ") { it.name + " " + it.getInt("wins") }
                        val ties = series.getInt("draws")
                        val draws = if (ties > 0) " · " + tr(R.string.draws) + " " + ties else ""
                        Text(tr(R.string.event_series_wins) + " · " + wins + draws,
                            color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelLarge)
                    }
                    if (!darts) {
                        val options = match.optString("options")
                        if (options.isNotBlank()) Muted(options)
                    }
                    if (live) {
                        val split = darts && screenWidth() < 360.dp * LocalDensity.current.fontScale
                        val finish: @Composable RowScope.() -> Unit = {
                            MatchTool(tr(R.string.cancel), LineIcons.Cancel, !store.busy) {
                                cancelRevision = match.getString("revision")
                            }
                            if (darts) BoardControl(store, match.id)
                        }
                        val tools = Modifier.fillMaxWidth().height(IntrinsicSize.Min)
                        Row(tools, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            MatchTool(tr(R.string.undo), LineIcons.Undo, !store.busy && match.optBoolean("canUndo")) {
                                store.run("undo", "id" to match.id, "revision" to match.getString("revision"))
                            }
                            MatchTool(tr(R.string.pause), LineIcons.Pause, !store.busy) { store.run("pause", "id" to match.id) }
                            if (!split) finish()
                        }
                        if (split) Row(tools, horizontalArrangement = Arrangement.spacedBy(6.dp), content = finish)
                    } else if (complete) {
                        FinalPodium(match)
                        val event = remember(store.view) {
                            store.view.list("competitions").find { it.list("played").any { game -> game.id == match.id } }
                        }
                        if (event != null) {
                            Primary(tr(R.string.stats_ranking) + " · " + event.name, LineIcons.Flag, !store.busy) {
                                if (usingBoard) board.disconnect()
                                standings(event.id)
                            }
                        }
                        val issue = match.optString("rematchIssue")
                        if (issue.isNotBlank()) Muted(issue)
                        else if (event != null) {
                            OutlineButton(tr(R.string.rematch), LineIcons.Replay, Modifier.fillMaxWidth(), !store.busy) {
                                store.run("rematch", "id" to match.id)
                            }
                        } else Primary(tr(R.string.rematch), LineIcons.Replay, !store.busy) {
                            store.run("rematch", "id" to match.id)
                        }
                        ShareResults(store, match)
                    } else if (state == "paused") {
                        Primary(tr(R.string.resume), LineIcons.Play, !store.busy) { store.run("resume", "id" to match.id) }
                    }
                }
            }
            if (darts && turn != null) {
                item("darts") {
                    val boardPanel: @Composable () -> Unit = {
                        DartBoard(match, players, turn, store.gameTheme, manualDarts, connected)
                        if (live && !turn.completed && match.optInt("checkoutTotal") > 1) {
                            CheckoutRoutes(match, !store.busy) { page ->
                                store.run("match", "id" to match.id, "checkoutPage" to page)
                            }
                        }
                    }
                    if (splitDarts) Row(Modifier.fillMaxWidth(), horizontalArrangement = spacing) {
                        Column(Modifier.weight(1f), verticalArrangement = spacing) { boardPanel() }
                        Box(Modifier.weight(1f)) {
                            key(match.getString("entryRevision")) { ScoreEntry(store, match, actions) }
                        }
                    } else Column(Modifier.fillMaxWidth(), verticalArrangement = spacing) { boardPanel() }
                }
            } else {
                if (!complete && !liveGrid && !countdown) item {
                    MatchGrid(players, if (wide) 4 else 2, sameHeight = true) { row ->
                        ScoreCard(row, row.id == active?.id, gameId == "yams")
                    }
                }
                val dealer = match.optString("dealer")
                if (!countdown && dealer.isNotBlank()) item {
                    Section(LineIcons.Matches, tr(R.string.play_dealer) + " · " + dealer)
                }
                if (live && gameId == "times-up") {
                    item("turn-clock") { TurnClock(match, active) }
                } else if (live && !liveGrid) {
                    item { TurnInfo(match, active) }
                }
            }
            if (live && actions.isNotEmpty() && !splitDarts) item(key = "entry-" + match.id + "-" + match.getString("entryRevision")) {
                ScoreEntry(store, match, actions)
            } else if (!live && gameId == "yams") {
                item { YamsGrid(match, null, emptyList()) {} }
            }
            if (countdown) return@LazyColumn
            if (complete) store.primaryPlayerId?.let { id ->
                item("personal") { PersonalResult(store, id, match.id) }
            }
            item(key = "chart") { TimelineButton(store, match) }
            if (history.total > 0) item(key = "history") {
                MatchHistory(store, history) {
                    list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == "history" }?.let {
                        list.requestScrollToItem(it.index)
                    }
                }
            }
            if (game != null) item { Rules(game.optString("rules")) }
        }
    }
    cancelRevision?.let { revision ->
        Confirm(tr(R.string.cancel_warning), { cancelRevision = null }) {
            store.run("cancel", "id" to match.id, "revision" to revision)
        }
    }
}

@Composable
private fun RowScope.MatchTool(label: String, icon: ImageVector, enabled: Boolean,
                              tint: Color = MaterialTheme.colorScheme.onSurface,
                              fill: Color = MaterialTheme.colorScheme.surface,
                              state: String? = null, onClick: () -> Unit) {
    val wide = wideScreen()
    Surface(onClick = onClick, enabled = enabled, modifier = Modifier.weight(1f).fillMaxHeight()
        .semantics { if (state != null) stateDescription = state },
        shape = controlShape, color = fill, contentColor = if (enabled) tint else tint.copy(alpha = .46f),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)) {
        if (wide) Row(Modifier.heightIn(min = 46.dp).padding(horizontal = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(19.dp))
            Text(label, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        } else Column(Modifier.padding(vertical = 7.dp, horizontal = 2.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(icon, null, Modifier.size(20.dp))
            Text(label, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
                fontSize = 12.sp, lineHeight = 14.sp)
        }
    }
}

@Composable
internal fun boardToggle(board: GranBoard, matchId: String, allowed: () -> Boolean): (() -> Unit)? {
    val context = LocalContext.current
    val permissions = remember { boardPermissions() }
    var requestingFor by rememberSaveable { mutableStateOf<String?>(null) }
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        val requested = requestingFor
        requestingFor = null
        if (requested == matchId && allowed()) {
            if (permissions.all { permission -> context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED })
                board.connect(matchId)
            else board.error = true
        }
    }
    if (requestingFor != null) return null
    return {
        when {
            board.connected || board.connecting -> board.disconnect()
            !allowed() -> Unit
            permissions.any { context.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED } -> {
                requestingFor = matchId
                request.launch(permissions)
            }
            else -> board.connect(matchId)
        }
    }
}

@Composable
private fun RowScope.BoardControl(store: Engine, matchId: String) {
    val board = store.board
    val toggle = boardToggle(board, matchId) { store.current.isBoardMatch(matchId) }
    LaunchedEffect(board.error) {
        if (board.error) {
            store.message = R.string.ble_failed
            board.error = false
        }
    }
    val colors = MaterialTheme.colorScheme
    val tint = when {
        board.connected -> colors.tertiary
        board.connecting -> colors.warning
        else -> colors.primary
    }
    MatchTool(tr(if (board.connecting) R.string.connecting else R.string.bluetooth),
        if (board.connected) LineIcons.Check else LineIcons.Bluetooth, !store.busy && toggle != null,
        tint, tint.copy(alpha = .12f),
        if (board.connected) tr(R.string.connected) else null) { toggle?.invoke() }
}

@Composable
internal fun MatchAvatar(row: JSONObject, size: Int) {
    CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onSurface) {
        ProfileAvatar(row.name, row.optString("photo"), size, row.optString("avatar"), row.optString("color"))
    }
}

@Composable
private fun ScoreCard(row: JSONObject, active: Boolean, grid: Boolean) {
    val colors = MaterialTheme.colorScheme
    val winner = row.optBoolean("winner")
    val accent = if (winner) colors.tertiary else colors.primary
    Surface(Modifier.fillMaxWidth(), shape = cardShape,
        border = BorderStroke(1.dp, if (active || winner) accent else colors.outlineVariant),
        color = if (active) colors.primaryContainer else colors.surface) {
        Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                MatchAvatar(row, 26)
                Text(row.rankedName, Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis, fontSize = 14.sp,
                    lineHeight = 17.sp, fontWeight = FontWeight.Bold)
                Text(row.getString("score"), color = if (active || winner) accent else colors.onSurface,
                    fontSize = 22.sp, fontWeight = FontWeight.ExtraBold)
            }
            val detail = row.optString("detail")
            if (detail.isNotEmpty()) {
                // Yams lists filled cells after its upper and bonus totals. The grid already shows the cells.
                val cells = row.optJSONArray("grid")
                val filled = if (grid && cells != null) (0 until cells.length()).count { !cells.isNull(it) } else 0
                Muted(if (filled == 0) detail else detail.split(" · ").dropLast(filled).joinToString(" · "))
            }
            if (row.has("progress")) LinearProgressIndicator(
                progress = { row.optDouble("progress", 0.0).coerceIn(0.0, 1.0).toFloat() },
                modifier = Modifier.fillMaxWidth().height(5.dp).clip(CircleShape),
                color = accent, trackColor = colors.outlineVariant, drawStopIndicator = {})
        }
    }
}

@Composable
private fun TurnInfo(match: JSONObject, active: JSONObject?) {
    val round = match.optString("round")
    val hint = if (match.optString("gameId") == "flip-7") "" else match.optString("hint")
    if (round.isBlank() && hint.isBlank() && active == null) return
    Surface(shape = cardShape, color = MaterialTheme.colorScheme.primaryContainer) {
        Column(Modifier.fillMaxWidth().padding(13.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (round.isNotBlank()) Muted(round)
            if (active != null && match.optString("gameId") != "petanque")
                Title(tr(R.string.match_turn, active.name))
            if (hint.isNotBlank()) Text(hint, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, lineHeight = 19.sp)
        }
    }
}

@Composable
internal fun MatchPager(page: Int, pages: Int, enabled: Boolean, change: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically) {
        IconButton({ change(page - 1) }, enabled = enabled && page > 0) { Icon(LineIcons.ArrowLeft, tr(R.string.previous)) }
        Muted(tr(R.string.match_page, page + 1, pages))
        IconButton({ change(page + 1) }, enabled = enabled && page + 1 < pages) { Icon(LineIcons.ArrowRight, tr(R.string.next)) }
    }
}

@Composable
internal fun Rules(text: String) {
    if (text.isBlank()) return
    var expanded by rememberSaveable { mutableStateOf(false) }
    Panel(Modifier.clickable { expanded = !expanded }) {
        Row { Title(tr(R.string.rules), Modifier.weight(1f)); Icon(if (expanded) LineIcons.ChevronUp else LineIcons.ChevronDown, null) }
        if (expanded) Text(text)
    }
}
