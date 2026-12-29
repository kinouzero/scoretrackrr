package app.scoretrackrr.mobile

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.Voice
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.RequiresApi
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource as tr
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.delay
import org.json.JSONObject

internal fun JSONObject.firstCheckout(): List<String> {
    val route = optJSONArray("checkouts")?.optJSONArray(0) ?: return emptyList()
    return List(route.length()) { route.getString(it) }
}

internal fun announcedLines(before: JSONObject?, after: JSONObject, undo: Boolean,
                            label: (Int, Array<out String>) -> String): List<String> {
    val initial = before == null || before.id != after.id
    if (!initial && before.optString("entryRevision") == after.optString("entryRevision") &&
        before.optString("revision") == after.optString("revision")) return emptyList()
    val players = after.list("players")
    val old = before?.list("players")?.associate { it.id to it.optString("score") }.orEmpty()
    val changed = players.filter { it.optString("score") != old[it.id] }
    val speaking = mutableListOf<String>()
    fun words(id: Int, vararg args: String) = label(id, args)
    if (undo) speaking += words(R.string.live_undo_done)
    if (!initial) changed.forEach { side ->
        speaking += if (after.optString("gameId") == "darts") {
            words(R.string.live_remaining, side.name, side.getString("score"))
        } else side.name + ", " + side.getString("score")
    }
    if (after.optString("status") == "finished") {
        val winners = players.filter { it.optBoolean("winner") }.joinToString(", ") { it.name }
        speaking += if (winners.isBlank()) words(R.string.live_finished) else words(R.string.live_winner, winners)
    } else if (after.optString("pendingOwner").isBlank()) {
        val active = players.firstOrNull { it.optBoolean("active") }
        val former = before?.list("players")?.firstOrNull { it.optBoolean("active") }
        if (active != null && (initial || former?.id != active.id ||
                active.optString("member") != former.optString("member") ||
                before.optString("pendingOwner").isNotBlank())) {
            speaking += words(R.string.live_turn, active.optString("member").ifBlank { active.name })
        }
        val checkout = after.firstCheckout()
        if (checkout.isNotEmpty()) speaking += words(R.string.live_checkout, checkout.joinToString(", ") {
            when {
                it == "DB" -> words(R.string.live_dbl_bull)
                it == "SB" -> words(R.string.live_bull)
                it.startsWith("T") -> words(R.string.live_triple, it.drop(1))
                it.startsWith("D") -> words(R.string.live_double, it.drop(1))
                else -> it
            }
        })
    }
    return speaking
}

/** Use only an installed voice. Do not send participant names to a network speech service. */
internal class LocalAnnouncer(context: Context, private val language: String, private val failed: () -> Unit) {
    private var ready = false
    private var closed = false
    private var queued: String? = null
    private var synthesizer: TextToSpeech? = null

    init {
        synthesizer = try {
            TextToSpeech(context.applicationContext) { status ->
                Handler(Looper.getMainLooper()).post {
                    if (!closed) initialize(status)
                }
            }
        } catch (_: RuntimeException) { failed(); null }
    }

    private fun initialize(status: Int) {
        val tts = synthesizer ?: return
        ready = runCatching {
            val voice = tts.voices?.filter { it.locale.language == language && !it.isNetworkConnectionRequired &&
                TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features }?.maxByOrNull(Voice::getQuality)
            status == TextToSpeech.SUCCESS && voice != null && tts.setVoice(voice) == TextToSpeech.SUCCESS
        }.getOrDefault(false)
        if (!ready) failed() else queued?.let(::say)
        queued = null
    }

    fun say(message: String) {
        if (closed || message.isBlank()) return
        if (!ready) { queued = message; return }
        if (synthesizer?.speak(message, TextToSpeech.QUEUE_FLUSH, null, "score") == TextToSpeech.ERROR) failed()
    }

    fun stop() {
        queued = null
        synthesizer?.stop()
    }

    fun close() {
        closed = true
        stop()
        synthesizer?.shutdown()
    }
}

@RequiresApi(31)
private fun listen(context: Context, language: String, result: (String?) -> Unit): SpeechRecognizer {
    val listener = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
    try {
        listener.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) = Unit
            override fun onBeginningOfSpeech() = Unit
            override fun onRmsChanged(rmsdB: Float) = Unit
            override fun onBufferReceived(buffer: ByteArray?) = Unit
            override fun onEndOfSpeech() = Unit
            override fun onError(error: Int) = result(null)
            override fun onResults(results: Bundle?) {
                result(results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull())
            }
            override fun onPartialResults(partialResults: Bundle?) = Unit
            override fun onEvent(eventType: Int, params: Bundle?) = Unit
        })
        listener.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, if (language == "fr") "fr-FR" else "en-US")
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        })
    } catch (e: RuntimeException) {
        listener.destroy()
        throw e
    }
    return listener
}

@Composable
internal fun VoiceButton(store: Engine, match: JSONObject, usingBoard: Boolean) {
    if (LiveOption.Voice !in store.liveOptions) return
    val current = remember(match, usingBoard) { match.remoteMatch(usingBoard) }
    if (!current.interactive) return
    val context = LocalContext.current
    var recording by remember(current) { mutableStateOf(false) }
    var candidate by remember(current) { mutableStateOf<RemoteInput?>(null) }
    var permissionFor by remember { mutableStateOf<RemoteMatch?>(null) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (!allowed) store.message = R.string.live_voice_permission
        else if (permissionFor == current) recording = true
        permissionFor = null
    }
    FilledTonalIconButton(onClick = {
        val available = Build.VERSION.SDK_INT >= 31 &&
            runCatching { SpeechRecognizer.isOnDeviceRecognitionAvailable(context) }.getOrDefault(false)
        when {
            !available -> store.message = R.string.live_voice_unavailable
            context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED ->
                recording = true
            else -> {
                permissionFor = current
                permission.launch(Manifest.permission.RECORD_AUDIO)
            }
        }
    }, shape = controlShape, enabled = !store.busy) {
        Icon(painterResource(R.drawable.ic_voice), tr(R.string.live_microphone))
    }
    if (recording) {
        val lifecycle = LocalLifecycleOwner.current.lifecycle
        DisposableEffect(current, store.locale, lifecycle) {
            var active = true
            store.live.muteSpeech(true)
            val observer = LifecycleEventObserver { _, event ->
                if (event == Lifecycle.Event.ON_STOP) recording = false
            }
            lifecycle.addObserver(observer)
            val recognizer = try {
                if (Build.VERSION.SDK_INT < 31) null else listen(context, store.locale) { text ->
                    if (active && recording) {
                        recording = false
                        candidate = text?.let(current::parseVoice)
                        if (candidate == null) store.message =
                            if (text == null) R.string.live_voice_failed else R.string.live_ambiguous
                    }
                }
            } catch (_: RuntimeException) {
                recording = false
                store.message = R.string.live_voice_unavailable
                null
            }
            onDispose {
                active = false
                store.live.muteSpeech(false)
                lifecycle.removeObserver(observer)
                recognizer?.cancel()
                recognizer?.destroy()
            }
        }
        LaunchedEffect(current) {
            delay(12_000)
            recording = false
            store.message = R.string.live_voice_failed
        }
        AlertDialog(onDismissRequest = { recording = false },
            title = { Title(tr(R.string.live_listening)) },
            text = { Text(tr(R.string.live_example)) },
            confirmButton = { TextButton({ recording = false }) { Text(tr(R.string.cancel)) } })
    }
    candidate?.let { command ->
        val summary = when (command.action) {
            "next" -> tr(R.string.live_next)
            "undo" -> tr(R.string.live_undo)
            else -> tr(R.string.live_score, current.player(command) ?: current.title, command.points ?: 0)
        }
        AlertDialog(onDismissRequest = { candidate = null }, title = { Title(tr(R.string.live_approve)) },
            text = { Text(summary) },
            confirmButton = {
                Button({
                    candidate = null
                    store.remote(current, command)
                }, enabled = !store.busy) { Text(tr(R.string.confirm)) }
            }, dismissButton = { TextButton({ candidate = null }) { Text(tr(R.string.cancel)) } })
    }
}
