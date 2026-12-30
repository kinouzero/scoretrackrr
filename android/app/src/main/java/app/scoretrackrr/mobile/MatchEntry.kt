package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import org.json.JSONObject

// The counter rounds up. Wake when that displayed value actually changes.
internal fun nextTickMillis(deadline: Long, now: Long, seconds: Int): Long =
    (deadline - now - (seconds - 1L) * 1000L).coerceIn(1L, 1000L)

@Composable
internal fun TurnClock(match: JSONObject, active: JSONObject?) {
    val timer = match.optInt("timer")
    val deadline = match.optLong("deadline")
    val duration = match.optInt("duration").coerceAtLeast(1)
    val initial = match.optInt("seconds")
    var remaining by remember(deadline, timer, initial) { mutableIntStateOf(initial) }
    LaunchedEffect(deadline, timer, initial) {
        while (timer > 0) {
            val now = System.currentTimeMillis()
            remaining = secondsLeft(deadline, now, timer)
            if (remaining <= 0) break
            delay(nextTickMillis(deadline, now, remaining))
        }
    }
    val running = timer > 0
    val accent = if (remaining > 5) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error
    val summary: @Composable () -> Unit = {
        Muted(match.optString("round"))
        if (active != null) {
            Title(tr(R.string.match_turn, active.name))
            if (active.optString("detail").isNotBlank()) Text(tr(R.string.match_clue, active.getString("detail")),
                color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
        }
        Text(match.optString("hint"), color = accent, fontWeight = FontWeight.SemiBold)
    }
    val clock: @Composable () -> Unit = {
        val size = if (running) (screenWidth().value / (3.8f * LocalDensity.current.fontScale))
            .coerceIn(40f, 104f) else 48f
        Text(tr(R.string.match_clock, remaining / 60, remaining % 60), fontSize = size.sp,
            lineHeight = (size + 4).sp, maxLines = 1, fontWeight = FontWeight.Black,
            letterSpacing = (-2).sp, color = accent)
    }
    Column(Modifier.fillMaxWidth().clip(cardShape).background(MaterialTheme.colorScheme.primaryContainer)
        .padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (screenWidth() >= (if (running) 540.dp else 350.dp) * LocalDensity.current.fontScale) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                Column(Modifier.weight(1f)) { summary() }
                clock()
            }
        } else {
            summary()
            clock()
        }
        LinearProgressIndicator(progress = { (remaining.toFloat() / duration).coerceIn(0f, 1f) },
            modifier = Modifier.fillMaxWidth().height(6.dp), color = accent, trackColor = MaterialTheme.colorScheme.outlineVariant)
    }
}

@Composable
internal fun ScoreEntry(store: Engine, match: JSONObject, actions: List<JSONObject>) {
    val game = match.getString("gameId")
    val timer = game == "times-up"
    val focus = LocalFocusManager.current
    val enabled = !store.busy
    fun submit(id: String, data: Map<String, String> = emptyMap()) {
        focus.clearFocus()
        store.run("score", "id" to match.id, "entryRevision" to match.getString("entryRevision"),
            "action" to id, "values" to data)
    }
    Column(Modifier.fillMaxWidth(), verticalArrangement = spacing) {
        if (timer) {
            val buttons = actions.filter { it.id != "score" }
            val columns = if (screenWidth() < 340.dp * LocalDensity.current.fontScale) 1 else 2
            MatchGrid(buttons, columns) { action ->
                Box(Modifier.semantics { contentDescription = action.label }) {
                    when (action.id) {
                        "startTimer" -> {
                            val label = if (buttons.size == 1) action.label else tr(R.string.resume)
                            Primary(label, LineIcons.Play, enabled) { submit(action.id) }
                        }
                        "pauseTimer" -> Primary(tr(R.string.match_pause_clock), LineIcons.Pause, enabled) { submit(action.id) }
                        else -> SoftButton(tr(R.string.match_reset_clock), LineIcons.Replay,
                            Modifier.fillMaxWidth(), enabled) { submit(action.id) }
                    }
                }
            }
        }
        val party = match.optJSONObject("party")
        if (timer && party != null) {
            PartyTurn(store, match, party, actions.find { it.id == "score" })
            return@Column
        }
        val choices = actions.filterNot { it.id == "bust" || it.id == "bank" || (timer && it.id != "score") }
        if (choices.isEmpty()) return@Column
        val initial = choices.firstOrNull { game == "yams" && it.id == "score" } ?: choices.first()
        val revision = match.getString("draftRevision")
        val yamsPanel = rememberSaveable(match.id, revision) { mutableStateOf(false) }
        var draft by remember(match.id, revision) { mutableStateOf(store.drafts.read(match)) }
        var selected by remember(match.id, revision) { mutableStateOf(draft?.action ?: initial.id) }
        var restored by remember(match.id, revision) { mutableStateOf(draft != null) }
        var reset by remember { mutableIntStateOf(0) }
        val action = choices.firstOrNull { it.id == selected } ?: initial
        if (restored) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                Text(tr(R.string.draft_restored), Modifier.weight(1f), color = MaterialTheme.colorScheme.primary)
                OutlineButton(tr(R.string.draft_clear), LineIcons.Trash, enabled = enabled) {
                    store.drafts.write(match.id, null)
                    draft = null
                    selected = initial.id
                    restored = false
                    reset++
                }
            }
        }
        if (choices.size > 1) {
            Title(tr(if (game == "petanque") R.string.match_choices else R.string.match_options))
            MatchGrid(choices, if (wideScreen()) 3 else 2) { option ->
                val label = if (game == "petanque" && option.id == "points")
                    option.list("fields").firstOrNull { it.id == "points" }?.label ?: option.label
                else option.label
                MatchChoice(label, option.id == action.id, enabled) { selected = option.id }
            }
        }
        key(match.id, revision, action.id, reset) {
            val values = remember {
                mutableStateMapOf<String, String>().apply {
                    putAll(ScoreDraft.defaults(action.id))
                    val fields = action.list("fields").map { it.id }.toSet()
                    putAll(draft?.values?.get(action.id).orEmpty().filterKeys { it in fields })
                }
            }
            val snapshot = values.toMap()
            // Write edits only. Recomposition for a timer tick or preview has no storage side effects.
            LaunchedEffect(snapshot) {
                if (store.current?.id == match.id && store.current?.optString("draftRevision") == revision) {
                    val next = ScoreDraft.edit(draft, match.id, revision, action.id, initial.id, snapshot)
                    if (next != draft) {
                        store.drafts.write(match.id, next)
                        draft = next
                        restored = false
                    }
                }
            }
            if (game == "petanque") CameraTool(0, enabled)
            if (game in listOf("yams", "421", "5000-10000")) {
                val roll = choices.firstOrNull { it.id == "dice" || it.id == "roll" }
                if (roll != null) {
                    val count = roll.list("fields").count { it.id.matches(Regex("d[1-6]")) }
                    CameraTool(count, enabled) { faces ->
                        if (store.current?.id == match.id && store.current?.optString("draftRevision") == revision) {
                            val next = scannedRoll(faces, count, values) ?: return@CameraTool
                            draft = ScoreDraft.edit(draft, match.id, revision, roll.id, initial.id, next)
                            store.drafts.write(match.id, draft)
                            selected = roll.id
                            if (game == "yams") yamsPanel.value = "category" in next
                            restored = false
                            reset++
                        }
                    }
                }
            }
            ScoreForm(store, match, action, actions.firstOrNull { it.id == "bank" || it.id == "bust" }, values, yamsPanel, ::submit)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ScoreForm(store: Engine, match: JSONObject, action: JSONObject, extra: JSONObject?,
                      values: MutableMap<String, String>, yamsPanel: MutableState<Boolean>,
                      submit: (String, Map<String, String>) -> Unit) {
    val game = match.getString("gameId")
    val fields = action.list("fields")
    val enabled = !store.busy
    val manual = if (game == "yams" && action.id == "score") YamsScores(fields, values) else null
    Column(Modifier.fillMaxWidth(), verticalArrangement = spacing) {
        val wide = wideScreen()
        when {
            fields.isEmpty() -> Unit
            game == "times-up" -> CardCount(fields.single(), values, enabled)
            game == "petanque" && action.id == "points" -> {
                val side = fields.first()
                val points = fields.last()
                Title(side.label)
                MatchGrid(side.list("choices"), if (wide) 4 else 2) { candidate ->
                    MatchChoice(candidate.name, candidate.id == side.value(values)) { values[side.id] = candidate.id }
                }
                MatchGrid((1..points.getInt("max")).toList(), if (wide) 6 else 3) { number ->
                    MatchChoice(tr(R.string.match_points, number), points.value(values) == number.toString(),
                        filled = true) { values[points.id] = number.toString() }
                }
            }
            game == "molkky" -> {
                val points = fields.first()
                Title(points.label)
                MatchGrid((0..points.getInt("max")).toList(), if (wide) 7 else 5) { number ->
                    MatchChoice(number.toString(), points.value(values) == number.toString(), filled = true) {
                        values[points.id] = number.toString()
                    }
                }
            }
            game == "flip-7" -> FlipCards(fields, values, match.optString("hint"))
            game == "skull-king" -> {
                if (action.id == "bids" && fields.isNotEmpty()) SecretBids(fields, values)
                SkullEntry(fields, values, action.id == "bids")
            }
            action.id == "dart" -> DartKeypad(fields, values)
            action.id == "visit" -> {
                NumericField(fields.first(), values, allowBlank = true)
                Form(fields.drop(1), values)
            }
            game == "yams" -> {
                val category = fields.first()
                val cell = category.chosenYamsCell(values)
                if (action.id == "dice" && cell == null) {
                    val faces = (1..5).mapNotNull { values["d$it"] }
                    if (faces.size == 5) Title(tr(R.string.cam_check) + " · " + faces.joinToString(" · "))
                }
                Muted(tr(R.string.match_claim))
                YamsGrid(match, values[category.id], category.list("choices")) {
                    if (enabled) {
                        values.chooseYamsCategory(category, it)
                        yamsPanel.value = true
                    }
                }
                if (yamsPanel.value && cell != null) {
                    ModalBottomSheet(onDismissRequest = { yamsPanel.value = false },
                        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
                        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).imePadding()) {
                            YamsTotals(match)
                            Column(Modifier.verticalScroll(rememberScrollState()).padding(vertical = 12.dp),
                                verticalArrangement = spacing) {
                                if (manual != null) key(manual.category) { YamsPoints(manual, values, enabled) }
                                else {
                                    Title(cell.name)
                                    DiceRoll(fields.drop(1), values)
                                }
                                ConfirmScore(store, match, action, extra, values, manual?.valid != false, submit)
                            }
                        }
                    }
                }
            }
            action.id == "roll" -> DiceRoll(fields, values)
            game in listOf("seven-wonders", "clever", "qwixx", "carcassonne", "ticket-to-ride", "azul", "splendor") -> MultiSheet(match, fields, values)
            else -> {
                val participantScores = fields.filter { it.id.matches(Regex("p[0-9]+")) }
                Form(fields.filter { it !in participantScores && it.id != "end" }, values)
                MatchGrid(participantScores, if (wide) 2 else 1) { field -> NumericField(field, values) }
                Form(fields.filter { it.id == "end" }, values)
            }
        }
        if (game != "yams") ConfirmScore(store, match, action, extra, values, true, submit)
    }
}

@Composable
private fun ConfirmScore(store: Engine, match: JSONObject, action: JSONObject, extra: JSONObject?,
                         values: Map<String, String>, legal: Boolean,
                         submit: (String, Map<String, String>) -> Unit) {
    val fields = action.list("fields")
    val enabled = !store.busy
    val draft = values.toMap()
    val ready = legal && valid(fields, draft) && (action.id != "dart" || "sector" in draft)
    val preview = rememberPreview(store, match, action.id, draft, ready && fields.isNotEmpty())
    if (fields.isNotEmpty()) MatchPreview(action.id, preview, ready)
    val canSave = enabled && ready && preview != ""
    if (extra != null) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.weight(1f)) {
            Primary(action.label, LineIcons.Check, canSave) { submit(action.id, draft) }
        }
        SoftButton(extra.label, if (extra.id == "bust") LineIcons.Warning else LineIcons.Save,
            Modifier.weight(1f), enabled) { submit(extra.id, emptyMap()) }
    } else Primary(action.label, LineIcons.Check, canSave) { submit(action.id, draft) }
}

@Composable
private fun rememberPreview(store: Engine, match: JSONObject, action: String, values: Map<String,String>,
                            ready: Boolean): String? {
    val revision = match.getString("entryRevision")
    var preview by remember(match.id, revision, action, values, ready) { mutableStateOf<String?>(null) }
    LaunchedEffect(match.id, revision, action, values, ready) {
        if (!ready) return@LaunchedEffect
        delay(120)
        preview = store.preview(match.id, revision, action, values).orEmpty()
    }
    return preview
}

@Composable
private fun MatchPreview(action: String, preview: String?, ready: Boolean) {
    CardFrame(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            FieldLabel(tr(R.string.match_before))
            val label = when {
                !ready && action == "dart" -> tr(R.string.match_choose_sector)
                !ready -> tr(R.string.match_preview_incomplete)
                preview == "" -> tr(R.string.match_invalid_score)
                else -> preview ?: tr(R.string.match_checking)
            }
            Text(label, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                color = if (preview == "") MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface)
        }
    }
}

@Composable
private fun MultiSheet(match: JSONObject, fields: List<JSONObject>, values: MutableMap<String,String>) {
    val players = match.list("players")
    val byOwner = fields.groupBy { it.id.substringBefore('_') }
    MatchGrid(players.indices.toList(), if (wideScreen()) 2 else 1) { i ->
        val p = players[i]
        Panel {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
                MatchAvatar(p, 32)
                Title(p.name)
            }
            for (field in byOwner["p" + i].orEmpty()) {
                val label = field.label.removePrefix(p.name + " · ")
                if (field.getString("type") == "toggle") {
                    MatchToggle(label, field.value(values) == "true") { values[field.id] = it.toString() }
                } else NumericField(field, values, label)
            }
        }
    }
}
