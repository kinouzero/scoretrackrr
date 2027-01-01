package app.scoretrackrr.mobile

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.Typeface
import android.net.Uri
import android.text.TextPaint
import android.text.TextUtils
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.semantics
import androidx.core.content.FileProvider
import androidx.core.graphics.createBitmap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

@Composable
internal fun FinalPodium(match: JSONObject) {
    val rows = match.scoreRows()
    val game = match.optString("gameId")
    val darts = game == "darts" || game == "cricket"
    fun detail(player: JSONObject) = if (darts || game == "yams" || game == "times-up") ""
        else player.optString("detail").replace("🏆", "").trim()
    val leaders = rows.filter { it.optInt("rank", Int.MAX_VALUE) in 1..3 }
    val tied = leaders.count { it.optInt("rank") == 1 } > 1
    val stacked = leaders.size > 3 || LocalDensity.current.fontScale > 1.3f ||
        screenWidth() < 112.dp * leaders.size
    val colors = MaterialTheme.colorScheme
    val block: @Composable (JSONObject, Modifier) -> Unit = { player, modifier ->
        val rank = player.getInt("rank")
        val color = if (rank == 1) colors.primary else colors.onSurfaceVariant
        Column(modifier.semantics(mergeDescendants = true) {}
            .background(color.copy(alpha = if (rank == 1) .16f else .08f), controlShape)
            .padding(horizontal = 4.dp).padding(top = (if (stacked) 10 else 10 + (3 - rank) * 9).dp, bottom = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            val label = when {
                rank == 1 && tied -> tr(R.string.result_draw)
                rank == 1 && player.optBoolean("winner") -> tr(R.string.match_winner)
                else -> "#$rank"
            }
            Text(label, color = color, fontWeight = FontWeight.Bold)
            MatchAvatar(player, if (rank == 1) 40 else 32)
            Text(player.name, textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold)
            if (!darts) TeamMembers(player, centered = true)
            Text(player.getString("score"), fontWeight = FontWeight.ExtraBold,
                style = if (rank == 1) MaterialTheme.typography.headlineMedium else MaterialTheme.typography.titleLarge)
            if (darts) {
                if (!player.isNull("sets")) Muted(tr(R.string.match_sets, player.getInt("sets")))
                if (!player.isNull("legs")) Muted(tr(R.string.match_legs, player.getInt("legs")))
            }
            val extra = detail(player)
            if (extra.isNotEmpty()) Text(extra, color = colors.onSurfaceVariant, textAlign = TextAlign.Center,
                style = MaterialTheme.typography.bodySmall)
        }
    }
    if (stacked) leaders.forEach { block(it, Modifier.fillMaxWidth()) }
    else Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        leaders.forEach { block(it, Modifier.weight(1f)) }
    }
    if (!darts) {
        for (player in rows.filter { it.optInt("rank", Int.MAX_VALUE) > 3 }) {
            val extra = detail(player)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Column(Modifier.weight(1f)) {
                    Text(player.rankedName, fontWeight = FontWeight.SemiBold)
                    TeamMembers(player)
                }
                if (extra.isNotEmpty()) Text(extra, Modifier.weight(1f), color = colors.onSurfaceVariant)
                Text(player.getString("score"), fontWeight = FontWeight.Bold)
            }
        }
    }
    match.optJSONObject("highlights")?.let { highlights ->
        val seconds = highlights.getInt("seconds")
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
            if (seconds > 0) Tag(tr(R.string.play_total) + " · " + playingTime(seconds))
            Tag(tr(R.string.result_entries) + " · " + highlights.getInt("entries"))
        }
    }
}

internal data class ResultRow(val name: String, val score: String, val winner: Boolean, val legs: Int?, val sets: Int?)

internal val JSONObject.rankedName: String
    get() = if (isNull("rank")) name else "#${getInt("rank")} $name"

internal fun JSONObject.scoreRows(): List<JSONObject> {
    val seats = list("players")
    if (optString("status") != "finished") return seats
    return seats.sortedBy { it.optInt("rank", if (it.optBoolean("winner")) 1 else Int.MAX_VALUE) }
}

internal fun resultRows(match: JSONObject): List<ResultRow> {
    require(match.optString("status") == "finished")
    val darts = match.optString("gameId") in listOf("darts", "cricket")
    return match.scoreRows().map { row ->
        ResultRow(row.rankedName, row.getString("score"), row.optBoolean("winner"),
            row.optInt("legs").takeIf { darts && !row.isNull("legs") },
            row.optInt("sets").takeIf { darts && !row.isNull("sets") })
    }
}

private fun shareCard(context: Context, game: String, date: String, rows: List<ResultRow>, accent: Int): Uri {
    require(rows.size in 1..513)
    val height = 328 + rows.size * 132
    // Bound the bitmap even when reading an unusually large historical roster.
    val scale = minOf(1f, 4096f / height)
    val bitmap = createBitmap((1080 * scale).toInt(), (height * scale).toInt())
    try {
        val canvas = Canvas(bitmap)
        canvas.scale(scale, scale)
        val ink = TextPaint(Paint.ANTI_ALIAS_FLAG)
        ink.shader = LinearGradient(0f, 0f, 1080f, height.toFloat(), 0xFF1E2F59.toInt(), 0xFF091127.toInt(), Shader.TileMode.CLAMP)
        canvas.drawPaint(ink)
        ink.shader = null
        fun line(text: String, x: Float, y: Float, width: Float, size: Float, color: Int, bold: Boolean = false) {
            ink.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            ink.color = color
            ink.textSize = size
            val label = TextUtils.ellipsize(text.replace('\n', ' '), ink, width, TextUtils.TruncateAt.END)
            canvas.drawText(label.toString(), x, y, ink)
        }
        line(context.getString(R.string.app_name), 54f, 80f, 980f, 37f, accent, true)
        line(game, 50f, 176f, 980f, 72f, Color.WHITE, true)
        line(date, 54f, 232f, 980f, 34f, 0xFFBDCAE4.toInt())
        rows.forEachIndexed { index, row ->
            val y = 274f + index * 132f
            ink.color = if (row.winner) accent else 0x20FFFFFF
            canvas.drawRoundRect(48f, y, 1032f, y + 116f, 28f, 28f, ink)
            val color = if (row.winner) 0xFF101A34.toInt() else Color.WHITE
            val stats = listOfNotNull(row.sets?.let { context.getString(R.string.match_sets, it) },
                row.legs?.let { context.getString(R.string.match_legs, it) }).joinToString("   ·   ")
            ink.typeface = Typeface.DEFAULT_BOLD
            ink.textSize = 56f
            val width = ink.measureText(row.score).coerceAtMost(400f)
            line(row.score, 996f - width, y + 78f, width + 1f, 56f, color, true)
            val name = if (row.winner) "🏆  ${row.name}" else row.name
            line(name, 82f, y + if (stats.isEmpty()) 74f else 54f, 872f - width, 44f, color, true)
            if (stats.isNotEmpty()) line(stats, 82f, y + 94f, 872f - width, 30f, color)
        }
        val dir = File(context.cacheDir, "result-cards").apply { mkdirs() }
        dir.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 86_400_000L }?.forEach { it.delete() }
        val file = File.createTempFile("Scoretrackrr-", ".png", dir)
        file.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    } finally {
        bitmap.recycle()
    }
}

@Composable
internal fun ShareResults(store: Engine, match: JSONObject) {
    ShareScores(store, match.name, displayDate(match.optString("updatedAt")).orEmpty(),
        resultRows(match), tr(R.string.share_result))
}

@Composable
internal fun ShareScores(store: Engine, name: String, date: String, rows: List<ResultRow>, title: String) {
    val context = LocalContext.current
    val localized = LocalResources.current
    val accent = scoreColors(true, store.accent).primary
    val scope = rememberCoroutineScope()
    var pending by remember { mutableStateOf(false) }
    OutlineButton(title, LineIcons.Upload, Modifier.fillMaxWidth(), enabled = !pending && !store.busy) {
        pending = true
        scope.launch {
            try {
                val uri = withContext(Dispatchers.IO) {
                    val local = context.createConfigurationContext(localized.configuration)
                    shareCard(local, name, date, rows, accent.toArgb())
                }
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "image/png"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = ClipData.newUri(context.contentResolver, title, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(send, title))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                store.message = R.string.share_failed
            } finally { pending = false }
        }
    }
}
