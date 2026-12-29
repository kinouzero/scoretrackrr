package app.scoretrackrr.mobile

import android.app.Activity
import android.app.Presentation
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.os.SystemClock
import android.util.TypedValue
import android.view.Display
import android.view.Gravity
import android.view.WindowManager
import android.widget.Chronometer
import android.widget.LinearLayout
import android.widget.TextView
import androidx.compose.runtime.*
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import org.json.JSONObject

/** Render a separate scoreboard on Android presentation displays. No forms, photos or hidden bids. */
private class ScorePresentation(activity: Activity, display: Display) : Presentation(activity, display) {
    private val page = LinearLayout(context)
    private val white = Color.WHITE
    private val blue = Color.rgb(161, 197, 255)
    private val bright = Color.rgb(117, 244, 191)
    private val pad = (context.resources.displayMetrics.density * 8).toInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        page.orientation = LinearLayout.VERTICAL
        page.setBackgroundColor(Color.rgb(12, 21, 41))
        page.setPadding(pad * 3, pad * 2, pad * 3, pad * 2)
        setContentView(page)
    }

    private fun text(label: String, tint: Int, maximum: Int) = TextView(context).apply {
        text = label
        gravity = Gravity.CENTER
        setTextColor(tint)
        setTypeface(typeface, Typeface.BOLD)
        maxLines = 1
        setAutoSizeTextTypeUniformWithConfiguration(9, maximum, 2, TypedValue.COMPLEX_UNIT_SP)
    }

    private fun row(weight: Float) = LinearLayout.LayoutParams(-1, 0, weight)
    private fun cell() = LinearLayout.LayoutParams(0, -1, 1f)

    fun render(match: JSONObject, language: String) {
        val strings = context.matchResources(language)
        val players = match.list("players")
        page.removeAllViews()
        val top = LinearLayout(context)
        val title = listOf(match.name, match.optString("round")).filter(String::isNotBlank).joinToString("   ·   ")
        top.addView(text(title, white, 48), cell())
        val deadline = match.optLong("deadline")
        if (deadline > System.currentTimeMillis()) {
            top.addView(Chronometer(context).apply {
                gravity = Gravity.CENTER
                setTextColor(bright)
                textSize = 32f
                isCountDown = true
                base = SystemClock.elapsedRealtime() + deadline - System.currentTimeMillis()
                setOnChronometerTickListener {
                    if (SystemClock.elapsedRealtime() >= it.base) {
                        it.stop()
                        it.text = strings.getString(R.string.live_timer)
                    }
                }
                start()
            }, LinearLayout.LayoutParams(-2, -1))
        }
        page.addView(top, row(1f))
        val columns = when (players.size) { 0, 1 -> 1; in 2..6 -> 2; in 7..9 -> 3; else -> 4 }
        val groups = players.chunked(columns)
        groups.forEach { group ->
            val line = LinearLayout(context)
            group.forEach { player ->
                val winner = player.optBoolean("winner")
                val active = player.optBoolean("active")
                val color = when { winner -> bright; active -> blue; else -> white }
                val box = LinearLayout(context).apply {
                    orientation = LinearLayout.VERTICAL
                    setPadding(pad, pad, pad, pad)
                    background = GradientDrawable().apply {
                        cornerRadius = pad.toFloat() * 2
                        setColor(Color.rgb(28, 44, 75))
                        if (winner || active) setStroke(maxOf(2, pad / 3), color)
                    }
                }
                val name = player.optString("member").takeIf { active && it.isNotBlank() }
                    ?.let { player.name + " · " + it } ?: player.name
                box.addView(text(name, color, 48), row(1f))
                box.addView(text(player.getString("score"), color, 170), row(2.5f))
                line.addView(box, cell().apply { setMargins(pad, pad, pad, pad) })
            }
            page.addView(line, row(5f / groups.size))
        }
        val winners = players.filter { it.optBoolean("winner") }.joinToString(", ") { it.name }
        val current = players.firstOrNull { it.optBoolean("active") }
        val footer = when {
            winners.isNotEmpty() -> strings.getString(R.string.live_winner, winners)
            match.optString("status") == "finished" -> strings.getString(R.string.live_finished)
            match.optString("pendingOwner").isNotBlank() -> match.optString("waitForButton")
            current != null -> listOf(strings.getString(R.string.live_turn, current.optString("member").ifBlank { current.name }),
                match.firstCheckout().joinToString("   →   ")).filter(String::isNotBlank).joinToString("     ")
            else -> ""
        }
        if (footer.isNotBlank()) page.addView(text(footer, bright, 36), row(.8f))
    }
}

@Composable
internal fun ExternalScores(activity: Activity, lifecycle: Lifecycle, store: Engine) {
    if (LiveOption.Screen !in store.liveOptions) return
    val match = store.current?.takeIf { it.optString("status") in listOf("in_progress", "finished") } ?: return
    val manager = remember(activity) { activity.getSystemService(DisplayManager::class.java) }
    var display by remember { mutableStateOf<ScorePresentation?>(null) }
    DisposableEffect(activity, manager) {
        fun update() {
            val connected = manager.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).firstOrNull()
                ?.takeIf { lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) && it.isValid }
            if (display?.display?.displayId == connected?.displayId && display?.isShowing == true) return
            display?.dismiss()
            display = null
            if (connected != null) {
                try {
                    display = ScorePresentation(activity, connected).also { it.show() }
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
    LaunchedEffect(match, display, store.locale) {
        display?.takeIf { it.isShowing }?.render(match, store.locale)
    }
}
