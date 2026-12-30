package app.scoretrackrr.mobile

import android.Manifest
import android.annotation.SuppressLint
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.unit.dp
import org.json.JSONObject
import java.text.NumberFormat
import java.util.Locale

internal enum class LiveOption(val key: String) {
    Speech("spokenScores"), Voice("voiceInput"), Lock("scoreNotification"), Screen("externalScores")
}

@Composable
internal fun LiveSettings(store: Engine) {
    val context = LocalContext.current
    val enabled = store.liveOptions
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed) store.setLiveOption(LiveOption.Lock, true)
        else store.message = R.string.live_permission
    }
    Panel {
        Section(LineIcons.Screen, tr(R.string.live_title))
        Toggle(tr(R.string.live_announcements), LiveOption.Speech in enabled) {
            store.setLiveOption(LiveOption.Speech, it)
        }
        if (LiveOption.Speech in enabled) VoiceSettings(store)
        Toggle(tr(R.string.live_voice), LiveOption.Voice in enabled, Build.VERSION.SDK_INT >= 31) {
            store.setLiveOption(LiveOption.Voice, it)
        }
        if (LiveOption.Voice in enabled || Build.VERSION.SDK_INT < 31) Muted(tr(R.string.live_voice_description))
        HorizontalDivider()
        Toggle(tr(R.string.live_notice), LiveOption.Lock in enabled) { on ->
            if (on && Build.VERSION.SDK_INT >= 33 &&
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                permission.launch(Manifest.permission.POST_NOTIFICATIONS)
            } else if (on && !context.getSystemService(NotificationManager::class.java).areNotificationsEnabled()) {
                store.message = R.string.live_permission
            } else store.setLiveOption(LiveOption.Lock, on)
        }
        Toggle(tr(R.string.live_external), LiveOption.Screen in enabled) { store.setLiveOption(LiveOption.Screen, it) }
        if (LiveOption.Screen in enabled) Muted(tr(R.string.live_audience))
    }
}

@Composable
private fun VoiceSettings(store: Engine) {
    val language = store.locale
    DisposableEffect(store, language) {
        store.live.previewing(true)
        onDispose { store.live.previewing(false) }
    }
    val voices = store.live.voices
    val profile = store.speechVoice
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        FieldLabel(tr(R.string.speech_voice))
        BoxWithConstraints {
            val columns = if (maxWidth < 220.dp * LocalDensity.current.fontScale) 1 else 2
            MatchGrid(VoiceProfile.entries, columns, sameHeight = true) { option ->
                MatchChoice(tr(option.label), profile == option, filled = true) {
                    store.preference("speechVoice", option.code)
                }
            }
        }
    }
    Choice(tr(R.string.speech_style), store.speechStyle.code, SpeechStyle.entries.map { it.code to tr(it.label) }) {
        store.preference("speechStyle", it)
    }
    if (store.speechStyle.supportsReactions) {
        Toggle(tr(R.string.speech_reactions), store.speechReactions, change = store::setReactions)
    }
    voices?.voiceNotice(profile)?.let { Muted(tr(it)) }
    var sample by remember(language, profile, store.speechStyle, store.speechReactions) {
        mutableStateOf(ScoreReaction.Maximum)
    }
    OutlineButton(tr(R.string.speech_preview), LineIcons.Play, enabled = !voices.isNullOrEmpty()) {
        store.live.preview(sample)
        sample = sample.nextSample()
    }
}

internal const val RESUME_GAME = "xyz.scoretrackrr.kinou.RESUME_GAME"

internal fun JSONObject.activeMatch(): JSONObject? {
    val matches = optJSONArray("matches") ?: return null
    val selected = optJSONObject("match")?.optString("id")
    var first: JSONObject? = null
    for (index in 0 until matches.length()) {
        val row = matches.optJSONObject(index) ?: continue
        if (row.optString("status") != "in_progress") continue
        if (selected == null || row.optString("id") == selected) return row
        if (first == null) first = row
    }
    return first
}

internal data class LiveScore(val id: String, val title: String, val totals: String, val deadline: Long)

internal fun JSONObject.notificationState(language: String): LiveScore? {
    val active = activeMatch() ?: return null
    val scores = active.optJSONArray("liveScores")
    val format = NumberFormat.getNumberInstance(Locale.forLanguageTag(language)).apply { isGroupingUsed = false }
    val totals = if (scores == null) "" else (0 until scores.length()).mapNotNull { i ->
        (scores.opt(i) as? Number)?.takeIf { it.toDouble().isFinite() }?.let { format.format(it) }
    }.joinToString("  ·  ", limit = 6, truncated = "…")
    return LiveScore(active.id, active.name, totals, active.optLong("liveDeadline"))
}

internal class LockScreenScore(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val channel = "live-score"
    private val notificationID = 601

    fun clear() {
        manager.cancel(notificationID)
    }

    @SuppressLint("MissingPermission") // Both Android 13 permission and channel state are checked at every update.
    fun publish(view: JSONObject, language: String): Boolean {
        val status = view.notificationState(language)
        if (status == null) {
            clear()
            return true
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            clear()
            return false
        }
        val resources = context.matchResources(language)
        val now = System.currentTimeMillis()
        val running = status.deadline > now
        manager.createNotificationChannel(NotificationChannel(channel,
            resources.getString(R.string.live_notice), NotificationManager.IMPORTANCE_LOW).apply {
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        })
        if (!manager.areNotificationsEnabled() ||
            manager.getNotificationChannel(channel)?.importance == NotificationManager.IMPORTANCE_NONE) return false
        // This surface can be read without unlocking, so keep names and profile photos out of it.
        val launch = Intent(context, MainActivity::class.java).setAction(RESUME_GAME)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntent.getActivity(context, 1, launch, PendingIntent.FLAG_IMMUTABLE)
        val card = Notification.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_monochrome)
            .setContentTitle(status.title)
            .setContentText(status.totals)
            .setCategory(Notification.CATEGORY_STATUS)
            .setContentIntent(pending)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setLocalOnly(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setShowWhen(running)
        if (running) {
            card.setWhen(status.deadline).setUsesChronometer(true).setChronometerCountDown(true)
                .setTimeoutAfter(status.deadline - now)
        } else card.setTimeoutAfter(12 * 60 * 60 * 1000L)
        manager.notify(notificationID, card.build())
        return true
    }
}

/** Separate optional device services from the scoring and persistence failure paths. */
internal class LiveFeatures(private val store: Engine) {
    private val app get() = store.getApplication<Application>()
    private val replies = AnnouncerReplies { app.assets.open("replies.json").bufferedReader().use { it.readText() } }
    private var speaker by mutableStateOf<LocalAnnouncer?>(null)
    private var previewing = false
    val voices get() = speaker?.voices
    private var language = ""
    private var muted = false
    private var card: LockScreenScore? = null

    private inline fun attempt(block: () -> Unit) {
        try { block() } catch (_: RuntimeException) { store.message = R.string.live_unavailable }
    }

    fun update() {
        val options = store.liveOptions
        attempt {
            if (LiveOption.Lock in options) {
                val notice = card ?: LockScreenScore(app).also { card = it }
                if (!notice.publish(store.view, store.locale)) store.message = R.string.live_permission
            } else {
                card?.clear()
                card = null
            }
        }
        updateSpeaker()
    }

    private fun updateSpeaker() = attempt {
        val needed = LiveOption.Speech in store.liveOptions && (store.current != null || previewing)
        if (!needed || language != store.locale) {
            speaker?.close()
            speaker = null
        }
        if (needed && speaker == null) {
            language = store.locale
            speaker = LocalAnnouncer(app, language) {
                if (!previewing || !voices.isNullOrEmpty()) store.message = R.string.live_local_tts
            }
        }
    }

    fun previewing(enabled: Boolean) {
        previewing = enabled
        if (!enabled) attempt { speaker?.stop() }
        updateSpeaker()
    }

    fun preview(sample: ScoreReaction) = attempt {
        val texts = app.matchResources(language)
        say(replies.preview(language, store.speechStyle, store.speechReactions, sample, texts::getString))
    }

    private fun say(message: String, append: Boolean = false) {
        speaker?.say(message, store.speechVoice, store.speechStyle, append)
    }

    fun muteSpeech(mute: Boolean) {
        muted = mute
        if (mute) attempt { speaker?.stop() }
    }

    fun expired() {
        if (!muted) attempt { say(app.matchResources(language).getString(R.string.live_timer)) }
    }

    fun announce(before: JSONObject?, op: String, action: String) {
        if (muted || speaker == null || op !in listOf("create", "rematch", "resume", "score", "board", "remote", "correct", "undo")) return
        val after = store.current ?: return
        if (after.optBoolean("suspense")) return
        attempt {
            val texts = app.matchResources(language)
            val lines = announcedLines(before, after, op == "undo" || action == "undo") { id, args ->
                texts.getString(id, *args)
            }
            val reaction = newReaction(before, after, op, action)
            val spoken = replies.message(language, store.speechStyle, store.speechReactions,
                lines, reaction, label = texts::getString)
            say(spoken, append = isHandoff(before, after))
        }
    }

    fun close() {
        attempt { speaker?.close() }
    }
}
