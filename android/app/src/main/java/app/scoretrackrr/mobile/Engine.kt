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

internal fun JSONObject.resolvePrimaryPlayer(current: String?, savedId: String? = null, primary: Boolean = false): String? {
    val candidate = when {
        savedId.isNullOrBlank() -> current
        primary -> savedId
        savedId == current -> null
        else -> current
    } ?: return null
    return candidate.takeIf { list("players").any { player -> player.id == candidate } }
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

// This cache belongs to one serialized worker. Preserve published snapshots
// so Compose and the previous command still see the values they received.
internal class ScorecardCache {
    private var lastView: JSONObject? = null
    private var lastState: String? = null
    var base = 0
        private set

    fun applyTo(response: JSONObject): JSONObject {
        response.optJSONObject("statePatch")?.let { delta ->
            check(!response.has("state") && response.getInt("base") == base + 1)
            val previous = checkNotNull(lastState)
            val state = buildString {
                var cursor = 0
                for (span in delta.list("spans")) {
                    val start = span.getInt("start")
                    val end = span.getInt("end")
                    check(start >= cursor && end > start && end <= previous.length)
                    append(span.getString("text"))
                    append(previous, start, end)
                    cursor = end
                }
                append(delta.getString("tail"))
            }
            check(state.length == delta.getInt("length"))
            response.put("state", state)
        }
        val patch = response.optJSONObject("patch")
        if (patch != null) {
            val previous = checkNotNull(lastView)
            check(response.getInt("base") == base + 1)
            val updated = JSONObject()
            for (key in previous.keys()) updated.put(key, previous.get(key))
            updated.put("match", patch.getJSONObject("match"))
            patch.optJSONArray("matches")?.let { updated.put("matches", it) }
            patch.optJSONObject("updatedMatch")?.let { row ->
                val matches = previous.list("matches").toMutableList()
                val position = patch.getInt("position")
                val oldIndex = matches.indexOfFirst { it.id == row.id }
                check(row.id == updated.getJSONObject("match").id && position in matches.indices && oldIndex >= 0)
                matches.removeAt(oldIndex)
                matches.add(position, row)
                updated.put("matches", JSONArray(matches))
            }
            patch.optJSONArray("competitions")?.let { updated.put("competitions", it) }
            response.put("view", updated)
        }
        response.optJSONObject("view")?.let {
            if (response.has("state")) lastState = response.getString("state")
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
    var primaryPlayerId by mutableStateOf(prefs.getString("primaryPlayerId", null))
        private set
    var language by mutableStateOf("")
        private set
    var theme by mutableStateOf("")
        private set
    var accent by mutableStateOf("blue")
        private set
    var gameTheme by mutableStateOf("standard")
        private set
    var quickDarts by mutableStateOf(prefs.getBoolean("quickDarts", false))
        private set
    fun toggleQuickDarts() {
        if (loading) return
        quickDarts = !quickDarts
        prefs.edit { putBoolean("quickDarts", quickDarts) }
    }

    var outdoorMode by mutableStateOf(prefs.getBoolean("outdoorMode", false))
        private set
    fun toggleOutdoorMode() {
        if (loading) return
        outdoorMode = !outdoorMode
        prefs.edit { putBoolean("outdoorMode", outdoorMode) }
    }

    var leftHanded by mutableStateOf(prefs.getBoolean("leftHanded", false))
        private set
    fun toggleHand() {
        if (loading) return
        leftHanded = !leftHanded
        prefs.edit { putBoolean("leftHanded", leftHanded) }
    }

    fun matchGoal(id: String) = prefs.getInt("matchGoal.$id", 10).coerceIn(1,100)
    fun setMatchGoal(id: String, goal: Int) {
        if (loading) return
        prefs.edit { putInt("matchGoal.$id", goal.coerceIn(1,100)) }
    }

    var haptics by mutableStateOf(true)
        private set
    val feedback = MutableSharedFlow<Feedback>(extraBufferCapacity = 1)
    var sound by mutableStateOf(true)
        private set
    var soundStyle by mutableStateOf(DartSoundStyle.from(prefs.getString("soundStyle", null)))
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
    var recapRevision by mutableStateOf<String?>(null)
    val current get() = view.optJSONObject("match")
    // Visible practice only. Its resumable copy is stored separately from match history.
    var practiceSession by mutableStateOf<JSONObject?>(null)
    val board = GranBoard(application) { id, frame ->
        run("board", "id" to id, "frame" to frame)
    }
    val packs = SoundPacks(java.io.File(application.noBackupFilesDir, "sound-packs"))
    var silent by mutableStateOf(prefs.getBoolean("silentMode", false))
        private set
    var volume by mutableFloatStateOf(prefs.getFloat("packVolume", 1f))
        private set
    private val tones = DartsTones(this) { path -> application.assets.open(path) }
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
        // Scorecard patches reuse the roster. A full refresh can remove a player, including after a Drive restore.
        val rosterChanged = updated.optJSONArray("players") !== view.optJSONArray("players")
        view = updated
        if (rosterChanged && primaryPlayerId != null) updatePrimaryPlayer()
        current?.let(drafts::expire)
        // Keep only navigation state in Android's saved bundle. Scores come from disk.
        session["openMatch"] = current?.id
        live.update()
    }

    fun updatePrimaryPlayer(savedId: String? = null, primary: Boolean = false) {
        val next = view.resolvePrimaryPlayer(primaryPlayerId, savedId, primary)
        if (next == primaryPlayerId) return
        prefs.edit { putString("primaryPlayerId", next) }
        primaryPlayerId = next
    }

    fun setLiveOption(option: LiveOption, enabled: Boolean) {
        if (loading) return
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
        if (loading) return
        prefs.edit { putString(key, value) }
        when (key) {
            "language" -> {
                language = value
                run("view", "matchId" to current?.id)
            }
            "soundStyle" -> {
                tones.stop()
                soundStyle = DartSoundStyle.from(value)
            }
            "theme" -> theme = value
            "accent" -> accent = value
            "gameTheme" -> gameTheme = value
        }
    }

    fun toggleHaptics() {
        if (loading) return
        haptics = !haptics
        prefs.edit { putBoolean("haptics", haptics) }
    }

    fun configuration(game: String): JSONObject = runCatching {
        JSONObject(prefs.getString("setup.$game", "{}") ?: "{}")
    }.getOrDefault(JSONObject())

    fun namedSetups(game: String) =
        app.scoretrackrr.mobile.namedSetups(prefs.getString("namedSetups.$game", null))

    fun setNamedSetups(game: String, setups: List<Pair<String, JSONObject>>, saved: Boolean = false) {
        if (loading) return
        prefs.edit {
            if (setups.isEmpty()) {
                remove("namedSetups.$game")
                remove("setup.$game")
            } else {
                putString("namedSetups.$game", encodeSetups(setups))
                putString("setup.$game", setups.first().second.toString())
            }
        }
        if (saved) message = R.string.options_saved
    }

    fun ownedGames(): Set<String> = prefs.getStringSet("ownedGames", emptySet()).orEmpty()

    fun setOwnedGames(games: Set<String>) {
        if (loading) return
        prefs.edit { putStringSet("ownedGames", games) }
    }

    private fun mergePreferences(source: String, keep: String) {
        if (primaryPlayerId == source) updatePrimaryPlayer(keep, true)
        prefs.edit {
            if (prefs.contains("matchGoal.$source")) {
                if (!prefs.contains("matchGoal.$keep")) putInt("matchGoal.$keep", matchGoal(source))
                remove("matchGoal.$source")
            }
            for (game in view.list("games")) {
                fun merge(options: JSONObject): Boolean {
                    val order = options.strings("order")
                    if (options.optBoolean("teams") || source !in order) return false
                    options.put("order", JSONArray(order.map { if (it == source) keep else it }.distinct()))
                    return true
                }
                val options = configuration(game.id)
                if (merge(options)) putString("setup.${game.id}", options.toString())
                val presets = namedSetups(game.id)
                var changed = false
                for ((_, setup) in presets) if (merge(setup)) changed = true
                if (changed) putString("namedSetups.${game.id}", encodeSetups(presets))
            }
        }
    }

    fun selectPack(game: String, key: String) {
        tones.stop()
        prefs.edit { if (key.isEmpty()) remove("audioPack.$game") else putString("audioPack.$game", key) }
    }

    fun selectedPack(game: String) = prefs.getString("audioPack.$game", "").orEmpty()

    fun forgetPack(id: String) {
        prefs.edit {
            for ((key, value) in prefs.all) if (key.startsWith("audioPack.") && value == id) remove(key)
        }
    }

    fun toggleSilent() {
        silent = !silent
        if (silent) tones.stop()
        prefs.edit { putBoolean("silentMode", silent) }
    }

    fun adjustVolume(level: Float) {
        tones.stop()
        volume = level.coerceIn(0f, 1f)
        prefs.edit { putFloat("packVolume", volume) }
    }

    fun playDartSound(response: JSONObject, game: String = "") {
        if (!sound || silent || volume <= 0f) return
        val key = selectedPack(game)
        val routing = if (key.isEmpty()) soundStyle else DartSoundStyle.Sitcom
        routing.cues(true, response).forEach { tones.play(soundStyle, it, key) }
    }

    fun playDartSound(cue: String, game: String = "") {
        tones.stop()
        if (sound && !silent && volume > 0f) tones.play(soundStyle, cue, selectedPack(game))
    }

    fun stopDartSound() = tones.stop()

    fun toggleSound() {
        if (loading) return
        sound = !sound
        if (!sound) tones.stop()
        prefs.edit { putBoolean("sound", sound) }
    }

    private suspend fun call(request: JSONObject): JSONObject {
        input = request.put("lang", locale).put("base", scorecards.base)
            .put("compactMatches", true).put("compactState", true).toString()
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

    private suspend fun refreshPreferences(updated: JSONObject): JSONObject {
        val before = locale
        language = prefs.getString("language", "").orEmpty()
        theme = prefs.getString("theme", "").orEmpty()
        accent = prefs.getString("accent", "blue") ?: "blue"
        gameTheme = prefs.getString("gameTheme", "standard") ?: "standard"
        sound = prefs.getBoolean("sound", true)
        haptics = prefs.getBoolean("haptics", true)
        soundStyle = DartSoundStyle.from(prefs.getString("soundStyle", null))
        quickDarts = prefs.getBoolean("quickDarts", false)
        leftHanded = prefs.getBoolean("leftHanded", false)
        outdoorMode = prefs.getBoolean("outdoorMode", false)
        liveOptions = LiveOption.entries.filter { prefs.getBoolean(it.key, false) }.toSet()
        if (before == locale) return updated
        return withContext(worker) {
            call(payload("op" to "view", "matchId" to updated.optJSONObject("match")?.id)).getJSONObject("view")
        }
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
                if (recovered) drafts.clear()
                present(refreshPreferences(response.getJSONObject("view")))
                recapRevision = current?.optString("draftRevision")
                if (recovered) message = R.string.recovered
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = true
            } finally { loading = false }
        }
    }

    internal suspend fun driveSnapshot(): String = lock.withLock {
        withContext(worker) { driveSnapshot(portableSnapshot(::call), view, prefs.all) }
    }

    internal suspend fun compareDrive(plan: DrivePlan): DriveComparison = lock.withLock {
        withContext(worker) { compareLibraries(plan, ::call) }
    }

    internal suspend fun installDriveDownload(result: DriveResult, snapshot: String): String? = lock.withLock {
        if (!drive.available || busy) return@withLock null
        loading = true
        try {
            val (updated, checkpoint) = withContext(worker) {
                var library = view
                applyDriveDownload(result, snapshot,
                    { driveSnapshot(portableSnapshot(::call), library, prefs.all) },
                    ::call, store::save, drafts::prune) { restored, settings ->
                    library = restored
                    if (settings != null) prefs.installDriveSettings(restored, settings)
                }
            }
            present(refreshPreferences(updated))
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
            playDartSound("alarm")
        }
    }

    fun run(op: String, vararg data: Pair<String, Any?>, rejected: () -> Unit = {}, done: (JSONObject) -> Unit = {}) {
        if (failed || loading) return rejected()
        val request = payload(*data).put("op", op)
        val source = board.session
        val interval = board.notifications.interval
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
                if (op == "board" && (!board.notifications.accepts(interval) ||
                        source?.accepts(board.session, previous) != true)) return@withLock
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
                    if (op == "mergePlayers") mergePreferences(request.getString("owner"), id)
                    present(response.getJSONObject("view").also {
                        if (op == "pause" || op == "cancel") it.remove("match")
                    })
                    if (op == "resume" || (op == "match" && previous?.id != current?.id))
                        recapRevision = current?.optString("draftRevision")
                    board.updateMatch(op, id, previous, current, response.optJSONArray("boardWrites"))
                    val game = current?.optString("gameId").orEmpty()
                    playDartSound(response, game)
                    scoreFeedback(op, previous, current)?.let { event ->
                        feedback.tryEmit(event)
                        if (op == "score" && game !in listOf("darts", "cricket") && selectedPack(game).isNotEmpty()) {
                            fun active(match: JSONObject?) = match?.list("players")?.firstOrNull { it.optBoolean("active") }?.id
                            playDartSound(when {
                                event == Feedback.Victory -> "win"
                                active(previous) != active(current) -> "turn"
                                else -> "single"
                            }, game)
                        }
                    }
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
        board.disconnect()
        tones.close()
        js?.close()
    }
}
