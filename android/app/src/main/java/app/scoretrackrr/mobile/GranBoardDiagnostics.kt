package app.scoretrackrr.mobile

import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.pm.PackageManager
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import org.json.JSONObject

internal data class BoardReport(
    val hits: Int = 0, val presses: Int = 0, val sector: Int? = null, val multiplier: Int = 1
) {
    fun receive(test: JSONObject): BoardReport {
        val segments = test.list("hits")
        val last = segments.lastOrNull()
        return BoardReport(hits + segments.size, presses + if (test.optBoolean("button")) 1 else 0,
            last?.getInt("sector") ?: sector, last?.getInt("multiplier") ?: multiplier)
    }
}

// Keep this connection separate from Engine.board. A test frame never enters the scoring queue.
private class DiagnosticSession(context: Context, private val store: Engine, private val scope: CoroutineScope) {
    val board = GranBoard(context) { _, frame -> test(frame) }
    var report by mutableStateOf(BoardReport())
        private set
    private var generation = 0

    fun test(frame: String) {
        val source = board.session
        val interval = board.notifications.interval
        val serial = generation
        scope.launch {
            val result = store.diagnose(frame)
            if (!board.notifications.accepts(interval) || source !== board.session ||
                serial != generation || !store.canDiagnose) return@launch
            if (result == null) {
                store.message = R.string.read_failed
                return@launch
            }
            report = report.receive(result)
            if (board.accepting) result.optJSONArray("boardWrites")?.let(board::write)
            store.playDartSound(result)
        }
    }

    fun reset() {
        generation++
        report = BoardReport()
    }

    fun close() {
        generation++
        board.disconnect()
        store.stopDartSound()
    }
}

private fun bluetoothError(context: Context): Int {
    if (boardPermissions().any { context.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED })
        return R.string.diag_permission
    return try {
        if (context.getSystemService(BluetoothManager::class.java)?.adapter?.isEnabled == false)
            R.string.diag_disabled else R.string.ble_failed
    } catch (_: SecurityException) {
        R.string.diag_permission
    }
}

@Composable
internal fun DiagnosticScreen(store: Engine, close: () -> Unit) {
    BlockDriveEdits(store.drive)
    val context = LocalContext.current.applicationContext
    val supported = remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) }
    val scope = rememberCoroutineScope()
    val session = remember { DiagnosticSession(context, store, scope) }
    DisposableEffect(session) { onDispose { session.close() } }
    val board = session.board
    BoardLifecycle(board)
    val toggle = boardToggle(board, "diagnostic") { store.canDiagnose }
    val active = board.connected || board.connecting
    val status = when {
        !supported -> R.string.diag_no_bluetooth
        board.connected -> R.string.connected
        board.connecting -> R.string.connecting
        board.error -> bluetoothError(context)
        else -> R.string.diag_disconnected
    }
    val report = session.report
    val segment = when (report.sector) {
        null -> tr(R.string.diag_empty)
        0 -> tr(R.string.diag_miss)
        25 -> tr(if (report.multiplier == 2) R.string.diag_double_bull else R.string.match_bull)
        else -> tr(R.string.diag_hit, report.sector, report.multiplier, report.sector * report.multiplier)
    }
    Page {
        item {
            PageHeader(LineIcons.Darts, tr(R.string.diag_title)) {
                OutlineButton(tr(R.string.back), LineIcons.ArrowLeft, onClick = close)
            }
        }
        item {
            Panel {
                Muted(tr(R.string.diag_intro))
                Text(tr(status), Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    color = when {
                        board.error -> MaterialTheme.colorScheme.error
                        board.connected -> MaterialTheme.colorScheme.tertiary
                        else -> MaterialTheme.colorScheme.onSurface
                    })
                Primary(tr(if (active) R.string.diag_disconnect else R.string.diag_connect),
                    LineIcons.Bluetooth, supported && toggle != null && !store.busy) { toggle?.invoke() }
            }
        }
        item {
            Panel {
                Section(LineIcons.Darts, tr(R.string.diag_throws))
                Column(Modifier.semantics { liveRegion = LiveRegionMode.Polite }, verticalArrangement = spacing) {
                    Title(segment)
                    Text(tr(R.string.diag_counts, report.hits, report.presses))
                }
                OutlineButton(tr(R.string.match_reset_clock), LineIcons.Replay,
                    enabled = report.hits != 0 || report.presses != 0, onClick = session::reset)
            }
        }
        item {
            Panel {
                Section(LineIcons.Sparkle, tr(R.string.diag_lights))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    for ((frame, label) in listOf("READY" to R.string.diag_green, "RED" to R.string.diag_red,
                        "BLUE" to R.string.accent_blue, "WIN" to R.string.diag_win, "OFF" to R.string.diag_off)) {
                        OutlineButton(tr(label), LineIcons.Sun, enabled = board.connected) { session.test(frame) }
                    }
                }
                HorizontalDivider()
                Toggle(tr(R.string.settings_darts_sound), store.sound) { store.toggleSound() }
                OutlineButton(tr(R.string.preview_triple), LineIcons.Play, enabled = store.sound) { session.test("TEST") }
            }
        }
    }
}
