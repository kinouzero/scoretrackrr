package app.scoretrackrr.mobile

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import androidx.core.graphics.scale
import android.util.Base64
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

internal const val SOURCE_PHOTO_BYTES = 32 * 1024 * 1024
private const val AVATAR_BYTES = 128 * 1024
private const val AVATAR_SIZE = 320
internal class SizeLimitExceeded : IllegalArgumentException()
private class GravatarMissing : Exception()

// Keep only a small editor ID in the activity bundle. The photo and any pending
// request belong to the view model and survive an activity recreation.
internal class AvatarDraft(val key: String, private val scope: CoroutineScope,
                           avatar: String, photo: String) {
    // The active editor consumes the result, even if the device rotated during the save.
    var savedId by mutableStateOf<String?>(null)
    var avatar by mutableStateOf(avatar)
        private set
    var photo by mutableStateOf(photo)
        private set
    var loading by mutableStateOf<String?>(null)
        private set
    var error by mutableIntStateOf(0)
        private set
    private var task: Job? = null

    fun cancel() {
        task?.cancel()
        task = null
        loading = null
        error = 0
    }

    fun symbol(name: String) {
        cancel()
        photo = ""
        avatar = name
    }

    fun forgetGravatar() {
        if (loading == "gravatar") cancel()
        if (avatar == "gravatar") {
            avatar = "initials"
            photo = ""
        }
        error = 0
    }

    fun failed(message: Int) {
        cancel()
        error = message
    }

    fun load(kind: String, request: suspend () -> String) {
        cancel()
        loading = kind
        task = scope.launch(start = CoroutineStart.UNDISPATCHED) {
            try {
                val image = request()
                ensureActive()
                photo = image
                avatar = kind
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (isActive) error = when {
                    e is GravatarMissing -> R.string.gravatar_missing
                    kind == "gravatar" -> R.string.gravatar_failed
                    e is SizeLimitExceeded -> R.string.photo_too_large
                    e is SecurityException -> R.string.photo_permission
                    else -> R.string.bad_photo
                }
            } finally {
                if (isActive) loading = null
            }
        }
    }
}

internal fun InputStream.copyBounded(output: OutputStream, limit: Int) {
    val buffer = ByteArray(8192)
    var remaining = limit
    while (true) {
        val n = read(buffer)
        if (n == -1) return
        require(n > 0)
        if (n > remaining) throw SizeLimitExceeded()
        output.write(buffer, 0, n)
        remaining -= n
    }
}

internal fun InputStream.readBounded(limit: Int): ByteArray {
    val result = ByteArrayOutputStream()
    copyBounded(result, limit)
    return result.toByteArray()
}

internal fun gravatarUrl(address: String): URL {
    val digest = MessageDigest.getInstance("SHA-256")
        .digest(address.trim().lowercase().toByteArray()).toHexString()
    return URL("https://www.gravatar.com/avatar/$digest?s=$AVATAR_SIZE&d=404&r=g")
}

internal fun loadGravatar(address: String): String {
    val connection = gravatarUrl(address).openConnection() as HttpsURLConnection
    try {
        connection.instanceFollowRedirects = false
        connection.connectTimeout = 5000
        connection.readTimeout = 5000
        connection.useCaches = false
        if (connection.responseCode == 404) throw GravatarMissing()
        require(connection.responseCode == 200)
        require(connection.contentType?.startsWith("image/") == true)
        require(connection.contentLengthLong <= AVATAR_BYTES)
        val bytes = connection.inputStream.use { it.readBounded(AVATAR_BYTES) }
        return resizedPhoto(decodePhoto(bytes), bytes.inputStream())
    } finally { connection.disconnect() }
}

internal fun photoSampleSize(width: Int, height: Int): Int {
    require(width > 0 && height > 0)
    if (maxOf(width, height) > 16_384 || width.toLong() * height > 100_000_000L) throw SizeLimitExceeded()
    var sample = 1
    while (maxOf(width, height) > sample * AVATAR_SIZE * 2) sample *= 2
    return sample
}

private inline fun sampledPhoto(decode: (BitmapFactory.Options) -> Bitmap?): Bitmap {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    decode(options)?.recycle()
    options.inSampleSize = photoSampleSize(options.outWidth, options.outHeight)
    options.inJustDecodeBounds = false
    return requireNotNull(decode(options))
}

internal fun decodePhoto(bytes: ByteArray): Bitmap = sampledPhoto {
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, it)
}

internal fun resizedPhoto(file: File): String {
    if (file.length() > SOURCE_PHOTO_BYTES) throw SizeLimitExceeded()
    val bitmap = sampledPhoto { BitmapFactory.decodeFile(file.path, it) }
    return resizedPhoto(bitmap, file.inputStream())
}

private fun resizedPhoto(bitmap: Bitmap, input: InputStream): String {
    val orientation = input.use {
        try {
            ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        } catch (_: java.io.IOException) {
            ExifInterface.ORIENTATION_NORMAL
        }
    }
    val transform = Matrix().apply {
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { postRotate(90f); postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_TRANSVERSE -> { postRotate(270f); postScale(-1f, 1f) }
        }
    }
    val side = minOf(bitmap.width, bitmap.height)
    val square = Bitmap.createBitmap(bitmap, (bitmap.width - side)/2, (bitmap.height - side)/2, side, side, transform, true)
    val small = square.scale(AVATAR_SIZE, AVATAR_SIZE)
    val output = ByteArrayOutputStream()
    check(small.compress(Bitmap.CompressFormat.JPEG, 86, output))
    if (output.size() > AVATAR_BYTES) throw SizeLimitExceeded()
    return "data:image/jpeg;base64," + Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP)
}
