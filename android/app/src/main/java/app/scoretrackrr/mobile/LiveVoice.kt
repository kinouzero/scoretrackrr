package app.scoretrackrr.mobile

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.Voice
import android.util.Log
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
import java.util.Locale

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
    val finished = after.optString("status") == "finished"
    val changed = players.filter { it.optString("score") != old[it.id] }
    val speaking = mutableListOf<String>()
    fun words(id: Int, vararg args: String) = label(id, args)
    if (undo) speaking += words(R.string.live_undo_done)
    if (!initial) changed.forEach { side ->
        val score = side.getString("score")
        speaking += if (after.optString("gameId") == "darts") {
            if (finished && side.optBoolean("winner") && score == "0") return@forEach
            if (score == "1") words(R.string.live_remaining_one, side.name)
            else words(R.string.live_remaining, side.name, score)
        } else side.name + ", " + score
    }
    if (finished) {
        val winners = players.filter { it.optBoolean("winner") }.map { it.name }.filter(String::isNotBlank)
        speaking += when (winners.size) {
            0 -> words(R.string.live_finished)
            1 -> words(R.string.live_winner, winners.first())
            else -> words(R.string.live_winners, winners.joinToString(", "))
        }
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

internal enum class SpeechStyle(val code: String, val label: Int, val rate: Float) {
    Natural("natural", R.string.speech_natural, 1f),
    Calm("calm", R.string.speech_calm, 0.93f),
    Upbeat("upbeat", R.string.speech_upbeat, 1.06f),
    Playful("playful", R.string.speech_playful, 1.02f);

    val supportsReactions get() = this != Natural

    fun delivery(message: String): String = when {
        message.isEmpty() || message.last() in ".!?…" -> message
        this == Upbeat -> "$message!"
        else -> "$message."
    }

    companion object {
        fun from(code: String?) = entries.firstOrNull { it.code == code } ?: Natural
    }
}

internal enum class VoiceProfile(val code: String, val label: Int) {
    Female("female", R.string.speech_female),
    Male("male", R.string.speech_male);

    companion object {
        fun from(code: String?) = entries.firstOrNull { it.code == code } ?: Female
    }
}

// Android has no standard gender field. Prefer explicit engine metadata to technical IDs.
private val profileToken = Regex("""(?:^|[^a-z])(female|male)(?=$|[^a-z])""", RegexOption.IGNORE_CASE)

private fun voiceProfile(locale: Locale, id: String, features: Set<String>): VoiceProfile? {
    for (metadata in listOf(features.joinToString(" "), locale.variant, id)) {
        val token = profileToken.find(metadata)?.groupValues?.get(1) ?: continue
        return VoiceProfile.from(token.lowercase(Locale.ROOT))
    }
    // Only recognize specific local voice packs, never infer a gender from a person's name.
    val tag = id.lowercase(Locale.ROOT)
    if (!tag.startsWith("${locale.language}-")) return null
    return when (tag) {
        "fr-fr-x-fra-local", "fr-fr-x-frc-local", "fr-fr-x-vlf-local",
        "en-us-x-iob-local", "en-us-x-iog-local", "en-us-x-sfg-local", "en-us-x-tpc-local", "en-us-x-tpf-local",
        "en-gb-x-fis-local", "en-gb-x-gba-local", "en-gb-x-gbc-local", "en-gb-x-gbg-local" -> VoiceProfile.Female
        "fr-fr-x-frb-local", "fr-fr-x-frd-local",
        "en-us-x-iol-local", "en-us-x-iom-local", "en-us-x-tpd-local",
        "en-gb-x-gbb-local", "en-gb-x-gbd-local", "en-gb-x-rjs-local" -> VoiceProfile.Male
        else -> null
    }
}

// Some engines put the region in the voice ID and report only a language in the locale.
private val canadianVoiceTag = Regex("""(?:^|[^a-z0-9])(?:fr|en)[-_](?:[a-z]{4}[-_])?ca(?:$|[^a-z0-9])""",
    RegexOption.IGNORE_CASE)

internal data class SpeechVoice(
    val id: String, val locale: Locale, val quality: Int, val network: Boolean, val installed: Boolean,
    val features: Set<String> = emptySet()
) {
    val profile = voiceProfile(locale, id, features)
    val usable = installed && !network && id.isNotBlank() &&
        locale.country != "CA" && !canadianVoiceTag.containsMatchIn(id)
}

internal fun localVoices(language: String, voices: List<SpeechVoice>): List<SpeechVoice> {
    val region = if (language == "fr") "FR" else "US"
    return voices.filter { it.locale.language == language && it.usable }
        .sortedWith(compareByDescending<SpeechVoice> { it.locale.country == region }
            .thenByDescending { it.quality }.thenBy { it.id })
}

internal fun List<SpeechVoice>.selectVoice(profile: VoiceProfile,
                                           activate: (SpeechVoice) -> Boolean = { true }): SpeechVoice? {
    val candidates = filter { it.usable }.sortedBy {
        when (it.profile) {
            profile -> 0
            null -> 1
            else -> 2
        }
    }
    val first = candidates.firstOrNull() ?: return null
    // Keep both buttons audibly distinct even if the engine does not label its voices.
    val shared = candidates.size > 1 && candidates.all { it.profile == first.profile }
    val choice = if (shared && (first.profile ?: VoiceProfile.Female) != profile) candidates[1] else first
    if (activate(choice)) return choice
    return candidates.firstOrNull { it != choice && activate(it) }
}

internal fun List<SpeechVoice>.voiceNotice(profile: VoiceProfile): Int? {
    val selected = selectVoice(profile) ?: return R.string.live_local_tts
    return when {
        size == 1 -> R.string.speech_only_voice
        selected.profile == null -> R.string.speech_unknown_profile
        selected.profile != profile -> R.string.speech_other_profile
        else -> null
    }
}

internal data class Announcement(val message: String, val voice: VoiceProfile, val style: SpeechStyle, val append: Boolean) {
    fun after(previous: Announcement?): Announcement =
        if (append && previous != null) copy(message = previous.message.asSentence() + " " + message, append = false)
        else this
}

/** Use only an installed voice. Do not send participant names to a network speech service. */
internal class LocalAnnouncer(context: Context, private val language: String, private val failed: () -> Unit) {
    var voices by mutableStateOf<List<SpeechVoice>?>(null)
        private set
    private var available = emptyMap<String, Voice>()
    private var closed = false
    private var queued: Announcement? = null
    private var synthesizer: TextToSpeech? = null

    init {
        synthesizer = try {
            TextToSpeech(context.applicationContext) { status ->
                Handler(Looper.getMainLooper()).post {
                    if (!closed) initialize(status)
                }
            }
        } catch (_: RuntimeException) {
            voices = emptyList()
            failed()
            null
        }
    }

    private fun initialize(status: Int) {
        val tts = synthesizer ?: return
        val installed = runCatching {
            if (status != TextToSpeech.SUCCESS) return@runCatching emptyList()
            val route = runCatching { tts.setAudioAttributes(gameAudioAttributes(AudioAttributes.CONTENT_TYPE_SPEECH)) }
            if (route.getOrNull() != TextToSpeech.SUCCESS)
                Log.w("Scoretrackrr", "Speech engine is using its default audio output.")
            available = tts.voices.orEmpty().associateBy(Voice::getName)
            localVoices(language, available.values.map {
                SpeechVoice(it.name, it.locale, it.quality, it.isNetworkConnectionRequired,
                    TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features.orEmpty(), it.features.orEmpty())
            })
        }.getOrDefault(emptyList())
        voices = installed
        if (installed.isEmpty()) failed() else queued?.let(::speak)
        queued = null
    }

    fun say(message: String, voice: VoiceProfile, style: SpeechStyle, append: Boolean = false) {
        if (closed || message.isBlank()) return
        val request = Announcement(message, voice, style, append)
        if (voices == null) queued = request.after(queued) else speak(request)
    }

    private fun speak(request: Announcement) {
        val tts = synthesizer ?: return
        val options = voices.orEmpty()
        if (options.isEmpty()) return
        val rejected = mutableSetOf<String>()
        val choice = options.selectVoice(request.voice) { candidate ->
            val voice = available.getValue(candidate.id)
            // A successful setVoice can still leave the engine on its default voice.
            runCatching {
                tts.voice == voice || (tts.setVoice(voice) == TextToSpeech.SUCCESS && tts.voice == voice)
            }.getOrDefault(false).also { if (!it) rejected.add(candidate.id) }
        }
        if (rejected.isNotEmpty()) voices = options.filterNot { it.id in rejected }
        if (choice == null) return failed()
        val mode = if (request.append) TextToSpeech.QUEUE_ADD else TextToSpeech.QUEUE_FLUSH
        val result = runCatching {
            if (tts.setSpeechRate(request.style.rate) != TextToSpeech.SUCCESS ||
                tts.voice != available.getValue(choice.id)) return@runCatching TextToSpeech.ERROR
            tts.speak(request.style.delivery(request.message), mode, null, "score")
        }.getOrNull()
        if (result != TextToSpeech.SUCCESS) failed()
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
