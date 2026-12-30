@file:Suppress("DEPRECATION")
package app.scoretrackrr.mobile

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.os.SystemClock
import androidx.compose.runtime.*
import androidx.lifecycle.compose.LifecycleResumeEffect
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

private val serviceId = UUID.fromString("442f1570-8a00-9a28-cbe1-e1d4212d53eb")
private val inputId = UUID.fromString("442f1571-8a00-9a28-cbe1-e1d4212d53eb")
private val outputId = UUID.fromString("442f1572-8a00-9a28-cbe1-e1d4212d53eb")
private val cccd = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

internal fun lightPacket(frame: JSONArray): ByteArray? {
    // The full-ring RGB fade is a device command. Sector patterns use one byte per number.
    if (frame.length() != 20 && !(frame.length() == 16 && frame.optInt(0) == 0x1f)) return null
    val bytes = ByteArray(frame.length())
    for (i in bytes.indices) {
        val n = frame.optInt(i, -1)
        if (n !in 0..255) return null
        bytes[i] = n.toByte()
    }
    return bytes
}

private const val FRAME_LIMIT = 256
private val boardToken = Regex("BTN|OUT|[0-9]{1,2}[.][0-9]")

internal fun boardPermissions() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
    arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

internal fun JSONObject?.isBoardMatch(matchId: String): Boolean =
    this != null && id == matchId && optString("status") == "in_progress" &&
        (optString("gameId") == "darts" || optString("gameId") == "cricket")

internal fun String.manualBoardAction() = this == "dart" || this == "visit" || this == "handoff"

// Keep received throws during an automatic reconnect, but never replay them
// after the user disconnected, even if they then selected the same match.
internal class BoardSession(val matchId: String, val awaitingRematch: Boolean = false) {
    val frames = BoardFrames()
    fun accepts(active: BoardSession?, match: JSONObject?) =
        active === this && !awaitingRematch && match.isBoardMatch(matchId)

    // Only an explicit rematch of the displayed result can take over this link.
    // A new session discards partial darts and queued callbacks from the old game.
    fun after(op: String, requested: String, previous: JSONObject?, current: JSONObject?): BoardSession? {
        if (previous?.id != matchId || current == null ||
            previous.optString("gameId") != current.optString("gameId")) return null
        if (current.id != matchId) {
            if (op != "rematch" || requested != matchId || !awaitingRematch ||
                previous.optString("status") != "finished" || !current.isBoardMatch(current.id)) return null
            return BoardSession(current.id)
        }
        val finished = current.optString("status") == "finished"
        if (!finished && !current.isBoardMatch(matchId)) return null
        return if (finished == awaitingRematch) this else BoardSession(matchId, finished)
    }
}

// A BLE notification can contain multiple messages or a partial message.
internal class BoardFrames {
    private val pending = StringBuilder()
    private var overflow = false
    private var lastButton: Long? = null

    fun reconnect() {
        // A fragment cannot span two links. Keep the physical button debounce.
        pending.clear()
        overflow = false
    }

    fun advanced(now: Long) { lastButton = now }

    fun dispatch(chunk: String, now: Long, receive: (String) -> Unit) {
        if (chunk.length !in 1..FRAME_LIMIT) return reconnect()
        val batch = accept(chunk, now)
        if (batch.isEmpty()) return
        if (batch.length <= FRAME_LIMIT) return receive(batch)
        // The previous notification can contribute up to four additional bytes.
        val split = batch.lastIndexOf('@', FRAME_LIMIT - 1) + 1
        receive(batch.substring(0, split))
        receive(batch.substring(split))
    }

    fun accept(chunk: String, now: Long): String = buildString {
        for (c in chunk) {
            when {
                c == '@' -> {
                    val token = pending.toString()
                    pending.clear()
                    if (!overflow && boardToken.matches(token)) {
                        val button = token == "BTN"
                        if (!button || lastButton?.let { now - it > 450 } != false) {
                            if (button) advanced(now)
                            append(token).append('@')
                        }
                    }
                    overflow = false
                }
                c.isWhitespace() && pending.isEmpty() -> Unit
                pending.length >= 4 || c !in '!'..'~' -> overflow = true
                else -> pending.append(c)
            }
        }
    }
}

// BLE callbacks can wait both on the main thread and in the scoring queue. A new
// foreground interval must not accept notifications buffered before a pause.
internal class BoardInput {
    @Volatile var interval: Any? = null
        private set

    fun resume() { interval = Any() }
    fun changeSession() { if (interval != null) resume() }
    fun pause(session: BoardSession?) {
        interval = null
        session?.frames?.reconnect()
    }

    fun accepts(captured: Any?) = captured != null && captured === interval
}

@Composable
internal fun BoardLifecycle(board: GranBoard) {
    LifecycleResumeEffect(board) {
        board.resumeInput()
        onPauseOrDispose { board.pauseInput() }
    }
}

private const val LIGHT_INTERVAL = 145L

// All GATT calls and state transitions run on main. Ignore callbacks from closed sessions.
@SuppressLint("MissingPermission")
internal class GranBoard(private val context: Context, private val receive: (String, String) -> Unit) {
    var connecting by mutableStateOf(false)
        private set
    var connected by mutableStateOf(false)
        private set
    var error by mutableStateOf(false)
    private val handler = Handler(Looper.getMainLooper())
    private var scan: ScanCallback? = null
    private var link: BluetoothGatt? = null
    private var output: BluetoothGattCharacteristic? = null
    private var input: BluetoothGattCharacteristic? = null
    private var retry = 0
    private val timeout = Runnable { fail() }
    private var lights = 0L
    private var finishing = false
    var session by mutableStateOf<BoardSession?>(null)
        private set
    val notifications = BoardInput()
    val accepting get() = connected && !finishing && session?.awaitingRematch == false &&
        notifications.interval != null

    fun resumeInput() {
        notifications.resume()
        if (accepting) session?.let { receive(it.matchId, "READY") }
    }

    fun pauseInput() = notifications.pause(session)

    private val scanner get() = context.getSystemService(BluetoothManager::class.java)?.adapter?.bluetoothLeScanner

    fun connect(matchId: String) {
        disconnect()
        session = BoardSession(matchId)
        error = false
        connecting = true
        val callback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                if (scan !== this) return
                stopScan()
                open(result.device)
            }
            override fun onScanFailed(errorCode: Int) { if (scan === this) fail() }
        }
        try {
            val ble = scanner ?: return fail()
            scan = callback
            ble.startScan(listOf(ScanFilter.Builder().setServiceUuid(ParcelUuid(serviceId)).build()),
                ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), callback)
            handler.postDelayed(timeout, 15000)
        } catch (_: RuntimeException) { fail() }
    }

    private fun stopScan() {
        handler.removeCallbacks(timeout)
        scan?.let { runCatching { scanner?.stopScan(it) }.onFailure { error = true } }
        scan = null
    }

    private fun open(device: BluetoothDevice) {
        try {
            link = device.connectGatt(context, false, callbacks, BluetoothDevice.TRANSPORT_LE) ?: return fail()
            handler.postDelayed(timeout, 14000)
        } catch (_: RuntimeException) { fail() }
    }

    private fun update(gatt: BluetoothGatt, action: () -> Unit) {
        handler.post {
            if (link === gatt) try { action() } catch (_: RuntimeException) { fail() }
        }
    }

    private val callbacks = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, state: Int) = update(gatt) {
            if (state == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                if (!gatt.discoverServices()) fail()
            } else if (state == BluetoothProfile.STATE_DISCONNECTED || status != BluetoothGatt.GATT_SUCCESS) {
                handler.removeCallbacks(timeout)
                if (finishing) return@update disconnect()
                val device = gatt.device
                link = null
                input = null
                output = null
                session?.frames?.reconnect()
                gatt.close()
                connected = false
                connecting = true
                if (++retry > 3) fail() else handler.postDelayed({ open(device) }, 1200L * retry)
            }
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) = update(gatt) {
            val service = gatt.getService(serviceId)
            if (status != BluetoothGatt.GATT_SUCCESS || service == null) return@update fail()
            output = service.getCharacteristic(outputId)
            val notify = service.characteristics.filter {
                it.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0
            }
            val source = notify.find { it.uuid == inputId } ?: notify.singleOrNull() ?: return@update fail()
            input = source
            if (!gatt.setCharacteristicNotification(source, true)) return@update fail()
            val descriptor = source.getDescriptor(cccd) ?: return@update fail()
            val bytes = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            val accepted = if (Build.VERSION.SDK_INT >= 33) {
                gatt.writeDescriptor(descriptor, bytes) == BluetoothStatusCodes.SUCCESS
            } else {
                descriptor.value = bytes
                gatt.writeDescriptor(descriptor)
            }
            if (!accepted) fail()
        }

        override fun onDescriptorWrite(gatt: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) =
            update(gatt) {
                if (descriptor.uuid != cccd || status != BluetoothGatt.GATT_SUCCESS) return@update fail()
                handler.removeCallbacks(timeout)
                retry = 0
                connected = true
                connecting = false
                if (accepting) session?.let { receive(it.matchId, "READY") }
            }

        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic,
                                             value: ByteArray) = read(gatt, characteristic, value)
        @Deprecated("API 32 callback")
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT < 33) characteristic.value?.let { read(gatt, characteristic, it.copyOf()) }
        }
    }

    private fun read(gatt: BluetoothGatt, source: BluetoothGattCharacteristic, bytes: ByteArray) {
        val captured = notifications.interval ?: return
        // Drop the buffered fragment too when the transport loses a packet.
        val chunk = if (bytes.size <= FRAME_LIMIT) bytes.toString(Charsets.US_ASCII) else ""
        val now = SystemClock.elapsedRealtime()
        update(gatt) {
            if (notifications.accepts(captured) && accepting && source.uuid == input?.uuid) {
                val active = session ?: return@update
                active.frames.dispatch(chunk, now) { receive(active.matchId, it) }
            }
        }
    }

    fun advancedOnScreen() { session?.frames?.advanced(SystemClock.elapsedRealtime()) }

    fun updateMatch(op: String, requested: String, previous: JSONObject?, current: JSONObject?, frames: JSONArray?) {
        val before = session ?: return
        val next = before.after(op, requested, previous, current) ?: return disconnect()
        if (next !== before) {
            lights++ // Cancel delayed victory frames without closing the GATT connection.
            session = next
            // Debounce a trailing board button, but accept the opening dart immediately.
            if (next.matchId != before.matchId) advancedOnScreen()
            notifications.changeSession()
        }
        if (next.awaitingRematch && current?.has("rematchIssue") == true) return finish(frames)
        if (next !== before && accepting && frames == null) receive(next.matchId, "READY")
        else if (frames != null) write(frames)
    }

    fun finish(frames: JSONArray?) {
        if (!connected || frames == null || frames.length() == 0) return disconnect()
        finishing = true
        write(frames)
        handler.postDelayed({ disconnect() }, frames.length().coerceAtMost(64) * LIGHT_INTERVAL)
    }

    fun write(frames: JSONArray) {
        if (frames.length() == 0) return
        val gatt = link ?: return
        val dest = output ?: return
        val mode = when {
            dest.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0 ->
                BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
            dest.properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0 ->
                BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            else -> return
        }
        val generation = ++lights
        repeat(frames.length().coerceAtMost(64)) { i ->
            val values = frames.optJSONArray(i) ?: return@repeat
            val bytes = lightPacket(values) ?: return@repeat
            handler.postDelayed({
                if (lights == generation && link === gatt && connected) try {
                    if (Build.VERSION.SDK_INT >= 33) gatt.writeCharacteristic(dest, bytes, mode)
                    else {
                        dest.writeType = mode
                        dest.value = bytes
                        gatt.writeCharacteristic(dest)
                    }
                } catch (_: SecurityException) { fail() }
            }, i * LIGHT_INTERVAL)
        }
    }

    private fun fail() {
        disconnect()
        error = true
    }

    fun disconnect() {
        handler.removeCallbacksAndMessages(null)
        stopScan()
        finishing = false
        session = null
        connected = false
        connecting = false
        retry = 0
        input = null
        output = null
        link?.let {
            runCatching { it.disconnect() }.onFailure { error = true }
            runCatching { it.close() }.onFailure { error = true }
        }
        link = null
    }
}
