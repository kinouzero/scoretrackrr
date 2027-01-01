package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.text
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONObject

internal enum class Accent(val code: String, val label: Int, val light: Color, val dark: Color,
                           val tint: Color, val shade: Color) {
    Blue("blue", R.string.accent_blue, Color(0xFF2449CB), Color(0xFFADC1FF), Color(0xFFE9EFFF), Color(0xFF25345D)),
    Emerald("emerald", R.string.accent_emerald, Color(0xFF00664F), Color(0xFF66E3BC), Color(0xFFD8F6EC), Color(0xFF114A40)),
    Purple("purple", R.string.accent_purple, Color(0xFF6E36B8), Color(0xFFD5B7FF), Color(0xFFF0E8FF), Color(0xFF433061)),
    Coral("coral", R.string.accent_coral, Color(0xFFAE392A), Color(0xFFFFB497), Color(0xFFFFEAE3), Color(0xFF5B302A)),
    Cyan("cyan", R.string.accent_cyan, Color(0xFF006780), Color(0xFF79E5FF), Color(0xFFDAF6FF), Color(0xFF123D4F)),
    Indigo("indigo", R.string.accent_indigo, Color(0xFF4544B0), Color(0xFFBAB7FF), Color(0xFFECEBFF), Color(0xFF312F60)),
    Pink("pink", R.string.accent_pink, Color(0xFFA8206C), Color(0xFFFFADD9), Color(0xFFFFE8F4), Color(0xFF55243F)),
    Gold("gold", R.string.accent_gold, Color(0xFF855900), Color(0xFFFFDA80), Color(0xFFFFF1CA), Color(0xFF49390D)),
    Lime("lime", R.string.accent_lime, Color(0xFF467000), Color(0xFFC3EA76), Color(0xFFECF7D2), Color(0xFF304516)),
    Red("red", R.string.accent_red, Color(0xFFBF1818), Color(0xFFFF4038), Color(0xFFFFE8E6), Color(0xFF450D0B))
}

internal enum class GameTheme(val code: String, val label: Int, val stops: List<Color>) {
    Standard("standard", R.string.theme_standard, listOf(Color(0xFF172956), Color(0xFF213E83), Color(0xFF101D3C))),
    Felt("felt", R.string.theme_felt, listOf(Color(0xFF0F4336), Color(0xFF135842), Color(0xFF092C25))),
    Night("night", R.string.theme_night, listOf(Color(0xFF23234D), Color(0xFF2B2253), Color(0xFF10102A))),
    Lagoon("lagoon", R.string.theme_lagoon, listOf(Color(0xFF052838), Color(0xFF006077), Color(0xFF08263C))),
    Ember("ember", R.string.theme_ember, listOf(Color(0xFF421932), Color(0xFF893423), Color(0xFF3E1723))),
    Graphite("graphite", R.string.theme_graphite, listOf(Color(0xFF15181D), Color(0xFF414C58), Color(0xFF101318)));

    val gradient = Brush.linearGradient(stops)

    companion object {
        fun from(code: String) = entries.firstOrNull { it.code == code } ?: Standard
    }
}

internal fun scoreColors(dark: Boolean, accent: String, gameTheme: String = "standard"): ColorScheme {
    val palette = Accent.entries.firstOrNull { it.code == accent } ?: Accent.Blue
    val theme = GameTheme.from(gameTheme)
    val colors = when (theme) {
        GameTheme.Felt -> baseColors(true).copy(background = Color(0xFF052820), surface = Color(0xFF0D382F),
            surfaceContainer = Color(0xFF19473B), outlineVariant = Color(0xFF2C574B), onSurfaceVariant = Color(0xFFB6D7C8))
        GameTheme.Night -> baseColors(true).copy(background = Color(0xFF040413), surface = Color(0xFF16162F),
            surfaceContainer = Color(0xFF23233F), outlineVariant = Color(0xFF383862))
        GameTheme.Lagoon -> baseColors(true).copy(background = Color(0xFF051E29), surface = Color(0xFF0A313E),
            surfaceContainer = Color(0xFF164351), outlineVariant = Color(0xFF235664))
        GameTheme.Ember -> baseColors(true).copy(background = Color(0xFF210F18), surface = Color(0xFF361A23),
            surfaceContainer = Color(0xFF48252A), outlineVariant = Color(0xFF61333B))
        GameTheme.Graphite -> baseColors(true).copy(background = Color(0xFF0F1012), surface = Color(0xFF202326),
            surfaceContainer = Color(0xFF303439), outlineVariant = Color(0xFF474B50))
        GameTheme.Standard -> baseColors(dark)
    }
    val custom = accent.asColor()
    val primary = when {
        custom != null -> custom.readable(colors.night)
        !colors.night -> palette.light
        // The brighter green and teal playing surfaces need a lighter red for small text.
        palette == Accent.Red && (theme == GameTheme.Felt || theme == GameTheme.Lagoon) -> Color(0xFFFF675E)
        else -> palette.dark
    }
    val container = if (colors.night) custom?.mixed(Color(0xFF101A29), .85f) ?: palette.shade
        else custom?.mixed(Color.White, .90f) ?: palette.tint
    return colors.copy(primary = primary, onPrimary = if (colors.night) Color(0xFF101C2D) else Color.White,
        primaryContainer = container, onPrimaryContainer = primary,
        secondaryContainer = container, onSecondaryContainer = primary)
}

private fun baseColors(dark: Boolean) = if (dark) darkColorScheme(
    background = Color(0xFF0B1220), surface = Color(0xFF151F31), surfaceContainer = Color(0xFF202D43),
    onSurface = Color(0xFFF1F4FF), onBackground = Color(0xFFF1F4FF), onSurfaceVariant = Color(0xFFAAB4CA),
    outlineVariant = Color(0xFF304057), outline = Color(0xFF72809C),
    error = Color(0xFFFFACB7), tertiary = Color(0xFF6EE2B7)
) else lightColorScheme(
    background = Color(0xFFF3F5FA), surface = Color.White, surfaceContainer = Color(0xFFEDF1F8),
    onSurface = Color(0xFF151E37), onBackground = Color(0xFF151E37), onSurfaceVariant = Color(0xFF58637C),
    outlineVariant = Color(0xFFDCE3F0), outline = Color(0xFF828EA8),
    error = Color(0xFFB32940), tertiary = Color(0xFF097054)
)

internal val ColorScheme.night get() = background.luminance() < 0.5f
internal val ColorScheme.warning get() = if (night) Color(0xFFFFCB82) else Color(0xFF915409)
internal val cardShape = RoundedCornerShape(19.dp)
internal val controlShape = RoundedCornerShape(15.dp)
internal val spacing = Arrangement.spacedBy(12.dp)
internal val bottomGap = PaddingValues(bottom = 24.dp)

internal enum class NavigationLayout(val railWidth: Dp = 0.dp, val gap: Dp = 0.dp) {
    Bottom, Rail(88.dp, 16.dp), Icons(56.dp, 12.dp), Top
}

internal fun navigationLayout(width: Dp, height: Dp) = when {
    width < 576.dp -> NavigationLayout.Bottom
    height <= 448.dp -> NavigationLayout.Icons
    width < 1120.dp -> NavigationLayout.Rail
    else -> NavigationLayout.Top
}

@Composable
internal fun navigationLayout() = with(LocalDensity.current) {
    val size = LocalWindowInfo.current.containerSize
    navigationLayout(size.width.toDp(), size.height.toDp())
}

@Composable
internal fun screenWidth(): Dp {
    val nav = navigationLayout()
    val width = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() }
    return width.coerceAtMost(1280.dp) - nav.railWidth - nav.gap
}

@Composable
internal fun wideScreen() = screenWidth() >= 720.dp

@Composable
internal fun Brand(compact: Boolean = false) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Image(painterResource(R.drawable.scoretrackrr), null, Modifier.size(if (compact) 36.dp else 40.dp))
        Text(tr(R.string.app_name), fontSize = if (compact) 22.sp else 24.sp, letterSpacing = (-0.6).sp,
            fontWeight = FontWeight.ExtraBold)
    }
}

@Composable
internal fun Page(content: LazyListScope.() -> Unit) {
    val gap = if (wideScreen()) 16.dp else 12.dp
    LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(gap),
        contentPadding = bottomGap, content = content)
}

@Composable
internal fun PageHeader(icon: ImageVector, title: String, action: (@Composable () -> Unit)? = null) {
    val width = screenWidth()
    val scale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    val wide = width >= 680.dp * scale
    val inline = action != null && width >= 360.dp * scale
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.heightIn(min = 48.dp), horizontalArrangement = spacing,
            verticalAlignment = Alignment.CenterVertically) {
            if (wide || !inline) Symbol(icon, if (wide) 48 else 42)
            Text(title, Modifier.weight(1f).semantics { heading() }, fontSize = if (wide) 31.sp else 27.sp,
                lineHeight = if (wide) 36.sp else 32.sp, fontWeight = FontWeight.ExtraBold,
                letterSpacing = (-0.7).sp)
            if (inline) {
                Box(Modifier.widthIn(max = if (wide) 230.dp else width * .47f)) { action() }
            }
        }
        if (!inline) action?.invoke()
    }
}

@Composable
internal fun Symbol(icon: ImageVector, size: Int = 32, color: Color? = null) {
    val colors = MaterialTheme.colorScheme
    Box(Modifier.size(size.dp).clip(RoundedCornerShape((size / 3).dp))
        .background(color?.copy(alpha = .12f) ?: colors.primaryContainer), contentAlignment = Alignment.Center) {
        Icon(icon, null, Modifier.size((size * .55f).dp), tint = color ?: colors.primary)
    }
}

@Composable
internal fun EmptyState(icon: ImageVector, message: String) {
    Panel {
        Column(Modifier.fillMaxWidth().padding(vertical = 14.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = spacing) {
            Symbol(icon, 46)
            Text(message, textAlign = TextAlign.Center, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
internal fun Section(icon: ImageVector, title: String, suffix: (@Composable () -> Unit)? = null) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Symbol(icon)
        Title(title, Modifier.weight(1f).semantics { heading() })
        suffix?.invoke()
    }
}

internal class Shortcut(val label: String, val icon: ImageVector, val open: () -> Unit)

internal fun shortcutColumns(width: Dp, fontScale: Float): Int {
    val readableWidth = width / fontScale.coerceAtLeast(1f)
    return when {
        readableWidth >= 640.dp -> 4
        readableWidth >= 288.dp -> 2
        else -> 1
    }
}

@Composable
internal fun Shortcuts(actions: List<Shortcut>, captions: List<String> = emptyList()) {
    val colors = MaterialTheme.colorScheme
    val background = if (colors.night) colors.primaryContainer else colors.primary
    val foreground = if (colors.night) colors.onPrimaryContainer else colors.onPrimary
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val scale = LocalDensity.current.fontScale
        val columns = shortcutColumns(maxWidth, scale)
        if (actions.size > columns && captions.size == actions.size && columns == 2) {
            Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                actions.forEachIndexed { index, action ->
                    Surface(onClick = action.open, modifier = Modifier.weight(1f).fillMaxHeight()
                        .semantics { role = Role.Button }, shape = controlShape, color = background, contentColor = foreground) {
                        Column(Modifier.padding(vertical = 8.dp).heightIn(min = 40.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically)) {
                            Icon(action.icon, null, Modifier.size(20.dp))
                            Text(captions[index], Modifier.clearAndSetSemantics {
                                text = androidx.compose.ui.text.AnnotatedString(action.label)
                            }, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.labelMedium)
                        }
                    }
                }
            }
            return@BoxWithConstraints
        }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (group in actions.chunked(columns)) {
                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (action in group) Surface(onClick = action.open,
                        modifier = Modifier.weight(1f).fillMaxHeight().semantics { role = Role.Button },
                        shape = controlShape, color = background, contentColor = foreground) {
                        Row(Modifier.heightIn(min = 60.dp).padding(horizontal = 10.dp, vertical = 8.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(action.icon, null, Modifier.size(22.dp))
                            Text(action.label, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, lineHeight = 18.sp)
                        }
                    }
                }
            }
        }
    }
}

internal fun LazyListScope.rows(data: List<JSONObject>, columns: Int, equalHeight: Boolean = true,
                               block: @Composable (JSONObject, Modifier) -> Unit) {
    items(data.chunked(columns), key = { "group-" + it.first().id }) { group ->
        val width = Modifier.fillMaxWidth()
        Row(if (equalHeight) width.height(IntrinsicSize.Min) else width, horizontalArrangement = spacing) {
            val cell = Modifier.weight(1f)
            for (record in group) key(record.id) { block(record, if (equalHeight) cell.fillMaxHeight() else cell) }
            repeat(columns - group.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

@Composable
internal fun CardFrame(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Surface(modifier, shape = cardShape, border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant.copy(alpha = .7f)),
        color = MaterialTheme.colorScheme.surface, shadowElevation = 1.dp, content = content)
}

@Composable
internal fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    CardFrame(modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = spacing, content = content)
    }
}

@Composable
internal fun Primary(label: String, icon: ImageVector = LineIcons.Check,
                     enabled: Boolean = true, onClick: () -> Unit) {
    Button(onClick, Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = enabled, shape = controlShape,
        contentPadding = PaddingValues(12.dp)) { ButtonLabel(label, icon) }
}

@Composable
internal fun SoftButton(label: String, icon: ImageVector, modifier: Modifier = Modifier,
                        enabled: Boolean = true, onClick: () -> Unit) {
    Button(onClick, modifier.heightIn(min = 48.dp), enabled = enabled, shape = controlShape,
        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 9.dp),
        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.primaryContainer,
            contentColor = MaterialTheme.colorScheme.primary)) { ButtonLabel(label, icon) }
}

@Composable
internal fun OutlineButton(label: String, icon: ImageVector, modifier: Modifier = Modifier,
                           enabled: Boolean = true, onClick: () -> Unit) {
    OutlinedButton(onClick, modifier.heightIn(min = 48.dp), enabled = enabled, shape = controlShape,
        colors = ButtonDefaults.outlinedButtonColors(containerColor = MaterialTheme.colorScheme.surface),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp)) { ButtonLabel(label, icon) }
}

@Composable
internal fun ButtonLabel(label: String, icon: ImageVector) {
    Icon(icon, null, Modifier.size(19.dp))
    Spacer(Modifier.width(6.dp))
    Text(label, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
}

@Composable
internal fun Title(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, fontSize = 17.sp, lineHeight = 21.sp, letterSpacing = (-0.35).sp, fontWeight = FontWeight.Bold)
}

@Composable
internal fun FieldLabel(text: String) {
    Text(text, fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
internal fun Muted(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
internal fun Confirm(text: String, dismiss: () -> Unit, accept: () -> Unit) {
    AlertDialog(onDismissRequest = dismiss, text = { Text(text) },
        confirmButton = { Button({ dismiss(); accept() }, shape = controlShape) { Text(tr(R.string.confirm)) } },
        dismissButton = { TextButton(dismiss) { Text(tr(R.string.cancel)) } })
}

@Composable
internal fun Choice(label: String, selected: String, choices: List<Pair<String, String>>,
                    onSelect: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (label.isNotBlank()) FieldLabel(label)
        ChoiceButton(label, selected, choices, onSelect)
    }
}

@Composable
internal fun ChoiceButton(label: String, selected: String, choices: List<Pair<String, String>>,
                          onSelect: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    val searchable = choices.size > 12 && choices.any { it.second.toIntOrNull() == null }
    val value = choices.find { it.first == selected }?.second.orEmpty()
    Box {
        OutlinedButton({ expanded = true }, Modifier.fillMaxWidth().heightIn(min = 56.dp)
            .semantics {
                if (label.isNotBlank()) {
                    contentDescription = label
                    stateDescription = value
                }
            }, shape = controlShape,
            contentPadding = PaddingValues(horizontal = 13.dp, vertical = 8.dp),
            colors = ButtonDefaults.outlinedButtonColors(containerColor = MaterialTheme.colorScheme.surface,
                contentColor = MaterialTheme.colorScheme.onSurface)) {
            Text(value, Modifier.weight(1f),
                fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Icon(LineIcons.ChevronDown, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        val choose = { key: String ->
            expanded = false
            onSelect(key)
        }
        if (searchable) {
            if (expanded) SearchableChoices(label, selected, choices, { expanded = false }, choose)
        } else {
            DropdownMenu(expanded, onDismissRequest = { expanded = false }) {
                for ((key, name) in choices) DropdownMenuItem(text = { Text(name) },
                    trailingIcon = if (key == selected) { { Icon(LineIcons.Check, null) } } else null,
                    onClick = { choose(key) })
            }
        }
    }
}

@Composable
private fun SearchableChoices(label: String, selected: String, choices: List<Pair<String, String>>,
                              close: () -> Unit, choose: (String) -> Unit) {
    var search by remember { mutableStateOf("") }
    val term = search.searchKey()
    val matches = choices.filter { term in it.second.searchKey() }
    val colors = MaterialTheme.colorScheme
    Dialog(onDismissRequest = close) {
        Surface(shape = MaterialTheme.shapes.extraLarge) {
            Column(Modifier.fillMaxWidth().fillMaxHeight(.88f).padding(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Title(label, Modifier.weight(1f))
                    IconButton(close) { Icon(LineIcons.Close, tr(R.string.close)) }
                }
                Search(search, Modifier.fillMaxWidth()) { search = it }
                if (matches.isEmpty()) Muted(tr(R.string.none_found))
                key(term) {
                    LazyColumn(Modifier.selectableGroup()) {
                        items(matches) { (id, name) ->
                            val active = id == selected
                            Row(Modifier.fillMaxWidth().clip(controlShape)
                                .background(if (active) colors.primaryContainer else Color.Transparent)
                                .selectable(active, role = Role.RadioButton) { choose(id) }
                                .heightIn(min = 48.dp).padding(horizontal = 12.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically) {
                                Text(name, Modifier.weight(1f))
                                if (active) Icon(LineIcons.Check, null, tint = colors.primary)
                            }
                            HorizontalDivider()
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun Search(value: String, modifier: Modifier = Modifier, label: Int = R.string.search,
                    showIcon: Boolean = true, onChange: (String) -> Unit) {
    val c = MaterialTheme.colorScheme
    val hint = tr(label)
    val focus = LocalFocusManager.current
    OutlinedTextField(value, onChange, modifier.semantics { contentDescription = hint },
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
        placeholder = { Text(hint, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingIcon = if (!showIcon) null else { { Icon(LineIcons.Search, null, Modifier.size(20.dp)) } },
        trailingIcon = if (value.isEmpty()) null else {
            { IconButton(onClick = { onChange("") }) {
                Icon(LineIcons.Close, tr(R.string.clear_search), Modifier.size(20.dp))
            } }
        },
        singleLine = true, shape = controlShape,
        colors = OutlinedTextFieldDefaults.colors(unfocusedContainerColor = c.surface, focusedContainerColor = c.surface,
            unfocusedBorderColor = c.outline.copy(alpha = .58f)))
}

@Composable
internal fun Toggle(text: String, value: Boolean, enabled: Boolean = true, change: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .toggleable(value, enabled, role = Role.Switch, onValueChange = change),
        verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        Switch(value, null, enabled = enabled)
    }
}

@Composable
internal fun RosterTabs(teams: Boolean, change: (Boolean) -> Unit) {
    val c = MaterialTheme.colorScheme
    Row(Modifier.widthIn(max = 420.dp).fillMaxWidth().selectableGroup()
        .clip(controlShape).background(c.surfaceContainer).padding(4.dp)) {
        for (team in listOf(false, true)) {
            val active = team == teams
            val color = if (active) c.primary else c.onSurfaceVariant
            Row(Modifier.weight(1f).heightIn(min = 48.dp).clip(controlShape)
                .background(if (active) c.surface else Color.Transparent)
                .selectable(active, role = Role.RadioButton, onClick = { change(team) }),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                Icon(if (team) LineIcons.Teams else LineIcons.Player, null, Modifier.size(18.dp), tint = color)
                Spacer(Modifier.width(6.dp))
                Text(tr(if (team) R.string.teams else R.string.players), color = color, fontWeight = FontWeight.SemiBold,
                    fontSize = 14.sp, textAlign = TextAlign.Center)
            }
        }
    }
}

@Composable
internal fun Tag(value: String, ink: Color? = null, dot: Boolean = false) {
    val c = MaterialTheme.colorScheme
    Row(Modifier.clip(CircleShape).background(ink?.copy(alpha = .12f) ?: c.surfaceContainer)
        .padding(horizontal = 10.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        if (dot && ink != null) {
            Box(Modifier.size(6.dp).clip(CircleShape).background(ink))
            Spacer(Modifier.width(6.dp))
        }
        Text(value, lineHeight = 16.sp, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
            color = ink ?: c.onSurfaceVariant)
    }
}

internal val states = mapOf("draft" to R.string.state_draft, "in_progress" to R.string.state_active,
    "paused" to R.string.state_paused, "finished" to R.string.state_finished, "cancelled" to R.string.state_cancelled)

@Composable
internal fun StatusBadge(status: String) {
    val c = MaterialTheme.colorScheme
    Tag(tr(states[status] ?: R.string.state_draft), when (status) {
        "in_progress" -> c.primary
        "paused" -> c.warning
        "finished" -> c.tertiary
        "cancelled" -> c.error
        else -> c.onSurfaceVariant
    }, dot = true)
}
