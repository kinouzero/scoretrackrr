package app.scoretrackrr.mobile

import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream

class AvatarTest {
    @Test fun anOlderGravatarCannotOverwriteANewerCameraChoice() = runBlocking {
        val draft = AvatarDraft("player", this, "initials", "")
        val network = CompletableDeferred<String>()
        val camera = CompletableDeferred<String>()
        draft.load("gravatar") { withContext(NonCancellable) { network.await() } }
        val previous = coroutineContext.job.children.single()
        draft.load("photo") { camera.await() }
        network.complete("outdated")
        previous.join()
        assertEquals("photo", draft.loading)
        assertEquals("", draft.photo)
        camera.complete("camera")
        awaitPendingJobs()
        assertNull(draft.loading)
        assertEquals("photo", draft.avatar)
        assertEquals("camera", draft.photo)
    }

    @Test fun choosingASymbolOrRemovingAnImageCancelsPendingResultsAndErrors() = runBlocking {
        val draft = AvatarDraft("player", this, "photo", "old")
        val image = CompletableDeferred<String>()
        draft.load("photo") { withContext(NonCancellable) { image.await() } }
        draft.symbol("star")
        image.completeExceptionally(SecurityException())
        awaitPendingJobs()
        assertEquals("star", draft.avatar)
        assertEquals("", draft.photo)
        assertEquals(0, draft.error)
        assertNull(draft.loading)
    }

    @Test fun addressChangesOnlyForgetGravatar() = runBlocking {
        val draft = AvatarDraft("player", this, "gravatar", "online")
        val pending = CompletableDeferred<String>()
        draft.load("gravatar") { pending.await() }
        draft.forgetGravatar()
        assertNull(draft.loading)
        assertEquals("initials", draft.avatar)
        assertEquals("", draft.photo)
        draft.load("photo") { "local" }
        draft.forgetGravatar()
        assertEquals("photo", draft.avatar)
        assertEquals("local", draft.photo)
    }

    @Test fun failuresKeepTheExistingImageAndExplainWhatToRetry() = runBlocking {
        val draft = AvatarDraft("player", this, "photo", "kept")
        draft.load("photo") { throw SecurityException() }
        assertEquals(R.string.photo_permission, draft.error)
        draft.load("photo") { throw SizeLimitExceeded() }
        assertEquals(R.string.photo_too_large, draft.error)
        draft.load("gravatar") { throw java.io.IOException() }
        assertEquals(R.string.gravatar_failed, draft.error)
        assertEquals("kept", draft.photo)
        draft.load("photo") { "replacement" }
        assertEquals(0, draft.error)
        assertEquals("replacement", draft.photo)
    }

    @Test fun rejectsImpossibleDimensionsAndSamplesLargePhotosBeforeDecoding() {
        assertEquals(1, photoSampleSize(320, 320))
        assertEquals(16, photoSampleSize(10_000, 10_000))
        assertEquals(32, photoSampleSize(16_384, 512))
        assertThrows(IllegalArgumentException::class.java) { photoSampleSize(-1, 0) }
        assertThrows(SizeLimitExceeded::class.java) { photoSampleSize(10_001, 10_000) }
        assertThrows(SizeLimitExceeded::class.java) { photoSampleSize(512, 16_385) }
        assertThrows(SizeLimitExceeded::class.java) { photoSampleSize(Int.MAX_VALUE, Int.MAX_VALUE) }
    }

    @Test fun oversizedStreamsStopBeforeWritingExcessBytes() {
        val output = ByteArrayOutputStream()
        val source = ByteArray(8193).inputStream()
        assertThrows(SizeLimitExceeded::class.java) { source.copyBounded(output, 8192) }
        assertTrue(output.size() <= 8192)
    }
}
