package app.scoretrackrr.mobile

import android.content.Context
import android.graphics.Bitmap
import android.os.SystemClock
import android.util.Base64
import android.util.Size
import android.view.Surface
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.core.content.ContextCompat
import androidx.core.graphics.scale
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.FunctionBinding
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.withContext
import org.json.JSONObject

internal fun scannedRoll(faces: List<Int>, count: Int, values: Map<String, String>): Map<String,String>? {
    if (count !in 1..6 || faces.size != count || faces.any { it !in 1..6 }) return null
    // Keep the 421 throw count or Yams row. Keep flags refer to the previous positions.
    return values.filterKeys { it == "throws" || it == "category" } +
        faces.mapIndexed { i, face -> "d" + (i + 1) to face.toString() }
}

internal class CameraReading(val result: JSONObject) {
    private fun locations(field: String) = result.list(field).map {
        Offset(it.getDouble("x").toFloat(), it.optDouble("labelY", it.getDouble("y")).toFloat())
    }

    val dice = locations("dice")
    val corners = locations("corners")
    val pins = locations("pins")
    val invalid = result.optBoolean("invalid")
    val distances = result.getJSONArray("distances").let { data -> List(data.length()) { data.getDouble(it) } }

    fun choices(count: Int): List<Int> {
        if (count !in 1..6 || dice.size > count) return emptyList()
        return result.list("dice").map { it.getInt("value") } + List(count - dice.size) { 0 }
    }
}

internal class CameraFrame(val bitmap: Bitmap, val reading: CameraReading)

private fun grayFrame(photo: Bitmap, dice: Boolean): JSONObject {
    val scale = 320.0 / maxOf(photo.width, photo.height)
    val width = (photo.width * scale).toInt()
    val height = (photo.height * scale).toInt()
    val bitmap = photo.scale(width, height)
    val pixels = IntArray(width * height)
    bitmap.getPixels(pixels, 0, width, 0, 0, width, height)
    if (bitmap !== photo) bitmap.recycle()
    val bytes = ByteArray(pixels.size) { i ->
        val p = pixels[i]
        val gray = 77 * (p shr 16 and 255) + 150 * (p shr 8 and 255) + 29 * (p and 255)
        (gray shr 8).toByte()
    }
    return JSONObject().put("mode", if (dice) "dice" else "paper").put("width", width)
        .put("height", height).put("gray", Base64.encodeToString(bytes, Base64.NO_WRAP))
}

// One analyzer per sheet. Only bounded in-memory frames cross into the private QuickJS context.
internal class CameraFeed {
    private class Sample(val proxy: ImageProxy? = null, val stream: Long = 0L,
                         val frozen: CameraFrame? = null,
                         val command: JSONObject? = null)
    private val samples = Channel<Sample>(2, onUndeliveredElement = { it.proxy?.close() })
    private var last = 0L
    @Volatile private var stream = 0L

    // CameraX may invalidate an in-flight proxy as soon as the preview is unbound.
    fun stopStream() { stream++ }

    fun frame(proxy: ImageProxy) {
        val now = SystemClock.elapsedRealtime()
        if (now - last < 160 || !samples.trySend(Sample(proxy, stream)).isSuccess) proxy.close()
        else last = now
    }

    private fun snapshot(sample: Sample): Bitmap? {
        val proxy = sample.proxy ?: return sample.frozen?.bitmap
        try {
            if (sample.stream != stream) return null
            return proxy.toBitmap().takeIf { sample.stream == stream }
        } catch (error: Exception) {
            if (sample.stream == stream) throw error
            return null
        } finally {
            proxy.close()
        }
    }

    fun adjust(frame: CameraFrame, mode: String, point: Offset? = null): Boolean {
        val command = JSONObject().put("mode", mode).put("corners", frame.reading.result.getJSONArray("corners"))
        if (point != null) command.put("point", JSONObject().put("x", point.x.toDouble()).put("y", point.y.toDouble()))
        return samples.trySend(Sample(frozen = frame, command = command)).isSuccess
    }

    suspend fun process(context: Context, dice: Boolean, report: (CameraFrame, Boolean) -> Unit, failed: () -> Unit) {
        val worker = Dispatchers.IO.limitedParallelism(1)
        try {
            withContext(worker) {
                val runtime = QuickJs.create(worker)
                try {
                    var input = ""
                    runtime.defineBinding("frameInput", FunctionBinding { input })
                    val code = context.assets.open("scoretrackrr.js").bufferedReader().use { it.readText() }
                    runtime.evaluate<Any?>(code + "\n;globalThis.inspectFrame = ScoretrackrrEngine.createCameraAnalyzer();void 0;")
                    for (sample in samples) {
                        val image = snapshot(sample) ?: continue
                        input = (sample.command ?: grayFrame(image, dice)).toString()
                        val response = runtime.evaluate<String>("inspectFrame(frameInput())")
                        input = ""
                        val frame = CameraFrame(image, CameraReading(JSONObject(response)))
                        withContext(Dispatchers.Main) {
                            if (sample.frozen != null || sample.stream == stream)
                                report(frame, sample.frozen != null)
                        }
                    }
                } finally { runtime.close() }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            failed()
        } finally { samples.cancel() }
    }
}

@Composable
internal fun BindCamera(feed: CameraFeed, failed: () -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val view = LocalView.current
    DisposableEffect(owner, feed) {
        var active = true
        var provider: ProcessCameraProvider? = null
        val main = ContextCompat.getMainExecutor(context)
        val stream = ImageAnalysis.Builder()
            .setResolutionSelector(ResolutionSelector.Builder().setResolutionStrategy(
                ResolutionStrategy(Size(640,480), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)).build())
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .setTargetRotation(view.display?.rotation ?: Surface.ROTATION_0)
            .setOutputImageRotationEnabled(true)
            .build()
        try {
            val future = ProcessCameraProvider.getInstance(context)
            future.addListener({
                if (active) {
                    try {
                        val service = future.get()
                        provider = service
                        stream.setAnalyzer(main) { proxy ->
                            if (active) feed.frame(proxy) else proxy.close()
                        }
                        service.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, stream)
                    } catch (_: Exception) { failed() }
                }
            }, main)
        } catch (_: Exception) { failed() }
        onDispose {
            active = false
            feed.stopStream()
            stream.clearAnalyzer()
            provider?.unbind(stream)
        }
    }
}
