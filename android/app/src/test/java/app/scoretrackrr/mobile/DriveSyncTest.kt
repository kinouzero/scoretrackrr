package app.scoretrackrr.mobile

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class DriveSyncTest {
    private val first = playerLibrary("Ada")
    private val edited = playerLibrary("Lou")
    private val empty = """{"tables":{"players":[],"games":[]}}"""
    private val token = "test"

    private class Cloud : LibraryDrive {
        var account = "account"
        var files = emptyList<DriveFile>()
        var remote = ""
        var onRead: () -> Unit = {}
        var writes = 0

        override fun list(token: String) = DriveLibrary(account, files)
        override fun download(token: String, file: DriveFile): String = remote.also { onRead() }
        override fun publish(token: String, data: String, previous: DriveLibrary, repair: Boolean): DriveFile {
            writes++
            remote = data
            val file = DriveFile("f$writes", "1", "2026-01-01T10:00:00Z",
                previous.heads.map { it.id }.toSet(), digest(data.toByteArray()))
            files = listOf(file)
            return file
        }
        fun change(data: String) = publish("test", data, list("test"))
    }

    private val cloud = Cloud()
    private val sync = DriveSync(cloud)

    private fun uploadPlan(local: String, previous: String? = null) =
        sync.prepare(token, local, previous, sending = true)

    private fun downloadPlan(local: String, previous: String? = null) =
        sync.prepare(token, local, previous, sending = false)

    private fun send(local: String, previous: String? = null): String {
        val plan = uploadPlan(local, previous)
        return sync.transfer(token, local, previous, plan).checkpoint
    }

    @Test fun upgradingALibraryOnlyCheckpointDoesNotConflictWithNewerRemoteData() {
        val previous = send(first)
        cloud.change(edited)
        val local = driveSnapshot(first, JSONObject(), mapOf("accent" to "gold"))
        assertEquals(edited, sync.transfer(token, local, previous).download)
        val changed = driveSnapshot(playerLibrary("Max"), JSONObject(), mapOf("accent" to "gold"))
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, changed, previous) }
    }

    @Test fun libraryOnlyCheckpointProtectsUntrackedLocalPreferencesDuringUpgrade() {
        val previous = send(first)
        val local = driveSnapshot(first, JSONObject(), mapOf("accent" to "gold"))
        val remote = driveSnapshot(edited, JSONObject(), mapOf("accent" to "red"))
        cloud.change(remote)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, local, previous) }
        val fresh = driveSnapshot(first, JSONObject(), emptyMap<String, Any>())
        assertEquals(remote, sync.transfer(token, fresh, previous).download)
        val matching = driveSnapshot(edited, JSONObject(), mapOf("accent" to "gold", "theme" to "dark"))
        cloud.change(matching)
        assertEquals(matching, sync.transfer(token, local, previous).download)
    }

    @Test fun settingsOnlyEditsParticipateInUploadConfirmationAndConflictChecks() {
        fun copy(accent: String) = driveSnapshot(first, JSONObject(), mapOf("accent" to accent))
        val previous = send(copy("blue"))
        val plan = uploadPlan(copy("red"), previous)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, copy("cyan"), previous, plan) }
        val next = sync.transfer(token, copy("red"), previous).checkpoint
        assertEquals(copy("red"), cloud.remote)
        cloud.change(copy("lime"))
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, copy("gold"), next) }
        assertEquals(copy("lime"), sync.transfer(token, copy("red"), next).download)
        assertDriveFailure(DriveProblem.EMPTY) {
            send(driveSnapshot(empty, JSONObject(), mapOf("accent" to "pink")))
        }
    }

    @Test fun confirmationUsesTheCheckedPreviewOnlyForTheSameFileAndAccount() {
        cloud.change(first)
        var reads = 0
        cloud.onRead = { reads++ }
        val plan = downloadPlan(edited)
        assertEquals(first, plan.preview)
        assertEquals(first, sync.transfer(token, edited, null, plan).download)
        assertEquals(1, reads)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, empty, null, plan) }
        cloud.account = "other"
        assertDriveFailure(DriveProblem.ACCOUNT) { sync.transfer(token, edited, null, plan) }
        cloud.account = "account"
        cloud.files = listOf(cloud.files.single().copy(checksum = digest(edited.toByteArray())))
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, edited, null, plan) }
        cloud.change(edited)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, edited, null, plan) }
        assertEquals(1, reads)
    }

    @Test fun aDamagedCopyIsNeitherANewCopyNorARetrievalCandidate() {
        assertTrue(uploadPlan(first).newCopy)
        cloud.change(first)
        cloud.remote = "{"
        assertDriveFailure(DriveProblem.INVALID) { downloadPlan(edited) }
        val repair = uploadPlan(edited)
        assertNull(repair.preview)
        assertFalse(repair.newCopy)
        assertFalse(repair.diverged)
        assertEquals("{", cloud.remote)
        cloud.onRead = { throw DriveFailure(DriveProblem.UNAVAILABLE) }
        assertDriveFailure(DriveProblem.UNAVAILABLE) { uploadPlan(edited) }
    }

    @Test fun neverOverwritesFromAnUnlinkedOrEmptyPhone() {
        cloud.change(first)
        assertDriveFailure(DriveProblem.MISSING) { sync.transfer(token, edited, null) }
        assertDriveFailure(DriveProblem.EMPTY) { send(empty) }
        assertDriveFailure(DriveProblem.EMPTY) { send("""{"tables":{"players":[{"deletedAt":"yesterday"}]}}""") }
        assertEquals(first, cloud.remote)
        val choice = downloadPlan(empty)
        val received = sync.transfer(token, empty, null, choice)
        assertEquals(first, received.download)
        assertNull(sync.transfer(token, first, received.checkpoint).download)
        assertEquals(1, cloud.writes)
    }

    @Test fun firstSendAllowsFavoritesAndNeverPersistsTokenOrContentInCheckpoint() {
        val local = """{"tables":{"games":[{"favorite":true}]}}"""
        val link = send(local)
        assertFalse(link.contains("favorite"))
        assertFalse(link.contains(token))
        assertEquals(local, cloud.remote)
    }

    @Test fun twoDevicesExchangeChangesAndStayIdleAfterRestoreAndSchemaMigration() {
        val phone = send(first)
        val tablet = sync.transfer(token, empty, null, downloadPlan(empty))
        val updatedPhone = sync.transfer(token, edited, phone)
        assertEquals(edited, cloud.remote)
        val update = sync.transfer(token, first, tablet.checkpoint)
        assertEquals(edited, update.download)
        val normalized = edited + "\n"
        assertNull(sync.transfer(token, normalized, update.checkpointFor(normalized)).download)
        assertNull(sync.transfer(token, edited, updatedPhone.checkpoint).download)
        assertEquals(2, cloud.writes)
    }

    @Test fun downloadingAFavoriteKeepsOnlyDraftsForUnchangedTurns() = runBlocking {
        fun match(id: String, status: String = "paused", turn: String = "turn") =
            payload("id" to id, "status" to status, "draftRevision" to turn)
        fun library(matches: List<JSONObject>, favorite: Boolean) = payload("tables" to payload(
            "players" to listOf(payload("name" to "Ada")), "matches" to matches,
            "games" to listOf(payload("favorite" to favorite))
        )).toString()

        val initial = listOf("same", "changed", "removed", "finished", "cancelled").map { match(it) }
        val drafts = initial.associate { row ->
            row.id to ScoreDraft(row.id, "turn", "score", mapOf("score" to mapOf("points" to "8"))).encode()
        }.toMutableMap()
        var local = library(initial, false)
        var checkpoint = send(local)
        suspend fun receive(matches: List<JSONObject>) {
            cloud.change(library(matches, true))
            val download = sync.transfer(token, local, checkpoint)
            val snapshot = local
            checkpoint = applyDriveDownload(download, snapshot, { local }, { request ->
                val data = request.getString("data")
                payload("ok" to true, "state" to data, "view" to JSONObject(data).getJSONObject("tables"))
            }, { local = it }, { updated ->
                assertEquals(cloud.remote, local)
                drafts.keys.removeAll(expiredDrafts(drafts, updated))
            }).second
        }

        receive(initial)
        assertEquals(5, drafts.size)
        receive(listOf(match("same"), match("changed", turn = "other"),
            match("finished", "finished"), match("cancelled", "cancelled")))
        assertEquals(setOf("same"), drafts.keys)
        val restored = ScoreDraft.restore(drafts.getValue("same"), match("same", "in_progress"))
        assertEquals("8", restored?.values?.get("score")?.get("points"))
    }

    @Test fun divergentEditsRequireAConfirmedDirectionWithoutMerging() {
        val link = send(first)
        cloud.change(edited)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, empty, link) }
        assertEquals(edited, cloud.remote)
        val selected = downloadPlan(empty, link)
        assertEquals(edited, sync.transfer(token, empty, link, selected).download)
        assertEquals(2, cloud.writes)
    }

    @Test fun restartingAfterAStaleConfirmationCannotChooseTheRemoteCopy() {
        val link = send(first)
        cloud.change(edited)
        val stale = uploadPlan(first, link)
        cloud.change(empty)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, first, link, stale) }
        val paused = pausedCheckpoint(link, DriveProblem.CHANGED)
        assertEquals(DriveProblem.CHANGED, pauseReason(paused))
        assertEquals(paused, pausedCheckpoint(paused, DriveProblem.UNAVAILABLE))
        val restarted = DriveSync(cloud)
        assertDriveFailure(DriveProblem.CHANGED) { restarted.transfer(token, first, paused) }
        val chosen = restarted.prepare(token, first, paused, true)
        val resumed = restarted.transfer(token, first, paused, chosen)
        assertEquals(first, cloud.remote)
        assertNull(pauseReason(resumed.checkpoint))
        cloud.change(edited)
        assertEquals(edited, restarted.transfer(token, first, resumed.checkpoint).download)
    }

    @Test fun aPauseKeepsTheOriginalAccountAndAConnectionFailureAloneDoesNotPause() {
        val link = send(first)
        assertEquals(link, pausedCheckpoint(link, DriveProblem.UNAVAILABLE))
        val paused = pausedCheckpoint(link, DriveProblem.ACCOUNT)
        assertEquals(DriveProblem.ACCOUNT, pauseReason(paused))
        cloud.account = "other"
        assertDriveFailure(DriveProblem.ACCOUNT) { uploadPlan(edited, paused) }
        assertNull(pauseReason(null))
    }

    @Test fun disallowsStaleConfirmationsFromEitherSideAndSwitchedAccounts() {
        val plan = uploadPlan(first)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, edited, null, plan) }
        cloud.account = "other"
        assertDriveFailure(DriveProblem.ACCOUNT) { sync.transfer(token, first, null, plan) }
        cloud.account = "account"
        cloud.change(edited)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, first, null, plan) }
        val link = send(first)
        cloud.account = "other"
        assertDriveFailure(DriveProblem.ACCOUNT) { sync.transfer(token, edited, link) }
        assertDriveFailure(DriveProblem.ACCOUNT) { uploadPlan(edited, link) }
        assertEquals(first, cloud.remote)
    }

    @Test fun aMissingOrDamagedCloudCopyCannotSilentlyResetData() {
        val link = send(first)
        cloud.files = emptyList()
        assertDriveFailure(DriveProblem.MISSING) { sync.transfer(token, first, link) }
        assertDriveFailure(DriveProblem.MISSING) { downloadPlan(first, link) }
        cloud.change(edited)
        cloud.remote = "{"
        assertDriveFailure(DriveProblem.INVALID) { sync.transfer(token, first, link) }
        cloud.remote = edited
        cloud.onRead = { cloud.change(empty) }
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, first, link) }
    }

    @Test fun accountChangeDuringDownloadRequiresANewAuthorization() {
        val link = send(first)
        cloud.change(edited)
        cloud.onRead = { cloud.account = "other" }
        assertDriveFailure(DriveProblem.ACCOUNT) { sync.transfer(token, first, link) }
    }

    @Test fun simultaneousWritesPreserveBothSidesUntilManualResolution() {
        val link = send(first)
        val parent = cloud.files.single()
        val left = cloud.change(edited)
        val right = left.copy(id = "sibling")
        cloud.files = listOf(parent, left, right)
        assertDriveFailure(DriveProblem.DIVERGED) { sync.transfer(token, first, link) }
        assertDriveFailure(DriveProblem.DIVERGED) { downloadPlan(first, link) }
        assertTrue(uploadPlan(first, link).diverged)
        val resolved = send(first, link)
        assertEquals(setOf(left.id, right.id), cloud.files.single().parents)
        assertNull(sync.transfer(token, first, resolved).download)
    }

    @Test fun matchingContentAcknowledgesInterruptedUploadWithoutUploadingTwice() {
        val link = send(first)
        cloud.change(edited)
        val synced = sync.transfer(token, edited, link)
        assertNull(synced.download)
        assertNotEquals(link, synced.checkpoint)
        assertEquals(lastDriveTransfer(link), lastDriveTransfer(synced.checkpoint))
        assertEquals(2, cloud.writes)
    }

    @Test fun transferDateSurvivesRestartConflictAndIdleChecksWithoutInventingLegacySuccesses() {
        val saved = send(first)
        assertEquals(true, lastDriveTransfer(saved)?.sending)
        val old = JSONObject(saved).apply { remove("transferredAt"); remove("sent") }.toString()
        assertNull(lastDriveTransfer(sync.transfer(token, first, old).checkpoint))
        val paused = pausedCheckpoint(saved, DriveProblem.CHANGED)
        assertEquals(lastDriveTransfer(saved), lastDriveTransfer(paused))
        cloud.change(edited)
        val received = sync.transfer(token, first, saved).checkpointFor(edited)
        val time = lastDriveTransfer(received)
        assertEquals(false, time?.sending)
        assertNotNull(java.time.Instant.parse(time!!.date))
        val resumed = DriveSync(cloud).transfer(token, edited, received)
        assertEquals(time, lastDriveTransfer(resumed.checkpoint))
    }

    @Test fun aDamagedCheckpointCannotTurnAnEmptyPhoneIntoAnIntentionalDeletion() {
        val saved = send(first)
        val corrupted = JSONObject(saved).put("local", "damaged").toString()
        assertDriveFailure(DriveProblem.ACCOUNT) { sync.transfer(token, empty, corrupted) }
        assertEquals(first, cloud.remote)
        assertEquals(1, cloud.writes)
    }

    @Test fun recoveryRetainsTheAccountButCannotPublishAnOlderOrEmptySaveWithoutConsent() {
        val last = send(edited)
        val oldPlan = uploadPlan(first, last)
        val paused = recoveredCheckpoint(last)
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, first, paused) }
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, first, paused, oldPlan) }
        assertDriveFailure(DriveProblem.CHANGED) { sync.transfer(token, empty, paused) }
        assertDriveFailure(DriveProblem.EMPTY) { uploadPlan(empty, paused) }
        cloud.account = "other"
        assertDriveFailure(DriveProblem.ACCOUNT) { downloadPlan(empty, paused) }
        cloud.account = "account"
        assertEquals(edited, cloud.remote)
        val get = downloadPlan(first, paused)
        val restored = sync.transfer(token, first, paused, get)
        assertEquals(edited, restored.download)
        assertFalse(requiresRecovery(restored.checkpoint))
        assertNull(sync.transfer(token, edited, restored.checkpoint).download)
        assertEquals(1, cloud.writes)
    }
}
