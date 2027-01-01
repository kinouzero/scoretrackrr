package app.scoretrackrr.mobile

import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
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
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalAccessibilityManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import org.json.JSONObject

internal fun secondsLeft(deadline: Long, now: Long, maximum: Int): Int =
    ((deadline - now + 999) / 1000).coerceIn(0L, maximum.toLong()).toInt()

@Composable
internal fun MatchScreen(store: Engine, match: JSONObject, navigationVisible: Boolean,
                         toggleNavigation: () -> Unit, tables: () -> Unit, standings: (String) -> Unit) {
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
    val outdoorGame = gameId == "petanque" || gameId == "molkky"
    val outdoors = outdoorGame && store.outdoorMode
    val suspense = match.optBoolean("suspense")
    var revealed by rememberSaveable(match.id) { mutableIntStateOf(if (live) 0 else Int.MAX_VALUE) }
    val places = remember(complete, match) {
        if (complete && suspense) players.map { it.optInt("rank", 1) }.distinct().sortedDescending() else emptyList()
    }
    val revealing = revealed < places.size
    val deadline = match.optLong("deadline")
    // Refresh the available timer actions even if the clock scrolls outside the viewport.
    LaunchedEffect(match.id, deadline) {
        if (deadline > 0 && match.optInt("timer") > 0) {
            delay((deadline - System.currentTimeMillis()).coerceAtLeast(0) + 10)
            snapshotFlow { store.busy }.first { !it }
            store.refreshClock(match.id, deadline)
        }
    }
    val connected = usingBoard && board.connected
    val manualDarts = live && darts && actions.any { it.id == "dart" || it.id == "visit" }
    val turn = if (darts) dartsTurn(match, players, connected) else null
    val liveGrid = live && gameId == "yams"
    val countdown = live && gameId == "times-up" && match.optInt("timer") > 0
    LaunchedEffect(countdown, complete, live) {
        // A score correction can reopen a match whose podium was already revealed.
        if (live && suspense) revealed = 0
        if (countdown || complete) list.scrollToItem(0)
    }
    val recent = rememberRecentScore(match)
    fun undo(revision: String) {
        if (!store.busy && store.current.canUndoScore(match.id, revision))
            store.run("undo", "id" to match.id, "revision" to revision)
    }
    val entry = rememberScoreEntry(store, match, if (live) actions else emptyList())
    val selection = remember(store) { { store.feedback.tryEmit(Feedback.Selection); Unit } }
    CompositionLocalProvider(LocalScoreSelection provides selection) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val scale = LocalDensity.current.fontScale
            val width = maxWidth
            val wide = width >= 720.dp && scale <= 1.3f
            // Keep the clock and its editor in the same list item when the timer expires.
            val split = wide && entry != null && !liveGrid && (!darts || manualDarts)
            val compact = maxHeight < 250.dp * scale
            val scoreCards: @Composable () -> Unit = {
                val columns = when {
                    wideScore() -> 4
                    scoreWidth() < 300.dp * scale -> 1
                    else -> 2
                }
                MatchGrid(players, columns, sameHeight = true) { row ->
                    if (outdoors) OutdoorScore(row)
                    else ScoreCard(row, row.id == active?.id, gameId == "yams")
                }
            }
            val scorePanel: @Composable () -> Unit = {
                if (turn != null) {
                    DartBoard(match, players, turn, store, manualDarts && !compact, connected)
                    if (live && !turn.completed && match.optInt("checkoutTotal") > 1) {
                        CheckoutRoutes(match, !store.busy) { page ->
                            store.run("match", "id" to match.id, "checkoutPage" to page)
                        }
                    }
                } else {
                    if (!complete && !liveGrid && !countdown) scoreCards()
                    val dealer = match.optString("dealer")
                    if (!countdown && dealer.isNotBlank())
                        Section(LineIcons.Matches, tr(R.string.play_dealer) + " · " + dealer)
                    if (live && gameId == "times-up") TurnClock(match, active)
                    else if (live && !liveGrid) TurnInfo(match)
                }
            }
            Column(Modifier.fillMaxSize()) {
                if (live && !compact && !countdown) {
                    when {
                        liveGrid -> YamsTotals(match)
                        manualDarts && turn != null -> DartEntryHeader(match, turn, store)
                        turn != null -> turn.focus?.let { ActiveScore(it, turn.completed) }
                        active != null && gameId != "petanque" -> ActiveScore(active)
                    }
                }
                LazyColumn(Modifier.weight(1f), state = list, contentPadding = bottomGap, verticalArrangement = spacing) {
                    if (!countdown) item("match-head") {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                if (!live) IconButton({ store.run("view") }) { Icon(LineIcons.ArrowLeft, tr(R.string.back)) }
                                if (!live || width >= 340.dp * scale) GameArt(gameId, 38)
                                Column(Modifier.weight(1f)) {
                                    Text(match.name, fontWeight = FontWeight.ExtraBold,
                                        fontSize = 23.sp, lineHeight = 27.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    StatusBadge(state)
                                }
                                if (live) {
                                    FilledTonalIconButton(toggleNavigation, shape = controlShape) {
                                        Icon(if (navigationVisible) LineIcons.Close else LineIcons.Menu,
                                            tr(if (navigationVisible) R.string.match_hide_nav else R.string.match_show_nav))
                                    }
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
                            if (!revealing) match.optJSONObject("series")?.let { series ->
                                val wins = series.list("standings").joinToString(" · ") { it.name + " " + it.getInt("wins") }
                                val ties = series.getInt("draws")
                                val draws = if (ties > 0) " · " + tr(R.string.draws) + " " + ties else ""
                                Text(tr(R.string.event_series_wins) + " · " + wins + draws,
                                    color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelLarge)
                            }
                            if (live && store.recapRevision == match.optString("draftRevision"))
                                ResumeRecap(match, active, remember(match) { store.drafts.read(match) != null }) {
                                    store.recapRevision = null
                                }
                            if (outdoorGame && live) {
                                FilterChip(outdoors, store::toggleOutdoorMode, { Text(tr(R.string.outdoor_mode)) },
                                    leadingIcon = { Icon(if (outdoors) LineIcons.Check else LineIcons.Sun, null) })
                            }
                            if (live && suspense) Muted(tr(R.string.totals_hidden))
                            if (!darts) {
                                val options = match.optString("options")
                                if (options.isNotBlank()) Muted(options)
                            }
                            if (live) {
                                val wrap = width < (if (darts) 360.dp else 290.dp) * scale
                                val finish: @Composable RowScope.() -> Unit = {
                                    MatchTool(tr(R.string.cancel_match), LineIcons.Cancel, !store.busy,
                                        tint = MaterialTheme.colorScheme.error) {
                                        cancelRevision = match.getString("revision")
                                    }
                                    if (darts) BoardControl(store, match.id)
                                }
                                val tools = Modifier.fillMaxWidth().height(IntrinsicSize.Min)
                                Row(tools, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    MatchTool(tr(R.string.match_undo_score), LineIcons.Undo, !store.busy && match.optBoolean("canUndo")) {
                                        undo(match.getString("revision"))
                                    }
                                    MatchTool(tr(R.string.pause), LineIcons.Pause, !store.busy) { store.run("pause", "id" to match.id) }
                                    if (!wrap) finish()
                                }
                                if (wrap) Row(tools, horizontalArrangement = Arrangement.spacedBy(6.dp), content = finish)
                            } else if (revealing) {
                                val visible = places.take(revealed)
                                val shown = players.filter { it.optInt("rank", 1) in visible }
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(tr(R.string.stats_ranking), Modifier.weight(1f), fontWeight = FontWeight.Bold)
                                    FieldLabel(shown.size.toString() + " / " + players.size)
                                }
                                LinearProgressIndicator({ shown.size.toFloat() / players.size }, Modifier.fillMaxWidth())
                                Primary(tr(if (revealed + 1 == places.size) R.string.reveal_winners else R.string.reveal_place),
                                    LineIcons.Flag, !store.busy) { revealed++ }
                                shown.forEach { ScoreCard(it, false, false) }
                                // Reveal no clues about the order of the remaining players.
                                match.list("players").filterNot { it.optInt("rank", 1) in visible }.forEach { row ->
                                    Surface(shape = cardShape, color = MaterialTheme.colorScheme.surface) {
                                        Row(Modifier.fillMaxWidth().padding(12.dp), horizontalArrangement = spacing,
                                            verticalAlignment = Alignment.CenterVertically) {
                                            MatchAvatar(row, 32)
                                            Column(Modifier.weight(1f)) {
                                                Text(row.name, fontWeight = FontWeight.Bold)
                                                TeamMembers(row)
                                            }
                                            Icon(LineIcons.Lock, tr(R.string.totals_hidden))
                                        }
                                    }
                                }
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
                                store.primaryPlayerId?.let { PersonalResult(store, it, match.id) }
                                ShareResults(store, match)
                            } else if (state == "paused") {
                                Primary(tr(R.string.resume), LineIcons.Play, !store.busy) { store.run("resume", "id" to match.id) }
                            }
                        }
                    }
                    item("scoreboard") {
                        if (split) {
                            CompositionLocalProvider(LocalScoreWidth provides ((width - 12.dp) / 2)) {
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = spacing) {
                                    Column(Modifier.weight(1f), verticalArrangement = spacing) { scorePanel() }
                                    Box(Modifier.weight(1f)) {
                                        key(match.getString("entryRevision")) { entry.editor() }
                                    }
                                }
                            }
                        } else Column(Modifier.fillMaxWidth(), verticalArrangement = spacing) { scorePanel() }
                    }
                    if (entry != null && !split) item("entry") {
                        key(match.getString("entryRevision")) { entry.editor() }
                    } else if (!live && gameId == "yams") {
                        item { YamsGrid(match, null, emptyList()) {} }
                    }
                    if (countdown) {
                        // Keep the timer and its controls first while the clue-giver is playing.
                        item("teams") { scoreCards() }
                        return@LazyColumn
                    }
                    if (!suspense || (complete && !revealing)) item(key = "chart") { TimelineButton(store, match) }
                    if (!revealing && history.total > 0) item(key = "history") {
                        MatchHistory(store, history) {
                            list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == "history" }?.let {
                                list.requestScrollToItem(it.index)
                            }
                        }
                    }
                    if (game != null) item { Rules(game.optString("rules")) }
                    item("match-top-action") {
                        TextButton({ list.requestScrollToItem(0) }, Modifier.fillMaxWidth()) {
                            ButtonLabel(tr(R.string.back_top), LineIcons.ChevronUp)
                        }
                    }
                }
                if (recent != null && !compact && !countdown) UndoPrompt(!store.busy) { undo(recent) }
                entry?.footer?.invoke(!compact)
            }
        }
    }
    cancelRevision?.let { revision ->
        Confirm(tr(R.string.cancel_warning), { cancelRevision = null }) {
            store.run("cancel", "id" to match.id, "revision" to revision)
        }
    }
}

internal fun JSONObject?.canUndoScore(id: String, revision: String): Boolean =
    this != null && this.id == id && optString("status") == "in_progress" && optBoolean("canUndo") &&
        optString("revision") == revision

// Timer starts and GranBoard handoffs may change the revision without recording another score.
internal fun JSONObject.recentScoreRevision(previousDraft: String): String? {
    val revision = getString("revision")
    if (previousDraft == getString("draftRevision") || !canUndoScore(id, revision)) return null
    return revision.takeIf { optBoolean("latestIsScore") }
}

@Composable
private fun rememberRecentScore(match: JSONObject): String? {
    val revision = match.getString("revision")
    var previousDraft by remember(match.id) { mutableStateOf(match.getString("draftRevision")) }
    var recent by remember(match.id, revision) { mutableStateOf<String?>(null) }
    val accessibility = LocalAccessibilityManager.current
    LaunchedEffect(match.id, revision) {
        recent = match.recentScoreRevision(previousDraft)
        previousDraft = match.getString("draftRevision")
        if (recent != null) {
            delay(accessibility?.calculateRecommendedTimeoutMillis(5_000L, containsText = true,
                containsControls = true) ?: 5_000L)
            recent = null
        }
    }
    return recent
}

@Composable
private fun UndoPrompt(enabled: Boolean, undo: () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(controlShape).background(MaterialTheme.colorScheme.surfaceContainer)
        .padding(start = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(tr(R.string.match_score_saved), Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
            style = MaterialTheme.typography.labelLarge)
        TextButton(undo, enabled = enabled) {
            Icon(LineIcons.Undo, null, Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
            Text(tr(R.string.undo))
        }
    }
}

@Composable
private fun ActiveScore(player: JSONObject, completed: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().clip(controlShape).background(colors.primaryContainer)
        .padding(horizontal = 10.dp, vertical = 6.dp)
        .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        MatchAvatar(player, 32)
        val name = if (completed) player.name else tr(R.string.match_turn, player.name)
        val member = player.optString("member")
        Text(if (member.isBlank()) name else "$name · $member", Modifier.weight(1f), maxLines = 2,
            overflow = TextOverflow.Ellipsis, color = colors.onPrimaryContainer, fontWeight = FontWeight.Bold)
        Text(player.getString("score"), Modifier.scorePulse(player), color = colors.onPrimaryContainer,
            style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.ExtraBold)
    }
}

@Composable
internal fun Modifier.scorePulse(player: JSONObject): Modifier {
    val score = player.getString("score")
    val scale = remember(player.id) { Animatable(1f) }
    var previous by remember(player.id) { mutableStateOf(score) }
    LaunchedEffect(player.id, score) {
        if (previous != score) {
            previous = score
            scale.snapTo(1.08f)
            scale.animateTo(1f, tween(200))
        }
    }
    return graphicsLayer {
        scaleX = scale.value
        scaleY = scale.value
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
        if (wide) Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(19.dp))
            Text(label, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        } else Column(Modifier.heightIn(min = 48.dp).padding(vertical = 7.dp, horizontal = 2.dp),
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
private fun ResumeRecap(match: JSONObject, player: JSONObject?, draft: Boolean, dismiss: () -> Unit) {
    Surface(shape = cardShape, color = MaterialTheme.colorScheme.primaryContainer) {
        Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(tr(R.string.back_in_play), Modifier.weight(1f), fontWeight = FontWeight.Bold)
                IconButton(dismiss) { Icon(LineIcons.Close, tr(R.string.close)) }
            }
            if (match.has("lastScore")) Text(tr(R.string.last_score) + " · " + match.getString("lastScore"))
            if (player != null) {
                val name = listOf(player.name, player.optString("member")).filter { it.isNotBlank() }.joinToString(" · ")
                Text(tr(R.string.match_turn, name), fontWeight = FontWeight.Bold)
            }
            match.optString("round").takeIf { it.isNotBlank() }?.let { Text(it) }
            match.optString("waitForButton").takeIf { it.isNotBlank() }?.let { Text(it) }
            if (draft) Text(tr(R.string.entry_in_progress), fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
internal fun TeamMembers(row: JSONObject, color: Color = MaterialTheme.colorScheme.onSurfaceVariant,
                         centered: Boolean = false, style: TextStyle = MaterialTheme.typography.bodySmall,
                         active: Boolean = row.optBoolean("active")) {
    val members = row.strings("memberNames")
    if (members.isEmpty()) return
    val current = if (active) row.optString("member") else null
    val lineup = buildAnnotatedString {
        members.forEachIndexed { index, name ->
            if (index > 0) append(" · ")
            if (name == current) withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(name) }
            else append(name)
        }
    }
    Text(lineup, color = color, style = style, textAlign = if (centered) TextAlign.Center else TextAlign.Start)
}

@Composable
private fun OutdoorScore(row: JSONObject) {
    val active = row.optBoolean("active")
    Surface(Modifier.fillMaxWidth(), shape = cardShape, border = BorderStroke(1.dp, Color.White),
        color = if (active) Color.Yellow else Color.Black, contentColor = if (active) Color.Black else Color.White) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (active) Icon(LineIcons.Play, null)
                Text(row.name, maxLines = 2, overflow = TextOverflow.Ellipsis, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            }
            TeamMembers(row, LocalContentColor.current, style = MaterialTheme.typography.bodyMedium)
            Text(row.getString("score"), fontSize = 40.sp, lineHeight = 44.sp, fontWeight = FontWeight.Black)
            row.optString("detail").takeIf { it.isNotEmpty() }?.let { Text(it, fontWeight = FontWeight.Bold) }
        }
    }
}

@Composable
private fun ScoreCard(row: JSONObject, active: Boolean, grid: Boolean) {
    val colors = MaterialTheme.colorScheme
    val winner = row.optBoolean("winner")
    val accent = if (winner) colors.tertiary else colors.primary
    val fill by animateColorAsState(if (active) colors.primaryContainer else colors.surface, label = "active")
    Surface(Modifier.fillMaxWidth(), shape = cardShape,
        border = BorderStroke(if (active) 2.dp else 1.dp, if (active || winner) accent else colors.outlineVariant),
        color = fill) {
        Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                MatchAvatar(row, 26)
                Text(row.rankedName, Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis, fontSize = 14.sp,
                    lineHeight = 17.sp, fontWeight = FontWeight.Bold)
                Text(row.getString("score"), Modifier.scorePulse(row), color = if (active || winner) accent else colors.onSurface,
                    fontSize = 22.sp, fontWeight = FontWeight.ExtraBold)
            }
            TeamMembers(row, if (active) colors.onPrimaryContainer else colors.onSurfaceVariant)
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
private fun TurnInfo(match: JSONObject) {
    val round = match.optString("round")
    val hint = if (match.optString("gameId") == "flip-7") "" else match.optString("hint")
    if (round.isBlank() && hint.isBlank()) return
    Surface(shape = cardShape, color = MaterialTheme.colorScheme.primaryContainer) {
        Column(Modifier.fillMaxWidth().padding(13.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (round.isNotBlank()) Muted(round)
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
    Panel {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { expanded = !expanded },
            verticalAlignment = Alignment.CenterVertically) {
            Title(tr(R.string.rules), Modifier.weight(1f))
            Icon(if (expanded) LineIcons.ChevronUp else LineIcons.ChevronDown, null)
        }
        if (expanded) androidx.compose.foundation.text.selection.SelectionContainer { Text(text) }
    }
}
