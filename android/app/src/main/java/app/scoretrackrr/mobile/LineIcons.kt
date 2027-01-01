package app.scoretrackrr.mobile

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.dp

// Rounded paths from the original Scoretrackrr icon set.
internal object LineIcons {
    private fun icon(name: String, path: String, filled: Boolean = false) =
        ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f)
            .addPath(
                pathData = PathParser().parsePathString(path).toNodes(),
                fill = if (filled) SolidColor(Color.Black) else null,
                stroke = SolidColor(Color.Black), strokeLineWidth = 1.8f,
                strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round
            ).build()

    val Menu by lazy { icon("Menu", "M3 5h18M3 12h18M3 19h18") }
    val Tables by lazy { icon("Tables", "M3 3h7v7H3ZM14 3h7v7h-7ZM3 14h7v7H3ZM14 14h7v7h-7Z") }
    val Search by lazy { icon("Search", "M20.5 20.5 16 16M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0Z") }
    val Save by lazy { icon("Save", "M5 3h12l4 4v14H3V3Zm2 0v6h9V3M7 21v-8h10v8") }
    val Photo by lazy { icon("Photo", "M3 5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2ZM3 17l5-5 4 4 4-5 5 6M16 8a2 2 0 1 1-4 0 2 2 0 1 1 4 0Z") }
    val Grip by lazy { icon("Grip", "M9 5h.3M15 5h.3M9 12h.3M15 12h.3M9 19h.3M15 19h.3") }
    val Shuffle by lazy { icon("Shuffle", "M3 6h3c5 0 7 12 12 12h3m-4-4 4 4-4 4M3 18h3c2 0 3.5-2 5-5m2-2c1.5-3 3-5 5-5h3m-4-4 4 4-4 4") }
    val Screen by lazy { icon("Screen", "M3 4h18v13H3ZM8 21h8m-4-4v4M12 7v7m-3-3 3-4 3 4") }
    val Clock by lazy { icon("Clock", "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0ZM12 7v5l3 2") }
    val Player by lazy { icon("Player", "M16 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM4 21v-2a8 8 0 0 1 16 0v2") }
    val Teams by lazy { icon("Teams", "M10 7a3 3 0 1 1-6 0 3 3 0 0 1 6 0ZM20 7a3 3 0 1 1-6 0 3 3 0 0 1 6 0ZM2 20v-1.5a5 5 0 0 1 10 0V20M12 18.5a5 5 0 0 1 10 0V20") }
    val Matches by lazy { icon("Matches", "M7 3h10v6a5 5 0 0 1-10 0V3ZM7 5H3v2a5 5 0 0 0 5 5m9-7h4v2a5 5 0 0 1-5 5M12 14v4m-4 3h8m-7 0 1-3h4l1 3") }
    val Stats by lazy { icon("Stats", "M3 20v-6a1 1 0 0 1 1-1h2a1 1 0 0 1 1 1v6ZM10 20V9a1 1 0 0 1 1-1h2a1 1 0 0 1 1 1v11ZM17 20V4a1 1 0 0 1 1-1h2a1 1 0 0 1 1 1v16Z") }
    val Settings by lazy { icon("Settings", "M3 5h3m4 0h11M3 12h11m4 0h3M3 19h3m4 0h11M10 5a2 2 0 1 1-4 0 2 2 0 0 1 4 0ZM18 12a2 2 0 1 1-4 0 2 2 0 0 1 4 0ZM10 19a2 2 0 1 1-4 0 2 2 0 0 1 4 0Z") }
    val Audio by lazy { icon("Audio", "M3 9h4l5-4v14l-5-4H3ZM16 9a4 4 0 0 1 0 6M19 6a8 8 0 0 1 0 12") }
    val Bluetooth by lazy { icon("Bluetooth", "M6 7l12 10-6 5V2l6 5L6 17") }
    val Info by lazy { icon("Info", "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM12 8h.01M11 12h1v5h1") }
    val Book by lazy { icon("Book", "M12 6Q8 3 2 4v15q6-1 10 2 4-3 10-2V4q-6-1-10 2v15") }
    val Shield by lazy { icon("Shield", "M12 2Q8 5 4 5v6q0 7 8 11 8-4 8-11V5q-4 0-8-3ZM9 12l2 2 4-5") }
    val Link by lazy { icon("Link", "M10 13a4 4 0 0 0 6 0l4-4a4 4 0 0 0-6-6l-2 2m0 6a4 4 0 0 0-6 0l-4 4a4 4 0 0 0 6 6l2-2") }
    val Play by lazy { icon("Play", "m8 4 13 8-13 8Z") }
    val Bolt by lazy { icon("Bolt", "M14 2 4 14h7l-1 8 10-12h-7Z") }
    val Pause by lazy { icon("Pause", "M8 4v16M16 4v16") }
    val Cancel by lazy { icon("Cancel", "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0ZM8 8l8 8m0-8-8 8") }
    val Close by lazy { icon("Close", "m6 6 12 12M18 6 6 18") }
    val Plus by lazy { icon("Plus", "M12 5v14M5 12h14") }
    val Minus by lazy { icon("Minus", "M5 12h14") }
    val Check by lazy { icon("Check", "m5 12 4 4L19 6") }
    val Trash by lazy { icon("Trash", "M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7m4-7v7") }
    val Edit by lazy { icon("Edit", "m15 5 4 4M4 20l4-1L20 7a2.8 2.8 0 0 0-4-4L4 15Z") }
    val Lock by lazy { icon("Lock", "M5 10h14v11H5zM8 10V7a4 4 0 0 1 8 0v3M12 14v3") }
    val Eye by lazy { icon("Eye", "M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12Zm13 0a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z") }
    val ArrowLeft by lazy { icon("ArrowLeft", "M20 12H4m7-7-7 7 7 7") }
    val ArrowRight by lazy { icon("ArrowRight", "M4 12h16m-7-7 7 7-7 7") }
    val FirstPage by lazy { icon("FirstPage", "M5 5v14M18 5l-7 7 7 7") }
    val LastPage by lazy { icon("LastPage", "M19 5v14M6 5l7 7-7 7") }
    val ChevronDown by lazy { icon("ChevronDown", "m6 9 6 6 6-6") }
    val ChevronUp by lazy { icon("ChevronUp", "m6 15 6-6 6 6") }
    val Undo by lazy { icon("Undo", "m8 4-5 5 5 5M3 9h11a6 6 0 0 1 0 12") }
    val Replay by lazy { icon("Replay", "M3 9a9 9 0 1 1 1 9M3 3v6h6") }
    val Transfer by lazy { icon("Transfer", "M4 7h16m-5-5 5 5-5 5M20 17H4m5-5-5 5 5 5") }
    val Download by lazy { icon("Download", "M12 3v12m-5-5 5 5 5-5M4 16v5h16v-5") }
    val Upload by lazy { icon("Upload", "M12 16V3m-5 5 5-5 5 5M4 16v5h16v-5") }
    val Star by lazy { icon("Star", "m12 3 2.8 5.7 6.2.9-4.5 4.4 1.1 6.2-5.6-3-5.6 3 1.1-6.2L3 9.6l6.2-.9Z") }
    val StarFilled by lazy { icon("StarFilled", "m12 3 2.8 5.7 6.2.9-4.5 4.4 1.1 6.2-5.6-3-5.6 3 1.1-6.2L3 9.6l6.2-.9Z", true) }
    val Sparkle by lazy { icon("Sparkle", "m12 3 2.4 6.6L21 12l-6.6 2.4L12 21l-2.4-6.6L3 12l6.6-2.4Z") }
    val Warning by lazy { icon("Warning", "M12 3 2 21h20ZM12 9v5m0 3h.01") }
    val Sun by lazy { icon("Sun", "M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5") }
    val Moon by lazy { icon("Moon", "M21 13a9 9 0 0 1-10-10 9 9 0 1 0 10 10Z") }
    val Leaf by lazy { icon("Leaf", "M20 3C9 2 3 7 4 14s10 9 14 2c2-4 2-9 2-13ZM3 22 15 10") }
    val Flag by lazy { icon("Flag", "M5 22V3c5-4 9 4 15 0v11c-6 4-10-4-15 0") }
    val Globe by lazy { icon("Globe", "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0ZM2 12h20M12 2c-6 6-6 14 0 20 6-6 6-14 0-20Z") }
    val Dice by lazy { icon("Dice", "M6 3h12a3 3 0 0 1 3 3v12a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3ZM7 7h.01M17 7h.01M12 12h.01M7 17h.01M17 17h.01") }
    val Petanque by lazy { icon("Petanque", "M17 14a7 7 0 1 1-14 0 7 7 0 0 1 14 0ZM6 8c5 1 9 5 10 10M3 13c5 0 9 3 11 7M21 5a2 2 0 1 1-4 0 2 2 0 0 1 4 0Z") }
    val Darts by lazy { icon("Darts", "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0ZM18 12a6 6 0 1 1-12 0 6 6 0 0 1 12 0ZM14 12a2 2 0 1 1-4 0 2 2 0 0 1 4 0Z") }
    val Skull by lazy { icon("Skull", "M5 15a8 8 0 1 1 14 0l-2 2v4H7v-4ZM9 21v-3m3 3v-3m3 3v-3M9 11h.01m6 0h.01M11 15h2") }
    val Mermaid by lazy { icon("Mermaid", "M15 4a2 2 0 1 1-4 0 2 2 0 0 1 4 0ZM12 7c-4 2-2 5 1 7s0 4-3 4c-4 0-4-4-7-4 0 4 3 7 7 7s8-3 7-7l-2-5 4 2") }
    val Pirate by lazy { icon("Pirate", "M5 22V3c5-4 9 4 15 0v11c-6 4-10-4-15 0M15 7a2 2 0 1 1-4 0 2 2 0 0 1 4 0Zm-5 4 6 1m0-1-6 1") }
}
