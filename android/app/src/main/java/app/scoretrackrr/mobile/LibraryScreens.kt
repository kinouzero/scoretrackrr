package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONObject

import android.content.res.Resources
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.ui.graphics.ImageBitmap
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import java.text.Collator
import java.text.Normalizer
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import androidx.compose.ui.graphics.asImageBitmap

private val widePieces = listOf("421","5000-10000","6-qui-prend","seven-wonders","belote","cricket",
    "dominoes","flip-7","molkky","petanque","qwixx","rummy")
private val squarePieces = listOf("scrabble","skull-king","skyjo","tarot","times-up","clever","uno","darts","yams")
// Decode each bundled sheet once off the UI thread and retain only its 21 tiles in total.
private val art = ConcurrentHashMap<Int, Map<String, ImageBitmap>>()

private fun pieces(resources: Resources, resource: Int, wide: Boolean): Map<String, ImageBitmap> {
    val sheet = BitmapFactory.decodeResource(resources, resource, BitmapFactory.Options().apply { inSampleSize = 2 })
        ?: return emptyMap()
    val ids = if (wide) widePieces else squarePieces
    val columns = ids.size / 3
    val w = sheet.width / columns
    val h = sheet.height / 3
    return ids.mapIndexed { i, id ->
        id to Bitmap.createBitmap(sheet, i % columns * w, i / columns * h, w, h).asImageBitmap()
    }.toMap()
}

@Composable
internal fun GameArt(id: String, size: Int = 60) {
    val resources = LocalResources.current
    val wide = id in widePieces
    val resource = if (wide) R.drawable.pieces_four else R.drawable.pieces_three
    val tiles by produceState(art[resource], resource) {
        value = art[resource] ?: withContext(Dispatchers.Default) {
            art.computeIfAbsent(resource) { pieces(resources, it, wide) }
        }
    }
    val piece = tiles?.get(id)
    if (piece != null) Image(piece, null, Modifier.size(size.dp))
    else Icon(LineIcons.Dice, null, Modifier.size(size.dp))
}

@Composable
private fun gameColor(id: String): Color {
    val c = MaterialTheme.colorScheme
    return when (id) {
        "yams", "clever", "belote", "molkky" -> if (c.night) Color(0xFF69E0BA) else Color(0xFF06765D)
        "421", "flip-7", "rummy", "scrabble" -> if (c.night) Color(0xFFFFC16A) else Color(0xFF99520C)
        "times-up", "skull-king", "seven-wonders", "tarot" -> if (c.night) Color(0xFFCCAAFF) else Color(0xFF7442BA)
        "darts", "cricket", "6-qui-prend", "uno" -> if (c.night) Color(0xFFFF9DAC) else Color(0xFFBC3147)
        else -> c.primary
    }
}

@Composable
private fun Piece(id: String, size: Int) {
    Box(Modifier.size(size.dp).clip(RoundedCornerShape(13.dp)).background(gameColor(id).copy(alpha = .08f)),
        contentAlignment = Alignment.Center) { GameArt(id, size - 6) }
}

private val accents = Regex("\\p{M}+")
internal fun String.searchKey(): String = Normalizer.normalize(trim(), Normalizer.Form.NFD)
    .replace(accents, "").lowercase().replace('’', '\'')

@Composable
internal fun sortedByName(view: JSONObject, field: String): List<JSONObject> {
    val locale = LocalConfiguration.current.locales[0]
    return remember(view, field, locale) {
        val collation = Collator.getInstance(locale)
        view.list(field).sortedWith { a, b -> collation.compare(a.name, b.name) }
    }
}

@Composable
internal fun displayDate(date: String?, compact: Boolean = false): String? {
    if (date == null) return null
    // A dialog can inherit the system configuration while the app uses another language.
    val locale = LocalResources.current.configuration.locales[0]
    return remember(date, locale, compact) {
        runCatching {
            val format = if (compact) DateTimeFormatter.ofPattern(if (locale.language == "fr") "d MMM" else "MMM d")
            else DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
            format.withLocale(locale).withZone(ZoneId.systemDefault()).format(Instant.parse(date))
        }.getOrNull()
    }
}

// The engine already orders the list by last activity. Don't count the active match twice.
internal class GameHistory(matches: List<JSONObject>) {
    val active = matches.firstOrNull { it.optString("status") == "in_progress" }
    val recent = matches.asSequence().filterNot { it === active }.take(3).toList()
    val hasMatches = matches.isNotEmpty()
}

@Composable
private fun MatchShortcut(row: JSONObject, enabled: Boolean, open: (JSONObject) -> Unit) {
    val status = row.getString("status")
    val active = status == "in_progress"
    val review = status == "finished" || status == "cancelled"
    val action = tr(if (review) R.string.view else R.string.resume)
    val color = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().clickable(enabled, onClickLabel = action, role = Role.Button) { open(row) }
        .padding(horizontal = 12.dp, vertical = 10.dp), horizontalArrangement = spacing,
        verticalAlignment = Alignment.CenterVertically) {
        Piece(row.optString("gameId"), 42)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(row.name, maxLines = 2, overflow = TextOverflow.Ellipsis, fontSize = 16.sp,
                lineHeight = 20.sp, fontWeight = FontWeight.Bold)
            Text(row.optString("summary").ifBlank { row.optString("participants") },
                color = color.onSurfaceVariant, fontSize = 13.sp, lineHeight = 17.sp,
                maxLines = if (active) 2 else 1, overflow = TextOverflow.Ellipsis)
        }
        if (active) Symbol(LineIcons.Play, 36) else {
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                StatusBadge(status)
                displayDate(row.optString("updatedAt"), true)?.let {
                    Text(it, fontSize = 12.sp, lineHeight = 15.sp, color = color.onSurfaceVariant)
                }
            }
            Icon(if (review) LineIcons.Eye else LineIcons.Play, null, Modifier.size(19.dp), tint = color.primary)
        }
    }
}

@Composable
private fun RecentMatches(recent: List<JSONObject>, enabled: Boolean, open: (JSONObject) -> Unit,
                          allMatches: () -> Unit) {
    CardFrame(Modifier.fillMaxWidth()) {
        Column {
            for (row in recent) {
                MatchShortcut(row, enabled, open)
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
            TextButton(allMatches, Modifier.fillMaxWidth(), enabled = enabled) {
                Text(tr(R.string.games_all_matches))
                Spacer(Modifier.width(6.dp))
                Icon(LineIcons.ArrowRight, null, Modifier.size(18.dp))
            }
        }
    }
}

@Composable
private fun FavoriteIcon(on: Boolean, label: String, enabled: Boolean = true, change: (Boolean) -> Unit) {
    val c = MaterialTheme.colorScheme
    IconToggleButton(on, change, enabled = enabled) {
        Icon(if (on) LineIcons.StarFilled else LineIcons.Star, label, Modifier.size(23.dp),
            tint = if (on) c.warning else c.onSurfaceVariant)
    }
}

@Composable
private fun NoResults(message: String, reset: () -> Unit) {
    Panel {
        Muted(message)
        OutlineButton(tr(R.string.reset_filters), LineIcons.Replay, onClick = reset)
    }
}

internal fun matchingGames(games: List<JSONObject>, search: String, favorites: Boolean): List<JSONObject> {
    val term = search.searchKey()
    return games.filter { game ->
        (!favorites || game.optBoolean("favorite")) && (term.isEmpty() || game.name.searchKey().contains(term) ||
            game.optString("kind").searchKey().contains(term) || game.optString("description").searchKey().contains(term))
    }
}

@Composable
internal fun GamesScreen(store: Engine, history: GameHistory, tables: () -> Unit, allMatches: () -> Unit, open: (JSONObject) -> Unit,
                        events: () -> Unit, started: () -> Unit, select: (String) -> Unit) {
    var tool by rememberSaveable { mutableStateOf("") }
    if (tool.isNotEmpty()) {
        PlayTools(store, tool, { tool = "" }) { tool = ""; started() }
        return
    }
    var search by rememberSaveable { mutableStateOf("") }
    var favorites by rememberSaveable { mutableStateOf(false) }
    var expanded by rememberSaveable(history.recent.isNotEmpty()) { mutableStateOf(false) }
    val all = sortedByName(store.view, "games")
    val games = remember(all, search, favorites) { matchingGames(all, search, favorites) }
    val players = remember(store.view) { store.view.list("players").associateBy { it.id } }
    val teams = remember(store.view) { store.view.list("teams").associateBy { it.id } }
    var pending by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(pending, store.busy) {
        if (pending != null && !store.busy) {
            if (store.current?.optString("gameId") == pending) started()
            pending = null
        }
    }
    val width = screenWidth()
    val scale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    val columns = if (navigationLayout() == NavigationLayout.Bottom) 1
        else (width.value / (235 * scale)).toInt().coerceIn(1, 4)
    val enabled = !store.busy
    Page(gap = 10.dp) {
        history.active?.let { active ->
            item("resume") { CardFrame(Modifier.fillMaxWidth()) { MatchShortcut(active, enabled, open) } }
        }
        item("events") { CompetitionButton(events) }
        item("tables") { TablesButton(store, tables) }
        item("play-tools") {
            Row(horizontalArrangement = spacing) {
                OutlineButton(tr(R.string.play_ask), LineIcons.Dice, Modifier.weight(1f)) { tool = "suggest" }
                OutlineButton(tr(R.string.play_lab), LineIcons.Darts, Modifier.weight(1f)) { tool = "lab" }
            }
        }
        item("search") {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Search(search, Modifier.weight(1f), R.string.games_search,
                    showIcon = width >= (if (history.hasMatches) 352.dp else 304.dp) * scale) { search = it }
                Spacer(Modifier.width(4.dp))
                FavoriteIcon(favorites, tr(R.string.favorites)) { favorites = it }
                if (history.recent.isNotEmpty()) {
                    IconToggleButton(expanded, { expanded = it }) {
                        Icon(LineIcons.Clock, tr(R.string.games_recent_matches), Modifier.size(23.dp),
                            tint = if (expanded) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                } else if (history.hasMatches) {
                    IconButton(allMatches, enabled = enabled) {
                        Icon(LineIcons.Clock, tr(R.string.games_all_matches), Modifier.size(23.dp),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
        if (expanded && history.recent.isNotEmpty()) item("recent") {
            RecentMatches(history.recent, enabled, open, allMatches)
        }
        if (games.isEmpty()) item {
            NoResults(tr(R.string.games_empty)) { search = ""; favorites = false }
        }
        rows(games, columns) { game, modifier ->
            val launch = remember(game, store.view) {
                quickStart(game, store.configuration(game.id), players, teams, store.view.list("partyDecks"))
            }
            CardFrame(modifier) {
                Row(Modifier.fillMaxWidth().heightIn(min = 60.dp), verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f).fillMaxHeight().clickable(enabled, role = Role.Button,
                        onClickLabel = tr(R.string.game_action, game.name)) { select(game.id) }
                        .padding(start = 10.dp, top = 7.dp, bottom = 7.dp),
                        horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
                        Piece(game.id, 44)
                        Title(game.name, Modifier.weight(1f))
                    }
                    if (launch != null) IconButton({
                        pending = game.id
                        store.run("create", *launch.toList().toTypedArray())
                    }, enabled = enabled) {
                        Icon(LineIcons.Bolt, tr(if ("repeatId" in launch) R.string.quick_repeat
                            else R.string.quick_saved, game.name), Modifier.size(23.dp),
                            tint = MaterialTheme.colorScheme.primary)
                    }
                    FavoriteIcon(game.optBoolean("favorite"), tr(R.string.favorite) + " · " + game.name, enabled) {
                        store.run("favorite", "id" to game.id)
                    }
                    Spacer(Modifier.width(4.dp))
                }
            }
        }
    }
}

internal fun matchingMatches(view: JSONObject, search: String, status: String): List<JSONObject> {
    val term = search.searchKey()
    return view.list("matches").filter { match ->
        (status.isEmpty() || status == match.optString("status")) && (term.isEmpty() ||
            listOf("name", "summary", "participants", "playerNames", "options").any { match.optString(it).searchKey().contains(term) })
    }
}

@Composable
internal fun MatchesScreen(store: Engine, tables: () -> Unit, start: () -> Unit, open: (JSONObject) -> Unit, events: () -> Unit) {
    var search by rememberSaveable { mutableStateOf("") }
    var status by rememberSaveable { mutableStateOf("") }
    var remove by remember { mutableStateOf<JSONObject?>(null) }
    var cancel by remember { mutableStateOf<JSONObject?>(null) }
    val matches = remember(store.view, search, status) { matchingMatches(store.view, search, status) }
    val wide = wideScreen()
    val filters = @Composable {
        Choice(tr(R.string.history_status), status,
            listOf("" to tr(R.string.history_all)) + states.entries.map { it.key to tr(it.value) }) { status = it }
    }
    val searchBox = @Composable {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            FieldLabel(tr(R.string.history_search))
            Search(search, Modifier.fillMaxWidth(), R.string.search_matches) { search = it }
        }
    }
    Page {
        item { PageHeader(LineIcons.Matches, tr(R.string.matches)) {
            Primary(tr(R.string.new_match), LineIcons.Plus, onClick = start)
        } }
        item { CompetitionButton(events) }
        item { TablesButton(store, tables) }
        if (wide) item {
            Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(2f)) { searchBox() }
                Box(Modifier.weight(1f)) { filters() }
            }
        } else {
            item { searchBox() }
            item { filters() }
        }
        if (matches.isEmpty()) item {
            if (search.isNotBlank() || status.isNotEmpty()) {
                NoResults(tr(R.string.none_found)) { search = ""; status = "" }
            } else Muted(tr(R.string.no_matches))
        }
        items(matches, key = { it.id }) { row ->
            val state = row.optString("status")
            val review = state == "finished" || state == "cancelled"
            val actions = @Composable {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SoftButton(tr(if (review) R.string.view else R.string.resume),
                        if (review) LineIcons.Eye else LineIcons.Play, Modifier.weight(1f)) { open(row) }
                    if (!review) OutlinedIconButton({ cancel = row }, shape = controlShape,
                        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)) {
                        Icon(LineIcons.Cancel, tr(R.string.cancel_match), tint = MaterialTheme.colorScheme.primary)
                    }
                    if (state == "finished" && !row.has("rematchIssue")) OutlinedIconButton(
                        { store.run("rematch", "id" to row.id) },
                        enabled = !store.busy, shape = controlShape,
                        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)) {
                        Icon(LineIcons.Replay, tr(R.string.rematch), tint = MaterialTheme.colorScheme.primary)
                    }
                    OutlinedIconButton({ remove = row }, shape = controlShape,
                        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)) {
                        Icon(LineIcons.Trash, tr(R.string.score_delete, row.name), tint = MaterialTheme.colorScheme.error)
                    }
                }
            }
            val alongside = screenWidth() >= 970.dp
            Panel {
                Row(horizontalArrangement = spacing) {
                    Piece(row.optString("gameId"), 44)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Title(row.name, Modifier.weight(1f))
                            StatusBadge(state)
                        }
                        Muted(row.optString("participants", row.optString("summary")))
                        val tags = row.strings("tags")
                        if (tags.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            tags.forEach { Tag(it) }
                        }
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Icon(LineIcons.Clock, null, Modifier.size(15.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(displayDate(row.optString("updatedAt")).orEmpty(), color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp)
                        }
                    }
                    if (alongside) Box(Modifier.width(262.dp).align(Alignment.CenterVertically)) { actions() }
                }
                if (!alongside) actions()
            }
        }
    }
    if (remove != null || cancel != null) BlockDriveEdits(store.drive)
    remove?.let { row ->
        Confirm(tr(R.string.delete_confirm, row.name) + "\n" + tr(R.string.matches_delete_help), { remove = null }) {
            store.run("deleteMatch", "id" to row.id)
        }
    }
    cancel?.let { row ->
        Confirm(tr(R.string.cancel_warning), { cancel = null }) { store.run("cancel", "id" to row.id) }
    }
}
