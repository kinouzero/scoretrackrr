package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONObject

@Composable
internal fun SkullEntry(fields: List<JSONObject>, values: MutableMap<String,String>, bids: Boolean) {
    val wide = wideScreen()
    if (bids) {
        MatchGrid(fields, if (wide) 2 else 1) { field -> Counter(field, values) }
        return
    }
    Counter(fields.first(), values)
    if (fields.size > 1) {
        var open by rememberSaveable { mutableStateOf(false) }
        val colors = MaterialTheme.colorScheme
        Button({ open = !open }, Modifier.fillMaxWidth(), shape = controlShape,
            colors = ButtonDefaults.buttonColors(containerColor = colors.tertiary, contentColor = colors.background)) {
            Icon(LineIcons.Sparkle, null, Modifier.size(18.dp))
            Text(tr(R.string.match_bonus), Modifier.padding(horizontal = 8.dp), fontWeight = FontWeight.Bold)
            Icon(if (open) LineIcons.ChevronUp else LineIcons.ChevronDown, null, Modifier.size(18.dp))
        }
        if (open) MatchGrid(fields.drop(1), if (wide) 2 else 1) { field -> Counter(field, values) }
    }
}

@Composable
internal fun FlipCards(fields: List<JSONObject>, values: MutableMap<String,String>, bonus: String) {
    val cards = fields.filter { it.id.startsWith("card") }
    val count = cards.count { it.value(values) == "true" }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Title(tr(R.string.match_f7_cards), Modifier.weight(1f))
        Muted(tr(R.string.match_count, count, 7))
    }
    MatchGrid(cards, if (wideScreen()) 7 else 5) { field ->
        val checked = field.value(values) == "true"
        MatchChoice(field.id.removePrefix("card"), checked, count < 7 || checked, true) {
            values[field.id] = (!checked).toString()
        }
    }
    if (count == 7) {
        Row(Modifier.fillMaxWidth().clip(controlShape).background(MaterialTheme.colorScheme.primaryContainer)
            .padding(12.dp), horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
            Icon(LineIcons.Sparkle, null, tint = MaterialTheme.colorScheme.tertiary)
            Text(bonus, color = MaterialTheme.colorScheme.tertiary, fontWeight = FontWeight.Bold)
        }
    }
    val modifiers = fields.filterNot { it.id.startsWith("card") }
    if (modifiers.isNotEmpty()) {
        Title(tr(R.string.match_f7_modifiers))
        MatchGrid(modifiers, if (screenWidth() >= 400.dp) 6 else 3) { field ->
            val checked = field.value(values) == "true"
            MatchChoice(if (field.id == "double") tr(R.string.match_f7_twice) else field.label, checked, filled = true) { values[field.id] = (!checked).toString() }
        }
    }
}

@Composable
internal fun DiceRoll(fields: List<JSONObject>, values: MutableMap<String, String>) {
    val dice = fields.filter { it.id.startsWith("d") }
    val kept = fields.filter { it.id.startsWith("keep") }
    val colors = MaterialTheme.colorScheme
    Title(tr(R.string.match_throw))
    MatchGrid(dice.indices.toList(), if (screenWidth() >= 580.dp) 6 else 3) { i ->
        val field = dice[i]
        val keep = kept.getOrNull(i)
        val checked = keep?.value(values) == "true"
        var menu by remember { mutableStateOf(false) }
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(field.label, fontSize = 12.sp, color = colors.onSurfaceVariant)
            val color = if (checked) colors.primary else colors.onSurface
            val face = field.value(values).toInt()
            Column(Modifier.fillMaxWidth().clip(controlShape)
                .background(if (checked) colors.primaryContainer else colors.surfaceContainer)
                .border(1.dp, if (checked) colors.primary else colors.outlineVariant, controlShape)
                .semantics { contentDescription = field.label + " " + face; selected = checked }
                .clickable {
                    if (keep == null) menu = true else values[keep.id] = (!checked).toString()
                }.padding(7.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Canvas(Modifier.size(44.dp)) {
                    fun pip(x: Float, y: Float) = drawCircle(color, size.width * .078f,
                        center = androidx.compose.ui.geometry.Offset(size.width * x, size.height * y))
                    if (face % 2 == 1) pip(.5f, .5f)
                    if (face >= 2) { pip(.22f, .22f); pip(.78f, .78f) }
                    if (face >= 4) { pip(.22f, .78f); pip(.78f, .22f) }
                    if (face == 6) { pip(.22f, .5f); pip(.78f, .5f) }
                }
                if (keep != null) Text(tr(if (checked) R.string.match_kept else R.string.match_keep),
                    color = color, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
            Box {
                OutlinedButton({ menu = true }, Modifier.fillMaxWidth(), contentPadding = PaddingValues(4.dp),
                    shape = controlShape) {
                    Text(face.toString(), fontWeight = FontWeight.Bold)
                    Icon(LineIcons.ChevronDown, null, Modifier.size(16.dp))
                }
                DropdownMenu(menu, { menu = false }) {
                    for (choice in field.list("choices")) DropdownMenuItem(text = { Text(choice.name) },
                        onClick = { values[field.id] = choice.id; menu = false })
                }
            }
        }
    }
    Form(fields.filterNot { it in dice || it in kept }, values)
}

// A roll only supplies dice. The field default is not an explicit cell selection.
internal fun JSONObject.chosenYamsCell(values: Map<String, String>): JSONObject? {
    val selected = values[id] ?: return null
    return list("choices").firstOrNull { it.id == selected }
}

internal fun MutableMap<String, String>.chooseYamsCategory(field: JSONObject, id: String) {
    if (field.value(this) != id) remove("points")
    this[field.id] = id
}

internal class YamsScores(fields: List<JSONObject>, values: Map<String, String>) {
    private val selector = fields.first { it.id == "category" }
    val category = selector.value(values)
    val label = selector.list("choices").firstOrNull { it.id == category }?.name
    val points = fields.first { it.id == "points" }
    val choices = points.optJSONObject("scoresByCategory")?.optJSONArray(category)?.let { options ->
        List(options.length()) { options.getInt(it) }
    }.orEmpty()
    val buttons = choices.size <= 6
    val raw = values[points.id].orEmpty()
    val valid = label != null && points.accepts(raw) && raw.toIntOrNull() in choices
}

@Composable
internal fun YamsPoints(scores: YamsScores, values: MutableMap<String, String>, enabled: Boolean) {
    val points = scores.points
    val zero = tr(R.string.match_zero_points)
    Title(scores.label ?: points.label)
    if (scores.buttons) {
        MatchGrid(scores.choices, if (wideScreen()) 6 else 3) { number ->
            MatchChoice(number.toString(), scores.raw == number.toString(), enabled, filled = true,
                description = if (number == 0) zero else null) { values[points.id] = number.toString() }
        }
    } else {
        val invalid = scores.raw.isNotEmpty() && !scores.valid
        Row(Modifier.widthIn(max = 420.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = spacing) {
            NumberEditor(points, values, Modifier.weight(1f), invalid, enabled)
            OutlinedButton({ values[points.id] = "0" }, enabled = enabled, shape = controlShape,
                modifier = Modifier.heightIn(min = 48.dp)) {
                Text("0", Modifier.clearAndSetSemantics { contentDescription = zero })
            }
        }
        val positive = scores.choices.filter { it > 0 }
        Text(tr(R.string.match_yams_range, positive.min(), positive.max()),
            color = if (invalid) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun YamsTotals(match: JSONObject) {
    val players = match.list("players")
    val active = players.indexOfFirst { it.optBoolean("active") }
    val offset = rememberLazyListState()
    LaunchedEffect(active) { if (active >= 0) offset.scrollToItem(active) }
    LazyRow(Modifier.fillMaxWidth().padding(vertical = 5.dp), state = offset,
        horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        items(players.size) { index ->
            val current = index == active
            val row = players[index]
            val colors = MaterialTheme.colorScheme
            Row(Modifier.clip(controlShape).background(if (current) colors.primary else colors.surfaceContainer)
                .heightIn(min = 40.dp).padding(horizontal = 10.dp).semantics(mergeDescendants = true) { selected = current },
                horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                val ink = if (current) colors.onPrimary else colors.onSurface
                if (current) Icon(LineIcons.Play, null, Modifier.size(15.dp), tint = ink)
                Text(row.name, Modifier.widthIn(max = 132.dp), color = ink, maxLines = 1,
                    overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold)
                Text(row.getString("score"), color = ink, fontWeight = FontWeight.Bold)
            }
        }
    }
}

@Composable
internal fun YamsGrid(match: JSONObject, selected: String?, choices: List<JSONObject>, choose: (String) -> Unit) {
    val categories = match.strings("categories")
    val players = match.list("players")
    val colors = MaterialTheme.colorScheme
    val enabledIds = choices.map { it.id }.toSet()
    val scroll = rememberScrollState()
    val active = players.indexOfFirst { it.optBoolean("active") }
    CardFrame(Modifier.fillMaxWidth()) {
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val width = ((maxWidth - 116.dp) / players.size.coerceAtLeast(1)).coerceAtLeast(72.dp)
            val target = with(androidx.compose.ui.platform.LocalDensity.current) { width.roundToPx() * active }
            LaunchedEffect(active, target) {
                if (active >= 0) scroll.scrollTo(target)
            }
            Column {
                for (i in -1..categories.size) {
                    val header = i < 0
                    val total = i == categories.size
                    Row(Modifier.fillMaxWidth().background(if (header || total) colors.surfaceContainer else colors.surface),
                        verticalAlignment = Alignment.CenterVertically) {
                        val label = when {
                            header -> tr(R.string.match_category)
                            total -> tr(R.string.match_total)
                            else -> categories[i]
                        }
                        Text(label,
                            Modifier.width(116.dp).padding(horizontal = 8.dp, vertical = 6.dp),
                            fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
                        Row(Modifier.horizontalScroll(scroll)) {
                            players.forEach { p ->
                                val current = p.optBoolean("active")
                                val available = current && i.toString() in enabledIds
                                val grid = p.optJSONArray("grid")
                                val checked = current && (header || selected == i.toString())
                                val text = when {
                                    header -> p.name
                                    total -> p.getString("score")
                                    grid == null || grid.isNull(i) -> "·"
                                    else -> grid.getString(i)
                                }
                                Box(Modifier.width(width).heightIn(min = 48.dp)
                                    .background(when {
                                        checked -> colors.primary
                                        available -> colors.primaryContainer
                                        else -> androidx.compose.ui.graphics.Color.Transparent
                                    })
                                    .then(if (available) Modifier.clickable { choose(i.toString()) }
                                        .semantics { contentDescription = p.name + " " + categories[i] } else Modifier),
                                    contentAlignment = Alignment.Center) {
                                    if (available) Icon(LineIcons.Edit, null, Modifier.size(17.dp),
                                        tint = if (checked) colors.onPrimary else colors.primary)
                                    else Text(text, Modifier.padding(horizontal = 4.dp), textAlign = TextAlign.Center,
                                        fontSize = 12.sp, lineHeight = 14.sp, maxLines = 2,
                                        overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Bold,
                                        color = if (checked) colors.onPrimary else colors.onSurface)
                                }
                            }
                        }
                    }
                    HorizontalDivider(color = colors.outlineVariant)
                }
            }
        }
    }
}
