package app.scoretrackrr.mobile

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.delay
import org.json.JSONObject

@Composable
internal fun CorrectionEditor(store: Engine, match: JSONObject, entry: JSONObject, dismiss: () -> Unit) {
    val sequence = entry.getInt("sequence")
    val revision = match.getString("revision")
    val fields = remember(entry) { entry.list("correction") }
    val initial = remember(fields) { fields.associate { it.id to it.getString("value") } }
    val values = rememberSaveable(saver = formSaver) {
        mutableStateMapOf<String, String>().apply { putAll(initial) }
    }
    val input = values.toMap()
    // A previous preview must never enable saving the next edit.
    var result by remember(input) { mutableStateOf<String?>(null) }
    val changed = input != initial
    LaunchedEffect(input) {
        if (!changed) return@LaunchedEffect
        if (!valid(fields, input)) {
            result = ""
            return@LaunchedEffect
        }
        delay(200)
        result = store.preview(match.id, match.getString("entryRevision"), "correct",
            input + mapOf("revision" to revision, "sequence" to sequence.toString())).orEmpty()
    }
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.widthIn(max = 570.dp).fillMaxWidth().padding(10.dp).imePadding(), shape = cardShape) {
            Column(Modifier.padding(16.dp), verticalArrangement = spacing) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Title(tr(R.string.correction_title, sequence), Modifier.weight(1f))
                    IconButton(dismiss) { Icon(LineIcons.Close, tr(R.string.cancel)) }
                }
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                    verticalArrangement = spacing) {
                    Muted(entry.label)
                    when {
                        fields.first().id == "sector" -> DartKeypad(fields, values)
                        fields.first().id == "d1" -> DiceRoll(fields, values)
                        match.getString("gameId") == "skull-king" ->
                            SkullEntry(fields, values, fields.first().id != "won")
                        match.getString("gameId") == "flip-7" -> {
                            Form(fields.take(1), values)
                            if (values["bust"] != "true") FlipCards(fields.drop(1), values, match.getString("hint"))
                        }
                        else -> Form(fields, values)
                    }
                    Column(Modifier.semantics { liveRegion = LiveRegionMode.Polite }) {
                        when {
                            !changed -> Muted(tr(R.string.correction_hint))
                            result == null -> LinearProgressIndicator(Modifier.fillMaxWidth())
                            result.isNullOrEmpty() -> Text(tr(R.string.correction_invalid),
                                color = MaterialTheme.colorScheme.error)
                            else -> {
                                FieldLabel(tr(R.string.correction_result))
                                Text(result.orEmpty(), style = MaterialTheme.typography.titleMedium)
                            }
                        }
                    }
                }
                Primary(tr(R.string.correction_save), LineIcons.Save, !store.busy && !result.isNullOrEmpty()) {
                    store.run("correct", "id" to match.id, "revision" to revision, "sequence" to sequence,
                        "values" to input) { dismiss() }
                }
            }
        }
    }
}
