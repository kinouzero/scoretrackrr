package app.scoretrackrr.mobile

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class SoundPackTest {
    @get:Rule val temp = TemporaryFolder()
    private val sample by lazy { javaClass.getResourceAsStream("/sitcom/bull.wav")!!.use { it.readBytes() } }

    private fun archive(event: String = "single", path: String = "clips/one.wav", version: Int = 1,
                        actual: String = path): ByteArray {
        val data = ByteArrayOutputStream()
        ZipOutputStream(data).use { zip ->
            zip.putNextEntry(ZipEntry("manifest.json"))
            zip.write("""{"name":"Test","version":$version,"events":{"$event":["$path"]}}""".toByteArray())
            zip.closeEntry()
            zip.putNextEntry(ZipEntry(actual))
            zip.write(sample)
            zip.closeEntry()
        }
        return data.toByteArray()
    }

    @Test fun replaceIsAtomicAndDeletingRemovesAllFiles() {
        val library = SoundPacks(temp.newFolder()) { require(it.length() > 44) }
        val imported = library.importArchive(archive().inputStream())
        val edited = library.replace("win", listOf("wav" to sample), imported, "Test")
        assertEquals(2, edited.events.size)
        assertEquals(edited, library.pack(edited.id))
        for (invalid in listOf(sample, sample.copyOf(20), byteArrayOf())) {
            assertThrows(IllegalArgumentException::class.java) {
                library.replace("win", listOf("wav" to sample, "wav" to invalid), edited, "Test")
            }
            assertEquals(edited, library.list().single())
            assertEquals(3, library.folder(edited.id).list()!!.size)
        }
        library.remove(edited)
        assertTrue(library.list().isEmpty())
    }

    @Test fun invalidZipCannotInstallAnything() {
        val root = temp.newFolder()
        val library = SoundPacks(root) { fail("Unexpected decoder call") }
        for (bad in listOf(archive("unknown"), archive(path = "../clip.wav"), archive(version = 2),
            archive(actual = "missing.wav"), archive(path = "clip.exe"), archive().copyOf(18))) {
            assertThrows(Exception::class.java) { library.importArchive(bad.inputStream()) }
            assertTrue(root.list()!!.isEmpty())
        }
    }

    @Test fun allPacksHaveDistinctVariantsAndPartialImportsCycle() {
        assertEquals(DartSoundStyle.Sitcom, DartSoundStyle.forPack("fun", DartSoundStyle.Classic))
        assertEquals(DartSoundStyle.Arcade, DartSoundStyle.forPack("arcade", DartSoundStyle.Crystal))
        assertEquals(DartSoundStyle.Classic, DartSoundStyle.forPack("classic", DartSoundStyle.Crystal))
        assertEquals(DartSoundStyle.Crystal, DartSoundStyle.forPack("local", DartSoundStyle.Crystal))
        for (cue in sitcomSounds.keys) {
            for (style in listOf(DartSoundStyle.Classic, DartSoundStyle.Arcade)) {
                val variants = (1..3).map { dartSamples(style, cue, it, true)!!.contentHashCode() }
                assertEquals(3, variants.toSet().size)
            }
        }
        for (count in 1..3) {
            val rotation = QuoteRotation(count = count)
            val takes = List(30) { rotation.current.also { rotation.advance() } }
            assertEquals((1..count).toSet(), takes.toSet())
            if (count > 1) assertTrue(takes.zipWithNext().none { it.first == it.second })
        }
    }
}
