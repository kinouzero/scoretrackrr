package app.scoretrackrr.mobile

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import org.json.JSONObject

private val white = Color.White
private val mint = Color(0xFF80F5D0)
private val muted = Color(0xFFCAD6EC)

internal fun maxMultiplier(sector: String?): Int = when (sector) {
    "0" -> 1
    "25" -> 2
    else -> 3
}

internal fun MutableMap<String, String>.chooseSector(sector: String) {
    put("sector", sector)
    if ((get("multiplier")?.toIntOrNull() ?: 1) > maxMultiplier(sector)) put("multiplier", "1")
}

@Composable
internal fun DartKeypad(fields: List<JSONObject>, values: MutableMap<String, String>,
                        enabled: Boolean = true, quickSubmit: ((Map<String, String>) -> Unit)? = null) {
    val sector = fields.first { it.id == "sector" }
    val multiplier = fields.first { it.id == "multiplier" }
    val (special, numbers) = sector.list("choices").partition { it.id == "0" || it.id == "25" }
    val selected = values[sector.id].takeIf { quickSubmit == null }
    val factor = multiplier.value(values)
    val largeText = LocalDensity.current.fontScale > 1.3f
    val columns = when {
        scoreWidth() < 360.dp && largeText -> 4
        else -> 5
    }
    val multipliers: @Composable () -> Unit = {
        FieldLabel(multiplier.label)
        val across = if (largeText && !wideScore()) 1 else 3
        val choices = multiplier.list("choices")
        MatchGrid(if (LocalLeftHanded.current && across > 1) choices.reversed() else choices, across) { choice ->
            MatchChoice(choice.name, factor == choice.id,
                enabled = enabled && choice.id.toInt() <= maxMultiplier(selected), filled = true) {
                values[multiplier.id] = choice.id
            }
        }
    }
    if (quickSubmit != null) multipliers()
    val key: @Composable (JSONObject) -> Unit = { choice ->
        val hit = if (quickSubmit != null) quickDart(choice.id, factor) else null
        MatchChoice(choice.name, selected == choice.id, enabled && (quickSubmit == null || hit != null), filled = true) {
            if (quickSubmit == null) values.chooseSector(choice.id)
            else if (hit != null) quickSubmit(hit)
        }
    }
    FieldLabel(sector.label)
    val left = LocalLeftHanded.current
    MatchGrid(if (left) numbers.chunked(columns).flatMap { it.reversed() } else numbers, columns, cell = key)
    MatchGrid(if (left) special.reversed() else special, 2, cell = key)
    if (quickSubmit == null) multipliers()
}

internal fun quickDart(sector: String, factor: String): Map<String, String>? {
    val number = sector.toIntOrNull() ?: return null
    if ((number !in 0..20 && number != 25) || number.toString() != sector ||
        factor.length != 1 || factor.toIntOrNull() !in 1..maxMultiplier(sector)) return null
    return mapOf("sector" to sector, "multiplier" to factor)
}

private fun JSONObject.routes(): List<List<String>> {
    val pages = optJSONArray("checkouts") ?: return emptyList()
    return List(pages.length()) { i ->
        val route = pages.getJSONArray(i)
        List(route.length()) { route.getString(it) }
    }
}

internal data class DartsTurn(
    val focus: JSONObject?, val upcoming: JSONObject?, val completed: Boolean, val waitForButton: Boolean
)

internal fun dartsTurn(match: JSONObject, players: List<JSONObject>, connected: Boolean): DartsTurn {
    val active = players.firstOrNull { it.optBoolean("active") }
    val pending = match.optString("pendingOwner")
    val last = match.optString("lastThrower").ifBlank { pending }
    val focus = players.firstOrNull { it.id == last } ?: active ?: players.firstOrNull { it.optBoolean("winner") }
    // At a handoff the engine already knows the next starter. A leg or set
    // may restart with the same side that threw the winning dart.
    val upcoming = when {
        last.isNotEmpty() -> active
        active == null -> null
        else -> players[(players.indexOf(active) + 1) % players.size]
    }
    return DartsTurn(focus, upcoming, last.isNotEmpty(), connected && pending.isNotEmpty())
}

@Composable
internal fun DartBoard(match: JSONObject, players: List<JSONObject>, turn: DartsTurn, store: Engine,
                       manual: Boolean, connected: Boolean) {
    val backdrop = GameTheme.from(store.gameTheme).gradient
    val wide = wideScore() && !manual
    val cricket = match.optString("gameId") == "cricket"
    val live = match.optString("status") == "in_progress"
    val focus = turn.focus
    val compact = live && players.size >= 3
    Box(contentAlignment = Alignment.Center) {
        CompositionLocalProvider(LocalContentColor provides white) {
            Column(Modifier.fillMaxWidth().clip(cardShape).background(backdrop).padding(if (wide) 18.dp else 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(7.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                    if (match.has("visit")) Text(tr(R.string.match_visits, match.getInt("visit")),
                        fontSize = 17.sp, fontWeight = FontWeight.ExtraBold)
                    if (match.optString("round").isNotBlank()) BoardChip(match.getString("round"))
                    match.strings("tags").forEach { BoardChip(it) }
                }
                if (live && match.optString("hint").isNotBlank()) {
                    Text(match.getString("hint"), color = mint, fontWeight = FontWeight.Bold)
                }
                if (wide && players.size == 2 && focus != null) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                        Box(Modifier.weight(1f)) { DartSide(players.first(), turn, live) }
                        Box(Modifier.weight(1.3f)) { DartFocus(match, turn, connected, store) }
                        Box(Modifier.weight(1f)) { DartSide(players.last(), turn, live) }
                    }
                } else {
                    if (!manual) DartFocus(match, turn, connected, store)
                    MatchGrid(players, if (wide) 4 else 2, sameHeight = !compact) { p ->
                        DartSide(p, turn, live, compact && p.id != focus?.id)
                    }
                }
                if (cricket) CricketTable(players, focus)
            }
        }
        Celebration(match)
    }
}

@Composable
private fun Celebration(match: JSONObject) {
    val revision = match.optString("draftRevision")
    var last by remember(match.id) { mutableStateOf(revision) }
    var award by remember(match.id) { mutableStateOf("") }
    var show by remember(match.id) { mutableStateOf(false) }
    LaunchedEffect(revision) {
        if (revision == last) return@LaunchedEffect
        last = revision
        val feat = match.optString("celebration")
        show = feat.isNotEmpty()
        if (show) {
            award = feat
            delay(1850)
            show = false
        }
    }
    AnimatedVisibility(show, enter = fadeIn() + scaleIn(initialScale = .6f), exit = fadeOut()) {
        val label = when (award) {
            "ton80" -> "180 !"
            "hatTrick" -> tr(R.string.lab_hat_trick)
            "whiteHorse" -> tr(R.string.lab_white_horse)
            else -> tr(R.string.lab_big_checkout) + " · " + award
        }
        Text("✦  $label  ✦", Modifier.padding(8.dp).background(mint, cardShape).padding(18.dp),
            color = Color(0xFF10203B), fontSize = 23.sp, fontWeight = FontWeight.ExtraBold, textAlign = TextAlign.Center)
    }
}

@Composable
private fun BoardChip(text: String) {
    Text(text, Modifier.clip(controlShape).background(white.copy(alpha = .10f)).padding(horizontal = 7.dp, vertical = 3.dp),
        color = white, fontWeight = FontWeight.Bold, fontSize = 11.sp, lineHeight = 14.sp)
}

@Composable
private fun DartFocus(match: JSONObject, turn: DartsTurn, connected: Boolean, store: Engine) {
    val focus = turn.focus ?: return
    val thrown = match.strings("dartsThrown")
    val live = match.optString("status") == "in_progress"
    val activeLabel = when {
        turn.waitForButton -> match.optString("waitForButton")
        turn.completed -> focus.name
        live -> tr(R.string.match_turn, focus.name)
        else -> focus.name
    }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        BoxWithConstraints(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            val scale = LocalDensity.current.fontScale
            val stack = maxWidth < 300.dp * scale || (wideScore() && maxWidth < 440.dp)
            val label = focus.getString("score")
            val available = maxWidth.value * if (stack) 1f else .52f
            val size = minOf(if (connected) 108f else 54f, available / (scale * .68f * label.length.coerceAtLeast(1)))
            val headline: @Composable () -> Unit = {
                Text(label, fontSize = size.sp, lineHeight = (size + 2).sp,
                    maxLines = 1, fontWeight = FontWeight.Black, letterSpacing = (-2).sp)
                Column(horizontalAlignment = if (stack) Alignment.CenterHorizontally else Alignment.Start) {
                    Text(activeLabel, fontSize = 16.sp, lineHeight = 19.sp, fontWeight = FontWeight.Bold)
                    if (focus.optString("member").isNotBlank()) Text(focus.getString("member"), color = mint,
                        fontWeight = FontWeight.Bold, fontSize = 14.sp)
                }
            }
            if (stack) Column(horizontalAlignment = Alignment.CenterHorizontally) { headline() }
            else Row(horizontalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically) { headline() }
        }
        if (live || thrown.isNotEmpty()) {
            DartSlots(match, turn, store)
        }
    }
}

@Composable
internal fun DartEntryHeader(match: JSONObject, turn: DartsTurn, store: Engine) {
    val player = turn.focus ?: return
    val largeText = LocalDensity.current.fontScale > 1.3f
    CompositionLocalProvider(LocalContentColor provides white) {
        val content: @Composable (Modifier) -> Unit = { modifier ->
            Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                MatchAvatar(player, 28)
                Column {
                    Text(player.name, fontSize = 14.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold,
                        maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(player.getString("score"), Modifier.scorePulse(player), fontSize = 32.sp, lineHeight = 35.sp,
                        fontWeight = FontWeight.Black, maxLines = 1)
                    if (player.has("member")) Text(player.getString("member"), color = mint, fontSize = 12.sp)
                }
            }
            Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
                DartSlots(match, turn, store)
            }
        }
        val backdrop = Modifier.fillMaxWidth().clip(cardShape)
            .background(GameTheme.from(store.gameTheme).gradient).padding(horizontal = 10.dp, vertical = 7.dp)
        if (largeText) Column(backdrop) { content(Modifier.fillMaxWidth()) }
        else Row(backdrop, verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) { content(Modifier.weight(1f)) }
    }
}

@Composable
private fun DartSlots(match: JSONObject, turn: DartsTurn, store: Engine) {
    val entries = match.list("dartCorrections")
    var editing by rememberSaveable(match.id, match.getString("revision")) { mutableIntStateOf(0) }
    entries.firstOrNull { it.getInt("sequence") == editing && it.has("correction") }?.let {
        key(match.id, match.getString("revision"), editing) {
            CorrectionEditor(store, match, it) { editing = 0 }
        }
    }
    val suggested = match.strings("bestCheckout")
    val thrown = match.strings("dartsThrown")
    val showSuggestion = !turn.completed && suggested.isNotEmpty()
    Text(tr(if (showSuggestion) R.string.match_suggest else R.string.match_darts),
        color = muted, fontSize = 12.sp, lineHeight = 15.sp)
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        repeat(3) { i ->
            val hit = thrown.getOrNull(i)
            val target = if (showSuggestion) suggested.getOrNull(i - thrown.size) else null
            val entry = entries.getOrNull(i)?.takeIf { it.has("correction") }
            val action = if (entry == null) Modifier else
                Modifier.clickable(onClickLabel = tr(R.string.match_correct_dart, i + 1)) {
                    editing = entry.getInt("sequence")
                }
            Row(Modifier.weight(1f).heightIn(min = 48.dp)
                .clip(controlShape).background(if (target != null) Color(0xFF3B5EAF) else Color(0xFF132345))
                .border(1.dp, if (!turn.completed && i == thrown.size) mint else white.copy(alpha = .22f), controlShape)
                .then(action), horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically) {
                Text(hit ?: target ?: tr(R.string.match_empty), textAlign = TextAlign.Center,
                    fontWeight = FontWeight.Bold, color = if (hit != null) mint else white,
                    fontSize = 14.sp, lineHeight = 17.sp)
                if (entry != null) Icon(LineIcons.Edit, null, Modifier.size(14.dp), tint = mint)
            }
        }
    }
}

@Composable
private fun DartSide(p: JSONObject, turn: DartsTurn, live: Boolean, compact: Boolean = false) {
    val selected = p.id == turn.focus?.id
    val highlighted = selected || p.optBoolean("winner")
    val visits = p.strings("visits")
    Column(Modifier.fillMaxWidth().clip(cardShape)
        .background(if (highlighted) mint.copy(alpha = .08f) else Color.Black.copy(alpha = .13f))
        .border(1.dp, if (highlighted) mint.copy(alpha = .66f) else white.copy(alpha = .20f), cardShape)
        .padding(9.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (!compact) MatchAvatar(p, 26)
            Text(p.rankedName, fontWeight = FontWeight.Bold, fontSize = 14.sp, lineHeight = 16.sp, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
        }
        TeamMembers(p, muted, active = live && selected)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween) {
            Text(p.getString("score"), fontWeight = FontWeight.Black, fontSize = 27.sp)
            val state = when {
                p.optBoolean("winner") -> R.string.won
                live && selected && !turn.completed -> R.string.match_throwing
                live && p.id == turn.upcoming?.id -> R.string.next
                else -> null
            }
            if (state != null) Text(tr(state), fontSize = 11.sp, lineHeight = 13.sp,
                color = if (highlighted) mint else muted, fontWeight = FontWeight.Bold)
        }
        if (p.has("sets") || p.has("legs")) FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            if (p.has("sets")) BoardChip(tr(R.string.match_sets, p.getInt("sets")))
            if (p.has("legs")) BoardChip(tr(R.string.match_legs, p.getInt("legs")))
        }
        VisitLine(tr(R.string.match_avg), p.optString("average").ifBlank { tr(R.string.match_empty) })
        if (compact) return@Column
        if (visits.isNotEmpty()) HorizontalDivider(color = white.copy(alpha = .18f))
        val firstVisit = (p.optInt("visitCount", visits.size) - visits.size + 1).coerceAtLeast(1)
        visits.forEachIndexed { index, score -> VisitLine(tr(R.string.match_recent, firstVisit + index), score) }
    }
}

@Composable
private fun VisitLine(label: String, value: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label, fontSize = 11.sp, lineHeight = 14.sp, color = muted)
        Text(value, fontSize = 12.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold)
    }
}

internal fun cricketMark(count: Int): String = when {
    count >= 3 -> "⊗"
    count == 2 -> "×"
    count == 1 -> "/"
    else -> "–"
}

@Composable
private fun CricketTable(players: List<JSONObject>, active: JSONObject?) {
    HorizontalDivider(color = white.copy(alpha = .24f))
    for (p in listOf<JSONObject?>(null) + players) {
        val marks = p?.optJSONArray("marks")
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(p?.name ?: tr(R.string.match_target), Modifier.weight(3.2f),
                fontSize = 12.sp, lineHeight = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis,
                fontWeight = FontWeight.Bold, color = if (p != null && p.id == active?.id) mint else white)
            repeat(7) { i ->
                val score = marks?.optInt(i) ?: 0
                val label = if (p == null) {
                    if (i == 6) tr(R.string.match_bull) else (20 - i).toString()
                } else cricketMark(score)
                Text(label, Modifier.weight(1f), textAlign = TextAlign.Center, fontWeight = FontWeight.Bold,
                    fontSize = if (p == null) 12.sp else 18.sp, color = if (score >= 3) mint else white)
            }
        }
    }
}

@Composable
internal fun CheckoutRoutes(match: JSONObject, enabled: Boolean, change: (Int) -> Unit) {
    val page = match.optInt("checkoutPage")
    val count = match.optInt("checkoutTotal")
    if (count < 2) return
    var expanded by rememberSaveable(match.id, match.getString("entryRevision")) { mutableStateOf(false) }
    val pages = (count + 5) / 6
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth().clip(cardShape).background(colors.surfaceContainer).padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(7.dp)) {
        TextButton({ expanded = !expanded }, Modifier.fillMaxWidth(), enabled = enabled) {
            Icon(LineIcons.Darts, null)
            Spacer(Modifier.width(8.dp))
            Text(tr(R.string.match_other_routes) + " · " + (count - 1), Modifier.weight(1f),
                fontWeight = FontWeight.SemiBold)
            Icon(if (expanded) LineIcons.ChevronUp else LineIcons.ChevronDown, null)
        }
        if (!expanded) return@Column
        MatchGrid(match.routes().drop(if (page == 0) 1 else 0), if (wideScore()) 3 else 2) { route ->
            Row(Modifier.fillMaxWidth().clip(controlShape).background(colors.surface).padding(vertical = 7.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically) {
                route.forEachIndexed { i, target ->
                    if (i > 0) Icon(LineIcons.ArrowRight, null, Modifier.size(12.dp))
                    val last = i == route.lastIndex
                    Text(target, color = if (last) colors.primary else colors.onSurface, fontSize = 13.sp,
                        fontWeight = FontWeight.Bold, lineHeight = 16.sp)
                }
            }
        }
        if (pages > 1) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically) {
            IconButton({ change(page - 1) }, enabled = enabled && page > 0) { Icon(LineIcons.ArrowLeft, tr(R.string.previous)) }
            Text(pluralStringResource(R.plurals.match_route_pages, count, page + 1, pages, count), Modifier.weight(1f),
                textAlign = TextAlign.Center, color = colors.onSurfaceVariant, fontSize = 13.sp)
            IconButton({ change(page + 1) }, enabled = enabled && page + 1 < pages) { Icon(LineIcons.ArrowRight, tr(R.string.next)) }
        }
    }
}
