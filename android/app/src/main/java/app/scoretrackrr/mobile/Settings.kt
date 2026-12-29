package app.scoretrackrr.mobile

import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri

@Composable
internal fun SettingsScreen(store: Engine) {
    val context = LocalContext.current
    var license by rememberSaveable { mutableStateOf(false) }
    var diagnostic by rememberSaveable { mutableStateOf(false) }
    val available = store.canDiagnose
    if (diagnostic && available) {
        BackHandler { diagnostic = false }
        DiagnosticScreen(store) { diagnostic = false }
        return
    }
    LaunchedEffect(available) { if (!available) diagnostic = false }
    val versionName = remember { context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty() }
    val wide = wideScreen()
    val language = @Composable {
        Panel {
            Section(LineIcons.Globe, tr(R.string.language))
            ChoiceButton(tr(R.string.language_label), store.language,
                listOf("" to tr(R.string.system), "fr" to tr(R.string.french), "en" to tr(R.string.english))) {
                store.preference("language", it)
            }
            HorizontalDivider()
            Section(LineIcons.Screen, tr(R.string.haptic_title))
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
            Muted(tr(R.string.accent_color))
            val dark = MaterialTheme.colorScheme.night
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Accent.entries.forEach { accent ->
                    FilterChip(selected = store.accent == accent.code,
                        onClick = { store.preference("accent", accent.code) },
                        label = { Text(tr(accent.label)) },
                        leadingIcon = {
                            val tint = if (dark) accent.dark else accent.light
                            Box(Modifier.size(16.dp).background(tint, CircleShape))
                        })
                }
            }
            Muted(tr(R.string.game_theme))
            ChoiceButton(tr(R.string.game_theme), store.gameTheme,
                listOf("standard" to tr(R.string.theme_standard), "felt" to tr(R.string.theme_felt),
                    "night" to tr(R.string.theme_night))) { store.preference("gameTheme", it) }
        }
    }
    val sound = @Composable {
        Panel {
            Section(LineIcons.Darts, tr(R.string.settings_sound_title))
            Toggle(tr(R.string.settings_darts_sound), store.sound) { store.toggleSound() }
            OutlineButton(tr(R.string.preview_triple), LineIcons.Play, enabled = store.sound, onClick = store::previewTriple)
            OutlineButton(tr(R.string.diag_title), LineIcons.Bluetooth, enabled = available && !store.busy) {
                diagnostic = true
            }
            if (!available) Muted(tr(R.string.diag_unavailable))
        }
    }
    Page {
        item { PageHeader(LineIcons.Settings, tr(R.string.settings)) }
        if (wide) {
            item {
                Row(horizontalArrangement = spacing) {
                    Column(Modifier.weight(1f), verticalArrangement = spacing) { language(); sound(); LiveSettings(store) }
                    Column(Modifier.weight(1f), verticalArrangement = spacing) { theme(); DriveSettings(store) }
                }
            }
        } else {
            item { language() }
            item { theme() }
            item { LiveSettings(store) }
            item { DriveSettings(store) }
            item { sound() }
        }
        item {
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
    }
    if (license) {
        val text = remember { context.assets.open("granboard-app.txt").bufferedReader().use { it.readText() } }
        AlertDialog(onDismissRequest = { license = false }, title = { Title(tr(R.string.license)) },
            text = { Text(text, Modifier.verticalScroll(rememberScrollState())) },
            confirmButton = { TextButton({ license = false }) { Text(tr(R.string.close)) } })
    }
}
