package app.scoretrackrr.mobile

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.fail

internal fun playerLibrary(name: String) =
    """{"tables":{"players":[{"name":${JSONObject.quote(name)}}]}}"""

// Inline so suspending operations can run in the test's own coroutine.
internal inline fun assertDriveFailure(expected: DriveProblem, operation: () -> Unit) {
    try {
        operation()
        fail("Expected DriveFailure($expected)")
    } catch (failure: DriveFailure) {
        assertEquals(expected, failure.reason)
    }
}
