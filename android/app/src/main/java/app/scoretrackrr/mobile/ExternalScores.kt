package app.scoretrackrr.mobile

import android.app.Presentation
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.view.Display
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import kotlinx.coroutines.delay
import org.json.JSONObject
import kotlin.math.min

internal data class AudienceSide(
    val name: String, val score: String, val role: String, val primary: String, val secondary: String,
    val progress: Float?, val marks: List<Int>, val memberNames: List<String> = emptyList()
)

internal data class AudienceBoard(
    val title: String, val round: String, val headline: String, val context: String, val highlight: String,
    val players: List<AudienceSide>, val deadline: Long, val seconds: Int?
)

// Only the public projection crosses into the presentation window.
internal fun JSONObject.audienceBoard(practice: Boolean = false): AudienceBoard? {
    val statuses = if (practice) listOf("active", "won", "lost", "draw", "expired", "limit")
        else listOf("in_progress", "finished")
    if (optString("status") !in statuses) return null
    val board = optJSONObject("audience") ?: return null
    val sides = board.list("players").map { side ->
        val marks = side.optJSONArray("marks")?.takeIf { it.length() == 7 }
        AudienceSide(side.name, side.getString("score"), side.optString("role"), side.optString("primary"),
            side.optString("secondary"), side.optDouble("progress").toFloat().takeIf { it in 0f..1f },
            if (marks == null) emptyList() else List(7) { marks.optInt(it) }, side.strings("memberNames"))
    }
    if (sides.isEmpty()) return null
    return AudienceBoard(board.optString("title"), board.optString("round"), board.optString("headline"),
        board.optString("context"), board.optString("highlight"), sides, board.optLong("deadline"),
        board.optInt("seconds", -1).takeIf { it >= 0 })
}

// Maximize the smaller card dimension while reserving enough width for names and statistics.
internal fun audienceColumns(count: Int, aspect: Float): Int = (1..count).maxBy { columns ->
    val rows = (count + columns - 1) / columns
    min(aspect / (1.25f * columns), 1f / rows)
}

private val pale = Color(0xFFBCD2F5)
private val mint = Color(0xFF80F5D0)
private val amber = Color(0xFFFFCF78)

@Composable
private fun BoardText(value: String, modifier: Modifier, color: Color = Color.White,
                      align: Alignment = Alignment.Center, size: Int = 60, maxLines: Int = 1) {
    BoxWithConstraints(modifier, contentAlignment = align) {
        val maximum = with(LocalDensity.current) { (maxHeight * .74f).toSp().value.coerceIn(7f, size.toFloat()) }
        // Resizing the display or changing the number of rows must reset the previous auto-fit.
        key(maximum) {
            BasicText(value, style = TextStyle(color = color, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center),
                maxLines = maxLines,
                overflow = TextOverflow.Ellipsis,
                autoSize = TextAutoSize.StepBased(minFontSize = 7.sp, maxFontSize = maximum.sp))
        }
    }
}

@Composable
private fun BoardClock(board: AudienceBoard, modifier: Modifier) {
    val end = board.deadline
    fun remaining() = if (end > 0) secondsLeft(end, System.currentTimeMillis(), Int.MAX_VALUE)
        else board.seconds ?: 0
    var seconds by remember(end, board.seconds) { mutableIntStateOf(remaining()) }
    LaunchedEffect(end, board.seconds) {
        while (end > 0 && seconds > 0) {
            delay((end - System.currentTimeMillis() - (seconds - 1) * 1000L).coerceIn(1L, 1000L))
            seconds = remaining()
        }
    }
    BoardText(if (seconds == 0) tr(R.string.live_timer) else tr(R.string.match_clock, seconds / 60, seconds % 60),
        modifier, if (seconds <= 5) amber else mint, Alignment.CenterEnd, 100)
}

@Composable
private fun AudienceCard(side: AudienceSide, modifier: Modifier) {
    val accent = when (side.role) {
        "winner" -> amber
        "active" -> mint
        "waiting" -> pale
        else -> Color.White
    }
    val shape = RoundedCornerShape(percent = 7)
    val frame = if (side.role == "idle") Modifier else Modifier.border(2.dp, accent, shape)
    val surface = when (side.role) {
        "winner" -> Color(0xFF393338)
        "active" -> Color(0xFF1F3E51)
        else -> Color(0xFF192B49)
    }
    Column(modifier.background(surface, shape).then(frame).padding(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.weight(1.3f).fillMaxWidth(.94f), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally)) {
            val icon = when (side.role) {
                "winner" -> LineIcons.StarFilled
                "active" -> LineIcons.Play
                "waiting" -> LineIcons.Pause
                else -> null
            }
            if (icon != null) Icon(icon, null, Modifier.fillMaxHeight(.60f).aspectRatio(1f), tint = accent)
            BoardText(side.name, Modifier.weight(1f, fill = false).fillMaxHeight(), accent, size = 94)
        }
        if (side.memberNames.isNotEmpty()) BoardText(side.memberNames.joinToString(" · "),
            Modifier.weight(1.2f).fillMaxWidth(.95f), pale, maxLines = 2)
        BoardText(side.score, Modifier.weight(4f).fillMaxWidth(.94f), accent, size = 380)
        if (side.primary.isNotBlank()) BoardText(side.primary, Modifier.weight(1f).fillMaxWidth(.95f))
        if (side.secondary.isNotBlank()) BoardText(side.secondary, Modifier.weight(.9f).fillMaxWidth(.95f), pale)
        if (side.marks.isNotEmpty()) {
            Row(Modifier.weight(1.9f).fillMaxWidth(.96f)) {
                side.marks.forEachIndexed { index, count ->
                    Column(Modifier.weight(1f)) {
                        BoardText(if (index == 6) tr(R.string.match_bull) else (20 - index).toString(),
                            Modifier.weight(1f).fillMaxWidth(), pale)
                        BoardText(cricketMark(count), Modifier.weight(1.2f).fillMaxWidth(),
                            if (count >= 3) mint else Color.White)
                    }
                }
            }
        }
        side.progress?.let { progress ->
            Box(Modifier.fillMaxWidth(.91f).padding(vertical = 2.dp).height(5.dp).background(Color.White.copy(alpha = .14f))) {
                Box(Modifier.fillMaxHeight().fillMaxWidth(progress).background(if (accent == Color.White) pale else accent))
            }
        }
    }
}

@Composable
private fun AudienceScores(board: AudienceBoard) {
    val background = Brush.linearGradient(listOf(Color(0xFF112846), Color(0xFF060C1B)))
    BoxWithConstraints(Modifier.fillMaxSize().background(background).windowInsetsPadding(WindowInsets.safeDrawing)) {
        val gap = minOf(maxWidth, maxHeight) * .017f
        val title = listOf(board.title, board.round).filter(String::isNotBlank).joinToString("   ·   ")
        Column(Modifier.fillMaxSize().padding(horizontal = maxWidth * .04f, vertical = maxHeight * .04f),
            verticalArrangement = Arrangement.spacedBy(gap)) {
            Row(Modifier.fillMaxWidth().weight(.95f), horizontalArrangement = Arrangement.spacedBy(gap)) {
                BoardText(title, Modifier.fillMaxHeight().weight(3f), pale, Alignment.CenterStart)
                if (board.deadline > 0 || board.seconds != null)
                    BoardClock(board, Modifier.fillMaxHeight().weight(1f))
            }
            if (board.headline.isNotBlank() || board.context.isNotBlank()) {
                Row(Modifier.fillMaxWidth().weight(1.25f), horizontalArrangement = Arrangement.spacedBy(gap)) {
                    if (board.headline.isNotBlank()) {
                        val won = board.players.any { it.role == "winner" }
                        BoardText(board.headline, Modifier.weight(1f).fillMaxHeight(),
                            if (won) amber else mint, Alignment.CenterStart, 95)
                    }
                    if (board.context.isNotBlank())
                        BoardText(board.context, Modifier.weight(1f).fillMaxHeight(), align = Alignment.CenterEnd)
                }
            }
            BoxWithConstraints(Modifier.fillMaxWidth().weight(7.5f)) {
                val columns = audienceColumns(board.players.size, maxWidth / maxHeight)
                val width = (maxWidth - gap * (columns - 1)) / columns
                Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(gap)) {
                    board.players.chunked(columns).forEach { group ->
                        Row(Modifier.fillMaxWidth().weight(1f),
                            horizontalArrangement = Arrangement.spacedBy(gap, Alignment.CenterHorizontally)) {
                            group.forEach { side -> AudienceCard(side, Modifier.fillMaxHeight().width(width)) }
                        }
                    }
                }
            }
            if (board.highlight.isNotBlank()) BoardText(board.highlight,
                Modifier.fillMaxWidth().weight(1f), pale, size = 80)
        }
    }
}

internal class ScorePresentation(
    private val host: ComponentActivity, display: Display, private val board: State<AudienceBoard>,
    private val language: State<String>
) : Presentation(host, display) {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window?.decorView?.apply {
            setViewTreeLifecycleOwner(host)
            setViewTreeSavedStateRegistryOwner(host)
        }
        setContentView(ComposeView(context).apply {
            setContent {
                val strings = remember(language.value) { context.matchResources(language.value) }
                CompositionLocalProvider(LocalResources provides strings) { AudienceScores(board.value) }
            }
        })
    }
}

@Composable
internal fun ExternalScores(activity: ComponentActivity, lifecycle: Lifecycle, store: Engine) {
    if (LiveOption.Screen !in store.liveOptions) return
    val practice = store.practiceSession
    val audience = remember(practice, store.current) {
        if (practice != null) practice.audienceBoard(practice = true) else store.current?.audienceBoard()
    } ?: return
    val board = rememberUpdatedState(audience)
    val language = rememberUpdatedState(store.locale)
    val manager = remember(activity) { activity.getSystemService(DisplayManager::class.java) }
    DisposableEffect(activity, lifecycle, manager) {
        var display: ScorePresentation? = null
        fun update() {
            val connected = manager.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).firstOrNull()
                ?.takeIf { lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) && it.isValid }
            if (display?.display?.displayId == connected?.displayId && display?.isShowing == true) return
            display?.dismiss()
            display = null
            if (connected != null) {
                try {
                    display = ScorePresentation(activity, connected, board, language).also { it.show() }
                } catch (_: WindowManager.InvalidDisplayException) {
                    store.message = R.string.live_no_screen
                } catch (_: WindowManager.BadTokenException) {
                    store.message = R.string.live_no_screen
                }
            }
        }
        val listener = object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(id: Int) = update()
            override fun onDisplayRemoved(id: Int) = update()
            override fun onDisplayChanged(id: Int) = update()
        }
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_START || event == Lifecycle.Event.ON_STOP) update()
        }
        manager.registerDisplayListener(listener, null)
        lifecycle.addObserver(observer)
        update()
        onDispose {
            lifecycle.removeObserver(observer)
            manager.unregisterDisplayListener(listener)
            display?.dismiss()
            display = null
        }
    }
}
