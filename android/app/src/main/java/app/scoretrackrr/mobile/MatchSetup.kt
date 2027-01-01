package app.scoretrackrr.mobile

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import org.json.JSONArray
import org.json.JSONObject

internal const val PRESET_LIMIT = 20

internal fun namedSetups(raw: String?): List<Pair<String, JSONObject>> {
    val data = raw?.let { runCatching { JSONArray(it) }.getOrNull() } ?: return emptyList()
    val seen = mutableSetOf<String>()
    return buildList {
        for (i in 0 until minOf(data.length(), PRESET_LIMIT)) {
            val item = data.optJSONObject(i) ?: continue
            val name = (item.opt("name") as? String)?.trim() ?: continue
            val setup = item.optJSONObject("setup") ?: continue
            if (name.length in 1..40 && seen.add(name.lowercase())) add(name to setup)
        }
    }
}

internal fun encodeSetups(items: List<Pair<String, JSONObject>>): String = JSONArray().apply {
    items.take(PRESET_LIMIT).forEach { (name, setup) ->
        put(JSONObject().put("name", name).put("setup", setup))
    }
}.toString()

internal fun savedLineup(saved: JSONObject, teams: Boolean, rows: List<JSONObject>, max: Int): List<String> {
    if (teams != saved.optBoolean("teams")) return emptyList()
    val order = saved.optJSONArray("order") ?: return emptyList()
    val available = rows.mapTo(mutableSetOf()) { it.id }
    return (0 until order.length()).asSequence().mapNotNull { order.opt(it) as? String }
        .filter { it in available }.distinct().take(max).toList()
}

internal fun JSONObject.droppedParticipants(lineup: List<String>): Boolean =
    (optJSONArray("order")?.length() ?: 0) > lineup.size

private fun JSONObject.canDraw(cardCount: String?): Boolean =
    (cardCount?.toIntOrNull() ?: 0) in 1..optInt("count")

internal fun quickStart(game: JSONObject, saved: JSONObject, players: Map<String, JSONObject>,
                        teams: Map<String, JSONObject>, decks: List<JSONObject> = emptyList()): Map<String, Any>? {
    val repeat = (game.opt("quickId") as? String)?.takeIf(String::isNotBlank)?.let { mapOf("repeatId" to it) }
    val order = saved.optJSONArray("order") ?: return repeat
    val grouped = game.optString("teams") == "only" ||
        (game.optString("teams") == "optional" && saved.optBoolean("teams"))
    if (grouped != saved.optBoolean("teams")) return repeat
    val values = setupOptions(game) { saved.optString(it) }.toMutableMap()
    if (game.id == "times-up" && saved.optString("partyDeck").isNotEmpty()) {
        // A synced draw size can outgrow the private deck on this device.
        val deck = decks.firstOrNull { it.id == saved.optString("partyDeck") } ?: return null
        if (!deck.canDraw(values["cardCount"])) return null
        values["partyDeck"] = deck.id
    }
    val limit = game.lineupLimit(values)
    if (order.length() !in game.getInt("min")..limit) return repeat
    val rows = if (grouped) teams else players
    // Applying a favorite may drop missing profiles. A one-tap start must never silently omit anyone.
    val lineup = (0 until order.length()).map { rows[order.opt(it) as? String ?: return repeat] ?: return repeat }
    val ids = lineup.map { it.id }
    if (ids.distinct().size != ids.size ||
        lineupWarning(game.id, grouped, (values["legs"]?.winningLegs() ?: 1) > 1, lineup) != null) return repeat
    if (grouped && lineup.any { team ->
            val members = team.strings("members")
            members.isEmpty() || members.any { it !in players }
        }) return repeat
    return mapOf("gameId" to game.id, "teams" to grouped, "members" to ids,
        "values" to (values + lineupOverrides(game.id, ids.size)))
}

// A "bestOf3" choice means three legs to win, not three legs in the series.
private fun String.winningLegs() = removePrefix("bestOf").toIntOrNull() ?: 1

internal fun MutableMap<String, String>.chooseLegs(legs: String, maxLegsPerSet: Int) {
    put("legs", legs)
    if (legs.winningLegs() !in 2..maxLegsPerSet) put("sets", "1")
}

internal fun MutableMap<String, String>.chooseExpansion(expansion: String) {
    put("expansion", expansion)
    if (expansion == "surprises") {
        put("passCards", "false")
        put("variableRows", "false")
    }
}

internal fun setupOptions(game: JSONObject, draft: Boolean = false, read: (String) -> String?) = buildMap<String, String> {
    for (field in game.list("options")) {
        if (field.id == "cork") continue
        val value = read(field.id)?.takeIf {
            when (field.getString("type")) {
                "number" -> draft || field.accepts(it)
                "select" -> field.list("choices").any { choice -> choice.id == it }
                "toggle" -> it == "true" || it == "false"
                else -> it.isNotBlank()
            }
        }
        put(field.id, value ?: field.getString("value"))
    }
    get("legs")?.let { chooseLegs(it, game.optInt("maxLegsPerSet")) }
    get("expansion")?.let { chooseExpansion(it) }
}

internal fun JSONObject.lineupLimit(options: Map<String, String>) = when {
    (options["legs"]?.winningLegs() ?: 1) > 1 -> 2
    options["expansion"] == "surprises" -> getInt("surprisesMax")
    else -> getInt("max")
}

internal fun List<String>.corkIndex(winner: String) = if (size >= 2) indexOf(winner) + 1 else 0

// Keep the draft intact so adding a third player restores the chosen Loot setting.
internal fun lineupOverrides(gameId: String, count: Int): Map<String, String> =
    if (gameId == "skull-king" && count == 2) mapOf("loot" to "false") else emptyMap()

internal enum class StraightPreset(val small: String = "", val large: String = "") {
    Standard("30", "40"), Short("25", "30"), Custom;

    fun changeTo(next: StraightPreset, values: MutableMap<String, String>, custom: MutableMap<String, String>) {
        if (this == Custom) {
            custom["smallStraight"] = values.getValue("smallStraight")
            custom["largeStraight"] = values.getValue("largeStraight")
        }
        if (next == Custom) values.putAll(custom) else {
            values["smallStraight"] = next.small
            values["largeStraight"] = next.large
        }
    }
}

internal fun Map<String, String>.straightPreset() = StraightPreset.entries.firstOrNull {
    this["smallStraight"] == it.small && this["largeStraight"] == it.large
} ?: StraightPreset.Custom

internal fun lineupWarning(game: String, teams: Boolean, series: Boolean, ordered: List<JSONObject>,
                           tournament: Boolean = false): Int? {
    if (series && ordered.size > 2) return R.string.match_series_pair
    if (!teams) return null
    val members = ordered.map { it.strings("members") }
    val players = members.flatten()
    // A tournament only needs space for its largest possible pairing.
    val count = if (tournament) members.map { it.size }.sortedDescending().take(2).sum() else players.size
    return when {
        players.size != players.distinct().size -> R.string.match_duplicate
        count > 256 -> R.string.match_player_limit
        game == "belote" && members.any { it.size != 2 } ->
            if (tournament) R.string.event_belote else R.string.match_belote
        game == "times-up" && (members.any { it.size < 2 } || count > 12) ->
            if (tournament) R.string.event_times else R.string.match_times
        else -> null
    }
}

internal fun startingPlayers(initial: List<String>, teamSetup: Boolean, primary: String?,
                             available: List<JSONObject>, fixture: Boolean): List<String> {
    if (fixture) return emptyList()
    if (!teamSetup && initial.isNotEmpty()) return initial
    return listOfNotNull(primary?.takeIf { id -> available.any { it.id == id } })
}

internal fun quickNames(game: JSONObject, launch: Map<String, Any>, players: Map<String, JSONObject>,
                        teams: Map<String, JSONObject>): String {
    val ids = launch["members"] as? List<*> ?: return game.optString("quickParticipants")
    val rows = if (launch["teams"] == true) teams else players
    return ids.mapNotNull { rows[it as? String]?.name }.joinToString(" · ")
}

@Composable
internal fun setupSummary(game: JSONObject, teams: Boolean, values: Map<*, *>, deckName: String?): String {
    val winningLegs = (values["legs"] as? String)?.winningLegs() ?: 1
    val maxLegsPerSet = game.optInt("maxLegsPerSet")
    val series = winningLegs > 1
    val surprises = values["expansion"] == "surprises"
    val mode = tr(if (teams) R.string.teams else R.string.setup_individual)
    val off = tr(R.string.diag_off)
    val summary = buildList {
        add(mode)
        deckName?.let { add(it) }
        for (field in game.list("options")) {
            if (field.id == "cork" || (field.id == "startingRule" && !series) ||
                (field.id == "sets" && winningLegs !in 2..maxLegsPerSet) ||
                (surprises && field.id in listOf("variableRows", "passCards"))) continue
            val value = values[field.id] as? String ?: field.getString("value")
            val choice = field.list("choices").firstOrNull { it.id == value }
            when {
                field.optString("type") == "toggle" -> {
                    if (value == "true") add(field.label)
                    else if (field.getString("value") == "true") add(field.label + " · " + off)
                }
                choice != null -> add(choice.name)
                value.isNotBlank() -> add(field.label + " · " + value)
            }
        }
    }
    return if (summary.size == 1) mode + "  ·  " + tr(R.string.setup_standard)
        else summary.joinToString("  ·  ")
}

@Composable
internal fun SetupScreen(store: Engine, game: JSONObject, cancel: () -> Unit, created: () -> Unit,
                         event: JSONObject? = null, initial: List<String> = emptyList(), grouped: Boolean? = null,
                         tableName: String? = null, preset: JSONObject? = null, presetName: String? = null) {
    // Saving a new match can finish after the activity that submitted it has been replaced.
    val previous by rememberSaveable(game.id) { mutableStateOf(store.current?.id) }
    val current = store.current
    if (current != null && current.id != previous && current.optString("gameId") == game.id) {
        LaunchedEffect(current.id) { created() }
        return
    }
    val saved = remember(game.id) {
        val replay = event?.optJSONObject("next")?.list("presets")
            ?.firstOrNull { it.optString("gameId") == game.id }?.optJSONObject("values")
        replay ?: preset ?: store.configuration(game.id)
    }
    val legacy = tr(R.string.match_favorite_setup)
    var presets by remember(game.id) {
        mutableStateOf(store.namedSetups(game.id).ifEmpty {
            val old = store.configuration(game.id)
            if (old.length() == 0) emptyList() else listOf(legacy to old)
        })
    }
    var presetLabel by rememberSaveable(game.id) { mutableStateOf(presetName.orEmpty()) }
    var naming by rememberSaveable(game.id) { mutableStateOf(false) }
    var picking by rememberSaveable(game.id) { mutableStateOf(false) }
    var teams by rememberSaveable {
        mutableStateOf(event?.optBoolean("teams") ?: grouped ?: (game.optString("teams") == "only" ||
            (game.optString("teams") == "optional" && saved.optBoolean("teams"))))
    }
    val seated = remember(store.view, tableName) {
        if (tableName == null) emptySet() else store.view.list("playTables").flatMap { it.strings("members") }.toSet()
    }
    val players = remember(store.view, seated) { store.view.list("players").filterNot { it.id in seated } }
    val availableTeams = remember(store.view, seated) {
        store.view.list("teams").filter { row -> row.strings("members").none { it in seated } }
    }
    val rows = remember(store.view, teams, event, seated) {
        val next = event?.optJSONObject("next")
        if (next != null && next.has("pairs")) {
            val names = next.strings("names")
            next.strings("ids").mapIndexed { index, id ->
                payload("id" to id, "name" to names[index], "members" to next.getJSONArray("pairs").getJSONArray(index))
            }
        } else if (teams) availableTeams else players
    }
    val profiles = remember(rows) { rows.associateBy { it.id } }
    val fields = remember(game) { game.list("options") }
    val maxLegsPerSet = game.optInt("maxLegsPerSet")
    val optionsFromSave = remember(game, saved) { setupOptions(game) { saved.optString(it) } }
    val draftSaver = remember(game) { draftFormSaver { setupOptions(game, draft = true, read = it::get) } }
    val values = rememberSaveable(game.id, saver = draftSaver) {
        mutableStateMapOf<String, String>().apply { putAll(optionsFromSave) }
    }
    val decks = store.view.list("partyDecks")
    var partyDeck by rememberSaveable(game.id) {
        mutableStateOf(saved.optString("partyDeck").takeIf { id -> decks.any { it.id == id } }.orEmpty())
    }
    val selectedDeck = decks.firstOrNull { it.id == partyDeck }
    var straights by rememberSaveable(game.id) { mutableStateOf(values.straightPreset()) }
    val custom = rememberSaveable(game.id, saver = formSaver) { mutableStateMapOf<String, String>() }
    val soloOrder = rememberSaveable(game.id) {
        mutableStateOf(if (preset != null) savedLineup(preset, false, players, game.lineupLimit(values))
            else startingPlayers(initial, grouped == true, store.primaryPlayerId, players, event != null))
    }
    val teamOrder = rememberSaveable(game.id) {
        mutableStateOf(if (preset != null) savedLineup(preset, true, availableTeams, game.lineupLimit(values))
            else if (grouped == true) initial else emptyList())
    }
    val order = if (teams) teamOrder else soloOrder
    val fixture = event?.optJSONObject("next")?.strings("ids")
    val ordered = teamLineup(fixture ?: order.value, profiles)
    val ids = ordered.map { it.id }
    var adjusted by rememberSaveable(game.id) { mutableStateOf(preset?.droppedParticipants(ids) == true) }
    val overrides = lineupOverrides(game.id, ids.size)
    val winningLegs = values["legs"]?.winningLegs() ?: 1
    val series = winningLegs > 1
    val surprises = values["expansion"] == "surprises"
    val min = game.getInt("min")
    val max = game.lineupLimit(values)
    var edit by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val warning = lineupWarning(game.id, teams, series, ordered)
    val configurable = fields.isNotEmpty() || (event == null && game.getString("teams") == "optional")
    val validSize = selectedDeck == null || selectedDeck.canDraw(values["cardCount"])
    val canSave = !store.busy && validSize && warning == null && ids.size <= max && valid(fields, values)
    val canBegin = canSave && ids.size >= min && (event == null || ids == fixture)
    // A new match always starts with a fresh cork.
    var winner by rememberSaveable(teams) { mutableStateOf("") }
    fun update(next: List<String>) {
        if (order.value != next) store.feedback.tryEmit(Feedback.Selection)
        order.value = next
        adjusted = false
        if (next.corkIndex(winner) == 0) winner = ""
    }
    fun select(id: String) {
        val current = order.value.filter { it in profiles }.distinct()
        if (id.isNotBlank() && id !in current && current.size < max) update(current + id)
    }
    val options = fields.filterNot { it.id == "cork" }
    var showSettings by rememberSaveable(game.id) { mutableStateOf(false) }
    if (naming) {
        val clean = presetLabel.trim()
        val replacing = presets.any { it.first.equals(clean, true) }
        AlertDialog(onDismissRequest = { naming = false }, title = { Text(tr(R.string.match_save_setup)) },
            text = {
                Column(verticalArrangement = spacing) {
                    OutlinedTextField(presetLabel, { presetLabel = it }, Modifier.fillMaxWidth(),
                        singleLine = true, label = { Text(tr(R.string.preset_name)) })
                    Muted(tr(R.string.preset_hint))
                }
            },
            dismissButton = { TextButton({ naming = false }) { Text(tr(R.string.cancel)) } },
            confirmButton = {
                TextButton({
                    val config = JSONObject(values + overrides).put("teams", teams).put("order", JSONArray(ids))
                    if (selectedDeck != null) config.put("partyDeck", selectedDeck.id)
                    presets = listOf(clean to config) + presets.filterNot { it.first.equals(clean, true) }
                    store.setNamedSetups(game.id, presets, saved = true)
                    adjusted = false
                    naming = false
                }, enabled = canSave && clean.length in 1..40 && (replacing || presets.size < PRESET_LIMIT)) {
                    Text(tr(if (replacing) R.string.preset_replace else R.string.event_save))
                }
            })
    }
    if (picking) AlertDialog(onDismissRequest = { picking = false }, title = { Text(tr(R.string.preset_title)) },
        text = {
            LazyColumn(Modifier.fillMaxWidth()) {
                items(presets.size) { index ->
                    val (name, config) = presets[index]
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton({
                            val restored = setupOptions(game) { config.optString(it) }
                            teams = game.optString("teams") == "only" ||
                                (game.optString("teams") == "optional" && config.optBoolean("teams"))
                            val target = if (teams) teamOrder else soloOrder
                            target.value = savedLineup(config, teams, if (teams) availableTeams else players,
                                game.lineupLimit(restored))
                            adjusted = config.droppedParticipants(target.value)
                            values.clear()
                            values.putAll(restored)
                            partyDeck = config.optString("partyDeck").takeIf { id -> decks.any { it.id == id } }.orEmpty()
                            straights = values.straightPreset()
                            custom.clear()
                            winner = ""
                            presetLabel = name
                            picking = false
                        }, Modifier.weight(1f)) { Text(name) }
                        IconButton({
                            presets = presets.filterNot { it.first == name }
                            store.setNamedSetups(game.id, presets)
                            if (presets.isEmpty()) picking = false
                            if (presetLabel == name) presetLabel = ""
                        }) {
                            Icon(LineIcons.Trash, tr(R.string.score_delete, name), tint = MaterialTheme.colorScheme.error)
                        }
                    }
                }
            }
        }, confirmButton = { TextButton({ picking = false }) { Text(tr(R.string.cancel)) } })
    val settings: @Composable () -> Unit = {
        if (event == null && presets.isNotEmpty()) {
            SoftButton(tr(R.string.preset_title) + " · " + presets.size, LineIcons.Star,
                Modifier.fillMaxWidth()) { picking = true }
        }
        if (configurable) {
            val label = tr(R.string.match_setup)
            val details = setupSummary(game, teams, values + overrides, selectedDeck?.name)
            Row(Modifier.fillMaxWidth().clip(controlShape)
                .clickable(role = Role.Button) { showSettings = !showSettings }
                .heightIn(min = 48.dp).padding(vertical = 5.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(LineIcons.Settings, null, tint = MaterialTheme.colorScheme.primary)
                Column(Modifier.weight(1f)) {
                    Text(label, fontWeight = FontWeight.Bold)
                    if (!showSettings) Text(details, style = MaterialTheme.typography.bodySmall, maxLines = 2,
                        overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Icon(if (showSettings) LineIcons.ChevronUp else LineIcons.ChevronDown, null)
            }
        }
        if (configurable && showSettings) {
            if (game.id == "times-up") PartySetup(store, partyDeck) { id, count ->
                partyDeck = id
                if (count != null) values["cardCount"] = count.toString()
            }
            for (field in options) {
                if (field.id == "startingRule" && !series) continue
                if (surprises && (field.id == "passCards" || field.id == "variableRows")) continue
                if (field.id == "loot" && field.id in overrides) {
                    Muted(tr(R.string.match_graybeard))
                } else if (field.id == "expansion" && game.id == "6-qui-prend") {
                    Choice(field.label, field.value(values), field.list("choices").map { it.id to it.name }) {
                        values.chooseExpansion(it)
                    }
                    if (surprises) Muted(tr(R.string.match_surprises, max))
                } else if (field.id == "smallStraight") {
                    Choice(tr(R.string.match_straights), straights.name, StraightPreset.entries.map {
                        it.name to if (it == StraightPreset.Custom) tr(R.string.match_custom) else "${it.small} / ${it.large}"
                    }) { key ->
                        val next = StraightPreset.valueOf(key)
                        straights.changeTo(next, values, custom)
                        straights = next
                    }
                    if (straights == StraightPreset.Custom) NumericField(field, values)
                } else if (field.id == "largeStraight") {
                    if (straights == StraightPreset.Custom) NumericField(field, values)
                } else if (field.id == "legs") {
                    Choice(field.label, field.value(values), field.list("choices").map { it.id to it.name }) {
                        values.chooseLegs(it, maxLegsPerSet)
                    }
                } else if (field.id == "sets" && winningLegs !in 2..maxLegsPerSet) {
                    Muted(tr(R.string.match_sets_format, maxLegsPerSet))
                } else if (field.id == "target" && game.id == "petanque") {
                    val short = field.value(values) == "11"
                    MatchToggle(tr(if (short) R.string.match_target11 else R.string.match_target13), short) {
                        values[field.id] = if (it) "11" else "13"
                    }
                } else Form(listOf(field), values)
            }
            if (event == null && game.getString("teams") == "optional") MatchToggle(tr(R.string.mode_team), teams) {
                teams = it
                adjusted = false
                winner = ""
            }
        }
    }
    val lineup: @Composable () -> Unit = {
        if (adjusted) Muted(tr(R.string.selection_missing))
        if (event == null) SetupLineup(rows, players, teams, ordered, min, max, ::update, ::select, store.view.list("friendGroups")) { edit = it }
        else Title(ordered.joinToString(" · ") { it.name })
        if (warning != null) Text(tr(warning), color = MaterialTheme.colorScheme.error)
        else if (ids.size > max) Text(tr(R.string.match_too_many, max), color = MaterialTheme.colorScheme.error)
        if (ordered.isNotEmpty()) {
            val names = ordered.map { it.id to it.name }
            if (event == null && game.id == "petanque") Choice(tr(R.string.match_first), ids.first(), names) {
                update(listOf(it) + (ids - it))
            }
            if (ordered.size >= 2 && fields.any { it.id == "cork" }) Choice(tr(R.string.match_cork), winner.takeIf { it in ids }.orEmpty(),
                listOf("" to tr(R.string.match_none)) + names) { winner = it }
        }
    }
    val wide = wideScreen()
    Column(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.weight(1f), contentPadding = bottomGap, verticalArrangement = spacing) {
            item {
                Panel {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        IconButton(cancel, enabled = !store.busy) { Icon(Icons.AutoMirrored.Filled.ArrowBack, tr(R.string.back)) }
                        GameArt(game.id, 36)
                        Text(tr(R.string.match_prepare, game.name), Modifier.weight(1f),
                            style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    }
                    if (tableName != null) Title(tableName)
                    if (wide && configurable && showSettings) Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                        Column(Modifier.weight(1f), verticalArrangement = spacing) { settings() }
                        Column(Modifier.weight(1.25f), verticalArrangement = spacing) { lineup() }
                    } else {
                        settings()
                        lineup()
                    }
                }
            }
            item { Rules(game.optString("rules")) }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        if (warning == null && ids.size < min) {
            val label = if (teams) R.string.setup_teams_minimum else R.string.setup_players_minimum
            Text(tr(label, ids.size, min), Modifier.align(Alignment.CenterHorizontally).padding(top = 8.dp),
                style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedIconButton(cancel, enabled = !store.busy, shape = controlShape) {
                Icon(LineIcons.Close, tr(R.string.cancel))
            }
            if (event == null) OutlinedIconButton({
                naming = true
            }, enabled = canSave, shape = controlShape) {
                Icon(LineIcons.Save, tr(R.string.match_save_setup))
            }
            Box(Modifier.weight(1f)) {
                Primary(tr(R.string.match_create), LineIcons.Plus, canBegin) {
                    val answers = values.toMutableMap().apply { putAll(overrides) }
                    if (selectedDeck != null) answers["partyDeck"] = selectedDeck.id
                    if (fields.any { it.id == "cork" }) answers["cork"] = ids.corkIndex(winner).toString()
                    if (event == null) {
                        store.run("create", "gameId" to game.id, "teams" to teams, "members" to ids, "values" to answers, "tableName" to tableName)
                    } else {
                        store.run("create", "competitionId" to event.id, "expected" to event.list("played").size,
                            "gameId" to game.id, "values" to answers)
                    }
                }
            }
        }
    }
    edit?.let { team ->
        Editor(store, JSONObject(), team, emptyList(), { edit = null }) { savedId ->
            edit = null
            if (teams == team) select(savedId)
        }
    }
}

@Composable
internal fun SetupLineup(rows: List<JSONObject>, players: List<JSONObject>, teams: Boolean,
                        ordered: List<JSONObject>, min: Int, max: Int, update: (List<String>) -> Unit,
                        select: (String) -> Unit, groups: List<JSONObject> = emptyList(), add: (Boolean) -> Unit) {
    val focus = LocalFocusManager.current
    var search by rememberSaveable(teams) { mutableStateOf("") }
    var limit by rememberSaveable(teams, search) { mutableIntStateOf(8) }
    val names = remember(players) { players.associate { it.id to it.name } }
    val ids = ordered.map { it.id }
    val options = remember(rows, names, ids, search) {
        val term = search.searchKey()
        rows.filter { item ->
            item.id !in ids && (term.isEmpty() || item.name.searchKey().contains(term) ||
                item.strings("members").any { names[it]?.searchKey()?.contains(term) == true })
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Title(tr(if (teams) R.string.teams else R.string.players), Modifier.weight(1f))
        Muted(if (min == max) tr(R.string.match_count, ids.size, max) else tr(R.string.match_roster_limit, min, max))
    }
    if (ordered.isNotEmpty()) OrderRows(ordered, names, update)
    if (!teams && groups.isNotEmpty()) FriendPicker(groups, players, max, ids, update)
    if (ids.size < max) BoxWithConstraints(Modifier.fillMaxWidth()) {
        val scale = LocalDensity.current.fontScale.coerceAtLeast(1f)
        val compact = maxWidth < 344.dp * scale
        val searchLabel = when {
            maxWidth < 280.dp * scale -> R.string.search
            teams -> R.string.match_search_teams
            else -> R.string.match_search_names
        }
        Column(verticalArrangement = spacing) {
            if (rows.isNotEmpty()) Search(search, Modifier.fillMaxWidth(), searchLabel) { search = it }
            MatchGrid(options.take(limit), if (teams || compact) 1 else 2, sameHeight = true) { item ->
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                    .border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(12.dp))
                    .clickable { focus.clearFocus(); select(item.id); search = "" }.heightIn(min = 48.dp).padding(9.dp),
                    horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(false, null, modifier = Modifier.size(18.dp))
                    RosterIdentity(item, names, 26)
                }
            }
            if (limit < options.size) TextButton({ limit += 8 }) { Text(tr(R.string.match_more)) }
            if (options.isEmpty() && search.isNotEmpty()) Muted(tr(R.string.none_found))
            FlowRow(Modifier.fillMaxWidth(), maxItemsInEachRow = if (compact) 1 else 2,
                horizontalArrangement = spacing, verticalArrangement = spacing) {
                SoftButton(tr(R.string.add_player), LineIcons.Plus, Modifier.weight(1f)) { add(false) }
                if (teams) SoftButton(tr(R.string.add_team), LineIcons.Plus, Modifier.weight(1f), players.isNotEmpty()) { add(true) }
            }
        }
    }
}

@Composable
private fun RowScope.RosterIdentity(row: JSONObject, names: Map<String, String>, size: Int) {
    ProfileAvatar(row.name, row.optString("photo"), size, if (row.has("members")) "flag" else row.optString("avatar"), row.optString("color"))
    Column(Modifier.weight(1f)) {
        Text(row.name, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 2,
            overflow = TextOverflow.Ellipsis)
        if (row.has("members")) Muted(row.strings("members").mapNotNull { names[it] }.joinToString(" · "))
    }
}

@Composable
internal fun OrderRows(rows: List<JSONObject>, names: Map<String,String>, update: (List<String>) -> Unit) {
    val ids = rows.map { it.id }
    val current by rememberUpdatedState(ids)
    val onChange by rememberUpdatedState(update)
    var mixing by remember { mutableStateOf(false) }
    LaunchedEffect(mixing) {
        if (mixing) {
            delay(230)
            mixing = false
        }
    }
    fun move(id: String, by: Int): Boolean {
        val i = current.indexOf(id)
        val j = i + by
        if (i < 0 || j !in current.indices) return false
        onChange(current.toMutableList().apply { add(j, removeAt(i)) })
        return true
    }
    val up = tr(R.string.move_up)
    val down = tr(R.string.move_down)
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Title(tr(R.string.play_order) + " (" + rows.size + ")", Modifier.align(Alignment.CenterVertically))
        if (ids.size >= 2) SoftButton(tr(R.string.shuffle), LineIcons.Shuffle, enabled = !mixing) {
            val shuffled = ids.shuffled()
            update(if (shuffled == ids) ids.drop(1) + ids.first() else shuffled)
            mixing = true
        }
    }
    if (ids.size >= 2) Muted(tr(R.string.drag))
    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.animateContentSize()) {
        rows.forEachIndexed { index, row -> key(row.id) {
            val tilt by animateFloatAsState(if (mixing) (if (index % 2 == 0) 1f else -1f) else 0f)
            var moving by remember { mutableStateOf(false) }
            Row(Modifier.fillMaxWidth().graphicsLayer {
                translationX = tilt * 12.dp.toPx()
                rotationZ = tilt * 2f
                alpha = if (moving) 0.75f else 1f
            }.clip(RoundedCornerShape(14.dp)).background(MaterialTheme.colorScheme.primaryContainer)
                .heightIn(min = 56.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(LineIcons.Grip, tr(R.string.play_order), Modifier.size(44.dp)
                    .semantics {
                        customActions = listOf(CustomAccessibilityAction(up) { move(row.id, -1) },
                            CustomAccessibilityAction(down) { move(row.id, 1) })
                    }.pointerInput(row.id) {
                        var dy = 0f
                        val step = 64.dp.toPx()
                        detectDragGesturesAfterLongPress(onDragStart = { dy = 0f; moving = true },
                            onDragEnd = { moving = false }, onDragCancel = { moving = false }) { event, delta ->
                            event.consume()
                            dy += delta.y
                            if (dy > step / 2 && move(row.id, 1)) dy -= step
                            if (dy < -step / 2 && move(row.id, -1)) dy += step
                        }
                    }.padding(10.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text((index + 1).toString(), fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.primary)
                RosterIdentity(row, names, 32)
                IconButton({ update(ids - row.id) }) {
                    Icon(LineIcons.Close, tr(R.string.match_remove, row.name), tint = MaterialTheme.colorScheme.primary)
                }
            }
        } }
    }
}
