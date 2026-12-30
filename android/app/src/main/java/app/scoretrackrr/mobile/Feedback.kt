package app.scoretrackrr.mobile

import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalView
import kotlinx.coroutines.delay
import org.json.JSONObject

internal enum class Feedback { Selection, Confirm, Error, Victory }

internal val LocalScoreSelection = staticCompositionLocalOf<() -> Unit> { {} }

internal fun scoreFeedback(op: String, previous: JSONObject?, updated: JSONObject?): Feedback? {
    if (op !in listOf("score", "correct", "board", "remote", "undo") || previous == null ||
        updated == null || previous.id != updated.id ||
        previous.optString("revision") == updated.optString("revision")) return null
    return if (previous.optString("status") != "finished" && updated.optString("status") == "finished")
        Feedback.Victory else Feedback.Confirm
}

@Composable
internal fun GameFeedback(store: Engine) {
    val screen = LocalView.current
    LaunchedEffect(screen, store.haptics) {
        if (!store.haptics) return@LaunchedEffect
        store.feedback.collect { feedback ->
            if (!screen.hasWindowFocus()) return@collect
            val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) HapticFeedbackConstants.CONFIRM
                else HapticFeedbackConstants.KEYBOARD_TAP
            val error = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) HapticFeedbackConstants.REJECT
                else HapticFeedbackConstants.LONG_PRESS
            screen.performHapticFeedback(when (feedback) {
                Feedback.Selection -> HapticFeedbackConstants.CLOCK_TICK
                Feedback.Error -> error
                Feedback.Confirm, Feedback.Victory -> confirm
            })
            if (feedback == Feedback.Victory) {
                delay(115)
                if (screen.hasWindowFocus()) screen.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            }
        }
    }
}
