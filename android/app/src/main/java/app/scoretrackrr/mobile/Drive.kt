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

private const val HOST = "www.googleapis.com"
private const val API = "https://$HOST/drive/v3"
private const val UPLOAD = "https://$HOST/upload/drive/v3/files"
private const val NAME = "scoretrackrr-library-v1"
private const val FIELDS = "id,version,modifiedTime,sha256Checksum,appProperties"
private val fileId = Regex("[A-Za-z0-9_-]{1,110}")
// Leave space to verify a new revision even when previous cleanup stopped at 24 files.
private const val MAX_FILES = 32
private const val MAX_PARENTS = 24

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
        if (entries.length() > MAX_FILES) invalid()
        val files = List(entries.length()) { file(entries.getJSONObject(it)) }
        DriveLibrary(digest(account.toByteArray()), files)
    }

    override fun download(token: String, file: DriveFile) =
        request(token, "$API/files/${file.id}?alt=media", limit = LIMIT)

    override fun publish(token: String, data: String, previous: DriveLibrary): DriveFile = decoded {
        // Keep the index readable after this upload and a competing device's upload.
        if (previous.files.size + 2 > MAX_FILES || previous.heads.size > MAX_PARENTS) invalid()
        val bytes = data.toByteArray()
        if (bytes.size !in 1..LIMIT) invalid()
        val parents = JSONObject()
        previous.heads.forEachIndexed { index, old -> parents.put("previous_$index", old.id) }
        val metadata = JSONObject().put("name", NAME).put("parents", JSONArray().put("appDataFolder"))
            .put("appProperties", parents).put("mimeType", "application/json")
        val session = request(token, "$UPLOAD?uploadType=resumable&fields=$FIELDS", "POST",
            metadata.toString().toByteArray(), bytes.size)
        val uploaded = file(JSONObject(request(token, session, "PUT", bytes)))
        val verified = list(token)
        if (verified.account != previous.account) throw DriveFailure(DriveProblem.ACCOUNT)
        val current = verified.latest ?: throw DriveFailure(DriveProblem.CHANGED)
        if (current.id != uploaded.id || current.version != uploaded.version ||
            current.parents != uploaded.parents || uploaded.parents != previous.heads.map { it.id }.toSet() ||
            verified.files.any { it != current && it !in previous.files }) {
            throw DriveFailure(DriveProblem.CHANGED)
        }
        val expected = digest(bytes)
        val actual = current.checksum ?: digest(download(token, current).toByteArray())
        if (expected != actual) invalid()

        // Retire verified ancestors oldest first. If cleanup is interrupted,
        // the surviving chain must still identify the current copy.
        for (old in previous.oldestFirst) {
            if (old !in verified.files || old.id == current.id) continue
            if (!canWrite()) break
            try {
                request(token, "$API/files/${old.id}", "DELETE")
            } catch (_: DriveFailure) {
                break
            }
        }
        current
    }
}
