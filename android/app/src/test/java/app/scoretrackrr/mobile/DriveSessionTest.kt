package app.scoretrackrr.mobile

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException

class DriveSessionTest {
    private val download = DriveResult("account", "original", "revision", "cloud")

    @Test fun manualPreviewInspectsBothLibrariesWithoutApplyingEither() = runBlocking {
        val file = DriveFile("f", "2", "2026-01-01T10:00:00Z", emptySet(), null)
        fun plan(sending: Boolean, data: String) =
            DrivePlan(sending, DriveLibrary("account", listOf(file)), "local", null, data)
        suspend fun inspect(request: JSONObject): JSONObject {
            assertEquals("inspect", request.getString("op"))
            if (request.optString("data") == "broken") return payload("ok" to false)
            val count = if (request.has("data")) 4 else 2
            return payload("ok" to true, "overview" to payload(
                "players" to count, "teams" to 0, "matches" to 0, "favorites" to 1))
        }
        val comparison = compareLibraries(plan(false, "cloud"), ::inspect)
        assertEquals(2, comparison.device.players)
        assertEquals(4, comparison.remote?.players)
        val repair = compareLibraries(plan(true, "broken"), ::inspect)
        assertNull(repair.remote)
        assertTrue(repair.plan.repair)
        assertDriveFailure(DriveProblem.INVALID) { compareLibraries(plan(false, "broken"), ::inspect) }
        val crowded = DriveLibrary("account", List(33) { index ->
            file.copy(id = "f$index", parents = if (index == 0) emptySet() else setOf("f${index - 1}"))
        })
        val unreadable = DrivePlan(true, crowded, "local", null, "broken")
        assertDriveFailure(DriveProblem.CAPACITY) { compareLibraries(unreadable, ::inspect) }
    }

    @Test fun driveSnapshotsDoNotRequireAFullRenderedView() = runBlocking {
        val state = portableSnapshot { request ->
            assertEquals("snapshot", request.getString("op"))
            payload("ok" to true, "export" to "library")
        }
        assertEquals("library", state)
        assertDriveFailure(DriveProblem.INVALID) { portableSnapshot { payload("ok" to true) } }
    }

    @Test fun cancelledOrMissingAccountPickerResultsCannotBlockTheNextAttempt() {
        val cancelled = CompletableDeferred<String>().apply { cancel() }
        assertThrows(CancellationException::class.java) {
            runBlocking { awaitDriveResult(cancelled) }
        }
        assertDriveFailure(DriveProblem.UNAVAILABLE) {
            runBlocking { awaitDriveResult(CompletableDeferred<String>(), timeoutMillis = 0) }
        }
        assertEquals("ready", runBlocking { awaitDriveResult(CompletableDeferred("ready")) })
    }

    @Test fun failureAfterReplacementRequiresReloadingTheWrittenState() {
        var saved = false
        assertThrows(IllegalStateException::class.java) {
            runBlocking {
                applyDriveDownload(download, "before",
                    { if (saved) throw DriveFailure(DriveProblem.INVALID) else "before" },
                    { payload("ok" to true, "state" to "new", "view" to JSONObject()) }, { saved = true })
            }
        }
        assertTrue(saved)
    }

    @Test fun anEditDuringNetworkAccessPreventsReplacement() = runBlocking {
        assertDriveFailure(DriveProblem.CHANGED) {
            applyDriveDownload(download, "before", { "edited" },
                { error("must not replace changed data") }, { error("must not write") })
        }
    }

    @Test fun aRejectedDownloadDoesNotWriteAnything() = runBlocking {
        assertDriveFailure(DriveProblem.INVALID) {
            applyDriveDownload(download, "before", { "before" }, { payload("ok" to false) },
                { error("must not write unvalidated data") })
        }
    }

    @Test fun aLocalWriteFailureDoesNotProduceACheckpoint() {
        assertThrows(IOException::class.java) {
            runBlocking {
                applyDriveDownload(download, "before", { "before" },
                    { payload("ok" to true, "state" to "state") }, { throw IOException() },
                    { error("must not prune drafts before the new library is saved") })
            }
        }
    }

    @Test fun aFailedCheckpointWriteNeverPublishesANewTransferTime() = runBlocking {
        val upload = DriveResult("account", "local", "remote")
        val previous = upload.checkpoint
        assertDriveFailure(DriveProblem.STORAGE) {
            upload.acknowledge(null, { error("Unexpected download") }, { false })
        }
        val installed = download.checkpointFor("restored")
        assertDriveFailure(DriveProblem.STORAGE) {
            download.acknowledge(previous, { installed }, { value ->
                assertEquals(installed, value)
                false
            })
        }
        assertNull(download.acknowledge(previous, { null }, { error("Canceled installation") }))
        assertEquals(previous, upload.acknowledge(previous, { error("Unexpected download") }, {
            error("Idle checks must not rewrite the checkpoint")
        }))
    }

    @Test fun acknowledgeUsesThePostMigrationExportAfterSaving() = runBlocking {
        var local = "before"
        val (view, checkpoint) = applyDriveDownload(download, local, { local }, { request ->
            assertEquals("replace", request.getString("op"))
            assertEquals("cloud", request.getString("data"))
            payload("ok" to true, "view" to payload("name" to "loaded"), "state" to "private")
        }, save = {
            assertEquals("private", it)
            local = "migrated"
        })
        assertEquals("loaded", view.name)
        val saved = JSONObject(checkpoint)
        assertEquals(digest("migrated".toByteArray()), saved.getString("local"))
        assertEquals("revision", saved.getString("remote"))
    }
}
