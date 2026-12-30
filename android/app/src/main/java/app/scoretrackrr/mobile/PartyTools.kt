package app.scoretrackrr.mobile

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import org.json.JSONObject
import java.text.Normalizer
import kotlin.math.abs

@Composable
internal fun PartySetup(store: Engine, selected: String, select: (String, Int?) -> Unit) {
    val decks = store.view.list("partyDecks")
    val deck = decks.find { it.id == selected }
    var creating by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    Choice(tr(R.string.party_cards), deck?.id.orEmpty(),
        listOf("" to tr(R.string.party_paper)) + decks.map { it.id to (it.name + " · " + it.getInt("count")) }) { id ->
        select(id, decks.find { it.id == id }?.getInt("count"))
    }
    if (deck != null) Muted(tr(R.string.party_size, deck.getInt("count")))
    Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
        OutlineButton(tr(R.string.party_create), LineIcons.Plus, Modifier.weight(1f),
            !store.busy && decks.size < 64) { creating = true }
        if (deck != null) IconButton({ deleting = true }, enabled = !store.busy) {
            Icon(LineIcons.Trash, tr(R.string.delete) + " · " + deck.name)
        }
    }
    if (decks.size >= 64) Muted(tr(R.string.party_limit))
    if (creating) NewDeck(store, decks, { creating = false }) { id, count ->
        select(id, count)
        creating = false
    }
    if (deleting && deck != null) AlertDialog(
        onDismissRequest = { deleting = false },
        title = { Title(deck.name) }, text = { Text(tr(R.string.party_remove)) },
        confirmButton = {
            TextButton({
                store.run("partyDeck", "action" to "delete", "id" to deck.id) {
                    select("", null)
                    deleting = false
                }
            }, enabled = !store.busy) { Text(tr(R.string.delete)) }
        },
        dismissButton = { TextButton({ deleting = false }) { Text(tr(R.string.cancel)) } })
}

private val partyWhitespace = Regex("""[\p{Z}\s\uFEFF]+""")

internal fun cleanPartyText(input: String): String =
    Normalizer.normalize(input, Normalizer.Form.NFC).replace(partyWhitespace, " ").trim()

@Composable
private fun NewDeck(store: Engine, decks: List<JSONObject>, close: () -> Unit, saved: (String, Int) -> Unit) {
    var title by remember { mutableStateOf("") }
    var body by remember { mutableStateOf("") }
    val deckName = remember(title) { cleanPartyText(title) }
    val words = remember(body) { body.lineSequence().map(::cleanPartyText).filter(String::isNotEmpty).toList() }
    val ok = deckName.length in 1..60 && decks.none { cleanPartyText(it.name).lowercase() == deckName.lowercase() } &&
        words.size in 1..1000 && words.all { it.length <= 100 } && words.distinctBy { it.lowercase() }.size == words.size
    AlertDialog(
        properties = DialogProperties(securePolicy = SecureFlagPolicy.SecureOn),
        onDismissRequest = close,
        title = { Title(tr(R.string.party_create)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = spacing) {
                Muted(tr(R.string.party_instructions))
                OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), singleLine = true,
                    label = { Text(tr(R.string.party_name)) })
                OutlinedTextField(body, { body = it }, Modifier.fillMaxWidth(), minLines = 4, maxLines = 9,
                    label = { Text(tr(R.string.party_words)) })
                Text(tr(R.string.party_cards) + " · " + words.size)
                if (body.isNotBlank() && !ok) Text(tr(R.string.party_bad), color = MaterialTheme.colorScheme.error)
            }
        },
        confirmButton = {
            TextButton({
                store.run("partyDeck", "action" to "save", "name" to deckName, "members" to words) {
                    saved(it.getString("savedId"), words.size)
                }
            }, enabled = ok && !store.busy) { Text(tr(R.string.party_save)) }
        },
        dismissButton = { TextButton(close) { Text(tr(R.string.cancel)) } })
}

// Require an upright position between gestures. Ignore a single noisy sensor sample.
internal class TiltGate {
    private var armed = false
    private var previous = 0

    fun sample(z: Float): String? {
        if (!z.isFinite() || abs(z) > 1.5f) {
            armed = false
            previous = 0
            return null
        }
        val direction = when {
            z > .72f -> 1
            z < -.72f -> -1
            else -> 0
        }
        val fired = armed && direction != 0 && previous == direction
        previous = direction
        if (abs(z) < .3f) armed = true
        if (!fired) return null
        armed = false
        return if (direction < 0) "guess" else "skip"
    }
}

@Composable
private fun ListenForTilt(store: Engine, revision: String, callback: (String) -> Unit) {
    val context = LocalContext.current
    val current by rememberUpdatedState(callback)
    // Never let a gesture started on one card finish on the next.
    val gate by rememberUpdatedState(remember(revision) { TiltGate() })
    DisposableEffect(context) {
        val manager = context.getSystemService(SensorManager::class.java)
        val sensor = manager.getDefaultSensor(Sensor.TYPE_GRAVITY) ?: manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val listener = object : SensorEventListener {
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
            override fun onSensorChanged(event: SensorEvent) {
                gate.sample(event.values[2] / SensorManager.GRAVITY_EARTH)?.let(current)
            }
        }
        if (sensor == null || !manager.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_UI)) {
            store.message = R.string.party_unavailable
        }
        onDispose { manager.unregisterListener(listener) }
    }
}

@Composable
internal fun PartyTurn(store: Engine, match: JSONObject, party: JSONObject, score: JSONObject?) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var visible by remember { mutableStateOf(lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) }
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, _ ->
            visible = lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences("preferences", Context.MODE_PRIVATE) }
    var tilt by remember { mutableStateOf(prefs.getBoolean("partyTilt", false)) }
    val running = visible && party.has("card") && System.currentTimeMillis() < match.optLong("deadline")
    val revision = party.getString("revision")
    val points = party.getInt("points")
    val remaining = party.getInt("remaining")
    fun act(action: String) {
        if (store.busy || !visible || store.current?.id != match.id ||
            store.current?.optString("revision") != match.getString("revision") ||
            store.current?.optJSONObject("party")?.optString("revision") != revision) return
        if (action == "skip" && remaining < 2) return
        if (action != "undo" && (!running || System.currentTimeMillis() >= match.optLong("deadline"))) return
        store.run("partyCard", "id" to match.id, "revision" to match.getString("revision"),
            "cardRevision" to revision, "action" to action)
    }
    if (tilt && running && LocalWindowInfo.current.isWindowFocused) ListenForTilt(store, revision, ::act)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
            if (!running) Title(party.name, Modifier.weight(1f))
            Text(tr(R.string.party_pending, points), fontWeight = FontWeight.SemiBold)
        }
        if (running) {
            Surface(Modifier.fillMaxWidth(), shape = cardShape, color = MaterialTheme.colorScheme.primaryContainer) {
                Text(party.getString("card"), Modifier.padding(22.dp), fontSize = 34.sp,
                    lineHeight = 40.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            }
            val left = LocalLeftHanded.current
            Row(horizontalArrangement = spacing) {
                val zone = Modifier.weight(1f).heightIn(min = 76.dp)
                val accept: @Composable () -> Unit = {
                    Button({ act("guess") }, zone, enabled = !store.busy, shape = controlShape) {
                        ButtonLabel(tr(R.string.party_accept), LineIcons.Check)
                    }
                }
                if (left) accept()
                OutlineButton(tr(R.string.party_pass), LineIcons.ArrowRight, zone,
                    !store.busy && remaining > 1) { act("skip") }
                if (!left) accept()
            }
        } else if (remaining == 0) Title(tr(R.string.party_empty))
        else Muted(tr(R.string.party_hide))
        if (score != null) {
            if (party.getBoolean("undo")) OutlineButton(tr(R.string.party_undo), LineIcons.Undo,
                Modifier.fillMaxWidth(), !store.busy) { act("undo") }
            Primary(score.getString("label"), LineIcons.Save, !store.busy) {
                store.run("score", "id" to match.id, "entryRevision" to match.getString("entryRevision"),
                    "revision" to match.getString("revision"), "cardRevision" to revision,
                    "action" to "score", "values" to mapOf("points" to points.toString()))
            }
        }
        if (!running || tilt) Toggle(tr(R.string.party_tilt), tilt) {
            tilt = it
            prefs.edit { putBoolean("partyTilt", it) }
        }
        if (!running && tilt) Muted(tr(R.string.party_how))
    }
}
