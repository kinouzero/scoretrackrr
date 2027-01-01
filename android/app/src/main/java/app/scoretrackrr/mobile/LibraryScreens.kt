package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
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

internal const val DARTS_PRACTICE = "darts-practice"
// Each list follows the three rows of its sheet, from left to right.
private val pieceSheets = mapOf(
    R.drawable.pieces_four to listOf(
        "421", "5000-10000", "6-qui-prend", "seven-wonders",
        "belote", "cricket", "dominoes", "flip-7",
        "molkky", "petanque", "qwixx", "rummy",
    ),
    R.drawable.pieces_three to listOf(
        "scrabble", "skull-king", "skyjo",
        "tarot", "times-up", "clever",
        "uno", "darts", "yams",
    ),
    R.drawable.pieces_extra to listOf(
        "punto", "cabo", "trio", "carcassonne",
        "ticket-to-ride", "azul", "splendor", "poker",
        "american-pool", "english-pool", "snooker", DARTS_PRACTICE,
    ),
)
private val sheetByGame = buildMap {
    for ((resource, ids) in pieceSheets) for (id in ids) put(id, resource)
}
// Decode each bundled sheet once off the UI thread and retain only its tiles.
private val art = ConcurrentHashMap<Int, Map<String, ImageBitmap>>()

private fun pieces(resources: Resources, resource: Int): Map<String, ImageBitmap> {
    val sheet = BitmapFactory.decodeResource(resources, resource, BitmapFactory.Options().apply { inSampleSize = 2 })
        ?: return emptyMap()
    val ids = pieceSheets.getValue(resource)
    val columns = ids.size / 3
    val w = sheet.width / columns
    val h = sheet.height / 3
    return ids.mapIndexed { i, id ->
        id to Bitmap.createBitmap(sheet, i % columns * w, i / columns * h, w, h).asImageBitmap()
    }.toMap()
}

@Composable
private fun gameBitmap(id: String): ImageBitmap? {
    val resource = sheetByGame[id] ?: return null
    val resources = LocalResources.current
    val tiles by produceState(art[resource], resource) {
        value = art[resource] ?: withContext(Dispatchers.Default) {
            art.computeIfAbsent(resource) { pieces(resources, it) }
        }
    }
    return tiles?.get(id)
}

@Composable
internal fun GameArt(id: String, size: Int = 60) {
    val piece = gameBitmap(id)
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
internal fun sortedByName(view: JSONObject, field: String, extra: JSONObject? = null): List<JSONObject> {
    val locale = LocalConfiguration.current.locales[0]
    return remember(view, field, extra, locale) {
        val collation = Collator.getInstance(locale)
        val rows = view.list(field)
        (if (extra == null) rows else rows + extra).sortedWith { a, b -> collation.compare(a.name, b.name) }
    }
}

@Composable
internal fun displayDate(date: String?, compact: Boolean = false, timeOnly: Boolean = false): String? {
    if (date == null) return null
    // A dialog can inherit the system configuration while the app uses another language.
    val locale = LocalResources.current.configuration.locales[0]
    val zone = ZoneId.systemDefault()
    return remember(date, locale, zone, compact, timeOnly) {
        runCatching {
            val format = when {
                compact -> DateTimeFormatter.ofPattern(if (locale.language == "fr") "d MMM" else "MMM d")
                timeOnly -> DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)
                else -> DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
            }
            format.withLocale(locale).withZone(zone).format(Instant.parse(date))
        }.getOrNull()
    }
}

// The engine already orders the list by last activity. Don't count the active match twice.
internal class GameHistory(matches: List<JSONObject>) {
    val active = matches.firstOrNull { it.optString("status") == "in_progress" }
    val recent = matches.asSequence().filterNot { it === active }.take(3).toList()
    val hasMatches = matches.isNotEmpty()
    private val latest = matches.firstOrNull { it.optString("status") != "cancelled" }

    fun lastPlayed(practiceAt: Long?): String? {
        if (practiceAt != null) {
            val stamp = latest?.optString("updatedAt")
            val matchAt = stamp?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() }
            if (matchAt == null || practiceAt > matchAt) return DARTS_PRACTICE
        }
        return latest?.optString("gameId")
    }
}

@Composable
private fun MatchShortcut(row: JSONObject, enabled: Boolean, open: (JSONObject) -> Unit, theme: String = "") {
    val status = row.getString("status")
    val active = status == "in_progress"
    val review = status == "finished" || status == "cancelled"
    val action = tr(if (review) R.string.view else R.string.resume)
    val color = MaterialTheme.colorScheme
    val backdrop = if (active) Modifier.background(GameTheme.from(theme).gradient) else Modifier
    Row(Modifier.fillMaxWidth().then(backdrop).clickable(enabled, onClickLabel = action, role = Role.Button) { open(row) }
        .padding(horizontal = 12.dp, vertical = 10.dp), horizontalArrangement = spacing,
        verticalAlignment = Alignment.CenterVertically) {
        Piece(row.optString("gameId"), 42)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(row.name, color = if (active) Color.White else color.onSurface,
                maxLines = 2, overflow = TextOverflow.Ellipsis, fontSize = 16.sp,
                lineHeight = 20.sp, fontWeight = FontWeight.Bold)
            Text(row.optString("summary").ifBlank { row.optString("participants") },
                color = if (active) Color.White.copy(alpha = .88f) else color.onSurfaceVariant,
                fontSize = 13.sp, lineHeight = 17.sp,
                maxLines = if (active) 2 else 1, overflow = TextOverflow.Ellipsis)
        }
        if (active) {
            Box(Modifier.size(36.dp).background(Color.White, CircleShape), contentAlignment = Alignment.Center) {
                Icon(LineIcons.Play, null, Modifier.size(20.dp), tint = GameTheme.from(theme).stops.first())
            }
        } else {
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
internal fun NoResults(message: String, reset: () -> Unit) {
    Panel {
        Section(LineIcons.Search, message)
        OutlineButton(tr(R.string.reset_filters), LineIcons.Replay, onClick = reset)
    }
}

internal fun matchingGames(games: List<JSONObject>, search: String, favorites: Boolean,
                           lastPlayed: String? = null): List<JSONObject> {
    val term = search.searchKey()
    val visible = games.filterTo(mutableListOf()) { game ->
        (!favorites || game.optBoolean("favorite")) && (term.isEmpty() || game.name.searchKey().contains(term) ||
            game.optString("kind").searchKey().contains(term) || game.optString("description").searchKey().contains(term))
    }
    if (lastPlayed != null) {
        val index = visible.indexOfFirst { it.id == lastPlayed }
        if (index > 0) visible.add(0, visible.removeAt(index))
    }
    return visible
}

@Composable
private fun ActivityShortcuts(store: Engine, events: () -> Unit, tables: () -> Unit, suggest: (() -> Unit)? = null) {
    val count = store.view.list("playTables").size
    val tableLabel = tr(R.string.club_tables) + if (count > 0) " · $count" else ""
    Shortcuts(buildList {
        add(Shortcut(tr(R.string.event_all), LineIcons.Matches, events))
        add(Shortcut(tableLabel, LineIcons.Tables, tables))
        if (suggest != null) add(Shortcut(tr(R.string.play_ask), LineIcons.Dice, suggest))
    }, captions = listOf(tr(R.string.quick_events), tr(R.string.quick_tables) + if (count > 0) " · $count" else "",
        tr(R.string.quick_ideas)))
}

@Composable
private fun QuickStartRow(action: String, names: String, settings: String, enabled: Boolean, start: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val lines = if (LocalDensity.current.fontScale > 1.3f) Int.MAX_VALUE else 2
    Row(Modifier.fillMaxWidth().padding(start = 8.dp, end = 8.dp, bottom = 8.dp)
        .clip(controlShape).background(colors.primary.copy(alpha = .09f))
        .clickable(enabled, role = Role.Button, onClick = start)
        .heightIn(min = 48.dp).padding(horizontal = 10.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(LineIcons.Bolt, action, Modifier.size(21.dp), tint = colors.primary)
        Column(Modifier.weight(1f)) {
            Text(names, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold,
                maxLines = lines, overflow = TextOverflow.Ellipsis)
            Text(settings, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                maxLines = lines, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
internal fun GamesScreen(store: Engine, history: GameHistory, tables: () -> Unit, allMatches: () -> Unit, open: (JSONObject) -> Unit,
                        events: (String) -> Unit, started: () -> Unit, select: (String, String?) -> Unit,
                        initialFavorites: Boolean = false) {
    var tool by rememberSaveable { mutableStateOf("") }
    var search by rememberSaveable { mutableStateOf("") }
    var favorites by rememberSaveable { mutableStateOf(initialFavorites) }
    var expanded by rememberSaveable(history.recent.isNotEmpty()) { mutableStateOf(false) }
    if (tool.isNotEmpty()) {
        val group = store.view.list("friendGroups").find { it.id == tool }
        PlayTools(store, tool, { tool = "" }, initial = group?.strings("members").orEmpty()) { tool = ""; started() }
        return
    }
    val all = sortedByName(store.view, "games", store.view.optJSONObject("dartsPractice"))
    val context = LocalContext.current.applicationContext
    val lastPlayed = remember(history, context) { history.lastPlayed(lastDartsPractice(context)) }
    val games = remember(all, search, favorites, lastPlayed) { matchingGames(all, search, favorites, lastPlayed) }
    val players = remember(store.view) { store.view.list("players").associateBy { it.id } }
    val teams = remember(store.view) { store.view.list("teams").associateBy { it.id } }
    val decks = remember(store.view) { store.view.list("partyDecks") }
    val term = search.searchKey()
    val people = remember(players, term) {
        if (term.isEmpty()) emptyList() else players.values.filter { term in it.name.searchKey() }
    }
    val matches = remember(store.view, term) {
        if (term.isEmpty()) emptyList() else matchingMatches(store.view, search, "")
    }
    val groups = remember(store.view, term) {
        if (term.isEmpty()) emptyList() else store.view.list("friendGroups").filter { term in it.name.searchKey() }
    }
    val tournaments = remember(store.view, term) {
        if (term.isEmpty()) emptyList() else store.view.list("competitions").filter { term in it.name.searchKey() }
    }
    val presets = remember(store.view, term) {
        if (term.isEmpty()) emptyList() else all.flatMap { game ->
            store.namedSetups(game.id).filter { term in it.first.searchKey() }.map { game to it.first }
        }
    }
    var limit by rememberSaveable(search) { mutableIntStateOf(4) }
    var profile by rememberSaveable { mutableStateOf<String?>(null) }
    players[profile]?.let { player ->
        BlockDriveEdits(store.drive)
        Editor(store, player, false, emptyList(), { profile = null }) { profile = null }
    }
    var pending by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(pending, store.busy) {
        if (pending != null && !store.busy) {
            if (store.current?.optString("gameId") == pending) started()
            pending = null
        }
    }
    val width = screenWidth()
    val scale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    val compact = navigationLayout() == NavigationLayout.Bottom
    val columns = if (compact) 1
        else (width.value / (235 * scale)).toInt().coerceIn(1, 4)
    val enabled = !store.busy
    val catalog: LazyListScope.() -> Unit = {
        if (compact) item("brand") { Brand(compact = true) }
        if (term.isEmpty()) history.active?.let { active ->
            item("resume") { CardFrame(Modifier.fillMaxWidth()) { MatchShortcut(active, enabled, open, store.gameTheme) } }
        }
        item("search") {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Search(search, Modifier.weight(1f), R.string.me_search,
                    showIcon = width >= (if (history.hasMatches) 352.dp else 304.dp) * scale) { search = it }
                Spacer(Modifier.width(4.dp))
                FavoriteIcon(favorites, tr(R.string.favorites)) { favorites = it }
                if (term.isEmpty() && history.recent.isNotEmpty()) {
                    IconToggleButton(expanded, { expanded = it }) {
                        Icon(LineIcons.Clock, tr(R.string.games_recent_matches), Modifier.size(23.dp),
                            tint = if (expanded) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                } else if (term.isEmpty() && history.hasMatches) {
                    IconButton(allMatches, enabled = enabled) {
                        Icon(LineIcons.Clock, tr(R.string.games_all_matches), Modifier.size(23.dp),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
        if (term.isEmpty() && expanded && history.recent.isNotEmpty()) item("recent") {
            RecentMatches(history.recent, enabled, open, allMatches)
        }
        if (term.isEmpty()) item("shortcuts") { ActivityShortcuts(store, { events("") }, tables) { tool = "suggest" } }
        if (games.isNotEmpty()) item("catalog-heading") {
            val colors = MaterialTheme.colorScheme
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr(if (favorites) R.string.favorites else R.string.games),
                    style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Text(games.size.toString(), Modifier.background(colors.primaryContainer, CircleShape)
                    .padding(horizontal = 9.dp, vertical = 3.dp), color = colors.primary,
                    style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
            }
        }
        if (games.isEmpty() && matches.isEmpty() && people.isEmpty() && groups.isEmpty()
            && tournaments.isEmpty() && presets.isEmpty()) item {
            NoResults(tr(if (term.isEmpty()) R.string.games_empty else R.string.none_found)) { search = ""; favorites = false }
        }
        rows(games, columns) { game, modifier ->
            val practice = game.id == DARTS_PRACTICE
            val launch = remember(game, store.view) {
                if (practice) null else quickStart(game, store.configuration(game.id), players, teams, decks)
            }
            CardFrame(modifier) {
                Column(Modifier.fillMaxWidth()) {
                    Row(Modifier.fillMaxWidth().weight(1f).heightIn(min = 60.dp), verticalAlignment = Alignment.CenterVertically) {
                        Row(Modifier.weight(1f).fillMaxHeight().clickable(enabled, role = Role.Button,
                            onClickLabel = tr(R.string.game_action, game.name)) {
                            select(game.id, null)
                        }
                            .padding(start = 10.dp, top = 7.dp, bottom = 7.dp),
                            horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
                            Piece(game.id, 52)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Title(game.name)
                                Text(game.getString("kind"), style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                        FavoriteIcon(game.optBoolean("favorite"), tr(R.string.favorite) + " · " + game.name, enabled) {
                            store.run("favorite", "id" to game.id)
                        }
                        Spacer(Modifier.width(4.dp))
                    }
                    if (launch != null) {
                        val values = launch["values"] as? Map<*, *>
                        val summary = if (values == null) game.optString("quickSettings") else {
                            val deck = decks.firstOrNull { it.id == values["partyDeck"] }
                            setupSummary(game, launch["teams"] == true, values, deck?.name)
                        }
                        val action = tr(if ("repeatId" in launch) R.string.quick_repeat else R.string.quick_saved, game.name)
                        QuickStartRow(action, quickNames(game, launch, players, teams), summary, enabled) {
                            pending = game.id
                            store.run("create", *launch.toList().toTypedArray())
                        }
                    }
                }
            }
        }
        if (presets.isNotEmpty()) item { Title(tr(R.string.preset_title)) }
        for ((game, name) in presets.take(limit)) item("search-preset.${game.id}.$name") {
            OutlineButton(name + " · " + game.name, LineIcons.Star, Modifier.fillMaxWidth(), enabled) { select(game.id, name) }
        }
        if (groups.isNotEmpty()) item { Title(tr(R.string.club_groups)) }
        for (group in groups.take(limit)) item("search-group." + group.id) {
            OutlineButton(group.name, LineIcons.Teams, Modifier.fillMaxWidth(), enabled) { tool = group.id }
        }
        if (tournaments.isNotEmpty()) item { Title(tr(R.string.event_all)) }
        for (event in tournaments.take(limit)) item("search-event." + event.id) {
            OutlineButton(event.name, LineIcons.Matches, Modifier.fillMaxWidth(), enabled) { events(event.id) }
        }
        if (people.isNotEmpty()) item { Title(tr(R.string.me_players)) }
        for (person in people.take(limit)) item("search-player." + person.id) {
            OutlineButton(person.name, LineIcons.Edit, Modifier.fillMaxWidth(), enabled) { profile = person.id }
        }
        if (matches.isNotEmpty()) item { Title(tr(R.string.me_matches)) }
        for (row in matches.take(limit)) item("search-match." + row.id) {
            CardFrame(Modifier.fillMaxWidth()) { MatchShortcut(row, enabled, open, store.gameTheme) }
        }
        if (maxOf(matches.size, people.size, groups.size, presets.size, tournaments.size) > limit) item {
            OutlineButton(tr(R.string.me_more), LineIcons.ChevronDown, Modifier.fillMaxWidth()) { limit += 10 }
        }
    }
    // Keep filters across tabs, but don't restore the old scroll position over a new first game.
    key(lastPlayed) { Page(catalog) }
}

internal fun matchingMatches(view: JSONObject, search: String, status: String): List<JSONObject> {
    val term = search.searchKey()
    return view.list("matches").filter { match ->
        (status.isEmpty() || status == match.optString("status")) && (term.isEmpty() ||
            listOf("name", "summary", "participants", "playerNames", "options").any { match.optString(it).searchKey().contains(term) })
    }
}

// Input is already filtered and sorted by last activity. Group before labeling local days.
internal fun historyDays(matches: List<JSONObject>, zone: ZoneId): Map<java.time.LocalDate?, List<List<JSONObject>>> {
    val groups = matches.groupBy { it.optString("seriesId").ifEmpty { it.id } }
    return groups.values.groupBy { group ->
        runCatching { Instant.parse(group.first().getString("updatedAt")).atZone(zone).toLocalDate() }.getOrNull()
    }
}

@Composable
private fun HistoryActions(row: JSONObject, busy: Boolean, open: () -> Unit, cancel: () -> Unit,
                           remove: () -> Unit, rematch: () -> Unit) {
    var menu by remember(row.id) { mutableStateOf(false) }
    val state = row.optString("status")
    val review = state == "finished" || state == "cancelled"
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        SoftButton(tr(if (review) R.string.view else R.string.resume),
            if (review) LineIcons.Eye else LineIcons.Play, Modifier.weight(1f), !busy, open)
        Box {
            OutlinedIconButton({ menu = true }, enabled = !busy, shape = controlShape) {
                Icon(Icons.Default.MoreVert, tr(R.string.history_actions))
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                if (!review) DropdownMenuItem(
                    text = { Text(tr(R.string.cancel_match)) },
                    leadingIcon = { Icon(LineIcons.Cancel, null) }, onClick = { menu = false; cancel() })
                if (state == "finished" && !row.has("rematchIssue")) DropdownMenuItem(
                    text = { Text(tr(R.string.rematch)) },
                    leadingIcon = { Icon(LineIcons.Replay, null) }, onClick = { menu = false; rematch() })
                DropdownMenuItem(text = { Text(tr(R.string.score_delete, row.name), color = MaterialTheme.colorScheme.error) },
                    leadingIcon = { Icon(LineIcons.Trash, null, tint = MaterialTheme.colorScheme.error) },
                    onClick = { menu = false; remove() })
            }
        }
    }
}

@Composable
internal fun MatchesScreen(store: Engine, tables: () -> Unit, start: () -> Unit, open: (JSONObject) -> Unit, events: () -> Unit) {
    var search by rememberSaveable { mutableStateOf("") }
    var status by rememberSaveable { mutableStateOf("") }
    var remove by remember { mutableStateOf<JSONObject?>(null) }
    var cancel by remember { mutableStateOf<JSONObject?>(null) }
    val matches = remember(store.view, search, status) { matchingMatches(store.view, search, status) }
    val zone = ZoneId.systemDefault()
    val days = remember(matches, zone) { historyDays(matches, zone) }
    val locale = LocalResources.current.configuration.locales[0]
    val dayFormat = remember(locale) { DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL).withLocale(locale) }
    val expanded = remember { mutableStateMapOf<String, Boolean>() }
    // Keep the first match's actions in view. Stack the tools when larger text needs more room.
    val width = screenWidth()
    val scale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    val paired = width >= 360.dp * scale
    val wide = width >= 560.dp * scale
    val filters = @Composable {
        Choice(tr(R.string.history_status), status,
            listOf("" to tr(R.string.history_all)) + states.entries.map { it.key to tr(it.value) }) { status = it }
    }
    val searchBox = @Composable {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            FieldLabel(tr(R.string.history_search))
            Search(search, Modifier.fillMaxWidth(), R.string.search_matches, showIcon = !paired || wide) { search = it }
        }
    }
    Page {
        item { PageHeader(LineIcons.Matches, tr(R.string.matches)) {
            Primary(tr(R.string.new_match), LineIcons.Plus, onClick = start)
        } }
        item { ActivityShortcuts(store, events, tables) }
        if (paired) {
            item {
                Row(horizontalArrangement = spacing, verticalAlignment = Alignment.Bottom) {
                    Box(Modifier.weight(if (wide) 2f else 1.3f)) { searchBox() }
                    Box(Modifier.weight(1f)) { filters() }
                }
            }
        } else {
            item { searchBox() }
            item { filters() }
        }
        if (matches.isNotEmpty() && (search.isNotBlank() || status.isNotEmpty())) item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Muted(tr(R.string.matches) + " · " + matches.size, Modifier.weight(1f))
                TextButton({ search = ""; status = "" }) {
                    ButtonLabel(tr(R.string.reset_filters), LineIcons.Replay)
                }
            }
        }
        if (matches.isEmpty()) item {
            if (search.isNotBlank() || status.isNotEmpty()) {
                NoResults(tr(R.string.none_found)) { search = ""; status = "" }
            } else EmptyState(LineIcons.Matches, tr(R.string.no_matches))
        }
        days.forEach { (day, groups) ->
            if (day != null) item("day-$day") { Section(LineIcons.Clock, dayFormat.format(day)) }
            groups.forEach { group ->
                val key = group.first().optString("seriesId")
                val showAll = expanded[key] == true
                if (group.size > 1) item("series-$key") {
                    TextButton({ expanded[key] = !showAll }, Modifier.fillMaxWidth()) {
                        Icon(LineIcons.Replay, null)
                        Spacer(Modifier.width(8.dp))
                        Text(tr(R.string.history_series) + " · " + group.size, Modifier.weight(1f))
                        Icon(if (showAll) LineIcons.ChevronUp else LineIcons.ChevronDown, null)
                    }
                }
                items(if (showAll) group else group.take(1), key = { "match-" + it.id }) { row ->
                    val state = row.optString("status")
                    val actions = @Composable {
                        HistoryActions(row, store.busy, { open(row) }, { cancel = row }, { remove = row },
                            { store.run("rematch", "id" to row.id) })
                    }
                    val alongside = width >= 920.dp * scale
                    Panel {
                        Row(horizontalArrangement = spacing) {
                            Piece(row.optString("gameId"), 40)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Title(row.name, Modifier.weight(1f))
                                    StatusBadge(state)
                                }
                                if (state == "finished") {
                                    val winners = row.strings("winnerNames")
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Icon(LineIcons.Matches, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary)
                                        Text(winners.joinToString(" · ").ifBlank { tr(R.string.result_draw) },
                                            color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
                                    }
                                    Text(row.optString("summary"))
                                } else Muted(row.optString("participants"))
                                val tags = row.strings("tags")
                                if (tags.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    tags.forEach { Tag(it) }
                                }
                                Text(displayDate(row.optString("updatedAt"), timeOnly = key.isEmpty()).orEmpty(),
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp)
                            }
                            if (alongside) Box(Modifier.width(232.dp).align(Alignment.CenterVertically)) { actions() }
                        }
                        if (!alongside) actions()
                    }
                }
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
