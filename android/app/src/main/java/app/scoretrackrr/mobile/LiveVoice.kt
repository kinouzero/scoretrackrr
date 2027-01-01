package app.scoretrackrr.mobile

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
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
            store.stopDartSound()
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
