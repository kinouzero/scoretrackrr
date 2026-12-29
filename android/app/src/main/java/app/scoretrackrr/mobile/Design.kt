package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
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
    Coral("coral", R.string.accent_coral, Color(0xFFAE392A), Color(0xFFFFB497), Color(0xFFFFEAE3), Color(0xFF5B302A))
}

internal fun scoreColors(dark: Boolean, accent: String, gameTheme: String = "standard"): ColorScheme {
    val palette = Accent.entries.firstOrNull { it.code == accent } ?: Accent.Blue
    val colors = when (gameTheme) {
        "felt" -> baseColors(true).copy(background = Color(0xFF052820), surface = Color(0xFF0D382F),
            surfaceContainer = Color(0xFF19473B), outlineVariant = Color(0xFF2C574B), onSurfaceVariant = Color(0xFFB6D7C8))
        "night" -> baseColors(true).copy(background = Color(0xFF040413), surface = Color(0xFF16162F),
            surfaceContainer = Color(0xFF23233F), outlineVariant = Color(0xFF383862))
        else -> baseColors(dark)
    }
    val primary = if (colors.night) palette.dark else palette.light
    val container = if (colors.night) palette.shade else palette.tint
    return colors.copy(primary = primary, onPrimary = if (colors.night) Color(0xFF101C2D) else Color.White,
        primaryContainer = container, onPrimaryContainer = primary,
        secondaryContainer = container, onSecondaryContainer = primary)
}

private fun baseColors(dark: Boolean) = if (dark) darkColorScheme(
    background = Color(0xFF0D1019), surface = Color(0xFF171C29), surfaceContainer = Color(0xFF222B3E),
    onSurface = Color(0xFFF1F4FF), onBackground = Color(0xFFF1F4FF), onSurfaceVariant = Color(0xFFAAB4CA),
    outlineVariant = Color(0xFF2C3548), outline = Color(0xFF72809C),
    error = Color(0xFFFFACB7), tertiary = Color(0xFF6EE2B7)
) else lightColorScheme(
    background = Color(0xFFF6F7FB), surface = Color.White, surfaceContainer = Color(0xFFEFF2F8),
    onSurface = Color(0xFF151E37), onBackground = Color(0xFF151E37), onSurfaceVariant = Color(0xFF58637C),
    outlineVariant = Color(0xFFE0E5EF), outline = Color(0xFF828EA8),
    error = Color(0xFFB32940), tertiary = Color(0xFF097054)
)

internal val ColorScheme.night get() = background.luminance() < 0.5f
internal val ColorScheme.warning get() = if (night) Color(0xFFFFCB82) else Color(0xFF915409)
internal val cardShape = RoundedCornerShape(16.dp)
internal val controlShape = RoundedCornerShape(11.dp)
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
        Image(painterResource(R.drawable.scoretrackrr), null, Modifier.size(if (compact) 34.dp else 38.dp))
        Text(tr(R.string.app_name), fontSize = if (compact) 19.sp else 21.sp, letterSpacing = (-0.6).sp,
            fontWeight = FontWeight.ExtraBold)
    }
}

@Composable
internal fun Page(gap: Dp = 16.dp, content: LazyListScope.() -> Unit) {
    val bottom = navigationLayout() == NavigationLayout.Bottom
    LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(gap), contentPadding = bottomGap) {
        if (bottom) item("brand") { Brand(compact = true) }
        content()
    }
}

@Composable
internal fun PageHeader(icon: ImageVector, title: String, action: (@Composable () -> Unit)? = null) {
    val wide = wideScreen()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
            Symbol(icon, if (wide) 48 else 42)
            Text(title, Modifier.weight(1f), fontSize = if (wide) 31.sp else 24.sp,
                lineHeight = if (wide) 36.sp else 28.sp, fontWeight = FontWeight.ExtraBold,
                letterSpacing = (-0.7).sp)
            if (wide && action != null) Box(Modifier.widthIn(max = 230.dp)) { action() }
        }
        if (!wide) action?.invoke()
    }
}

@Composable
internal fun Symbol(icon: ImageVector, size: Int = 32) {
    Box(Modifier.size(size.dp).clip(RoundedCornerShape((size / 3).dp))
        .background(MaterialTheme.colorScheme.primaryContainer), contentAlignment = Alignment.Center) {
        Icon(icon, null, Modifier.size((size * .55f).dp), tint = MaterialTheme.colorScheme.primary)
    }
}

@Composable
internal fun Section(icon: ImageVector, title: String, suffix: (@Composable () -> Unit)? = null) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Symbol(icon)
        Title(title, Modifier.weight(1f))
        suffix?.invoke()
    }
}

internal fun LazyListScope.rows(data: List<JSONObject>, columns: Int,
                               block: @Composable (JSONObject, Modifier) -> Unit) {
    items(data.chunked(columns), key = { "group-" + it.first().id }) { group ->
        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = spacing) {
            for (record in group) key(record.id) { block(record, Modifier.weight(1f).fillMaxHeight()) }
            repeat(columns - group.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

@Composable
internal fun CardFrame(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Surface(modifier, shape = cardShape, border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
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
    Button(onClick, Modifier.fillMaxWidth().heightIn(min = 46.dp), enabled = enabled, shape = controlShape,
        contentPadding = PaddingValues(12.dp)) { ButtonLabel(label, icon) }
}

@Composable
internal fun SoftButton(label: String, icon: ImageVector, modifier: Modifier = Modifier,
                        enabled: Boolean = true, onClick: () -> Unit) {
    Button(onClick, modifier.heightIn(min = 44.dp), enabled = enabled, shape = controlShape,
        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 9.dp),
        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.primaryContainer,
            contentColor = MaterialTheme.colorScheme.primary)) { ButtonLabel(label, icon) }
}

@Composable
internal fun OutlineButton(label: String, icon: ImageVector, modifier: Modifier = Modifier,
                           enabled: Boolean = true, onClick: () -> Unit) {
    OutlinedButton(onClick, modifier.heightIn(min = 44.dp), enabled = enabled, shape = controlShape,
        colors = ButtonDefaults.outlinedButtonColors(containerColor = MaterialTheme.colorScheme.surface),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp)) { ButtonLabel(label, icon) }
}

@Composable
internal fun ButtonLabel(label: String, icon: ImageVector) {
    Icon(icon, null, Modifier.size(19.dp))
    Spacer(Modifier.width(6.dp))
    Text(label, fontWeight = FontWeight.Bold)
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
    val value = choices.find { it.first == selected }?.second.orEmpty()
    Box {
        OutlinedButton({ expanded = true }, Modifier.fillMaxWidth().heightIn(min = 48.dp)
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
        DropdownMenu(expanded, onDismissRequest = { expanded = false }) {
            for ((key, name) in choices) DropdownMenuItem(text = { Text(name) },
                onClick = { expanded = false; onSelect(key) })
        }
    }
}

@Composable
internal fun Search(value: String, modifier: Modifier = Modifier, label: Int = R.string.search,
                    showIcon: Boolean = true, onChange: (String) -> Unit) {
    val c = MaterialTheme.colorScheme
    OutlinedTextField(value, onChange, modifier, placeholder = { Text(tr(label), maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingIcon = if (!showIcon) null else { { Icon(LineIcons.Search, null, Modifier.size(20.dp)) } },
        trailingIcon = if (value.isEmpty()) null else {
            { IconButton(onClick = { onChange("") }) {
                Icon(LineIcons.Close, tr(R.string.clear_search), Modifier.size(20.dp))
            } }
        },
        singleLine = true, shape = controlShape,
        colors = OutlinedTextFieldDefaults.colors(unfocusedContainerColor = c.surface, focusedContainerColor = c.surface))
}

@Composable
internal fun Toggle(text: String, value: Boolean, enabled: Boolean = true, change: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(enabled = enabled) { change(!value) },
        verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        Switch(value, change, enabled = enabled)
    }
}

@Composable
internal fun RosterTabs(teams: Boolean, change: (Boolean) -> Unit) {
    val c = MaterialTheme.colorScheme
    Row(Modifier.widthIn(max = 420.dp).fillMaxWidth().clip(controlShape).background(c.surfaceContainer).padding(4.dp)) {
        for (team in listOf(false, true)) {
            val active = team == teams
            val color = if (active) c.primary else c.onSurfaceVariant
            Row(Modifier.weight(1f).heightIn(min = 43.dp).clip(controlShape)
                .background(if (active) c.surface else Color.Transparent).clickable { change(team) },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                Icon(if (team) LineIcons.Teams else LineIcons.Player, null, Modifier.size(18.dp), tint = color)
                Spacer(Modifier.width(6.dp))
                Text(tr(if (team) R.string.teams else R.string.players), color = color, fontWeight = FontWeight.SemiBold,
                    fontSize = 14.sp)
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
