package app.scoretrackrr.mobile

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.MediaPlayer
import java.io.File
import android.media.ToneGenerator
import kotlinx.coroutines.*
import org.json.JSONObject
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin
import kotlin.random.Random

internal enum class DartSoundStyle(val code: String, val label: Int) {
    Classic("classic", R.string.sound_classic),
    Arcade("arcade", R.string.sound_arcade),
    Percussion("percussion", R.string.sound_percussion),
    Crystal("crystal", R.string.sound_crystal),
    Sitcom("sitcom", R.string.sound_sitcom);

    fun cues(enabled: Boolean, response: JSONObject): List<String> {
        if (!enabled) return emptyList()
        val sound = response.opt("sound") as? String
        if (this != Sitcom) return listOfNotNull(sound)
        val audienceSound = response.opt("audienceSound") as? String
        val impact = audienceSound?.takeIf { it in sitcomSounds } ?: sound
        if (!response.optBoolean("turnChanged")) return listOfNotNull(impact)
        // A manual score can end the turn in the same response as the last hit.
        return listOfNotNull(impact?.takeUnless { it == "next" || it == "turn" }, "turn")
    }

    companion object {
        fun forPack(key: String, fallback: DartSoundStyle) =
            if (key == "fun") Sitcom else entries.firstOrNull { it.code == key } ?: fallback

        fun from(code: String?) = entries.firstOrNull { it.code == code } ?: Classic
    }
}

private const val rate = 24_000
private const val pulseMs = 140
private const val pulse = rate * pulseMs / 1000

// Keep preview labels and the allowed asset names in one place.
internal val sitcomSounds = mapOf(
    "single" to R.string.lab_single,
    "double" to R.string.lab_double,
    "triple" to R.string.lab_triple,
    "bull" to R.string.sound_bull,
    "doubleBull" to R.string.diag_double_bull,
    "high" to R.string.sound_high,
    "maximum" to R.string.sound_maximum,
    "miss" to R.string.sound_miss,
    "bust" to R.string.sound_bust,
    "turn" to R.string.sound_turn,
    "legWin" to R.string.sound_leg_win,
    "win" to R.string.sound_win
)

private val quoteVariants = 1..3

// Each cue has its own shuffled cycle. A new cycle must start with a different clip.
internal class QuoteRotation(private val random: Random = Random.Default, count: Int = 3) {
    private val variants = 1..count
    private var order = variants.shuffled(random)
    private var index = 0
    val current get() = order[index]

    fun advance() {
        if (++index == order.size) {
            val first = (variants - order.last()).randomOrNull(random) ?: 1
            order = listOf(first) + (variants - first).shuffled(random)
            index = 0
        }
    }
}

// These bundled clips have a fixed 44-byte WAV header and mono PCM16 samples.
internal fun sitcomSamples(cue: String, variant: Int = 1, open: (String) -> InputStream): ShortArray? {
    if (cue !in sitcomSounds || variant !in quoteVariants) return null
    val name = if (variant == 1) cue else "$cue-$variant"
    val header = 44
    val bytes = try {
        open("sitcom/$name.wav").use { it.readBounded(header + rate * Short.SIZE_BYTES * 10) }
    } catch (_: IOException) {
        return null
    } catch (_: IllegalArgumentException) {
        return null
    }
    if (bytes.size <= header || bytes.size % Short.SIZE_BYTES != 0) return null
    val data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
    if (String(bytes, 0, 4, Charsets.US_ASCII) != "RIFF" || data.getInt(4) != bytes.size - 8 ||
        String(bytes, 8, 8, Charsets.US_ASCII) != "WAVEfmt " || data.getInt(16) != 16 ||
        data.getShort(20).toInt() != 1 || data.getShort(22).toInt() != 1 || data.getInt(24) != rate ||
        data.getShort(34).toInt() != 16 || String(bytes, 36, 4, Charsets.US_ASCII) != "data" ||
        data.getInt(40) != bytes.size - header) return null
    data.position(header)
    val pcm = data.asShortBuffer()
    return ShortArray(pcm.remaining()).also { pcm.get(it) }
}

// Keep the original Android tones for Classic, including the single beep when a turn ends.
private enum class Impact(val tones: IntArray, vararg val frequencies: Int) {
    Single(intArrayOf(ToneGenerator.TONE_PROP_BEEP), 530),
    Double(IntArray(2) { ToneGenerator.TONE_PROP_BEEP }, 530, 660),
    Triple(IntArray(3) { ToneGenerator.TONE_PROP_BEEP }, 530, 660, 840),
    Bull(intArrayOf(ToneGenerator.TONE_PROP_ACK), 1120),
    DoubleBull(IntArray(2) { ToneGenerator.TONE_PROP_ACK }, 1120, 1490),
    High(intArrayOf(ToneGenerator.TONE_PROP_ACK), 620, 920, 1340),
    Maximum(intArrayOf(ToneGenerator.TONE_PROP_ACK), 700, 1050, 1400, 1750),
    Next(intArrayOf(ToneGenerator.TONE_PROP_BEEP), 780, 480),
    Miss(intArrayOf(ToneGenerator.TONE_PROP_NACK), 260),
    Bust(intArrayOf(ToneGenerator.TONE_SUP_ERROR), 190),
    LegWin(intArrayOf(ToneGenerator.TONE_PROP_PROMPT, ToneGenerator.TONE_PROP_ACK), 720, 1080),
    Win(intArrayOf(ToneGenerator.TONE_PROP_PROMPT, ToneGenerator.TONE_PROP_ACK, ToneGenerator.TONE_PROP_ACK), 720, 1080, 1440),
    Alarm(IntArray(3) { ToneGenerator.TONE_PROP_PROMPT });

    companion object {
        fun from(cue: String) = entries.firstOrNull { it.name.equals(cue, ignoreCase = true) } ?: Single
    }
}

internal fun dartSamples(style: DartSoundStyle, cue: String, variant: Int = 1, synthesizeClassic: Boolean = false): ShortArray? {
    val hit = Impact.from(cue)
    if ((!synthesizeClassic && style == DartSoundStyle.Classic) || style == DartSoundStyle.Sitcom || hit == Impact.Alarm) return null
    val pitch = when (variant) { 2 -> 1.12; 3 -> 0.88; else -> 1.0 }
    val tail = when {
        hit == Impact.Bust -> 490
        hit == Impact.Miss -> 180
        style == DartSoundStyle.Crystal -> 400
        else -> 132
    }
    val pcm = ShortArray((hit.frequencies.size - 1) * pulse + rate * tail / 1000)
    var noise = 17
    hit.frequencies.forEachIndexed { index, hz ->
        val start = index * pulse
        val length = if (index == hit.frequencies.lastIndex) pcm.size - start else pulse
        for (frame in 0 until length) {
            val t = frame.toDouble() / rate
            val progress = frame.toDouble() / length
            val bend = if (hit == Impact.Bust || hit == Impact.Miss) 1 - 0.35 * progress else 1.0
            val angle = 2 * PI * t * hz * bend * pitch
            val wave = when (style) {
                DartSoundStyle.Arcade -> {
                    val phase = angle + 0.22 * sin(2 * PI * 34 * t)
                    (sin(phase) + 0.28 * sin(phase * 3) + 0.16 * sin(phase * 5)) * (1 - progress)
                }
                DartSoundStyle.Percussion -> {
                    noise = noise * 1664525 + 1013904223
                    val click = noise.toDouble() / Int.MAX_VALUE * exp(-95 * t)
                    val drum = sin(angle * 0.35 + 8 * (1 - exp(-80 * t)))
                    (drum + 0.55 * click) * exp(-4 * progress)
                }
                DartSoundStyle.Crystal -> (sin(angle) + 0.48 * sin(angle * 2.71) * exp(-24 * t)) * exp(-4 * progress)
                DartSoundStyle.Classic -> sin(angle) * (1 - progress)
                DartSoundStyle.Sitcom -> error("This style does not synthesize samples")
            }
            val envelope = minOf(1.0, frame / 36.0, (length - frame - 1) / 96.0)
            pcm[start + frame] = (wave * envelope * 14_000).toInt().toShort()
        }
    }
    return pcm
}

// Route all sound packs through the game output.
internal fun gameAudioAttributes(contentType: Int): AudioAttributes =
    AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(contentType).build()

// Match the handoff to the actual clip length, including a manual score's last dart.
internal suspend fun awaitSitcomTurn(impact: Job?): Boolean {
    impact?.join()
    return impact?.isCancelled != true
}

internal class DartsTones(private val store: Engine, private val open: (String) -> InputStream) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val rotations = mutableMapOf<String, QuoteRotation>()
    private var lastSelection = ""
    private var lastEvents: Map<String, List<String>>? = null
    private var generatorVolume = -1
    private val clips = mutableMapOf<Pair<String, Int>, ShortArray>()
    private var playback: Job? = null
    private var turnPlayback: Job? = null
    private var generator: ToneGenerator? = null

    private suspend fun nextQuote(cue: String, variant: Int): ShortArray? {
        val key = cue to variant
        return clips[key] ?: withContext(Dispatchers.IO) {
            sitcomSamples(cue, variant, open)
        }?.also { clips[key] = it }
    }

    fun play(default: DartSoundStyle, sound: String, key: String) {
        val turn = (key.isNotEmpty() || default == DartSoundStyle.Sitcom) && sound == "turn"
        val volume = store.volume
        val selected = DartSoundStyle.forPack(key, default)
        val impact = playback
        val previous = if (turn) turnPlayback else impact
        turnPlayback?.cancel()
        if (!turn) {
            impact?.cancel()
            generator?.stopTone()
        }
        val job = scope.launch {
            previous?.join()
            if (turn && !awaitSitcomTurn(impact)) return@launch
            val hit = Impact.from(if (sound == "turn") "next" else sound)
            val pack = if (key.length == 36) withContext(Dispatchers.IO) { store.packs.pack(key) } else null
            val files = pack?.events?.get(sound).orEmpty()
            val selection = key.ifEmpty { selected.code }
            if (lastSelection != selection || lastEvents != pack?.events) {
                rotations.clear()
                lastSelection = selection
                lastEvents = pack?.events
            }
            val rotation = rotations.getOrPut(sound) { QuoteRotation(count = if (files.isEmpty()) 3 else files.size) }
            val take = rotation.current
            val level = if (turn) volume * 0.6f else volume
            if (pack != null && files.isNotEmpty()) {
                val file = File(store.packs.folder(pack.id), files[take - 1])
                if (playImport(file, level) { rotation.advance() }) return@launch
            }
            val samples = when {
                hit == Impact.Alarm -> null
                selected == DartSoundStyle.Sitcom -> nextQuote(sound, take)
                else -> withContext(Dispatchers.Default) { dartSamples(selected, hit.name, take, key.isNotEmpty()) }
            }
            if (turn && playback !== impact) return@launch
            rotation.advance()
            if (samples != null && playSamples(samples, rate, level)) return@launch
            val percent = (75 * level).toInt()
            if (generatorVolume != percent) {
                generator?.release()
                generator = null
                generatorVolume = percent
            }
            val speaker = generator ?: runCatching { ToneGenerator(AudioManager.STREAM_MUSIC, percent) }
                .getOrNull()?.also { generator = it } ?: return@launch
            val duration = if (hit == Impact.Bust) 490 else 95
            hit.tones.forEachIndexed { index, tone ->
                if (index > 0) delay(pulseMs.toLong())
                speaker.startTone(tone, duration)
            }
            if (selected == DartSoundStyle.Sitcom) delay(duration.toLong())
        }
        if (turn) turnPlayback = job else playback = job
    }

    fun stop() {
        playback?.cancel()
        playback = null
        turnPlayback?.cancel()
        turnPlayback = null
        generator?.stopTone()
    }

    fun close() {
        scope.cancel()
        generator?.release()
        generator = null
    }
}

private suspend fun playSamples(samples: ShortArray, sampleRate: Int, volume: Float): Boolean {
    var track: AudioTrack? = null
    try {
        track = AudioTrack.Builder()
            .setAudioAttributes(gameAudioAttributes(AudioAttributes.CONTENT_TYPE_SONIFICATION))
            .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(sampleRate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(samples.size * Short.SIZE_BYTES)
            .build()
        if (track.write(samples, 0, samples.size) != samples.size) return false
        track.setVolume(volume)
        track.play()
        delay(samples.size * 1000L / sampleRate + 80)
        return true
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: RuntimeException) {
        // Some devices cannot allocate a static track. Use the original system output.
        return false
    } finally {
        track?.release()
    }
}

private suspend fun playImport(file: File, volume: Float, started: () -> Unit): Boolean {
    val player = runCatching { MediaPlayer() }.getOrNull() ?: return false
    return try {
        withContext(Dispatchers.IO) {
            player.setAudioAttributes(gameAudioAttributes(AudioAttributes.CONTENT_TYPE_SONIFICATION))
            player.setDataSource(file.path)
            player.prepare()
        }
        player.setVolume(volume, volume)
        player.start()
        started()
        delay(player.duration.toLong().coerceIn(1, 10000) + 60)
        true
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        false
    } finally {
        player.release()
    }
}
