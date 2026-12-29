package app.scoretrackrr.mobile

import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.net.HttpURLConnection
import java.net.URL
import java.io.ByteArrayOutputStream
import java.util.concurrent.CancellationException

class GoogleDriveTest {
    private val account = """{"user":{"permissionId":"synthetic-user"}}"""
    private val data = playerLibrary("Zoé")
    private val checksum = digest(data.toByteArray())
    private val initial = revision()
    private val updated = uploaded()
    private val location = "https://www.googleapis.com/upload/drive/v3/files?upload_id=test"

    private fun revision(id: String = "previous", version: String = "2", parent: String? = null,
                         hash: String? = null, time: String = "12:05:42") = JSONObject()
        .put("id", id).put("version", version).put("modifiedTime", "2026-03-15T${time}Z")
        .put("sha256Checksum", hash)
        .put("appProperties", parent?.let { JSONObject().put("previous_0", it) }).toString()

    private fun uploaded(id: String = "new", parent: String = "previous", hash: String = checksum) =
        revision(id, "1", parent, hash, "13:05:42")

    private data class Reply(val code: Int, val text: String = "", val session: String? = null)
    private class Request(url: URL, val reply: Reply) : HttpURLConnection(url) {
        val sent = ByteArrayOutputStream()
        var closed = false
        override fun getResponseCode() = reply.code
        override fun getHeaderField(name: String) = if (name == "Location") reply.session else null
        override fun getInputStream() = reply.text.byteInputStream()
        override fun getOutputStream() = sent
        override fun connect() = Unit
        override fun disconnect() { closed = true }
        override fun usingProxy() = false
    }

    private val calls = mutableListOf<Request>()
    private val replies = ArrayDeque<Reply>()
    private fun request(url: URL) = Request(url, replies.removeFirst()).also { calls += it }
    private val drive = GoogleDrive(open = ::request)

    private fun queueIndex(body: String) {
        replies.add(Reply(200, account))
        replies.add(Reply(200, body))
    }

    private fun queueFiles(vararg entries: String) = queueIndex("""{"files":[${entries.joinToString()}]}""")

    private fun readFiles(vararg entries: String): DriveLibrary {
        queueFiles(*entries)
        return drive.list("test")
    }

    private fun queueUpload(result: String = updated) {
        replies.add(Reply(200, session = location))
        replies.add(Reply(200, result))
    }

    @After fun allRepliesConsumed() {
        assertTrue("Unexpected pending Drive replies: ${replies.size}", replies.isEmpty())
    }

    private fun failed(problem: DriveProblem, operation: () -> Unit) {
        assertDriveFailure(problem, operation)
        assertTrue(calls.all { it.closed })
    }

    @Test fun uploadsOnlyToAppDataAndVerifiesTheNewCopyBeforeRetiringItsParent() {
        val before = readFiles(initial)
        assertNotEquals("synthetic-user", before.account)
        assertTrue(calls.last().url.query.contains("spaces=appDataFolder"))
        queueUpload()
        queueFiles(initial, updated)
        replies.add(Reply(204))
        val created = drive.publish("test", data, before)
        assertEquals("new", created.id)
        assertEquals(listOf("GET","GET","POST","PUT","GET","GET","DELETE"), calls.map { it.requestMethod })
        val metadata = JSONObject(calls[2].sent.toString("UTF-8"))
        assertEquals("appDataFolder", metadata.getJSONArray("parents").getString(0))
        assertEquals("previous", metadata.getJSONObject("appProperties").getString("previous_0"))
        assertEquals(data.toByteArray().size.toString(), calls[2].getRequestProperty("X-Upload-Content-Length"))
        assertEquals(data, calls[3].sent.toString("UTF-8"))
        assertEquals("/drive/v3/files/previous", calls.last().url.path)
        assertTrue(calls.all { it.closed && !it.instanceFollowRedirects && !it.useCaches })
        replies.add(Reply(200, data))
        assertEquals(data, drive.download("test", created))
        assertEquals("alt=media", calls.last().url.query)
    }

    @Test fun interruptedCleanupKeepsTheNewestRevisionLinkedToItsAncestors() {
        val ancestor = revision("ancestor")
        val predecessor = revision(parent = "ancestor")
        val before = readFiles(predecessor, ancestor)
        queueUpload()
        queueFiles(predecessor, ancestor, updated)
        replies.add(Reply(503))
        assertEquals("new", drive.publish("test", data, before).id)
        assertEquals("/drive/v3/files/ancestor", calls.last().url.path)
    }

    private fun chain(size: Int) = Array(size) { index ->
        revision("f$index", parent = if (index == 0) null else "f${index - 1}")
    }

    @Test fun previouslyStrandedChainsCanBeVerifiedAndRetiredAfterUpload() {
        for (size in listOf(24, 25)) {
            val files = chain(size)
            val previous = readFiles(*files)
            val next = uploaded(parent = "f${size - 1}")
            queueUpload(next)
            queueFiles(*files, next)
            repeat(size) { replies.add(Reply(204)) }
            assertEquals("new", drive.publish("test", data, previous).id)
            assertEquals(List(size) { "/drive/v3/files/f$it" }, calls.takeLast(size).map { it.url.path })
        }
    }

    @Test fun fullIndexesAndTooManyBranchesStayReadableWithoutAnUnverifiableUpload() {
        for (files in listOf(chain(31), chain(32), Array(25) { revision("branch$it") })) {
            val previous = readFiles(*files)
            assertEquals(files.size, previous.files.size)
            failed(DriveProblem.INVALID) { drive.publish("test", data, previous) }
            assertTrue(calls.all { it.requestMethod == "GET" })
        }
        failed(DriveProblem.INVALID) { readFiles(*chain(33)) }
    }

    @Test fun externalUploadSessionIsRejectedBeforeSendingCredentialsOrPlayerData() {
        val before = readFiles()
        replies.add(Reply(200, session = "https://example.org/upload/drive/v3/files"))
        failed(DriveProblem.INVALID) { drive.publish("test", data, before) }
        assertEquals(3, calls.size)
        assertFalse(calls.last().sent.toString("UTF-8").contains("Zoé"))
    }

    @Test fun interruptedUploadAndUnexpectedNewHeadsPreserveThePreviousRevision() {
        val before = readFiles(initial)
        replies.add(Reply(200, session = location))
        replies.add(Reply(308))
        failed(DriveProblem.UNAVAILABLE) { drive.publish("test", data, before) }
        queueUpload()
        queueFiles(initial, updated, uploaded("concurrent"))
        failed(DriveProblem.CHANGED) { drive.publish("test", data, before) }
        assertFalse(calls.any { it.requestMethod == "DELETE" })
    }

    @Test fun leavingTheAppAfterTheUploadHandshakeDoesNotSendPlayerData() {
        val guarded = GoogleDrive(canWrite = { calls.none { it.closed && it.requestMethod == "POST" } },
            open = ::request)
        queueFiles(initial)
        val previous = guarded.list("test")
        replies.add(Reply(200, session = location))
        assertThrows(CancellationException::class.java) { guarded.publish("test", data, previous) }
        assertEquals(listOf("GET", "GET", "POST"), calls.map { it.requestMethod })
        assertTrue(calls.all { it.closed && !it.sent.toString("UTF-8").contains("Zoé") })
    }

    @Test fun corruptResponsesAndExpiredAccessFailClosed() {
        replies.add(Reply(401))
        failed(DriveProblem.ACCESS) { drive.list("test") }
        queueIndex("""{"files":[],"nextPageToken":"incomplete"}""")
        failed(DriveProblem.INVALID) { drive.list("test") }
        failed(DriveProblem.INVALID) { readFiles(revision("../other")) }
        val before = readFiles(initial)
        queueUpload()
        queueFiles(initial, uploaded(hash = "corrupt"))
        failed(DriveProblem.INVALID) { drive.publish("test", data, before) }
        assertFalse(calls.any { it.requestMethod == "DELETE" })
    }

    @Test fun partialOrMalformedIndexesCannotBeUsedAsAnEmptyDrive() {
        for (invalid in listOf("""{"files":null}""", """{"files":{}}""",
            """{"files":[], "incompleteSearch":"unknown"}""")) {
            queueIndex(invalid)
            failed(DriveProblem.INVALID) { drive.list("test") }
        }
    }

    @Test fun aChangedRevisionCannotBeRetiredAtTheEndOfAnUpload() {
        val previous = readFiles(initial)
        queueUpload()
        queueFiles(revision(version = "3"), updated)
        failed(DriveProblem.CHANGED) { drive.publish("test", data, previous) }
        assertFalse(calls.any { it.requestMethod == "DELETE" })
    }

    @Test fun anInvalidRevisionGraphCannotHideABranchBehindAValidHead() {
        val cycle = revision(parent = "new")
        val head = revision("separate")
        failed(DriveProblem.INVALID) { readFiles(cycle, head, updated) }
        failed(DriveProblem.INVALID) { readFiles(head, head) }
    }
}
