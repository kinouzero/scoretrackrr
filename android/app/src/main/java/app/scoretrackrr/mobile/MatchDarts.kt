package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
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
internal fun DartKeypad(fields: List<JSONObject>, values: MutableMap<String, String>) {
    val sector = fields.first { it.id == "sector" }
    val multiplier = fields.first { it.id == "multiplier" }
    val (special, numbers) = sector.list("choices").partition { it.id == "0" || it.id == "25" }
    val selected = values[sector.id]
    val largeText = LocalDensity.current.fontScale > 1.3f
    val columns = when {
        wideScreen() && !largeText -> 10
        screenWidth() < 360.dp && largeText -> 4
        else -> 5
    }
    val key: @Composable (JSONObject) -> Unit = { choice ->
        MatchChoice(choice.name, selected == choice.id, filled = true) { values.chooseSector(choice.id) }
    }
    FieldLabel(sector.label)
    MatchGrid(numbers, columns, cell = key)
    MatchGrid(special, 2, cell = key)
    FieldLabel(multiplier.label)
    MatchGrid(multiplier.list("choices"), if (largeText && !wideScreen()) 1 else 3) { choice ->
        MatchChoice(choice.name, multiplier.value(values) == choice.id,
            enabled = choice.id.toInt() <= maxMultiplier(selected), filled = true) {
            values[multiplier.id] = choice.id
        }
    }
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
internal fun DartBoard(match: JSONObject, players: List<JSONObject>, turn: DartsTurn, theme: String) {
    val backdrop = remember(theme) {
        Brush.linearGradient(when (theme) {
            "felt" -> listOf(Color(0xFF0F4336), Color(0xFF135842), Color(0xFF092C25))
            "night" -> listOf(Color(0xFF23234D), Color(0xFF2B2253), Color(0xFF10102A))
            else -> listOf(Color(0xFF172956), Color(0xFF213E83), Color(0xFF101D3C))
        })
    }
    val wide = wideScreen()
    val cricket = match.optString("gameId") == "cricket"
    val live = match.optString("status") == "in_progress"
    val focus = turn.focus
    val routes = match.routes()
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
                    Box(Modifier.weight(1.3f)) { DartFocus(match, turn, routes.firstOrNull()) }
                    Box(Modifier.weight(1f)) { DartSide(players.last(), turn, live) }
                }
            } else {
                DartFocus(match, turn, routes.firstOrNull())
                MatchGrid(players, if (wide) 4 else 2, sameHeight = true) { p -> DartSide(p, turn, live) }
            }
            if (cricket) CricketTable(players, focus)
        }
    }
}

@Composable
private fun BoardChip(text: String) {
    Text(text, Modifier.clip(controlShape).background(white.copy(alpha = .10f)).padding(horizontal = 7.dp, vertical = 3.dp),
        color = white, fontWeight = FontWeight.Bold, fontSize = 11.sp, lineHeight = 14.sp)
}

@Composable
private fun DartFocus(match: JSONObject, turn: DartsTurn, suggested: List<String>?) {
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
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically) {
            Text(focus.getString("score"), fontSize = 54.sp, lineHeight = 56.sp,
                fontWeight = FontWeight.Black, letterSpacing = (-2).sp)
            Column {
                Text(activeLabel, fontSize = 16.sp, lineHeight = 19.sp, fontWeight = FontWeight.Bold)
                if (focus.optString("member").isNotBlank()) Text(focus.getString("member"), color = mint,
                    fontWeight = FontWeight.Bold, fontSize = 14.sp)
            }
        }
        if (live || thrown.isNotEmpty()) {
            val showSuggestion = !turn.completed && !suggested.isNullOrEmpty()
            Text(tr(if (showSuggestion) R.string.match_suggest else R.string.match_darts),
                color = muted, fontSize = 12.sp, lineHeight = 15.sp)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                repeat(3) { i ->
                    val hit = thrown.getOrNull(i)
                    val target = if (showSuggestion) suggested.getOrNull(i - thrown.size) else null
                    Text(hit ?: target ?: tr(R.string.match_empty), Modifier.weight(1f)
                        .clip(controlShape).background(if (target != null) Color(0xFF3B5EAF) else Color(0xFF132345))
                        .border(1.dp, if (!turn.completed && i == thrown.size) mint else white.copy(alpha = .22f), controlShape)
                        .padding(vertical = 7.dp), textAlign = TextAlign.Center,
                        fontWeight = FontWeight.Bold, color = if (hit != null) mint else white,
                        fontSize = 14.sp, lineHeight = 17.sp)
                }
            }
        }
    }
}

@Composable
private fun DartSide(p: JSONObject, turn: DartsTurn, live: Boolean) {
    val selected = p.id == turn.focus?.id
    val highlighted = selected || p.optBoolean("winner")
    val visits = p.strings("visits")
    Column(Modifier.fillMaxWidth().clip(cardShape)
        .background(if (highlighted) mint.copy(alpha = .08f) else Color.Black.copy(alpha = .13f))
        .border(1.dp, if (highlighted) mint.copy(alpha = .66f) else white.copy(alpha = .20f), cardShape)
        .padding(9.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            MatchAvatar(p, 26)
            Text(p.name, fontWeight = FontWeight.Bold, fontSize = 14.sp, lineHeight = 16.sp, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
        }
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
    val pages = (count + 5) / 6
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth().clip(cardShape).background(colors.surfaceContainer).padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Icon(LineIcons.Darts, null, Modifier.size(19.dp))
            Title(tr(R.string.match_routes))
        }
        MatchGrid(match.routes(), if (wideScreen()) 3 else 2) { route ->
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
