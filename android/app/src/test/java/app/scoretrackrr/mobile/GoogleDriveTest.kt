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
    private val drive = GoogleDrive(allowEarlyCleanup = true, open = ::request)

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

    private fun queueCleanup(files: List<String>, next: String) {
        queueFiles(*files.toTypedArray(), next)
        files.indices.forEach { index ->
            if (index > 0) queueFiles(*files.drop(index).toTypedArray(), next)
            replies.add(Reply(204))
        }
    }

    @Test fun previouslyStrandedChainsCanBeVerifiedAndRetiredAfterUpload() {
        for (size in listOf(24, 25, 31, 32, 33, 34)) {
            val files = chain(size)
            val offset = calls.size
            val previous = readFiles(*files)
            val next = uploaded(parent = "f${size - 1}")
            val excess = (size - 30).coerceAtLeast(0)
            repeat(excess) { index ->
                queueFiles(*files.drop(index).reversed().toTypedArray())
                replies.add(Reply(204))
            }
            if (excess > 0) queueFiles(*files.drop(excess).toTypedArray())
            queueUpload(next)
            queueCleanup(files.drop(excess), next)
            assertEquals("new", drive.publish("test", data, previous).id)
            val operations = calls.drop(offset)
            val beforeUpload = operations.takeWhile { it.requestMethod != "POST" }
            assertEquals(excess, beforeUpload.count { it.requestMethod == "DELETE" })
            assertEquals(List(size) { "/drive/v3/files/f$it" },
                operations.filter { it.requestMethod == "DELETE" }.map { it.url.path })
        }
    }

    @Test fun interruptedEarlyCleanupCanResumeWithTheLastGoodHead() {
        val files = chain(32)
        val before = readFiles(*files)
        queueFiles(*files)
        replies.add(Reply(204))
        val remaining = files.drop(1).toTypedArray()
        queueFiles(*remaining)
        replies.add(Reply(503))
        failed(DriveProblem.UNAVAILABLE) { drive.publish("test", data, before) }
        assertFalse(calls.any { it.requestMethod == "POST" || it.url.path.endsWith("/f31") })
        val retry = readFiles(*remaining)
        assertEquals("f31", retry.latest?.id)
        queueFiles(*remaining)
        replies.add(Reply(204))
        val baseline = remaining.drop(1).toTypedArray()
        queueFiles(*baseline)
        val next = uploaded(parent = "f31")
        queueUpload(next)
        queueFiles(*baseline, next)
        replies.add(Reply(503))
        assertEquals("new", drive.publish("test", data, retry).id)
        assertEquals("/drive/v3/files/f2", calls.last().url.path)
    }

    @Test fun fullIndexesPreserveUnverifiedHeadsAndConcurrentBranches() {
        val files = chain(31)
        val previous = readFiles(*files)
        val damaged = GoogleDrive(open = ::request)
        failed(DriveProblem.INVALID) { damaged.publish("test", data, previous) }
        val branch = revision("branch", parent = "f29")
        val diverged = readFiles(*files, branch)
        failed(DriveProblem.DIVERGED) { drive.publish("test", data, diverged) }
        queueFiles(*files, branch)
        failed(DriveProblem.CHANGED) { drive.publish("test", data, previous) }
        queueFiles(revision("f0", version = "3"), *files.drop(1).toTypedArray())
        failed(DriveProblem.CHANGED) { drive.publish("test", data, previous) }
        val many = readFiles(*Array(25) { revision("branch$it") })
        failed(DriveProblem.CAPACITY) { drive.publish("test", data, many) }
        failed(DriveProblem.CAPACITY) { readFiles(*chain(35)) }
        assertTrue(calls.all { it.requestMethod == "GET" })
    }

    private fun fork(size: Int) = chain(size - 1) + revision("branch", parent = "f${size - 3}")

    private fun replacement(plan: DrivePlan, hash: String = checksum): String {
        val parents = JSONObject()
        plan.library.heads.forEachIndexed { index, file -> parents.put("previous_$index", file.id) }
        return JSONObject(uploaded(hash = hash)).put("appProperties", parents).toString()
    }

    @Test fun explicitRepairAtCapacityVerifiesTheReplacementBeforeDeletingEitherBranch() {
        val sync = DriveSync(GoogleDrive(open = ::request))
        for (size in listOf(31, 32)) for (diverged in listOf(false, true)) {
            val files = if (diverged) fork(size) else chain(size).apply {
                this[lastIndex] = revision("f$lastIndex", parent = "f${lastIndex - 1}", hash = checksum)
            }
            val offset = calls.size
            queueFiles(*files)
            if (!diverged) replies.add(Reply(200, "damaged"))
            val plan = sync.prepare("test", data, null, sending = true)
            assertTrue(plan.repair)
            assertEquals(diverged, plan.diverged)
            queueFiles(*files.reversedArray())
            val next = replacement(plan)
            queueUpload(next)
            queueCleanup(files.toList(), next)
            val result = sync.transfer("test", data, null, plan)
            assertEquals("new:1", JSONObject(result.checkpoint).getString("remote"))
            val operations = calls.drop(offset).dropWhile { it.requestMethod == "GET" }
            assertEquals(listOf("POST", "PUT", "GET", "GET", "DELETE"), operations.take(5).map { it.requestMethod })
            val parents = JSONObject(operations.first().sent.toString("UTF-8")).getJSONObject("appProperties")
            assertEquals(plan.library.heads.map { it.id }.toSet(), parents.keys().asSequence().map(parents::getString).toSet())
            assertEquals(files.map { JSONObject(it).getString("id") },
                operations.filter { it.requestMethod == "DELETE" }.map { it.url.path.substringAfterLast('/') })
        }
    }

    @Test fun failedOrConcurrentRepairsNeverRetirePreviousCopies() {
        val files = fork(32)
        val sync = DriveSync(drive)
        queueFiles(*files)
        val plan = sync.prepare("test", data, null, sending = true)
        fun confirm() = sync.transfer("test", data, null, plan)
        queueFiles(revision("f0", version = "3"), *files.drop(1).toTypedArray())
        failed(DriveProblem.CHANGED) { confirm() }
        assertTrue(calls.all { it.requestMethod == "GET" })

        val corrupted = replacement(plan, digest("corrupted".toByteArray()))
        queueFiles(*files)
        queueUpload(corrupted)
        queueFiles(*files, corrupted)
        failed(DriveProblem.INVALID) { confirm() }

        val next = replacement(plan)
        queueFiles(*files)
        queueUpload(next)
        queueFiles(*files, next, uploaded("concurrent", parent = "branch"))
        failed(DriveProblem.CHANGED) { confirm() }
        assertFalse(calls.any { it.requestMethod == "DELETE" })
    }

    @Test fun impossibleRepairsStopAtPreviewWithoutWriting() {
        val sync = DriveSync(drive)
        fun preview() = sync.prepare("test", data, null, sending = true)
        queueFiles(*Array(25) { revision("branch$it") })
        failed(DriveProblem.CAPACITY) { preview() }
        queueFiles(*fork(33))
        failed(DriveProblem.CAPACITY) { preview() }
        queueFiles(*fork(33))
        failed(DriveProblem.CAPACITY) { sync.prepare("test", data, null, sending = false) }
        queueFiles(*chain(32), revision("broken", parent = "f31", hash = checksum))
        replies.add(Reply(200, "damaged"))
        failed(DriveProblem.CAPACITY) { preview() }
        assertTrue(calls.all { it.requestMethod == "GET" })
    }

    @Test fun earlyCleanupRequiresTheSameAccountAndAnActiveSession() {
        val files = chain(31)
        val before = readFiles(*files)
        replies.add(Reply(200, account.replace("synthetic-user", "another-user")))
        replies.add(Reply(200, """{"files":[${files.joinToString()}]}"""))
        failed(DriveProblem.ACCOUNT) { drive.publish("test", data, before) }
        val paused = GoogleDrive(canWrite = { false }, allowEarlyCleanup = true, open = ::request)
        queueFiles(*files)
        assertThrows(CancellationException::class.java) { paused.publish("test", data, before) }
        assertTrue(calls.all { it.closed && it.requestMethod == "GET" })
    }

    @Test fun aNewBranchDuringCleanupProtectsRemainingFiles() {
        val files = chain(32)
        val previous = readFiles(*files)
        queueFiles(*files)
        replies.add(Reply(204))
        queueFiles(*files.drop(1).toTypedArray(), revision("another", parent = "f31"))
        failed(DriveProblem.CHANGED) { drive.publish("test", data, previous) }
        assertEquals(listOf("/drive/v3/files/f0"), calls.filter { it.requestMethod != "GET" }.map { it.url.path })
    }

    @Test fun postUploadCleanupRechecksVersionsBeforeDeletingTheNextAncestor() {
        val older = revision("older")
        val prior = revision(parent = "older")
        val before = readFiles(prior, older)
        queueUpload()
        queueFiles(older, prior, updated)
        replies.add(Reply(204))
        queueFiles(revision(version = "3", parent = "older"), updated)
        failed(DriveProblem.CHANGED) { drive.publish("test", data, before) }
        assertEquals("/drive/v3/files/older", calls.single { it.requestMethod == "DELETE" }.url.path)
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
