package app.scoretrackrr.mobile

import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.attribute.BasicFileAttributes
import java.util.UUID

// The private envelope embeds an escaped copy of the portable JSON.
private const val LIBRARY_LIMIT = 24 * 1024 * 1024

// Save on the same volume. Keep the last validated copy and never rotate corrupt bytes into it.
internal class LocalStore(private val directory: File, private val beforeRecovery: () -> Unit = {}) {
    private val current = directory.resolve("library.json")
    private val previous = directory.resolve("library.previous")
    private val pending = directory.resolve("library.pending")
    private var validated: File? = null

    // A missing file is the only safe reason to treat a save slot as unused.
    private fun File.hasSave(): Boolean = try {
        val attributes = Files.readAttributes(toPath(), BasicFileAttributes::class.java, NOFOLLOW_LINKS)
        check(attributes.isRegularFile) { "Invalid local save path" }
        true
    } catch (_: NoSuchFileException) {
        false
    }

    // Both storage formats rotate the old file before promoting the pending write.
    private fun candidates(main: File, backup: File, draft: File) = if (main.hasSave()) {
        listOf(main) + listOf(backup, draft).filter { it.hasSave() }
    } else listOf(draft, backup).filter { it.hasSave() }

    suspend fun restore(init: suspend (String?) -> JSONObject): Pair<JSONObject, Boolean> {
        suspend fun load(file: File): JSONObject? {
            if (file.length() !in 1L..LIBRARY_LIMIT.toLong()) return null
            val data = try {
                java.io.InputStreamReader(file.inputStream(), Charsets.UTF_8.newDecoder()).use { it.readText() }
            } catch (_: java.io.IOException) { return null }
            val result = init(data)
            if (!result.optBoolean("ok")) return null
            validated = file
            return result
        }

        validated = null
        val native = candidates(current, previous, pending)
        if (current in native) load(current)?.let { return it to false }

        // A recovered library is not a local edit of the last synchronized file.
        beforeRecovery()
        val legacy = directory.resolve("scoretrackrr-recovery.json")
        val remaining = if (current in native || previous in native) native - current else
            native + candidates(legacy, directory.resolve("scoretrackrr-recovery.previous"),
                directory.resolve("scoretrackrr-recovery.pending"))
        if (native.isEmpty() && remaining.isEmpty()) return init(null) to false
        for ((i, file) in remaining.withIndex()) {
            load(file)?.let { return it to (file != legacy || i > 0) }
        }
        error("No valid local library")
    }

    fun save(state: String) {
        val data = state.toByteArray()
        require(data.size in 1..LIBRARY_LIMIT)
        val rotate = current.hasSave()
        if (pending.hasSave()) {
            // Recover an interrupted first save before using the staging path again.
            val safe = if (validated == pending) previous else directory.resolve("interrupted-${UUID.randomUUID()}")
            Files.move(pending.toPath(), safe.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
            if (validated == pending) validated = safe
        }
        pending.outputStream().use { out -> out.write(data); out.fd.sync() }
        if (rotate) {
            val safe = if (validated == current) previous else directory.resolve("unreadable-${UUID.randomUUID()}")
            Files.move(current.toPath(), safe.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
            validated = safe
        }
        Files.move(pending.toPath(), current.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
        validated = current
    }
}
