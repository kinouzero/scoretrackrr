package app.scoretrackrr.mobile

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.job
import kotlinx.coroutines.joinAll

private fun testProfile(id: String) = payload("id" to id)
internal fun testProfiles(vararg ids: String) = ids.map(::testProfile)
internal fun indexedProfiles(vararg ids: String) = ids.associateWith(::testProfile)

internal fun numberField(id: String, range: IntRange, value: String = "") = payload(
    "id" to id, "type" to "number", "value" to value, "min" to range.first, "max" to range.last
)

internal suspend fun CoroutineScope.awaitPendingJobs() =
    coroutineContext.job.children.toList().joinAll()
