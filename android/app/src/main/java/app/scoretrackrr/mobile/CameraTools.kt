package app.scoretrackrr.mobile

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.delay

@Composable
internal fun CameraTool(count: Int, enabled: Boolean, apply: (List<Int>) -> Unit = {}) {
    var open by remember { mutableStateOf(false) }
    val title = tr(if (count == 0) R.string.cam_measure else R.string.cam_dice)
    OutlineButton(title, LineIcons.Photo, Modifier.fillMaxWidth(), enabled) { open = true }
    if (open) Dialog({ open = false }, DialogProperties(usePlatformDefaultWidth = false,
        securePolicy = SecureFlagPolicy.SecureOn)) {
        Surface(modifier = Modifier.fillMaxSize()) {
            Column(Modifier.safeDrawingPadding().padding(16.dp), verticalArrangement = spacing) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Title(title, Modifier.weight(1f))
                    IconButton(onClick = { open = false }) {
                        Icon(LineIcons.Close, tr(R.string.cam_close))
                    }
                }
                LiveCamera(count) { values ->
                    apply(values)
                    open = false
                }
            }
        }
    }
}

@Composable
private fun LiveCamera(count: Int, apply: (List<Int>) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val measure = count == 0
    var access by remember { mutableStateOf(false) }
    var problem by remember { mutableIntStateOf(0) }
    var session by remember { mutableStateOf<CameraFeed?>(null) }
    var frame by remember { mutableStateOf<CameraFrame?>(null) }
    var fixed by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var choices by remember { mutableStateOf(listOf<Int>()) }

    fun fail() { problem = R.string.cam_unavailable; frame = null }
    fun granted() = context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed) access = true else problem = R.string.cam_denied
    }
    LaunchedEffect(Unit) {
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) fail()
        else if (granted()) access = true
        else request.launch(Manifest.permission.CAMERA)
    }
    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_START) {
                if (granted()) {
                    if (problem == R.string.cam_denied) problem = 0
                    access = true
                } else if (access) {
                    access = false
                    problem = R.string.cam_denied
                }
                session = CameraFeed()
            } else if (event == Lifecycle.Event.ON_STOP) {
                session = null
                frame = null
                choices = emptyList()
                fixed = false
                busy = false
            }
        }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer) }
    }
    val camera = session
    if (access && camera != null && problem == 0) {
        fun unavailable() { if (session === camera) fail() }
        LaunchedEffect(camera) {
            camera.process(context.applicationContext, !measure, { next, edited ->
                if (session === camera && fixed == edited) {
                    frame = next
                    if (edited) busy = false
                }
            }, ::unavailable)
        }
        if (!fixed) {
            BindCamera(camera, ::unavailable)
            LaunchedEffect(camera) {
                delay(6000)
                if (frame == null && owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) unavailable()
            }
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val limit = maxHeight * 0.53f
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = spacing) {
            val snapshot = frame
            if (problem != 0) Text(tr(problem))
            else if (snapshot == null || camera == null) CircularProgressIndicator()
            else {
                val reading = snapshot.reading
                fun adjust(mode: String, point: Offset? = null) {
                    if (!busy) busy = camera.adjust(snapshot, mode, point)
                }
                val aspect = snapshot.bitmap.width.toFloat() / snapshot.bitmap.height
                val overlay = if (fixed && measure) Modifier.pointerInput(snapshot) {
                    detectTapGestures { point ->
                        if (reading.pins.size < 3)
                            adjust("tap", Offset(point.x / size.width, point.y / size.height))
                    }
                } else Modifier
                Box(Modifier.widthIn(max = limit * aspect).fillMaxWidth().aspectRatio(aspect).then(overlay)) {
                    Image(snapshot.bitmap.asImageBitmap(), tr(R.string.cam_preview), Modifier.fillMaxSize())
                    CameraOverlay(reading, count)
                }
                val hint = when {
                    !measure && fixed -> R.string.cam_review
                    !measure -> R.string.cam_tip
                    !fixed -> R.string.cam_place
                    reading.corners.size != 4 -> R.string.cam_corners
                    reading.pins.isEmpty() -> R.string.cam_jack
                    reading.pins.size == 1 -> R.string.cam_a
                    reading.pins.size == 2 -> R.string.cam_b
                    else -> R.string.cam_tape
                }
                Text(tr(hint))
                if (measure) {
                    if (reading.invalid) Text(tr(R.string.cam_error), color = MaterialTheme.colorScheme.error)
                    if (reading.corners.size != 4 && !fixed) Text(tr(R.string.cam_missing))
                    if (reading.distances.isNotEmpty()) {
                        Title(reading.distances.mapIndexed { i, d ->
                            (if (i == 0) "A" else "B") + " ≈ " + "%.1f".format(d) + " cm"
                        }.joinToString("   ·   "))
                    }
                } else {
                    Title(tr(R.string.cam_detected) + " · " + reading.dice.size + "/" + count)
                    if (fixed && choices.isNotEmpty()) {
                        MatchGrid(choices.indices.toList(), 3) { index ->
                            var menu by remember { mutableStateOf(false) }
                            Box {
                                OutlinedButton(onClick = { menu = true }, modifier = Modifier.fillMaxWidth(),
                                    contentPadding = PaddingValues(6.dp)) {
                                    Text("#" + (index + 1) + " · " + (choices[index].takeIf { it > 0 } ?: "?"))
                                }
                                DropdownMenu(menu, { menu = false }) {
                                    for (face in 1..6) DropdownMenuItem({ Text(face.toString()) }, onClick = {
                                        choices = choices.toMutableList().apply { set(index, face) }
                                        menu = false
                                    })
                                }
                            }
                        }
                        Primary(tr(R.string.cam_apply), enabled = 0 !in choices) { apply(choices) }
                    }
                }
                if (fixed) {
                    if (measure) {
                        OutlineButton(tr(R.string.cam_manual), LineIcons.Petanque, Modifier.fillMaxWidth(), !busy) {
                            adjust("manual")
                        }
                        if (reading.pins.isNotEmpty()) {
                            OutlineButton(tr(R.string.cam_clear), LineIcons.Trash, Modifier.fillMaxWidth(), !busy) { adjust("reset") }
                        }
                    }
                    SoftButton(tr(if (measure) R.string.cam_resume else R.string.cam_again),
                        LineIcons.Replay, Modifier.fillMaxWidth(), !busy) { fixed = false; frame = null }
                } else {
                    Primary(tr(if (measure) R.string.cam_freeze else R.string.cam_check), LineIcons.Photo,
                        measure || reading.dice.size <= count) {
                        frame = snapshot
                        if (!measure) choices = reading.choices(count)
                        fixed = true
                    }
                }
            }
            Text(tr(R.string.cam_privacy), style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun CameraOverlay(reading: CameraReading, count: Int) {
    Canvas(Modifier.fillMaxSize()) {
        val accent = Color(0xff6bfcd5)
        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.WHITE
            textSize = 12.dp.toPx()
            textAlign = android.graphics.Paint.Align.CENTER
        }
        fun pixel(p: Offset) = Offset(p.x * size.width, p.y * size.height)
        fun line(p: Offset, q: Offset) {
            drawLine(Color.Black, pixel(p), pixel(q), 5.dp.toPx())
            drawLine(accent, pixel(p), pixel(q), 3.dp.toPx())
        }
        fun marker(p: Offset, label: String) {
            val center = pixel(p)
            drawCircle(accent, 12.dp.toPx(), center)
            drawCircle(Color.Black, 10.dp.toPx(), center)
            drawIntoCanvas { it.nativeCanvas.drawText(label, center.x, center.y + 4.dp.toPx(), paint) }
        }
        for (i in 1 until reading.corners.size) line(reading.corners[i - 1], reading.corners[i])
        if (reading.corners.size == 4) line(reading.corners.first(), reading.corners.last())
        reading.pins.drop(1).forEach { line(reading.pins.first(), it) }
        reading.corners.forEachIndexed { i, p -> marker(p, (i+1).toString()) }
        reading.pins.forEachIndexed { i, p -> marker(p, listOf("◎","A","B")[i]) }
        if (reading.dice.size <= count) reading.dice.forEachIndexed { i, p -> marker(p, (i+1).toString()) }
    }
}
