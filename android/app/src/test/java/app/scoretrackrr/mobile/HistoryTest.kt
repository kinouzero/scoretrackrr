package app.scoretrackrr.mobile

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import java.time.ZoneId

class HistoryTest {
    private fun page(index: Int, total: Int = 33) = payload(
        "page" to index, "pages" to (total + 9) / 10, "total" to total,
        "entries" to List(minOf(10, total - index * 10)) { offset ->
            payload("sequence" to total - index * 10 - offset, "label" to "Maya  12",
                "superseded" to (offset == 0), "kind" to "record", "timestamp" to "2026-07-26T21:24:37Z")
        }
    )

    @Test fun onlyAnOlderPageRequiresAReadAndTheOriginalLabelStaysIntact() = runBlocking {
        val first = page(0)
        val pager = HistoryPager("m", "rev", first)
        val reads = mutableListOf<Int>()
        for (index in listOf(0, -1, 4, 3, 3, 0)) {
            pager.request(index)
            pager.load { reads += it; page(it) }
            if (index == 3) {
                val entries = pager.displayed.list("entries")
                assertEquals(listOf(3, 2, 1), entries.map { it.getInt("sequence") })
                assertTrue(entries.first().getBoolean("superseded"))
                assertEquals("Maya  12", entries.first().getString("label"))
            }
        }
        assertEquals(listOf(3), reads)
        assertSame(first, pager.displayed)
    }

    @Test fun rotationRestoresTheReadingPositionOnlyForTheSameMatchAndRevision() = runBlocking {
        val pager = HistoryPager("m", "a", page(0))
        pager.request(2)
        pager.load { page(it) }
        val position = pager.position()
        val restored = HistoryPager("m", "a", page(0), position)
        assertTrue(restored.loading)
        restored.load { page(it) }
        assertEquals(2, restored.page)
        for (changed in listOf(HistoryPager("n", "a", page(0), position),
            HistoryPager("m", "b", page(0), position), HistoryPager("m", "a", page(0, 7), position))) {
            assertFalse(changed.loading)
            assertEquals(0, changed.page)
        }
    }

    @Test fun leavingTheHistoryCancelsAReadAndAnOlderResponseCannotReplaceTheLatestPage() = runBlocking {
        val pager = HistoryPager("m", "a", page(0))
        pager.request(3)
        val gate = CompletableDeferred<Unit>()
        fun blockedRead() = launch(start = CoroutineStart.UNDISPATCHED) { pager.load { gate.await(); page(it) } }
        val leaving = blockedRead()
        leaving.cancelAndJoin()
        assertFalse(pager.failed)
        assertEquals(0, pager.page)
        val older = blockedRead()
        pager.request(1)
        pager.load { page(it) }
        gate.complete(Unit)
        older.join()
        assertEquals(1, pager.page)
        assertFalse(pager.failed)
    }

    @Test fun failedOrMismatchedResponsesKeepTheLastPageUntilAnExplicitRetry() = runBlocking {
        val pager = HistoryPager("m", "a", page(0))
        pager.request(1)
        pager.load { page(it) }
        for (bad in listOf(null, page(3), page(2, 34), page(2).put("entries", "invalid"))) {
            pager.request(2)
            pager.load { bad }
            assertTrue(pager.failed)
            assertEquals(1, pager.page)
            pager.load { fail("A failure must not trigger an automatic read loop"); null }
        }
        pager.request(pager.requested)
        pager.load { page(it) }
        assertFalse(pager.failed)
        assertEquals(2, pager.page)
    }

    @Test fun localTimestampsIncludeSecondsAndDoNotBreakOnMissingDates() {
        val fr = historyFormat("fr", ZoneId.of("Europe/Paris"))
        val en = historyFormat("en", ZoneId.of("America/New_York"))
        val time = "2026-07-26T21:24:37Z"
        assertTrue(fr.historyTime(time)!!.contains("23:24:37"))
        assertTrue(en.historyTime(time)!!.contains("5:24:37"))
        assertNull(fr.historyTime("invalid"))
    }
}
