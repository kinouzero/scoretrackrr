package app.scoretrackrr.mobile

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource as tr
import kotlinx.coroutines.*

private fun ContentResolver.clip(uri: Uri): Pair<String, ByteArray> {
    val name = query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
        if (it.moveToFirst()) it.getString(0) else null
    } ?: error("No file name")
    return name.substringAfterLast('.', "") to requireNotNull(openInputStream(uri)).use { it.readBounded(SoundPacks.CLIP) }
}

@Composable
internal fun PackSettings(store: Engine, close: () -> Unit) {
    val resolver = LocalContext.current.contentResolver
    val library = store.packs
    val scope = rememberCoroutineScope()
    val games = sortedByName(store.view, "games", store.view.optJSONObject("dartsPractice"))
    var game by rememberSaveable { mutableStateOf("darts") }
    var cue by rememberSaveable { mutableStateOf("single") }
    var selected by remember(game) { mutableStateOf(store.selectedPack(game)) }
    var packs by remember { mutableStateOf(emptyList<SoundPack>()) }
    var working by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val active = packs.find { it.id == selected }
    val name = tr(R.string.pack_mine) + " · " + (games.find { it.id == game }?.name ?: game)

    BackHandler { if (!working) close() }
    DisposableEffect(game) { onDispose { store.stopDartSound() } }
    LaunchedEffect(library) { packs = withContext(Dispatchers.IO) { library.list() } }

    fun select(key: String) {
        selected = key
        store.selectPack(game, key)
    }

    fun update(operation: () -> SoundPack?) {
        if (working) return
        working = true
        store.stopDartSound()
        scope.launch {
            try {
                val (pack, items) = withContext(Dispatchers.IO) { operation() to library.list() }
                packs = items
                select(pack?.id.orEmpty())
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                failed = true
            } finally {
                working = false
            }
        }
    }

    val zip = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) update { requireNotNull(resolver.openInputStream(uri)).use(library::importArchive) }
    }
    val audio = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { files ->
        if (files.isNotEmpty()) update {
            require(files.size <= 3)
            library.replace(cue, files.map(resolver::clip), active, name)
        }
    }
    Page {
        item { OutlineButton(tr(R.string.back), LineIcons.ArrowLeft, enabled = !working, onClick = close) }
        if (working) item { LinearProgressIndicator() }
        else item {
            Panel {
                Section(LineIcons.Audio, tr(R.string.pack_settings))
                Choice(tr(R.string.pack_game), game, games.map { it.id to it.name }) { game = it }
                Choice(tr(R.string.pack_label), selected, listOf(
                    "" to tr(R.string.pack_default), "classic" to tr(R.string.sound_classic),
                    "fun" to tr(R.string.pack_fun), "arcade" to tr(R.string.sound_arcade)
                ) + packs.map { it.id to it.name }, ::select)
                HorizontalDivider()
                Choice(tr(R.string.pack_event), cue, sitcomSounds.map { (id, label) ->
                    id to tr(label) + (active?.events?.get(id)?.let { " · ${it.size}" } ?: "")
                }) { cue = it }
                OutlineButton(tr(R.string.preview_sitcom), LineIcons.Play,
                    enabled = store.sound && !store.silent && store.volume > 0) { store.playDartSound(cue, game) }
                OutlineButton(tr(if (active == null) R.string.pack_create else R.string.pack_replace), LineIcons.Plus) {
                    audio.launch(arrayOf("audio/*", "application/ogg"))
                }
                Muted(tr(R.string.pack_limit))
                HorizontalDivider()
                OutlineButton(tr(R.string.pack_import), LineIcons.Download) {
                    zip.launch(arrayOf("application/zip", "application/x-zip-compressed"))
                }
                if (active != null) OutlineButton(tr(R.string.pack_delete), LineIcons.Trash) { deleting = true }
                Muted(tr(R.string.pack_rights))
            }
        }
    }
    if (failed) AlertDialog(onDismissRequest = { failed = false },
        text = { Text(tr(R.string.pack_failed)) },
        confirmButton = { TextButton({ failed = false }) { Text(tr(R.string.close)) } })
    if (deleting && active != null) AlertDialog(onDismissRequest = { deleting = false },
        title = { Text(tr(R.string.pack_delete)) }, text = { Text(tr(R.string.pack_delete_confirm)) },
        dismissButton = { TextButton({ deleting = false }) { Text(tr(R.string.cancel)) } },
        confirmButton = { TextButton({
            deleting = false
            update {
                library.remove(active)
                store.forgetPack(active.id)
                null
            }
        }) { Text(tr(R.string.delete)) } })
}
