package app.scoretrackrr.mobile

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class StorageTest {
    @get:Rule val folder = TemporaryFolder()

    private fun write(name: String, data: String) = folder.newFile(name).apply { writeText(data) }
    private fun openStore() = LocalStore(folder.root)

    private suspend fun LocalStore.assertRestored(state: String, recovered: Boolean? = null) {
        val (response, didRecover) = restore(::valid)
        if (recovered != null) assertEquals(recovered, didRecover)
        assertEquals(state, response.getString("state"))
    }

    private fun assertUnreadable() {
        assertThrows(IllegalStateException::class.java) { runBlocking { openStore().restore(::valid) } }
    }

    private fun valid(input: String?) = JSONObject().put("ok", input?.startsWith("valid") == true)
        .put("state", input)

    @Test fun previousVersionIsPreservedAfterFirstNativeSave() = runBlocking {
        val legacy = write("scoretrackrr-recovery.json", "valid version one")
        val store = openStore()
        store.assertRestored("valid version one")
        store.save("valid version three")
        assertEquals("valid version one", legacy.readText())
        openStore().assertRestored("valid version three")
    }

    @Test fun interruptedLegacyRotationUsesTheLatestValidatedDraft() = runBlocking {
        write("scoretrackrr-recovery.pending", "valid pending")
        write("scoretrackrr-recovery.previous", "valid previous")
        openStore().assertRestored("valid pending", recovered = true)
    }

    @Test fun brokenUtf8InsideANameCannotSilentlyReplaceSavedData() = runBlocking {
        write("library.previous", "valid Zoé")
        folder.newFile("library.json").writeBytes("valid Zo".toByteArray() + 0xc3.toByte())
        openStore().assertRestored("valid Zoé", recovered = true)
    }

    @Test fun missingOrCorruptPrimarySuspendsSyncBeforeInitializingALibrary() = runBlocking {
        val saved = DriveResult("account", "last", "revision").checkpoint
        var link = saved
        val store = LocalStore(folder.root) { link = recoveredCheckpoint(link) }
        val current = write("library.json", "valid current")
        store.restore(::valid)
        assertEquals(saved, link)
        val previous = write("library.previous", "valid previous")
        current.writeText("damaged")
        store.restore { data ->
            if (data == "valid previous") assertTrue(requiresRecovery(link))
            valid(data)
        }
        assertTrue(requiresRecovery(link))
        assertTrue(current.delete())
        assertTrue(previous.delete())
        link = saved
        store.restore { data ->
            assertNull(data)
            assertTrue(requiresRecovery(link))
            payload("ok" to true)
        }
        assertTrue(requiresRecovery(link))
    }

    @Test fun interruptedRotationRecoversLatestValidWriteAndKeepsItForTheNextBackup() = runBlocking {
        write("library.previous", "valid before")
        write("library.pending", "valid latest")
        val store = openStore()
        store.assertRestored("valid latest", recovered = true)
        store.save("valid updated")
        assertEquals("valid latest", folder.root.resolve("library.previous").readText())
        assertEquals("valid updated", folder.root.resolve("library.json").readText())
    }

    @Test fun interruptedRotationRejectsTruncationAndReportsRecoveryEvenWithOnlyOneBackup() = runBlocking {
        write("library.previous", "valid before")
        val pending = write("library.pending", "partial")
        openStore().assertRestored("valid before", recovered = true)
        assertTrue(pending.delete())
        assertTrue(openStore().restore(::valid).second)
    }

    @Test fun intactCurrentIsAuthoritativeOverUncommittedDraft() = runBlocking {
        write("library.json", "valid current")
        write("library.pending", "valid draft")
        openStore().assertRestored("valid current", recovered = false)
    }

    @Test fun firstInterruptedSaveResumesFromLegacyFile() = runBlocking {
        write("library.pending", "partial")
        write("scoretrackrr-recovery.json", "valid version one")
        val store = openStore()
        store.assertRestored("valid version one", recovered = true)
        store.save("valid updated")
        openStore().assertRestored("valid updated")
    }

    @Test fun escapedPrivateLibraryHasHeadroomOverThePortableLimit() {
        val store = openStore()
        store.save("valid" + " ".repeat(20 * 1024 * 1024))
        assertTrue(runBlocking { openStore().restore(::valid).first.getBoolean("ok") })
        java.io.RandomAccessFile(folder.root.resolve("library.json"), "rw").use {
            it.setLength(24L * 1024 * 1024 + 1)
        }
        assertUnreadable()
    }

    @Test fun badCurrentDoesNotOverwriteGoodBackup() = runBlocking {
        val store = openStore()
        store.save("valid last")
        store.save("valid newer")
        val current = folder.root.resolve("library.json")
        current.writeText("damaged")
        val restored = openStore()
        assertTrue(restored.restore(::valid).second)
        assertEquals("damaged", current.readText())
        restored.save("valid recovered")
        assertEquals("valid last", folder.root.resolve("library.previous").readText())
        assertEquals("valid recovered", current.readText())
    }

    @Test fun unreadableLibraryCannotSilentlyBecomeAnEmptyGameList() {
        val file = write("library.json", "invalid")
        assertUnreadable()
        assertEquals("invalid", file.readText())
    }

    @Test fun brokenLinksAreNotNewInstallsOrWritableStagingFiles() {
        val missing = folder.root.resolve("missing").toPath()
        val current = folder.root.resolve("library.json").toPath()
        java.nio.file.Files.createSymbolicLink(current, missing)
        assertUnreadable()
        assertTrue(java.nio.file.Files.isSymbolicLink(current))
        java.nio.file.Files.delete(current)
        java.nio.file.Files.createSymbolicLink(folder.root.resolve("library.pending").toPath(), missing)
        assertThrows(IllegalStateException::class.java) { openStore().save("valid new") }
        assertFalse(java.nio.file.Files.exists(missing))
    }

    @Test fun boundedInputRejectsOversizeRatherThanTruncating() {
        val bytes = ByteArray(9)
        assertArrayEquals(bytes, bytes.inputStream().readBounded(9))
        assertThrows(IllegalArgumentException::class.java) { bytes.inputStream().readBounded(8) }
    }

    @Test fun preservesDoubleBullCommandAndSectorFrames() {
        val ring = List(20) { 4 }
        val fade = listOf(0x1f, 0, 220, 0, 0, 60, 255, 0, 220, 0, 2, 0, 20, 2, 0, 1)
        for (frame in listOf(ring, fade)) {
            assertArrayEquals(frame.map { it.toByte() }.toByteArray(), lightPacket(JSONArray(frame)))
        }
        assertNull(lightPacket(JSONArray(ring.dropLast(1))))
        assertNull(lightPacket(JSONArray(ring.take(16))))
        assertNull(lightPacket(JSONArray(ring.drop(1) + 256)))
    }

    @Test fun avatarAddressIsNeverIncludedInTheRequest() {
        val first = gravatarUrl(" Player@EXAMPLE.org ")
        assertEquals(gravatarUrl("player@example.org").toString(), first.toString())
        assertEquals("https", first.protocol)
        assertEquals("www.gravatar.com", first.host)
        assertTrue(first.path.matches(Regex("/avatar/[0-9a-f]{64}")))
        assertFalse(first.toString().contains("example.org"))
    }
}
