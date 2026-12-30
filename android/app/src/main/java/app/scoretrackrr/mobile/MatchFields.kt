package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONObject

internal fun draftFormSaver(restoreValues: (Map<String, String>) -> Map<String, String>) =
    Saver<SnapshotStateMap<String, String>, HashMap<String, String>>(
        save = { HashMap(it) },
        restore = { mutableStateMapOf<String, String>().apply { putAll(restoreValues(it)) } }
    )

internal val formSaver = draftFormSaver { it }

// A tablet may put the score sheet and controls side by side.
internal val LocalScoreWidth = staticCompositionLocalOf<Dp?> { null }
@Composable internal fun scoreWidth() = LocalScoreWidth.current ?: screenWidth()
@Composable internal fun wideScore() = scoreWidth() >= 720.dp

internal val JSONObject.label get() = getString("label")
internal fun JSONObject.value(values: Map<String, String>) = values[id] ?: getString("value")

// The native bridge accepts signed, ASCII decimal integers.
private val integerText = Regex("-?[0-9]+")

internal fun JSONObject.accepts(value: String) =
    integerText.matches(value) && value.toLongOrNull()?.let { it in getLong("min")..getLong("max") } == true

internal fun valid(fields: List<JSONObject>, values: Map<String,String>) = fields.all { field ->
    field.getString("type") != "number" || field.accepts(field.value(values))
}

@Composable
internal fun <T> MatchGrid(rows: List<T>, columns: Int, sameHeight: Boolean = false, cell: @Composable (T) -> Unit) {
    if (rows.isEmpty()) return
    val count = minOf(rows.size, columns)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        rows.chunked(count).forEach { group ->
            val height = if (sameHeight) Modifier.height(IntrinsicSize.Min) else Modifier
            Row(Modifier.fillMaxWidth().then(height), horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                for (row in group) Box(Modifier.weight(1f).then(if (sameHeight) Modifier.fillMaxHeight() else Modifier),
                    propagateMinConstraints = sameHeight) { cell(row) }
                repeat(count - group.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
internal fun MatchToggle(label: String, on: Boolean, change: (Boolean) -> Unit) {
    Surface(shape = RoundedCornerShape(14.dp), color = MaterialTheme.colorScheme.surfaceContainer) {
        Box(Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) { Toggle(label, on, change = change) }
    }
}

@Composable
internal fun MatchChoice(text: String, checked: Boolean, enabled: Boolean = true,
                         filled: Boolean = false, description: String? = null, change: () -> Unit) {
    val pulse = LocalScoreSelection.current
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(12.dp)
    val color = when {
        !enabled -> colors.onSurfaceVariant.copy(alpha = .55f)
        filled && checked -> colors.onPrimary
        checked -> colors.primary
        else -> colors.onSurface
    }
    val fill = when {
        filled && checked -> colors.primary
        checked -> colors.primaryContainer
        filled -> colors.surface
        else -> colors.surfaceContainer
    }
    Row(Modifier.fillMaxWidth().clip(shape).background(fill)
        .border(1.dp, if (checked) colors.primary else colors.outlineVariant, shape)
        .semantics { selected = checked }
        .clickable(enabled = enabled, role = Role.Button) { pulse(); change() }
        .heightIn(min = 48.dp).padding(horizontal = 8.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically) {
        if (!filled) RadioButton(checked, null, Modifier.size(18.dp), enabled)
        val label = if (description == null) Modifier else Modifier.clearAndSetSemantics { contentDescription = description }
        Text(text, Modifier.weight(1f).then(label), color = color, textAlign = if (filled) TextAlign.Center else TextAlign.Start,
            fontWeight = FontWeight.SemiBold, fontSize = 14.sp, lineHeight = 18.sp)
    }
}

internal val LocalLeftHanded = staticCompositionLocalOf { false }

@Composable
internal fun ScoreRow(modifier: Modifier = Modifier, verticalAlignment: Alignment.Vertical = Alignment.CenterVertically,
                      horizontalArrangement: Arrangement.Horizontal = spacing, content: @Composable RowScope.() -> Unit) {
    val direction = LocalLayoutDirection.current
    CompositionLocalProvider(LocalLayoutDirection provides if (LocalLeftHanded.current) LayoutDirection.Rtl else direction) {
        Row(modifier, horizontalArrangement, verticalAlignment) {
            CompositionLocalProvider(LocalLayoutDirection provides direction) { content() }
        }
    }
}

@Composable
internal fun Counter(field: JSONObject, values: MutableMap<String,String>) {
    val min = field.getInt("min")
    val max = field.getInt("max")
    val number = field.value(values).toIntOrNull() ?: min
    ScoreRow(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
        .background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 10.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(field.label, Modifier.weight(1f), fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
        OutlinedIconButton({ values[field.id] = (number - 1).toString() }, enabled = number > min,
            shape = RoundedCornerShape(12.dp)) {
            Icon(LineIcons.Minus, tr(R.string.match_decrease, field.label), Modifier.size(18.dp))
        }
        Text(tr(R.string.match_count, number, max), fontWeight = FontWeight.Bold)
        OutlinedIconButton({ values[field.id] = (number + 1).toString() }, enabled = number < max,
            shape = RoundedCornerShape(12.dp)) {
            Icon(LineIcons.Plus, tr(R.string.match_increase, field.label), Modifier.size(18.dp))
        }
    }
}

@Composable
internal fun NumberEditor(field: JSONObject, values: MutableMap<String, String>, modifier: Modifier,
                          invalid: Boolean, enabled: Boolean = true, next: FocusRequester? = null) {
    val focus = LocalFocusManager.current
    val signed = field.getLong("min") < 0
    var editing by remember(field.id) { mutableStateOf(false) }
    val value = field.value(values)
    val zero = editing && value == "0"
    OutlinedTextField(if (zero) "" else value, { text ->
        if (text.isEmpty() || (text == "-" && signed) || (integerText.matches(text) && text.toLongOrNull() != null)) {
            values[field.id] = text
        }
    }, singleLine = true, enabled = enabled,
        modifier = modifier.onFocusChanged { editing = it.isFocused }.semantics { contentDescription = field.label },
        placeholder = if (zero) { { Text("0", Modifier.fillMaxWidth(), textAlign = TextAlign.Center) } } else null,
        shape = RoundedCornerShape(14.dp), textStyle = LocalTextStyle.current.copy(
            fontWeight = FontWeight.Bold, textAlign = TextAlign.Center),
        isError = invalid,
        keyboardActions = KeyboardActions(onNext = { next?.requestFocus() }, onDone = { focus.clearFocus() }),
        keyboardOptions = KeyboardOptions(imeAction = if (next != null) ImeAction.Next else ImeAction.Done,
            keyboardType = if (signed) KeyboardType.Text else KeyboardType.Number))
}

internal class ScoreFocus(ids: List<String>) {
    private val requesters = ids.associateWith { FocusRequester() }
    private val next = ids.zipWithNext().associate { (current, following) -> current to requesters.getValue(following) }
    fun requester(id: String) = requesters[id]
    fun next(id: String) = next[id]
}

@Composable
internal fun scoreFocus(fields: List<JSONObject>): ScoreFocus {
    val ids = fields.filter { it.optString("type") == "number" }.map { it.id }
    return remember(ids) { ScoreFocus(ids) }
}

@Composable
internal fun NumericField(field: JSONObject, values: MutableMap<String,String>, label: String = field.label,
                          allowBlank: Boolean = false, focus: ScoreFocus? = null) {
    val value = field.value(values)
    val min = field.getLong("min")
    val max = field.getLong("max")
    val invalid = !(allowBlank && value.isEmpty()) && !field.accepts(value)
    Column {
        ScoreRow(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(label, Modifier.weight(1f), fontWeight = FontWeight.SemiBold, fontSize = 14.sp, lineHeight = 18.sp)
            val editor = Modifier.width(110.dp)
            val modifier = focus?.requester(field.id)?.let { editor.focusRequester(it) } ?: editor
            NumberEditor(field, values, modifier, invalid, next = focus?.next(field.id))
        }
        if (invalid) Text(tr(R.string.invalid_number, min, max), color = MaterialTheme.colorScheme.error)
    }
}

internal fun stepCards(field: JSONObject, values: MutableMap<String, String>, change: Int) {
    val min = field.getLong("min")
    val max = field.getLong("max")
    val count = field.value(values).toLongOrNull() ?: 0L
    values[field.id] = when {
        count > max -> max
        count < min -> min
        else -> (count + change).coerceIn(min, max)
    }.toString()
}

@Composable
internal fun CardCount(field: JSONObject, values: MutableMap<String, String>, enabled: Boolean) {
    val raw = field.value(values)
    val count = raw.toLongOrNull() ?: 0L
    val max = field.getLong("max")
    val invalid = raw.isNotEmpty() && !field.accepts(raw)
    val stacked = scoreWidth() < 360.dp * LocalDensity.current.fontScale
    val zero: @Composable () -> Unit = {
        OutlinedButton({ values[field.id] = "0" }, enabled = enabled, contentPadding = PaddingValues(8.dp)) {
            Text("0")
        }
    }
    val all: @Composable () -> Unit = {
        OutlinedButton({ values[field.id] = max.toString() }, enabled = enabled, contentPadding = PaddingValues(8.dp)) {
            Text(tr(R.string.match_all_cards))
        }
    }
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        FieldLabel(field.label)
        ScoreRow(Modifier.widthIn(max = 480.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            if (!stacked) zero()
            OutlinedIconButton({ stepCards(field, values, -1) },
                enabled = enabled && count > 0) {
                Icon(LineIcons.Minus, tr(R.string.match_decrease, field.label))
            }
            NumberEditor(field, values, Modifier.weight(1f), invalid, enabled)
            OutlinedIconButton({ stepCards(field, values, 1) },
                enabled = enabled && count < max) {
                Icon(LineIcons.Plus, tr(R.string.match_increase, field.label))
            }
            if (!stacked) all()
        }
        if (stacked) Row(horizontalArrangement = spacing) { zero(); all() }
        if (invalid) Text(tr(R.string.invalid_number, 0, max), color = MaterialTheme.colorScheme.error)
    }
}

@Composable
internal fun Form(fields: List<JSONObject>, values: MutableMap<String,String>) {
    val focus = scoreFocus(fields)
    fields.forEach { field ->
        key(field.id) {
            val value = field.value(values)
            when (field.getString("type")) {
                "toggle" -> MatchToggle(field.label, value == "true") { values[field.id] = it.toString() }
                "select" -> Choice(field.label, value, field.list("choices").map { it.id to it.name }) {
                    values[field.id] = it
                }
                "number" -> NumericField(field, values, focus = focus)
                else -> OutlinedTextField(value, { values[field.id] = it }, label = { Text(field.label) },
                    singleLine = true, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}
