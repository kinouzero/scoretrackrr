package app.scoretrackrr.mobile

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.nio.charset.CharacterCodingException
import java.util.concurrent.CancellationException

// The portable library is capped at 20 MiB. Its escaped JSON and preferences
// use the same envelope budget as the private local file.
private const val LIMIT = 24 * 1024 * 1024
private const val HOST = "www.googleapis.com"
private const val API = "https://$HOST/drive/v3"
private const val UPLOAD = "https://$HOST/upload/drive/v3/files"
private const val NAME = "scoretrackrr-library-v1"
private const val FIELDS = "id,version,modifiedTime,sha256Checksum,appProperties"
private val fileId = Regex("[A-Za-z0-9_-]{1,110}")
// Healthy uploads still compact to 30. A confirmed repair cannot retire anything
// up front, so reserve space for it and one concurrent write beyond the usual 32.
private const val UPLOAD_LIMIT = 30
private const val REPAIR_LIMIT = UPLOAD_LIMIT + 2
private const val MAX_FILES = REPAIR_LIMIT + 2
private const val MAX_PARENTS = 24

internal fun DriveLibrary.checkUploadCapacity(repair: Boolean) {
    if (heads.size > MAX_PARENTS || repair && files.size > REPAIR_LIMIT)
        throw DriveFailure(DriveProblem.CAPACITY)
}

private fun invalid(): Nothing = throw DriveFailure(DriveProblem.INVALID)

private fun file(item: JSONObject): DriveFile {
    val id = (item.opt("id") as? String)?.takeIf(fileId::matches) ?: invalid()
    val properties = if (item.has("appProperties")) item.getJSONObject("appProperties") else JSONObject()
    val parents = properties.keys().asSequence().filter { it.startsWith("previous_") }
        .map { properties.getString(it).takeIf(fileId::matches) ?: invalid() }.toSet()
    val version = item.getString("version").takeIf { (it.toLongOrNull() ?: 0L) > 0L } ?: invalid()
    if (id in parents) invalid()
    val hash = if (item.has("sha256Checksum"))
        item.getString("sha256Checksum").takeIf(driveChecksum::matches) ?: invalid() else null
    return DriveFile(id, version, item.getString("modifiedTime"), parents, hash)
}

private inline fun <T> decoded(operation: () -> T): T = try {
    operation()
} catch (_: JSONException) {
    invalid()
} catch (_: CharacterCodingException) {
    invalid()
} catch (_: IllegalArgumentException) {
    invalid()
} catch (_: IOException) {
    throw DriveFailure(DriveProblem.UNAVAILABLE)
}

// Only the app-private Drive space is queried. Do not follow redirects or
// forward the authorization header to an arbitrary upload session URL.
internal class GoogleDrive(
    private val canWrite: () -> Boolean = { true },
    private val allowEarlyCleanup: Boolean = false,
    private val open: (URL) -> HttpURLConnection = { it.openConnection() as HttpURLConnection }
) : LibraryDrive {
    private fun request(token: String, uri: String, method: String = "GET",
                        body: ByteArray? = null, uploadSize: Int? = null,
                        limit: Int = 128 * 1024): String = decoded {
        if (Thread.currentThread().isInterrupted || method != "GET" && !canWrite())
            throw CancellationException()
        val url = URL(uri)
        if (url.protocol != "https" || url.host != HOST || url.userInfo != null ||
            url.port !in setOf(-1, 443) || !(url.path.startsWith("/drive/v3/") ||
                url.path == "/upload/drive/v3/files")) invalid()
        val connection = open(url)
        try {
            connection.apply {
                connectTimeout = 10_000
                readTimeout = 30_000
                instanceFollowRedirects = false
                useCaches = false
                requestMethod = method
                setRequestProperty("Authorization", "Bearer $token")
                if (uploadSize != null) {
                    setRequestProperty("X-Upload-Content-Type", "application/json")
                    setRequestProperty("X-Upload-Content-Length", uploadSize.toString())
                }
                if (body != null) {
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json; charset=UTF-8")
                    setFixedLengthStreamingMode(body.size)
                    outputStream.use {
                        if (!canWrite()) throw CancellationException()
                        it.write(body)
                    }
                }
            }
            when (connection.responseCode) {
                200, 201 -> when {
                    uploadSize != null -> connection.getHeaderField("Location") ?: invalid()
                    else -> connection.inputStream.use {
                        it.readBounded(limit).decodeToString(throwOnInvalidSequence = true)
                    }
                }
                204 -> if (method == "DELETE") "" else invalid()
                401, 403 -> throw DriveFailure(DriveProblem.ACCESS)
                404, 409, 412 -> throw DriveFailure(DriveProblem.CHANGED)
                else -> throw DriveFailure(DriveProblem.UNAVAILABLE)
            }
        } finally {
            connection.disconnect()
        }
    }

    override fun list(token: String): DriveLibrary = decoded {
        val about = JSONObject(request(token, "$API/about?fields=user(permissionId)"))
        val account = (about.getJSONObject("user").opt("permissionId") as? String)
            ?.takeIf { it.isNotBlank() } ?: invalid()
        val query = URLEncoder.encode("name = '$NAME' and trashed = false", "UTF-8")
        val response = JSONObject(request(token, "$API/files?spaces=appDataFolder&q=$query" +
            "&pageSize=100&fields=nextPageToken,incompleteSearch,files($FIELDS)"))
        // A partial listing can never authorize a replacement.
        if (response.has("nextPageToken") || response.has("incompleteSearch") &&
            response.opt("incompleteSearch") != false) invalid()
        val entries = response.getJSONArray("files")
        if (entries.length() > MAX_FILES) throw DriveFailure(DriveProblem.CAPACITY)
        val files = List(entries.length()) { file(entries.getJSONObject(it)) }
        DriveLibrary(digest(account.toByteArray()), files)
    }

    override fun download(token: String, file: DriveFile) =
        request(token, "$API/files/${file.id}?alt=media", limit = LIMIT)

    private fun recheck(token: String, expected: DriveLibrary): DriveLibrary {
        val listed = list(token)
        if (listed.account != expected.account) throw DriveFailure(DriveProblem.ACCOUNT)
        if (listed.files.toSet() != expected.files.toSet()) throw DriveFailure(DriveProblem.CHANGED)
        return listed
    }

    // Only retire ancestors of a single verified head. The first list was just checked
    // by the caller. Check the entire remaining graph before each subsequent deletion.
    private fun retire(token: String, verified: DriveLibrary, count: Int): DriveLibrary {
        val head = verified.latest ?: throw DriveFailure(DriveProblem.DIVERGED)
        var remaining = verified
        for ((index, old) in verified.oldestFirst.take(count).withIndex()) {
            if (old.id == head.id) invalid()
            if (index > 0) recheck(token, remaining)
            request(token, "$API/files/${old.id}", "DELETE")
            remaining = DriveLibrary(verified.account, remaining.files - old)
        }
        return remaining
    }

    private fun makeRoom(token: String, previous: DriveLibrary): DriveLibrary {
        val excess = previous.files.size - UPLOAD_LIMIT
        if (excess <= 0) return previous
        if (previous.latest == null) throw DriveFailure(DriveProblem.DIVERGED)
        // Do not discard recovery copies if the selected head failed inspection.
        if (!allowEarlyCleanup) invalid()
        val checked = recheck(token, previous)
        val remaining = retire(token, checked, excess)
        return recheck(token, remaining)
    }

    override fun publish(token: String, data: String, previous: DriveLibrary, repair: Boolean): DriveFile = decoded {
        previous.checkUploadCapacity(repair)
        val bytes = data.toByteArray()
        if (bytes.size !in 1..LIMIT) invalid()
        val baseline = if (repair) previous else makeRoom(token, previous)
        val parents = JSONObject()
        baseline.heads.forEachIndexed { index, old -> parents.put("previous_$index", old.id) }
        val metadata = JSONObject().put("name", NAME).put("parents", JSONArray().put("appDataFolder"))
            .put("appProperties", parents).put("mimeType", "application/json")
        val session = request(token, "$UPLOAD?uploadType=resumable&fields=$FIELDS", "POST",
            metadata.toString().toByteArray(), bytes.size)
        val uploaded = file(JSONObject(request(token, session, "PUT", bytes)))
        val verified = list(token)
        if (verified.account != baseline.account) throw DriveFailure(DriveProblem.ACCOUNT)
        val current = verified.latest ?: throw DriveFailure(DriveProblem.CHANGED)
        if (baseline.files.any { it.id == current.id } || current.id != uploaded.id ||
            current.version != uploaded.version ||
            current.parents != uploaded.parents || uploaded.parents != baseline.heads.map { it.id }.toSet() ||
            verified.files.toSet() != baseline.files.toSet() + current) {
            throw DriveFailure(DriveProblem.CHANGED)
        }
        val expected = digest(bytes)
        val actual = current.checksum ?: digest(download(token, current).toByteArray())
        if (expected != actual) invalid()

        // A temporary cleanup failure must not invalidate an already verified upload.
        // Leave the surviving ancestors linked for the next attempt.
        try {
            val checked = if (current.checksum == null && verified.files.size > 1)
                recheck(token, verified) else verified
            retire(token, checked, checked.files.size - 1)
        } catch (failure: DriveFailure) {
            if (failure.reason != DriveProblem.UNAVAILABLE) throw failure
        }
        current
    }
}
