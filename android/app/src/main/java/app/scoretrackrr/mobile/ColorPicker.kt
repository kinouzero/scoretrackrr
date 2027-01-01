package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp

@Composable
private fun Swatch(color: Color) {
    Box(Modifier.size(28.dp).background(color, CircleShape)
        .border(1.dp, MaterialTheme.colorScheme.outline, CircleShape))
}

@Composable
internal fun CustomColorPicker(color: Color, select: (String) -> Unit) {
    var open by rememberSaveable { mutableStateOf(false) }
    val title = tr(R.string.custom_color)
    OutlinedButton({ open = true }, Modifier.fillMaxWidth(), shape = controlShape,
        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp)) {
        Swatch(color)
        Text(title, Modifier.weight(1f).padding(horizontal = 8.dp))
        Text(color.hex().uppercase(), fontFamily = FontFamily.Monospace)
    }
    if (!open) return

    val initial = remember { color.hsvComponents() }
    var hue by rememberSaveable { mutableFloatStateOf(initial[0]) }
    var saturation by rememberSaveable { mutableFloatStateOf(initial[1]) }
    var brightness by rememberSaveable { mutableFloatStateOf(initial[2]) }
    var hex by rememberSaveable { mutableStateOf(color.hex().uppercase()) }
    val preview = Color.hsv(hue, saturation, brightness)
    fun update(h: Float = hue, s: Float = saturation, b: Float = brightness) {
        hue = h
        saturation = s
        brightness = b
        hex = Color.hsv(h, s, b).hex().uppercase()
    }
    AlertDialog(
        onDismissRequest = { open = false },
        title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                OutlinedTextField(hex, { input ->
                    val digits = input.removePrefix("#")
                    if (digits.length <= 6 && digits.all { it in "0123456789abcdefABCDEF" }) {
                        hex = "#" + digits.uppercase()
                        hex.asColor()?.hsvComponents()?.let {
                            hue = it[0]
                            saturation = it[1]
                            brightness = it[2]
                        }
                    }
                }, label = { Text(tr(R.string.color_hex)) }, leadingIcon = { Swatch(preview) },
                    singleLine = true, modifier = Modifier.fillMaxWidth().padding(bottom = 16.dp))
                ColorSlider(tr(R.string.color_hue), hue / 360f, remember {
                    (0..6).map { Color.hsv(it * 60f, 1f, 1f) }
                }) { update(h = it * 360f) }
                ColorSlider(tr(R.string.color_saturation), saturation,
                    listOf(Color.White, Color.hsv(hue, 1f, 1f))) { update(s = it) }
                ColorSlider(tr(R.string.color_brightness), brightness,
                    listOf(Color.Black, Color.hsv(hue, saturation, 1f))) { update(b = it) }
            }
        },
        confirmButton = {
            Button({ open = false; select(hex.lowercase()) }, enabled = hex.asColor() != null) {
                Text(tr(R.string.confirm))
            }
        },
        dismissButton = { TextButton({ open = false }) { Text(tr(R.string.cancel)) } }
    )
}

private fun Color.hsvComponents() = FloatArray(3).also {
    android.graphics.Color.colorToHSV(toArgb(), it)
}

@Composable
private fun ColorSlider(label: String, value: Float, stops: List<Color>, change: (Float) -> Unit) {
    Text(label, style = MaterialTheme.typography.labelLarge)
    Box(contentAlignment = Alignment.Center) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 6.dp).height(14.dp)
            .background(Brush.horizontalGradient(stops), CircleShape)
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape))
        Slider(value, change, Modifier.fillMaxWidth().semantics { contentDescription = label },
            colors = SliderDefaults.colors(activeTrackColor = Color.Transparent, inactiveTrackColor = Color.Transparent))
    }
}
