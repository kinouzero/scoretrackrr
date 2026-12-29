package app.scoretrackrr.mobile

import android.app.Application
import android.content.Context
import androidx.core.content.edit
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.FunctionBinding
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.attribute.BasicFileAttributes
import java.util.UUID

internal const val LIMIT = 20 * 1024 * 1024
// The private envelope embeds an escaped copy of the portable JSON.
private const val LIBRARY_LIMIT = 24 * 1024 * 1024
internal fun JSONObject.list(key: String) = optJSONArray(key)?.let { data ->
    List(data.length()) { data.getJSONObject(it) }
}.orEmpty()
internal fun JSONObject.strings(key: String) = optJSONArray(key)?.let { data ->
    List(data.length()) { data.getString(it) }
}.orEmpty()
internal val JSONObject.id: String get() = getString("id")
internal val JSONObject.name: String get() = getString("name")
internal fun payload(vararg entries: Pair<String, Any?>) = JSONObject().apply {
    entries.forEach { (key, value) ->
        put(key, when (value) {
            is List<*> -> JSONArray(value)
            is Map<*, *> -> JSONObject(value)
            else -> value
        })
    }
}

internal fun migratedSetups(migration: JSONObject?): Map<String, JSONObject> {
    val setups = migration?.optJSONObject("setups") ?: return emptyMap()
    val orders = migration.optJSONObject("orders")
    return buildMap {
        for (id in setups.keys()) {
            val options = setups.optJSONObject(id) ?: continue
            orders?.optJSONArray(id)?.let { options.put("order", it) }
            put(id, options)
        }
    }
}

// Save on the same volume. Keep the last validated copy and never rotate corrupt bytes into it.
internal class LocalStore(private val directory: File, private val beforeRecovery: () -> Unit = {}) {
    private val current = directory.resolve("library.json")
    private val previous = directory.resolve("library.previous")
    private val pending = directory.resolve("library.pending")
    private var validated: File? = null

    // A missing file is the only safe reason to treat a save slot as unused.
    private fun File.hasSave(): Boolean = try {
        val attributes = Files.readAttributes(toPath(), BasicFileAttributes::class.java, NOFOLLOW_LINKS)
        check(attributes.isRegularFile) { "Invalid local save path" }
        true
    } catch (_: NoSuchFileException) {
        false
    }

    // Both storage formats rotate the old file before promoting the pending write.
    private fun candidates(main: File, backup: File, draft: File) = if (main.hasSave()) {
        listOf(main) + listOf(backup, draft).filter { it.hasSave() }
    } else listOf(draft, backup).filter { it.hasSave() }

    suspend fun restore(init: suspend (String?) -> JSONObject): Pair<JSONObject, Boolean> {
        suspend fun load(file: File): JSONObject? {
            if (file.length() !in 1L..LIBRARY_LIMIT.toLong()) return null
            val data = try {
                java.io.InputStreamReader(file.inputStream(), Charsets.UTF_8.newDecoder()).use { it.readText() }
            } catch (_: java.io.IOException) { return null }
            val result = init(data)
            if (!result.optBoolean("ok")) return null
            validated = file
            return result
        }

        validated = null
        val native = candidates(current, previous, pending)
        if (current in native) load(current)?.let { return it to false }

        // A recovered library is not a local edit of the last synchronized file.
        beforeRecovery()
        val legacy = directory.resolve("scoretrackrr-recovery.json")
        val remaining = if (current in native || previous in native) native - current else
            native + candidates(legacy, directory.resolve("scoretrackrr-recovery.previous"),
                directory.resolve("scoretrackrr-recovery.pending"))
        if (native.isEmpty() && remaining.isEmpty()) return init(null) to false
        for ((i, file) in remaining.withIndex()) {
            load(file)?.let { return it to (file != legacy || i > 0) }
        }
        error("No valid local library")
    }

    fun save(state: String) {
        val data = state.toByteArray()
        require(data.size in 1..LIBRARY_LIMIT)
        val rotate = current.hasSave()
        if (pending.hasSave()) {
            // Recover an interrupted first save before using the staging path again.
            val safe = if (validated == pending) previous else directory.resolve("interrupted-${UUID.randomUUID()}")
            Files.move(pending.toPath(), safe.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
            if (validated == pending) validated = safe
        }
        pending.outputStream().use { out -> out.write(data); out.fd.sync() }
        if (rotate) {
            val safe = if (validated == current) previous else directory.resolve("unreadable-${UUID.randomUUID()}")
            Files.move(current.toPath(), safe.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
            validated = safe
        }
        Files.move(pending.toPath(), current.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
        validated = current
    }
}

// This cache belongs to one serialized worker. Preserve published snapshots
// so Compose and the previous command still see the values they received.
internal class ScorecardCache {
    private var lastView: JSONObject? = null
    var base = 0
        private set

    fun applyTo(response: JSONObject): JSONObject {
        val patch = response.optJSONObject("patch")
        if (patch != null) {
            val previous = checkNotNull(lastView)
            check(response.getInt("base") == base + 1)
            val updated = JSONObject()
            for (key in previous.keys()) updated.put(key, previous.get(key))
            updated.put("match", patch.getJSONObject("match"))
            patch.optJSONArray("matches")?.let { updated.put("matches", it) }
            patch.optJSONArray("competitions")?.let { updated.put("competitions", it) }
            response.put("view", updated)
        }
        response.optJSONObject("view")?.let {
            lastView = it
            base = response.optInt("base")
        }
        return response
    }
}

// Reserve a tap before suspending on the scoring lock. Consecutive physical darts
// must still queue in order, even while a preview or another dart is in progress.
internal class PendingCommands(private val scope: CoroutineScope) {
    private var count by mutableIntStateOf(0)
    val busy get() = count != 0

    fun submit(fromBoard: Boolean, action: suspend () -> Unit) {
        if (busy && !fromBoard) return
        count++
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            try { action() } finally { count-- }
        }
    }
}

internal class Engine(application: Application, private val session: SavedStateHandle) : AndroidViewModel(application) {
    private val prefs by lazy { application.getSharedPreferences("preferences", Context.MODE_PRIVATE) }
    val drafts by lazy { ScoreDrafts(application.getSharedPreferences("score-drafts", Context.MODE_PRIVATE)) }
    private val store by lazy { LocalStore(application.filesDir) { drive.pauseForRecovery() } }
    private val lock = Mutex()
    private val worker = Dispatchers.IO.limitedParallelism(1)
    private var js: QuickJs? = null
    private var input = ""
    private var scorecards = ScorecardCache()
    var language by mutableStateOf("")
        private set
    var theme by mutableStateOf("")
        private set
    var accent by mutableStateOf("blue")
        private set
    var gameTheme by mutableStateOf("standard")
        private set
    var haptics by mutableStateOf(true)
        private set
    val feedback = MutableSharedFlow<Feedback>(extraBufferCapacity = 1)
    var sound by mutableStateOf(true)
        private set
    var liveOptions by mutableStateOf(LiveOption.entries.filter { prefs.getBoolean(it.key, false) }.toSet())
        private set
    val live = LiveFeatures(this)
    private val commands = PendingCommands(viewModelScope)
    private var loading by mutableStateOf(false)
    val busy get() = loading || commands.busy
    var failed by mutableStateOf(false)
        private set
    var view by mutableStateOf(JSONObject())
        private set
    var message by mutableIntStateOf(0)
    var error by mutableStateOf("")
    val locale: String get() = language.ifEmpty {
        if (getApplication<Application>().resources.configuration.locales[0].language == "fr") "fr" else "en"
    }
    val current get() = view.optJSONObject("match")
    val board = GranBoard(application) { id, frame ->
        run("board", "id" to id, "frame" to frame)
    }
    private val tones = DartsTones()
    private var draft: AvatarDraft? = null
    val drive by lazy { DriveSession(application, prefs, viewModelScope, this) }

    init { start() }

    fun avatarDraft(key: String, row: JSONObject): AvatarDraft {
        draft?.let { if (it.key == key) return it else it.cancel() }
        return AvatarDraft(key, viewModelScope, row.optString("avatar", "initials"), row.optString("photo"))
            .also { draft = it }
    }

    fun releaseAvatar(current: AvatarDraft) {
        if (draft === current) {
            current.cancel()
            draft = null
        }
    }

    private fun present(updated: JSONObject) {
        view = updated
        current?.let(drafts::expire)
        // Keep only navigation state in Android's saved bundle. Scores come from disk.
        session["openMatch"] = current?.id
        live.update()
    }

    fun setLiveOption(option: LiveOption, enabled: Boolean) {
        prefs.edit { putBoolean(option.key, enabled) }
        liveOptions = if (enabled) liveOptions + option else liveOptions - option
        live.update()
    }

    private fun remoteCurrent(): RemoteMatch? = current?.takeIf {
        it.optString("status") in listOf("in_progress", "finished")
    }?.let { it.remoteMatch(board.session?.matchId == it.id) }

    fun remote(expected: RemoteMatch, input: RemoteInput) {
        if (busy || failed || remoteCurrent() != expected || !expected.accepts(input)) {
            message = R.string.live_stale
            return
        }
        if (input.action == "next" && board.session?.matchId == expected.id) board.advancedOnScreen()
        run("remote", "id" to expected.id, "entryRevision" to expected.entry, "revision" to expected.revision,
            "action" to input.action, "points" to input.points, "owner" to input.owner)
    }

    fun preference(key: String, value: String) {
        prefs.edit { putString(key, value) }
        when (key) {
            "language" -> {
                language = value
                run("view", "matchId" to current?.id)
            }
            "theme" -> theme = value
            "accent" -> accent = value
            "gameTheme" -> gameTheme = value
        }
    }

    fun toggleHaptics() {
        haptics = !haptics
        prefs.edit { putBoolean("haptics", haptics) }
    }

    fun configuration(game: String): JSONObject = runCatching {
        JSONObject(prefs.getString("setup.$game", "{}") ?: "{}")
    }.getOrDefault(JSONObject())

    fun clearOptions(game: String) {
        prefs.edit { remove("setup.$game") }
    }

    fun saveOptions(game: String, teams: Boolean, values: Map<String, String>, order: List<String>) {
        val options = JSONObject(values).put("teams", teams).put("order", JSONArray(order))
        prefs.edit { putString("setup.$game", options.toString()) }
        message = R.string.options_saved
    }

    fun previewTriple() {
        if (sound) tones.play("triple")
    }

    fun toggleSound() {
        sound = !sound
        prefs.edit { putBoolean("sound", sound) }
    }

    private suspend fun call(request: JSONObject): JSONObject {
        input = request.put("lang", locale).put("base", scorecards.base).toString()
        return try {
            scorecards.applyTo(JSONObject(checkNotNull(js).evaluate<String>("scoretrackrr(getRequest())")))
        } finally {
            input = ""
        }
    }

    private suspend fun initialize(matchId: String?): Pair<JSONObject, Boolean> {
        js?.close()
        scorecards = ScorecardCache()
        val runtime = QuickJs.create(worker)
        js = runtime
        runtime.defineBinding("getRequest", FunctionBinding { input })
        val code = getApplication<Application>().assets.open("scoretrackrr.js").bufferedReader().use { it.readText() }
        runtime.evaluate<Any?>(code + "\n;void 0;")
        val (response, recovered) = store.restore {
            call(payload("op" to "init", "state" to it, "matchId" to matchId))
        }
        if (response.optBoolean("ok") && !prefs.contains("migration.v3")) {
            val migration = response.optJSONObject("migration")
            val state = JSONObject(response.getString("state"))
            val preferred = state.optString("language").takeIf { it == "fr" || it == "en" }
            val enabled = state.optJSONObject("preferences")?.optString("scoretrackrr.darts-sound")
                ?.toBooleanStrictOrNull()
            prefs.edit {
                if (preferred != null && !prefs.contains("language")) putString("language", preferred)
                if (enabled != null && !prefs.contains("sound")) putBoolean("sound", enabled)
                migration?.optString("theme")?.takeIf { it == "dark" || it == "light" }?.let {
                    if (!prefs.contains("theme")) putString("theme", it)
                }
                for ((id, setup) in migratedSetups(migration)) {
                    if (!prefs.contains("setup.$id")) putString("setup.$id", setup.toString())
                }
                putBoolean("migration.v3", true)
            }
        }
        // A successful upgrade creates the native file without modifying the recovery source.
        if (response.has("migration")) store.save(response.getString("state"))
        return response to recovered
    }

    fun start() {
        if (busy) return
        viewModelScope.launch {
            loading = true
            failed = false
            view = JSONObject()
            try {
                val matchId = session.get<String>("openMatch")
                val (response, recovered) = lock.withLock {
                    withContext(worker) { initialize(matchId) }
                }
                check(response.getBoolean("ok"))
                sound = prefs.getBoolean("sound", true)
                haptics = prefs.getBoolean("haptics", true)
                accent = prefs.getString("accent", "blue") ?: "blue"
                gameTheme = prefs.getString("gameTheme", "standard") ?: "standard"
                theme = prefs.getString("theme", "").orEmpty()
                val before = locale
                language = prefs.getString("language", "").orEmpty()
                val localized = if (before == locale) response else withContext(worker) {
                    call(payload("op" to "view", "matchId" to matchId))
                }
                if (recovered) drafts.clear()
                present(localized.getJSONObject("view"))
                if (recovered) message = R.string.recovered
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = true
            } finally { loading = false }
        }
    }

    internal suspend fun driveSnapshot(): String = lock.withLock {
        withContext(worker) { portableSnapshot(::call) }
    }

    internal suspend fun compareDrive(plan: DrivePlan): DriveComparison = lock.withLock {
        withContext(worker) { compareLibraries(plan, ::call) }
    }

    // Network requests never hold the scoring lock. Only install a download if
    // this device still has exactly the library that the transfer was based on.
    internal suspend fun driveTransfer(exchange: (String) -> DriveResult): String? {
        val snapshot = driveSnapshot()
        if (!drive.available || busy) return null
        val result = runInterruptible(Dispatchers.IO) { exchange(snapshot) }
        if (result.download == null) return result.checkpoint
        return lock.withLock {
            if (!drive.available || busy) return@withLock null
            loading = true
            try {
                val (updated, checkpoint) = withContext(worker) {
                    applyDriveDownload(result, snapshot, { portableSnapshot(::call) }, ::call, store::save)
                }
                drafts.clear()
                present(updated)
                checkpoint
            } catch (e: CancellationException) {
                throw e
            } catch (e: DriveFailure) {
                throw e
            } catch (e: Exception) {
                // Refuse to score against a replaced in-memory library that could not be saved.
                failed = true
                message = R.string.storage_failed
                throw e
            } finally { loading = false }
        }
    }

    private suspend fun read(request: JSONObject, reportFailure: Boolean = true): JSONObject? = try {
        withContext(worker) { call(request) }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        if (reportFailure) message = R.string.read_failed
        null
    }

    suspend fun history(id: String, revision: String, page: Int): JSONObject? = lock.withLock {
        val match = current ?: return@withLock null
        if (failed || loading || match.id != id || match.optString("revision") != revision ||
            page !in 1 until match.getJSONObject("history").getInt("pages")) return@withLock null
        // History handles errors locally and must never replace a score draft or the checkout page.
        val request = payload("op" to "history", "id" to id, "revision" to revision, "page" to page)
        val result = read(request, reportFailure = false) ?: return@withLock null
        if (result.optBoolean("ok")) result.optJSONObject("history") else null
    }

    val canDiagnose get() = !failed && board.session == null && view.activeMatch() == null

    suspend fun diagnose(frame: String): JSONObject? = lock.withLock {
        if (!canDiagnose || loading) return@withLock null
        read(payload("op" to "diagnose", "frame" to frame))?.takeIf { it.optBoolean("ok") }
    }

    suspend fun insights(vararg data: Pair<String, Any?>): JSONObject? = lock.withLock {
        if (failed || loading) return@withLock null
        read(payload(*data).put("op", "insights"))?.takeIf { it.optBoolean("ok") }
    }

    suspend fun dartsLab(action: String, values: Map<String, String>, data: String): JSONObject? = lock.withLock {
        if (failed || loading) return@withLock null
        read(payload("op" to "dartsLab", "action" to action, "values" to values, "data" to data))
            ?.takeIf { it.optBoolean("ok") }?.optJSONObject("lab")
    }

    suspend fun preview(id: String, entryRevision: String, action: String, values: Map<String, String>): String? {
        val request = payload("op" to "preview", "id" to id, "entryRevision" to entryRevision,
            "action" to action, "values" to values)
        return lock.withLock {
            if (failed || current?.id != id || current?.optString("entryRevision") != entryRevision) return@withLock null
            val response = read(request) ?: return@withLock null
            response.optString("preview").takeIf { response.optBoolean("ok") && it.isNotBlank() }
        }
    }

    // Expiration only refreshes the available actions. Keep the scoring keyboard usable.
    suspend fun refreshClock(id: String, deadline: Long) = lock.withLock {
        if (failed || loading || current?.id != id || current?.optLong("deadline") != deadline) return@withLock
        val response = read(payload("op" to "match", "id" to id)) ?: return@withLock
        val updated = response.optJSONObject("view")
        if (!response.optBoolean("ok") || updated == null) {
            message = R.string.read_failed
            return@withLock
        }
        present(updated)
        if (current?.optInt("timer", -1) == 0) {
            if (sound) tones.play("alarm")
            live.expired()
        }
    }

    fun run(op: String, vararg data: Pair<String, Any?>, rejected: () -> Unit = {}, done: (JSONObject) -> Unit = {}) {
        if (failed || loading) return rejected()
        val request = payload(*data).put("op", op)
        val source = board.session
        if (op == "board" && (!board.accepting || source?.matchId != request.optString("id"))) return
        if (op == "score" && source != null && source.matchId == request.optString("id")) {
            val action = request.optString("action")
            if (action.manualBoardAction()) return
            // A physical press arriving while this action is being saved must
            // not consume the opening visit of the new leg.
            if (action == "nextLeg" && !busy) board.advancedOnScreen()
        }
        commands.submit(fromBoard = op == "board") {
            lock.withLock {
                if (failed) return@withLock rejected()
                val previous = current
                if (op == "board" && source?.accepts(board.session, previous) != true) return@withLock
                try {
                    val id = request.optString("id")
                    val response = withContext(worker) {
                        val result = call(request)
                        if (result.optBoolean("ok") && result.has("state")) store.save(result.getString("state"))
                        result
                    }
                    if (!response.optBoolean("ok")) {
                        feedback.tryEmit(Feedback.Error)
                        error = response.optString("error")
                        if (error.isBlank()) message = R.string.read_failed
                        rejected()
                        return@withLock
                    }
                    if (op == "deleteMatch" || op == "cancel") drafts.write(id, null)
                    present(response.getJSONObject("view").also {
                        if (op == "pause" || op == "cancel") it.remove("match")
                    })
                    val frames = response.optJSONArray("boardWrites")
                    if (board.connected || board.connecting) {
                        when {
                            current?.id != previous?.id -> board.disconnect()
                            current?.optString("status") == "finished" -> board.finish(frames)
                            current?.optString("status") != "in_progress" -> board.disconnect()
                            frames != null -> board.write(frames)
                        }
                    }
                    if (sound && response.has("sound")) tones.play(response.getString("sound"))
                    scoreFeedback(op, previous, current)?.let { feedback.tryEmit(it) }
                    live.announce(previous, op, request.optString("action"))
                    done(response)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // A save failed after the rules engine advanced. Reopen from disk before any new action.
                    board.disconnect()
                    failed = true
                    message = R.string.storage_failed
                    rejected()
                }
            }
        }
    }

    override fun onCleared() {
        live.close()
        board.disconnect()
        tones.close()
        js?.close()
    }
}
