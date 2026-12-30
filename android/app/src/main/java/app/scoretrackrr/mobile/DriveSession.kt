package app.scoretrackrr.mobile

import android.annotation.SuppressLint
import android.app.Application
import android.content.SharedPreferences
import androidx.compose.runtime.*
import androidx.core.content.edit
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.json.JSONObject

internal class DriveComparison(
    val plan: DrivePlan, val device: LibraryOverview, val remote: LibraryOverview?,
    val includesPreferences: Boolean
)

internal class LibraryOverview(data: JSONObject) {
    val players = data.getInt("players")
    val teams = data.getInt("teams")
    val matches = data.getInt("matches")
    val favorites = data.getInt("favorites")
    val latest = data.optJSONObject("latest")?.getString("name")
    val updatedAt = data.optJSONObject("latest")?.getString("updatedAt")
}

internal suspend fun compareLibraries(
    plan: DrivePlan,
    call: suspend (JSONObject) -> JSONObject
): DriveComparison {
    suspend fun inspect(data: String?): LibraryOverview? {
        val request = payload("op" to "inspect")
        if (data != null) request.put("data", data)
        val result = call(request)
        return if (result.optBoolean("ok")) LibraryOverview(result.getJSONObject("overview")) else null
    }
    val device = inspect(null) ?: throw DriveFailure(DriveProblem.INVALID)
    val copy = plan.preview?.let {
        try {
            DriveSnapshot.read(it)
        } catch (e: DriveFailure) {
            if (!plan.sending || e.reason != DriveProblem.INVALID) throw e
            null
        }
    }
    val remote = copy?.let { inspect(it.library) }
    if (!plan.sending && remote == null) throw DriveFailure(DriveProblem.INVALID)
    // A file can pass the checksum check but fail inspection by the rules engine.
    val checked = if (plan.preview != null && remote == null) plan.unreadable() else plan
    return DriveComparison(checked, device, remote, plan.sending || copy?.preferences != null)
}

private const val DRIVE_ENABLED = "drive.enabled"
private const val DRIVE_CHECKPOINT = "drive.checkpoint"

internal suspend fun portableSnapshot(call: suspend (JSONObject) -> JSONObject): String {
    val result = call(payload("op" to "snapshot"))
    val data = result.opt("export") as? String
    if (!result.optBoolean("ok") || data.isNullOrEmpty()) throw DriveFailure(DriveProblem.INVALID)
    return data
}

internal suspend fun applyDriveDownload(
    result: DriveResult,
    expected: String,
    snapshot: suspend () -> String,
    call: suspend (JSONObject) -> JSONObject,
    save: (String) -> Unit,
    pruneDrafts: (JSONObject) -> Unit = {},
    installSettings: (JSONObject, Map<String, Any>?) -> Unit = { _, _ -> }
): Pair<JSONObject, String> {
    val data = result.download ?: throw DriveFailure(DriveProblem.MISSING)
    if (snapshot() != expected) throw DriveFailure(DriveProblem.CHANGED)
    val copy = DriveSnapshot.read(data)
    val response = call(payload("op" to "replace", "data" to copy.library))
    if (!response.optBoolean("ok")) throw DriveFailure(DriveProblem.INVALID)
    save(response.getString("state"))
    val view = response.getJSONObject("view")
    installSettings(view, copy.preferences)
    // The engine has already replaced its state. A failed export now requires
    // reloading from disk, unlike a rejected download that changed nothing.
    val saved = try { snapshot() } catch (e: DriveFailure) {
        throw IllegalStateException("Cannot verify the restored library", e)
    }
    pruneDrafts(view)
    return view to result.checkpointFor(saved)
}

// A downloaded copy must be installed before its revision and time can be published.
internal suspend fun DriveResult.acknowledge(
    previous: String?,
    install: suspend () -> String?,
    persist: suspend (String) -> Boolean
): String? {
    val next = if (download == null) checkpoint else install() ?: return null
    if (previous != next && !persist(next)) throw DriveFailure(DriveProblem.STORAGE)
    return next
}

internal class DriveSession(
    app: Application,
    private val preferences: SharedPreferences,
    private val scope: CoroutineScope,
    private val engine: Engine
) {
    val access = DriveAccess(app)
    var enabled by mutableStateOf(preferences.getBoolean(DRIVE_ENABLED, false))
        private set
    private var checkpoint by mutableStateOf(preferences.getString(DRIVE_CHECKPOINT, null))
    val recovered by derivedStateOf { requiresRecovery(checkpoint) }
    val linked get() = checkpoint != null && !recovered
    private val paused by derivedStateOf { pauseReason(checkpoint) }
    var busy by mutableStateOf(false)
        private set
    var problem by mutableStateOf(paused)
        private set
    val lastTransfer by derivedStateOf {
        if (linked && problem != DriveProblem.ACCOUNT) lastDriveTransfer(checkpoint) else null
    }
    var confirmation by mutableStateOf<DriveComparison?>(null)
        private set
    var foreground by mutableStateOf(false)
    var editing by mutableStateOf(false)
    val available get() = enabled && foreground && !editing && !engine.failed &&
        engine.view.has("games") && engine.current == null &&
        engine.view.list("matches").none { it.optString("status") == "in_progress" }

    // Called on the storage worker before opening a fallback file or starting empty.
    @SuppressLint("UseKtx") // KTX edit discards the commit result. Recovery must stop on a failed write.
    fun pauseForRecovery() {
        val saved = checkpoint ?: return
        val paused = recoveredCheckpoint(saved)
        check(preferences.edit().putString(DRIVE_CHECKPOINT, paused).commit())
        checkpoint = paused
        confirmation = null
    }

    @SuppressLint("UseKtx") // A failed commit must be reported before acknowledging a transfer.
    private suspend fun persist(value: String) = withContext(NonCancellable + Dispatchers.IO) {
        preferences.edit().putString(DRIVE_CHECKPOINT, value).commit()
    }

    private suspend fun pause(reason: DriveProblem) {
        val saved = checkpoint ?: return
        val next = pausedCheckpoint(saved, reason)
        if (saved == next) return
        checkpoint = next
        if (!persist(next)) engine.message = R.string.storage_failed
    }

    fun configure(value: Boolean) {
        if (busy || value == enabled) return
        preferences.edit {
            putBoolean(DRIVE_ENABLED, value)
            remove(DRIVE_CHECKPOINT)
        }
        checkpoint = null
        enabled = value
        confirmation = null
        problem = null
    }

    fun cancel() { confirmation = null }

    fun prepare(sending: Boolean) = authorized(interactive = true, chooseAccount = checkpoint == null) { token ->
        val original = engine.view
        val snapshot = engine.driveSnapshot()
        val plan = runInterruptible(Dispatchers.IO) { DriveSync().prepare(token, snapshot, checkpoint, sending) }
        val comparison = engine.compareDrive(plan)
        if (available && !engine.busy && engine.view === original) confirmation = comparison
    }

    fun confirm(comparison: DriveComparison) {
        if (confirmation !== comparison) return
        confirmation = null
        transfer(comparison)
    }

    fun autoSync() {
        if (linked && paused == null) transfer(null)
    }

    private fun transfer(comparison: DriveComparison?) = authorized(interactive = comparison != null) { token ->
        val plan = comparison?.plan
        // A local edit can start and finish during the upload handshake. Every committed
        // edit replaces the view, even when the editor has already closed.
        val original = engine.view
        // Appearance and setup changes do not replace the engine view.
        val before = preferences.all
        val sync = DriveSync(GoogleDrive(
            canWrite = { available && !engine.busy && engine.view === original && preferences.all == before },
            // Automatic uploads already require the last acknowledged revision.
            // A manual overwrite can also target a damaged, unreadable head.
            allowEarlyCleanup = comparison == null || comparison.remote != null
        ))
        // Network requests never hold the scoring lock. Installation rechecks the local
        // snapshot while holding it, in case another edit completed during the transfer.
        val snapshot = engine.driveSnapshot()
        if (!available || engine.busy || engine.view !== original) return@authorized
        val result = runInterruptible(Dispatchers.IO) { sync.transfer(token, snapshot, checkpoint, plan) }
        checkpoint = result.acknowledge(checkpoint, { engine.installDriveDownload(result, snapshot) }, ::persist)
            ?: return@authorized
        problem = null
        if (plan != null) engine.message = R.string.drive_synced
    }

    private fun authorized(interactive: Boolean, chooseAccount: Boolean = false, action: suspend (String) -> Unit) {
        if (!available || busy || confirmation != null || engine.busy || problem == DriveProblem.ACCOUNT) return
        busy = true
        scope.launch {
            try {
                val token = access.token(interactive, chooseAccount)
                // An ActivityResult can arrive before onResume after the account picker.
                if (interactive && !foreground) {
                    withTimeoutOrNull(60_000) { snapshotFlow { foreground }.first { it } }
                }
                if (!available || engine.busy) return@launch
                try {
                    action(token)
                } catch (failure: DriveFailure) {
                    if (failure.reason == DriveProblem.ACCESS) access.invalidate(token)
                    throw failure
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: DriveFailure) {
                pause(e.reason)
                problem = e.reason
            } catch (_: Exception) {
                problem = DriveProblem.UNAVAILABLE
            } finally {
                busy = false
            }
        }
    }
}
