package app.scoretrackrr.mobile

import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import kotlin.math.roundToInt
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri

private enum class SettingsCategory { General, Appearance, Audio, Darts, Live, Sync, About }

@Composable
private fun CategoryRow(
    title: String, detail: String, icon: ImageVector, warning: Boolean = false,
    color: Color? = null, open: () -> Unit
) {
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = open)
        .heightIn(min = 60.dp).padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
        Symbol(icon, 38, color)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Title(title)
            Text(detail, style = MaterialTheme.typography.bodySmall,
                color = if (warning) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (warning) Icon(LineIcons.Warning, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.error)
        Icon(LineIcons.ArrowRight, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun SettingsIndex(store: Engine, open: (SettingsCategory) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val drive = store.drive
    val language = tr(when (store.language) {
        "fr" -> R.string.french
        "en" -> R.string.english
        else -> R.string.system
    })
    val theme = tr(when (store.theme) {
        "dark" -> R.string.dark
        "light" -> R.string.light
        else -> R.string.system
    })
    val accent = Accent.entries.firstOrNull { it.code == store.accent }?.let { tr(it.label) } ?: store.accent
    val sound = when {
        store.silent -> tr(R.string.silent_mode)
        !store.sound -> tr(R.string.settings_darts_sound) + " · " + tr(R.string.diag_off)
        else -> tr(store.soundStyle.label) + " · " + (store.volume * 100).roundToInt() + "%"
    }
    Page {
        item { PageHeader(LineIcons.Settings, tr(R.string.settings)) }
        item {
            CardFrame {
                Column {
                    CategoryRow(tr(R.string.language), language + " · " + tr(R.string.haptic_title), LineIcons.Globe,
                        color = colors.onSurfaceVariant) {
                        open(SettingsCategory.General)
                    }
                    HorizontalDivider()
                    CategoryRow(tr(R.string.appearance), "$theme · $accent", LineIcons.Sun) {
                        open(SettingsCategory.Appearance)
                    }
                }
            }
        }
        item {
            CardFrame {
                Column {
                    CategoryRow(tr(R.string.settings_sound_title), sound,
                        LineIcons.Audio, color = if (colors.night) Accent.Purple.dark else Accent.Purple.light) {
                        open(SettingsCategory.Audio)
                    }
                    HorizontalDivider()
                    CategoryRow(tr(R.string.settings_darts_title), tr(R.string.diag_title),
                        LineIcons.Darts, color = colors.error) { open(SettingsCategory.Darts) }
                    HorizontalDivider()
                    CategoryRow(tr(R.string.live_title), tr(R.string.live_voice) + " · " +
                        tr(R.string.live_external), LineIcons.Screen, color = colors.tertiary) { open(SettingsCategory.Live) }
                }
            }
        }
        item {
            CardFrame {
                Column {
                    val warning = drive.enabled && (drive.problem != null || drive.recovered)
                    val sync = when {
                        warning -> tr(R.string.sync_attention)
                        !drive.enabled -> tr(R.string.sync_off)
                        !drive.linked -> tr(R.string.sync_choose_copy)
                        else -> lastTransferLabel(drive) ?: tr(R.string.sync_automatic)
                    }
                    CategoryRow(tr(R.string.drive), sync, LineIcons.Transfer, warning) { open(SettingsCategory.Sync) }
                    HorizontalDivider()
                    CategoryRow(tr(R.string.about), tr(R.string.about_guide) + " · " + tr(R.string.privacy),
                        LineIcons.Info, color = colors.onSurfaceVariant) { open(SettingsCategory.About) }
                }
            }
        }
    }
}

@Composable
internal fun SettingsScreen(store: Engine) {
    val context = LocalContext.current
    var license by rememberSaveable { mutableStateOf(false) }
    var diagnostic by rememberSaveable { mutableStateOf(false) }
    var packs by rememberSaveable { mutableStateOf(false) }
    val available = store.canDiagnose
    if (diagnostic && available) {
        BackHandler { diagnostic = false }
        DiagnosticScreen(store) { diagnostic = false }
        return
    }
    LaunchedEffect(available) { if (!available) diagnostic = false }
    val versionName = remember { context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty() }
    val wide = screenWidth() >= 680.dp * LocalDensity.current.fontScale.coerceAtLeast(1f)
    var selected by rememberSaveable { mutableStateOf<SettingsCategory?>(null) }
    BackHandler(enabled = !wide && selected != null) { selected = null }
    if (packs) {
        PackSettings(store) { packs = false }
        return
    }
    val language = @Composable {
        Panel {
            Section(LineIcons.Globe, tr(R.string.language))
            ChoiceButton(tr(R.string.language_label), store.language,
                listOf("" to tr(R.string.system), "fr" to tr(R.string.french), "en" to tr(R.string.english))) {
                store.preference("language", it)
            }
            HorizontalDivider()
            Section(LineIcons.Screen, tr(R.string.haptic_title))
            Toggle(tr(R.string.me_left), store.leftHanded) { store.toggleHand() }
            Toggle(tr(R.string.game_haptics), store.haptics) { store.toggleHaptics() }
        }
    }
    val theme = @Composable {
        Panel {
            Section(LineIcons.Sun, tr(R.string.appearance))
            ChoiceButton(tr(R.string.theme_label), store.theme,
                listOf("" to tr(R.string.system), "dark" to tr(R.string.dark), "light" to tr(R.string.light))) {
                store.preference("theme", it)
            }
            AccentSelector(store)
            Muted(tr(R.string.game_theme))
            val selected = GameTheme.from(store.gameTheme)
            Row(horizontalArrangement = spacing, verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(46.dp).background(selected.gradient, MaterialTheme.shapes.medium))
                ChoiceButton(tr(R.string.game_theme), selected.code,
                    GameTheme.entries.map { it.code to tr(it.label) }) { store.preference("gameTheme", it) }
            }
        }
    }
    val sound = @Composable {
        Panel {
            Section(LineIcons.Audio, tr(R.string.settings_sound_title))
            Toggle(tr(R.string.silent_mode), store.silent) { store.toggleSilent() }
            OutlineButton(tr(R.string.pack_settings), LineIcons.Audio) { packs = true }
            Toggle(tr(R.string.settings_darts_sound), store.sound, enabled = !store.silent) { store.toggleSound() }
            if (store.sound && !store.silent) {
                val volumeLabel = tr(R.string.pack_volume)
                FieldLabel("$volumeLabel · ${(store.volume * 100).roundToInt()}%")
                Slider(store.volume, store::adjustVolume,
                    modifier = Modifier.semantics { contentDescription = volumeLabel }, steps = 19)
                Choice(tr(R.string.sound_style), store.soundStyle.code,
                    DartSoundStyle.entries.map { it.code to tr(it.label) }) { store.preference("soundStyle", it) }
                if (store.soundStyle == DartSoundStyle.Sitcom) {
                    var expanded by remember { mutableStateOf(false) }
                    Muted(tr(R.string.quote_rotation))
                    Box {
                        OutlineButton(tr(R.string.preview_sitcom), LineIcons.Play) { expanded = true }
                        DropdownMenu(expanded, onDismissRequest = { expanded = false }) {
                            for ((cue, label) in sitcomSounds) {
                                DropdownMenuItem(text = { Text(tr(label)) }, onClick = {
                                    expanded = false
                                    store.playDartSound(cue)
                                })
                            }
                        }
                    }
                } else {
                    OutlineButton(tr(R.string.preview_triple), LineIcons.Play) { store.playDartSound("triple") }
                }
            }
        }
    }
    val darts = @Composable {
        Panel {
            Section(LineIcons.Darts, tr(R.string.settings_darts_title))
            OutlineButton(tr(R.string.diag_title), LineIcons.Bluetooth, enabled = available && !store.busy) {
                diagnostic = true
            }
            if (!available) Muted(tr(R.string.diag_unavailable))
        }
    }
    val about = @Composable {
        Panel {
            Section(LineIcons.Info, tr(R.string.about)) {
                Tag(tr(R.string.version, versionName), MaterialTheme.colorScheme.primary)
            }
            val repo = "https://github.com/kinouzero/scoretrackrr"
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for ((title, link, icon) in listOf(
                    Triple(R.string.about_guide, "$repo/wiki", LineIcons.Book),
                    Triple(R.string.about_github, repo, LineIcons.Link),
                    Triple(R.string.privacy, "$repo/wiki/Privacy", LineIcons.Shield))) {
                    OutlineButton(tr(title), icon) {
                        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, link.toUri())
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.onFailure { store.message = R.string.read_failed }
                    }
                }
            }
            HorizontalDivider()
            Muted(tr(R.string.about_tech))
            TextButton({ license = true }) { Text(tr(R.string.license)) }
        }
    }
    if (wide) {
        Page {
            item { PageHeader(LineIcons.Settings, tr(R.string.settings)) }
            item {
                Row(horizontalArrangement = spacing) {
                    Column(Modifier.weight(1f), verticalArrangement = spacing) {
                        theme()
                        language()
                        about()
                    }
                    Column(Modifier.weight(1f), verticalArrangement = spacing) {
                        sound()
                        darts()
                        LiveSettings(store)
                        DriveSettings(store)
                    }
                }
            }
        }
    } else if (selected == null) {
        SettingsIndex(store) { selected = it }
    } else {
        Page {
            item { OutlineButton(tr(R.string.back), LineIcons.ArrowLeft) { selected = null } }
            item {
                when (selected) {
                    SettingsCategory.General -> language()
                    SettingsCategory.Appearance -> theme()
                    SettingsCategory.Audio -> sound()
                    SettingsCategory.Darts -> darts()
                    SettingsCategory.Live -> LiveSettings(store)
                    SettingsCategory.Sync -> DriveSettings(store)
                    SettingsCategory.About -> about()
                    null -> Unit
                }
            }
        }
    }
    if (license) {
        val text = remember { context.assets.open("granboard-app.txt").bufferedReader().use { it.readText() } }
        AlertDialog(onDismissRequest = { license = false }, title = { Title(tr(R.string.license)) },
            text = { Text(text, Modifier.verticalScroll(rememberScrollState())) },
            confirmButton = { TextButton({ license = false }) { Text(tr(R.string.close)) } })
    }
}

@Composable
private fun AccentSelector(store: Engine) {
    val active = Accent.entries.firstOrNull { it.code == store.accent }
    val dark = MaterialTheme.colorScheme.night
    Column(Modifier.selectableGroup()) {
        FieldLabel(tr(R.string.accent_color) + if (active == null) "" else " · " + tr(active.label))
        FlowRow(maxItemsInEachRow = 5, modifier = Modifier.fillMaxWidth()) {
            for (accent in Accent.entries) {
                val selected = active == accent
                val name = tr(accent.label)
                Box(Modifier.weight(1f).sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                    .semantics { contentDescription = name }
                    .selectable(selected, role = Role.RadioButton) { store.preference("accent", accent.code) },
                    contentAlignment = Alignment.Center) {
                    val tint = if (dark) accent.dark else accent.light
                    Box(Modifier.size(32.dp).background(tint, CircleShape), contentAlignment = Alignment.Center) {
                        if (selected) Icon(LineIcons.Check, null, Modifier.size(20.dp),
                            tint = MaterialTheme.colorScheme.onPrimary)
                    }
                }
            }
        }
    }
    CustomColorPicker(store.accent.asColor() ?: active?.light ?: Accent.Blue.light) {
        store.preference("accent", it)
    }
}
