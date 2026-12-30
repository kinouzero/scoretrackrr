package app.scoretrackrr.mobile

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONObject
import java.time.DateTimeException
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

// Keep the embedded first page and at most one older page. Save only the reading position.
internal class HistoryPager(val id: String, val revision: String, private val first: JSONObject,
                            position: List<Any>? = null) {
    val pages = first.getInt("pages")
    val total = first.getInt("total")
    var displayed by mutableStateOf(first)
        private set
    val page get() = displayed.getInt("page")
    var requested by mutableIntStateOf(
        if (position?.getOrNull(0) == id && position.getOrNull(1) == revision)
            (position.getOrNull(2) as? Int)?.takeIf { it in 0 until pages } ?: 0
        else 0
    )
        private set
    var failed by mutableStateOf(false)
        private set
    val loading get() = !failed && requested != page
    fun position() = listOf(id, revision, if (failed) page else requested)

    fun request(index: Int) {
        if (index !in 0 until pages) return
        failed = false
        requested = index
        if (index == 0) displayed = first
    }

    suspend fun load(read: suspend (Int) -> JSONObject?) {
        if (!loading) return
        val index = requested
        val result = read(index)
        currentCoroutineContext().ensureActive()
        if (index != requested) return
        if (result != null && result.optInt("page", -1) == index && result.optInt("pages") == pages &&
            result.optInt("total") == total && result.optJSONArray("entries")?.length() in 1..10) {
            displayed = result
        } else failed = true
    }
}

@Composable
internal fun rememberHistory(match: JSONObject, language: String): HistoryPager {
    val id = match.id
    val revision = match.getString("revision")
    val first = match.getJSONObject("history")
    return rememberSaveable(id, revision, language, saver = listSaver(
        save = { it.position() },
        restore = { HistoryPager(id, revision, first, it) }
    )) { HistoryPager(id, revision, first) }
}

internal fun historyFormat(language: String, zone: ZoneId): DateTimeFormatter =
    DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT, FormatStyle.MEDIUM)
        .withLocale(if (language == "fr") Locale.FRANCE else Locale.US).withZone(zone)

internal fun DateTimeFormatter.historyTime(timestamp: String): String? =
    try { format(Instant.parse(timestamp)) } catch (_: DateTimeException) { null }

@Composable
internal fun MatchHistory(store: Engine, pager: HistoryPager, scrollToTop: () -> Unit) {
    // Load only while the history is on screen. Leaving this item cancels any in-flight read.
    if (pager.loading) LaunchedEffect(pager, pager.requested) {
        pager.load { store.history(pager.id, pager.revision, it) }
    }
    val language = store.locale
    val format = remember(language) { historyFormat(language, ZoneId.systemDefault()) }
    var expanded by rememberSaveable(pager.id, pager.revision) { mutableStateOf(pager.requested > 0) }
    val entries = remember(pager.displayed, expanded) {
        val page = pager.displayed.list("entries")
        if (expanded) page else page.take(1)
    }
    var editing by rememberSaveable(pager.id, pager.revision) { mutableIntStateOf(0) }
    val match = store.current
    if (editing > 0 && match != null && match.id == pager.id &&
        match.optString("revision") == pager.revision) {
        entries.firstOrNull { it.getInt("sequence") == editing && it.has("correction") }?.let {
            key(pager.id, pager.revision, editing) {
                CorrectionEditor(store, match, it) { editing = 0 }
            }
        }
    }
    fun go(page: Int) {
        pager.request(page)
        scrollToTop()
    }
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = spacing) {
        Section(LineIcons.Clock, tr(R.string.match_history)) {
            Tag(pager.total.toString())
            if (pager.total > 1) IconButton({
                expanded = !expanded
                if (!expanded) pager.request(0)
                scrollToTop()
            }) {
                Icon(if (expanded) LineIcons.ChevronUp else LineIcons.ChevronDown,
                    tr(if (expanded) R.string.match_collapse_history else R.string.match_expand_history))
            }
        }
        if (expanded && pager.pages > 1) HistoryNavigation(pager, ::go)
        if (pager.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (pager.failed) {
            Text(tr(R.string.history_failed, pager.requested + 1), color = MaterialTheme.colorScheme.error,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
            SoftButton(tr(R.string.retry), LineIcons.Replay) { pager.request(pager.requested) }
        }
        Column {
            entries.forEachIndexed { index, entry ->
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
                    Box(Modifier.weight(1f)) { HistoryRow(entry, format, index == entries.lastIndex) }
                    if (entry.has("correction")) {
                        val sequence = entry.getInt("sequence")
                        FilledTonalIconButton({ editing = sequence }, enabled = !pager.loading && !store.busy) {
                            Icon(LineIcons.Edit, tr(R.string.correction_title, sequence))
                        }
                    }
                }
            }
        }
        if (expanded && pager.pages > 1) HistoryNavigation(pager, ::go)
    }
}

@Composable
private fun HistoryNavigation(pager: HistoryPager, go: (Int) -> Unit) {
    val page = pager.page
    val pages = pager.pages
    val newer = !pager.loading && page > 0
    val older = !pager.loading && page + 1 < pages
    val description = tr(R.string.history_page, page + 1, pages)
    Row(Modifier.widthIn(max = 420.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        if (pages >= 4) IconButton({ go(0) }, enabled = newer) {
            Icon(LineIcons.FirstPage, tr(R.string.history_first))
        }
        IconButton({ go(page - 1) }, enabled = newer) { Icon(LineIcons.ArrowLeft, tr(R.string.history_newer)) }
        Text(tr(R.string.match_page, page + 1, pages), Modifier.weight(1f).clearAndSetSemantics {
            contentDescription = description
            liveRegion = LiveRegionMode.Polite
        }, textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold)
        IconButton({ go(page + 1) }, enabled = older) { Icon(LineIcons.ArrowRight, tr(R.string.history_older)) }
        if (pages >= 4) IconButton({ go(pages - 1) }, enabled = older) {
            Icon(LineIcons.LastPage, tr(R.string.history_last))
        }
    }
}

private fun historyIcon(kind: String) = when (kind) {
    "start", "resume" -> LineIcons.Play
    "pause" -> LineIcons.Pause
    "record" -> LineIcons.Plus
    "undo" -> LineIcons.Undo
    "correct" -> LineIcons.Edit
    "cancel" -> LineIcons.Cancel
    "finish" -> LineIcons.Flag
    "authority_transfer" -> LineIcons.Transfer
    else -> LineIcons.Clock
}

@Composable
private fun HistoryRow(entry: JSONObject, format: DateTimeFormatter, last: Boolean) {
    val kind = entry.getString("kind")
    val superseded = entry.optBoolean("superseded")
    val colors = MaterialTheme.colorScheme
    val timestamp = remember(format, entry) { format.historyTime(entry.optString("timestamp")) }
    Box(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
        if (!last) Box(Modifier.matchParentSize()) {
            Spacer(Modifier.padding(start = 15.dp).width(2.dp).fillMaxHeight().background(colors.outlineVariant))
        }
        Icon(historyIcon(kind), null, Modifier.size(32.dp).clip(CircleShape)
            .background(if (superseded) colors.surfaceContainer else colors.primaryContainer).padding(7.dp),
            tint = if (superseded) colors.onSurfaceVariant else colors.primary)
        Column(Modifier.padding(start = 44.dp, bottom = if (last) 0.dp else 16.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(9.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                FieldLabel(tr(R.string.history_sequence, entry.getInt("sequence")))
                if (timestamp != null) Muted(timestamp)
                if (superseded) Tag(tr(R.string.history_superseded))
            }
            Text(entry.getString("label"), fontWeight = FontWeight.SemiBold, fontSize = 15.sp, lineHeight = 20.sp,
                color = if (superseded) colors.onSurfaceVariant else colors.onSurface)
        }
    }
}
