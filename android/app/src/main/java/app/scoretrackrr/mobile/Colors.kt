package app.scoretrackrr.mobile

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import kotlin.random.Random

private val opaqueHex = Regex("#[0-9a-fA-F]{6}")

internal fun String.asColor(): Color? = if (opaqueHex.matches(this))
    Color(substring(1).toInt(16) or 0xff000000.toInt()) else null

internal fun Color.hex() = "#" + (toArgb() and 0xffffff).toString(16).padStart(6, '0')

// Space teams apart around the color wheel, keeping one starting hue for the entire draw.
internal fun profileColor(hue: Float = Random.nextFloat(), index: Int = 0) =
    Color.hsv(((hue + index * 0.381966f) % 1f) * 360f, .78f, .86f).hex()

internal fun Color.mixed(other: Color, amount: Float) = Color(
    red + (other.red - red) * amount,
    green + (other.green - green) * amount,
    blue + (other.blue - blue) * amount
)

// Preserve the chosen hue and move only as far toward black or white as the surface requires.
internal fun Color.readable(dark: Boolean): Color {
    fun legible(value: Color) = if (dark) value.luminance() >= .50f else value.luminance() <= .115f
    if (legible(this)) return this
    val endpoint = if (dark) Color.White else Color.Black
    var low = 0f
    var high = 1f
    repeat(10) {
        val mid = (low + high) / 2
        if (legible(mixed(endpoint, mid))) high = mid else low = mid
    }
    return mixed(endpoint, high)
}
