package app.scoretrackrr.mobile

import android.content.Context
import android.content.Intent
import android.content.IntentSender
import androidx.compose.runtime.*
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.ClearTokenRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.common.api.Scope
import com.google.android.gms.tasks.Tasks
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.TimeUnit

private const val APP_DATA_SCOPE = "https://www.googleapis.com/auth/drive.appdata"

internal suspend fun <T : Any> awaitDriveResult(
    response: CompletableDeferred<T>, timeoutMillis: Long = 120_000L
): T = withTimeoutOrNull(timeoutMillis) { response.await() } ?: throw DriveFailure(DriveProblem.UNAVAILABLE)

internal class DriveAccess(private val context: Context) {
    private val client by lazy { Identity.getAuthorizationClient(context) }
    private var waiting: CompletableDeferred<AuthorizationResult>? = null
    var resolution by mutableStateOf<IntentSender?>(null)
        private set

    fun launched() { resolution = null }

    fun failed() { waiting?.completeExceptionally(DriveFailure(DriveProblem.UNAVAILABLE)) }

    fun complete(intent: Intent?) {
        val response = waiting ?: return
        if (intent == null) {
            response.cancel()
            return
        }
        try {
            response.complete(client.getAuthorizationResultFromIntent(intent))
        } catch (_: Exception) {
            response.completeExceptionally(DriveFailure(DriveProblem.ACCESS))
        }
    }

    // Only the operation requesting authorization sees its short-lived token.
    suspend fun token(interactive: Boolean, chooseAccount: Boolean): String {
        val initial = runInterruptible(Dispatchers.IO) {
            if (GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context) != ConnectionResult.SUCCESS)
                throw DriveFailure(DriveProblem.UNAVAILABLE)
            val request = AuthorizationRequest.builder()
                .setRequestedScopes(listOf(Scope(APP_DATA_SCOPE)))
                .setOptOutIncludingGrantedScopes(true)
                .apply { if (chooseAccount) setPrompt(AuthorizationRequest.Prompt.SELECT_ACCOUNT) }
                .build()
            Tasks.await(client.authorize(request), 15, TimeUnit.SECONDS)
        }
        val result = if (!initial.hasResolution()) initial else {
            if (!interactive) throw DriveFailure(DriveProblem.ACCESS)
            val sender = initial.pendingIntent?.intentSender ?: throw DriveFailure(DriveProblem.ACCESS)
            val deferred = CompletableDeferred<AuthorizationResult>()
            waiting = deferred
            resolution = sender
            try {
                awaitDriveResult(deferred)
            } finally {
                waiting = null
                resolution = null
            }
        }
        if (APP_DATA_SCOPE !in result.grantedScopes) throw DriveFailure(DriveProblem.ACCESS)
        return result.accessToken?.takeIf { it.isNotBlank() } ?: throw DriveFailure(DriveProblem.ACCESS)
    }

    fun invalidate(token: String) {
        client.clearToken(ClearTokenRequest.builder().setToken(token).build())
    }
}
