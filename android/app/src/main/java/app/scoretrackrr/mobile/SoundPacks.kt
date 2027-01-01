package app.scoretrackrr.mobile

import android.media.MediaPlayer
import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.util.UUID
import java.util.zip.CRC32
import java.util.zip.ZipFile

internal data class SoundPack(val id: String, val name: String, val events: Map<String, List<String>>)

internal class SoundPacks(private val root: File, private val validate: (File) -> Unit = ::validateAudio) {
    companion object {
        const val LIMIT = 24 * 1024 * 1024
        const val CLIP = 3 * 1024 * 1024
        private val extensions = setOf("mp3", "wav", "ogg")
        private val uuid = Regex("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")

        private fun hasAudioHeader(data: ByteArray, ext: String): Boolean {
            if (data.size < 12) return false
            val start = String(data, 0, 4, Charsets.US_ASCII)
            return when (ext) {
                "wav" -> start == "RIFF" && String(data, 8, 4, Charsets.US_ASCII) == "WAVE"
                "ogg" -> start == "OggS"
                "mp3" -> start.startsWith("ID3") || (data[0].toInt() == -1 && data[1].toInt() and 224 == 224)
                else -> false
            }
        }

        private fun validateAudio(file: File) {
            val player = MediaPlayer()
            try {
                player.setDataSource(file.path)
                player.prepare()
                require(player.duration in 1..10000 && player.trackInfo.any {
                    it.trackType == MediaPlayer.TrackInfo.MEDIA_TRACK_TYPE_AUDIO
                } && player.videoWidth == 0)
            } finally {
                player.release()
            }
        }

        private fun events(json: JSONObject): Map<String, List<String>> {
            val entries = json.getJSONObject("events")
            require(entries.length() in 1..sitcomSounds.size)
            return entries.keys().asSequence().associateWith { cue ->
                require(cue in sitcomSounds)
                val clips = entries.getJSONArray(cue)
                require(clips.length() in 1..3)
                List(clips.length()) { clips.get(it) as String }.also { require(it.distinct().size == it.size) }
            }
        }
    }

    fun folder(id: String): File {
        require(uuid.matches(id))
        return File(root, id)
    }

    fun pack(id: String): SoundPack? {
        if (!uuid.matches(id)) return null
        return runCatching {
            val json = JSONObject(File(folder(id), "pack.json").readText())
            val events = events(json)
            require(events.values.flatten().all {
                uuid.matches(it.substringBeforeLast('.')) && it.substringAfterLast('.') in extensions
            })
            SoundPack(id, json.getString("name"), events)
        }.getOrNull()
    }

    fun list() = root.list().orEmpty().mapNotNull(::pack).sortedBy { it.name }
    fun remove(pack: SoundPack) = check(folder(pack.id).deleteRecursively())

    fun importArchive(input: InputStream): SoundPack {
        root.mkdirs()
        val tmp = File.createTempFile("pack", ".zip", root)
        try {
            tmp.outputStream().use { input.copyBounded(it, LIMIT) }
            ZipFile(tmp).use { zip ->
                require(zip.size() in 2..100)
                var total = 0L
                val seen = mutableSetOf<String>()
                for (entry in zip.entries()) {
                    val key = entry.name
                    require(seen.add(key) && key.toByteArray().size in 1..240 && !key.startsWith('/') &&
                        key.none { it == '\\' || it == ':' || it == '\u0000' } && ".." !in key.split('/') &&
                        entry.size in 0..CLIP.toLong())
                    total += entry.size
                    require(total <= LIMIT)
                }
                fun read(key: String, limit: Int): ByteArray {
                    val entry = requireNotNull(zip.getEntry(key))
                    require(!entry.isDirectory && entry.size in 1..limit.toLong())
                    val data = zip.getInputStream(entry).use { it.readBounded(limit) }
                    require(data.size.toLong() == entry.size && CRC32().apply { update(data) }.value == entry.crc)
                    return data
                }
                val manifest = JSONObject(read("manifest.json", 32768).decodeToString(throwOnInvalidSequence = true))
                require(manifest.get("version") == 1)
                return install(manifest.get("name") as String, events(manifest)) { read(it, CLIP) }
            }
        } finally {
            tmp.delete()
        }
    }

    fun replace(cue: String, files: List<Pair<String, ByteArray>>, existing: SoundPack?, name: String): SoundPack {
        require(cue in sitcomSounds && files.size in 1..3)
        val sources = files.mapIndexed { i, (ext, bytes) -> "$i.$ext" to bytes }.toMap()
        return install(name, mapOf(cue to sources.keys.toList()), existing, sources::getValue)
    }

    // Only generated names are used on disk. Publish the new index after all decoders succeed.
    private fun install(name: String, events: Map<String, List<String>>, existing: SoundPack? = null,
                        read: (String) -> ByteArray): SoundPack {
        val title = name.trim()
        require(title.length in 1..80 && title.none { it.isISOControl() })
        val names = if (existing == null) list().map { it.name }.toSet() else emptySet()
        var newName = title
        var suffix = 2
        while (newName in names) newName = "$title (${suffix++})"
        val id = existing?.id ?: UUID.randomUUID().toString()
        val dir = folder(id)
        if (existing == null) check(dir.mkdirs())
        val created = mutableListOf<File>()
        val temp = File(dir, "index.tmp")
        var total = 0
        val pack = try {
            val updates = events.mapValues { (_, names) ->
                val distinct = mutableListOf<ByteArray>()
                names.map { key ->
                    val ext = key.substringAfterLast('.', "").lowercase()
                    require(ext in extensions)
                    val bytes = read(key)
                    total += bytes.size
                    require(total <= LIMIT && bytes.size in 1..CLIP && distinct.none { it.contentEquals(bytes) })
                    require(hasAudioHeader(bytes, ext))
                    distinct += bytes
                    val file = File(dir, "${UUID.randomUUID()}.$ext")
                    created += file
                    file.writeBytes(bytes)
                    validate(file)
                    file.name
                }
            }
            val pack = SoundPack(id, existing?.name ?: newName, existing?.events.orEmpty() + updates)
            temp.writeText(JSONObject().put("name", pack.name).put("events", JSONObject(pack.events)).toString())
            check(temp.renameTo(File(dir, "pack.json")))
            pack
        } catch (failure: Exception) {
            created.forEach { it.delete() }
            temp.delete()
            if (existing == null) dir.delete()
            throw failure
        }
        for (cue in events.keys) existing?.events?.get(cue)?.forEach { File(dir, it).delete() }
        return pack
    }
}
