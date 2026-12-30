package app.scoretrackrr.mobile

import org.json.JSONObject
import java.security.MessageDigest
import java.time.Instant

internal enum class DriveProblem { ACCESS, UNAVAILABLE, CHANGED, MISSING, EMPTY, INVALID, ACCOUNT, DIVERGED, CAPACITY, STORAGE }
internal class DriveFailure(val reason: DriveProblem) : Exception()

internal val driveChecksum = Regex("[a-f0-9]{64}")
private val driveRevision = Regex("[A-Za-z0-9_-]{1,110}:[1-9][0-9]{0,18}")

internal fun digest(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { it.toUByte().toString(16).padStart(2, '0') }

private fun fingerprint(data: String) = digest(data.toByteArray())

private fun checkpointData(value: String): JSONObject? = try {
    JSONObject(value)
} catch (_: org.json.JSONException) {
    null
}

internal fun recoveredCheckpoint(value: String): String =
    (checkpointData(value) ?: JSONObject()).put("recovered", true).toString()

internal fun requiresRecovery(value: String?): Boolean =
    value != null && checkpointData(value)?.optBoolean("recovered") != false

// Keep a required user choice with the exact account and revision it protects.
// An acknowledged transfer or unlink replaces the entire checkpoint.
internal fun pausedCheckpoint(value: String, reason: DriveProblem): String {
    if (reason == DriveProblem.UNAVAILABLE) return value
    return checkpointData(value)?.put("paused", reason.name)?.toString() ?: value
}

internal fun pauseReason(value: String?): DriveProblem? {
    val reason = value?.let(::checkpointData)?.opt("paused") ?: return null
    return DriveProblem.entries.firstOrNull { it.name == reason } ?: DriveProblem.CHANGED
}

// Keep the checked bytes in memory only for this confirmation, never in saved state or logs.
internal class DrivePlan(
    val sending: Boolean,
    val library: DriveLibrary,
    val local: String,
    val checkpoint: String?,
    val preview: String?
) {
    val head get() = library.latest
    val newCopy get() = sending && library.files.isEmpty()
    val diverged get() = library.heads.size > 1
    val repair get() = sending && !newCopy && preview == null

    init {
        if (sending) library.checkUploadCapacity(repair)
    }

    fun unreadable() = DrivePlan(sending, library, local, checkpoint, null)
}

internal data class DriveTransfer(val date: String, val sending: Boolean)

internal fun lastDriveTransfer(checkpoint: String?): DriveTransfer? {
    val link = checkpoint?.let(::checkpointData) ?: return null
    val date = link.opt("transferredAt") as? String ?: return null
    val sending = link.opt("sent") as? Boolean ?: return null
    return DriveTransfer(date, sending)
}

internal class DriveResult(
    private val account: String,
    private val local: String,
    private val remote: String,
    val download: String? = null,
    private val transfer: DriveTransfer? = DriveTransfer(Instant.now().toString(), download == null)
) {
    val checkpoint: String get() = encode(local)
    fun checkpointFor(saved: String) = encode(fingerprint(saved))
    private fun encode(hash: String) = JSONObject().put("account", account)
        .put("local", hash).put("remote", remote).apply {
            transfer?.let { put("transferredAt", it.date).put("sent", it.sending) }
        }.toString()
}

internal data class DriveFile(
    val id: String,
    val version: String,
    val modifiedTime: String,
    val parents: Set<String>,
    val checksum: String?
)

internal class DriveLibrary(val account: String, val files: List<DriveFile>) {
    // Files are immutable. Concurrent uploads from the same parent expose two
    // heads, so we never resolve competing edits using the device clocks.
    val heads = files.filterNot { file -> files.any { file.id in it.parents } }
    val revision = heads.map { it.id + ":" + it.version }.sorted().joinToString(",")
    val latest = heads.singleOrNull()

    fun requireSingleHead(): DriveFile {
        latest?.let { return it }
        if (files.isEmpty()) throw DriveFailure(DriveProblem.MISSING)
        // Only suggest sending a replacement if there is room for that repair.
        checkUploadCapacity(repair = true)
        throw DriveFailure(DriveProblem.DIVERGED)
    }

    // Validate every branch, including a disconnected cycle alongside a healthy head.
    // The same order retires ancestors safely after a verified upload.
    val oldestFirst = buildList {
        val remaining = files.associateBy { it.id }.toMutableMap()
        if (remaining.size != files.size) throw DriveFailure(DriveProblem.INVALID)
        while (remaining.isNotEmpty()) {
            val oldest = remaining.values.firstOrNull { it.parents.none(remaining::containsKey) }
                ?: throw DriveFailure(DriveProblem.INVALID)
            remaining.remove(oldest.id)
            add(oldest)
        }
    }
}

internal interface LibraryDrive {
    fun list(token: String): DriveLibrary
    fun download(token: String, file: DriveFile): String
    fun publish(token: String, data: String, previous: DriveLibrary, repair: Boolean = false): DriveFile
}

internal class DriveSync(private val drive: LibraryDrive = GoogleDrive()) {
    private fun previous(checkpoint: String?, account: String): JSONObject? {
        if (checkpoint == null) return null
        val link = checkpointData(checkpoint) ?: throw DriveFailure(DriveProblem.ACCOUNT)
        if (link.opt("account") != account || !driveChecksum.matches(link.optString("local")) ||
            !driveRevision.matches(link.optString("remote"))) throw DriveFailure(DriveProblem.ACCOUNT)
        return link
    }

    private fun checkSend(local: String, checkpoint: String?) {
        if (checkpoint != null && !requiresRecovery(checkpoint)) return
        val tables = JSONObject(DriveSnapshot.read(local).library).getJSONObject("tables")
        val populated = listOf("players", "teams", "matches").any { key ->
            tables.list(key).any { it.isNull("deletedAt") && it.isNull("archivedAt") }
        } || tables.list("games").any { it.optBoolean("favorite") }
        if (!populated) throw DriveFailure(DriveProblem.EMPTY)
    }

    fun prepare(token: String, local: String, checkpoint: String?, sending: Boolean): DrivePlan {
        if (sending) checkSend(local, checkpoint)
        val library = drive.list(token)
        previous(checkpoint, library.account)
        if (!sending) library.requireSingleHead()
        val preview = library.latest?.let { head ->
            try {
                checkedDownload(token, head)
            } catch (e: DriveFailure) {
                // Only an explicit upload can repair a damaged copy. Never hide a network failure.
                if (!sending || e.reason != DriveProblem.INVALID) throw e
                null
            }
        }
        return DrivePlan(sending, library, fingerprint(local), checkpoint, preview)
    }

    private fun checkedDownload(token: String, head: DriveFile): String {
        val data = drive.download(token, head)
        if (head.checksum != null && head.checksum != fingerprint(data))
            throw DriveFailure(DriveProblem.INVALID)
        return data
    }

    fun transfer(token: String, local: String, checkpoint: String?, plan: DrivePlan? = null): DriveResult {
        val hash = fingerprint(local)
        if (plan != null && (plan.local != hash || plan.checkpoint != checkpoint))
            throw DriveFailure(DriveProblem.CHANGED)
        if (plan == null && checkpoint == null) throw DriveFailure(DriveProblem.MISSING)
        if (plan == null && requiresRecovery(checkpoint)) throw DriveFailure(DriveProblem.CHANGED)
        if (plan == null) pauseReason(checkpoint)?.let { throw DriveFailure(it) }
        val library = drive.list(token)
        val link = previous(checkpoint, library.account)
        var untracked: Map<String, Any>? = null
        val sending = if (plan != null) {
            if (plan.library.account != library.account) throw DriveFailure(DriveProblem.ACCOUNT)
            if (plan.library.files.toSet() != library.files.toSet()) throw DriveFailure(DriveProblem.CHANGED)
            plan.sending
        } else {
            val head = library.requireSingleHead()
            val remoteChanged = library.revision != link!!.getString("remote")
            val previousHash = link.getString("local")
            val localChanged = hash != previousHash
            when {
                // Idle checks and matching content must not advance the last transfer time.
                (!remoteChanged && !localChanged) || head.checksum == hash ->
                    return DriveResult(library.account, hash, library.revision,
                        transfer = lastDriveTransfer(checkpoint))
                remoteChanged && localChanged -> {
                    // Older checkpoints covered only the library. Check the recipient's
                    // untracked settings against the verified download before installing it.
                    val current = DriveSnapshot.read(local)
                    if (fingerprint(current.library) != previousHash) throw DriveFailure(DriveProblem.CHANGED)
                    untracked = current.preferences
                    false
                }
                else -> localChanged
            }
        }
        if (sending) {
            checkSend(local, checkpoint)
            val uploaded = drive.publish(token, local, library, repair = plan?.repair == true)
            return DriveResult(library.account, hash, uploaded.id + ":" + uploaded.version)
        }
        val head = library.requireSingleHead()
        // The confirmation's list above already rechecked the account and file after the preview.
        if (plan != null) {
            val data = plan.preview ?: throw DriveFailure(DriveProblem.INVALID)
            return DriveResult(library.account, head.checksum ?: fingerprint(data), library.revision, data)
        }
        val download = checkedDownload(token, head)
        val verified = drive.list(token)
        if (verified.account != library.account) throw DriveFailure(DriveProblem.ACCOUNT)
        if (verified.revision != library.revision || verified.latest != head)
            throw DriveFailure(DriveProblem.CHANGED)
        if (untracked != null && DriveSnapshot.read(download).wouldReplaceCustomSettings(untracked))
            throw DriveFailure(DriveProblem.CHANGED)
        return DriveResult(library.account, head.checksum ?: fingerprint(download), library.revision, download)
    }
}
