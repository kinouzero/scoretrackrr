package app.scoretrackrr.mobile

import android.app.Activity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.delay

@Composable
internal fun BlockDriveEdits(drive: DriveSession) {
    DisposableEffect(drive) {
        drive.editing = true
        onDispose { drive.editing = false }
    }
}

@Composable
internal fun DriveHost(drive: DriveSession) {
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) {
        drive.access.complete(it.data.takeIf { _ -> it.resultCode == Activity.RESULT_OK })
    }
    val sender = drive.access.resolution
    LaunchedEffect(sender, drive.foreground) {
        if (sender != null && drive.foreground) {
            drive.access.launched()
            try { launcher.launch(IntentSenderRequest.Builder(sender).build()) }
            catch (_: RuntimeException) { drive.access.failed() }
        }
    }
    val automatic = drive.available && drive.linked
    LaunchedEffect(automatic) {
        while (automatic) {
            drive.autoSync()
            delay(20_000)
        }
    }
    drive.confirmation?.let { comparison ->
        DriveConfirmation(comparison, drive::cancel) { drive.confirm(comparison) }
    }
}

@Composable
private fun ComparisonRow(label: String, local: String, remote: String?, heading: Boolean = false) {
    val description = if (heading) "" else listOfNotNull(label,
        tr(R.string.this_device) + " " + local, remote?.let { tr(R.string.drive) + " " + it }).joinToString(", ")
    val style = if (heading) MaterialTheme.typography.labelLarge else MaterialTheme.typography.bodyMedium
    val color = if (heading) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
    Row(Modifier.fillMaxWidth().clearAndSetSemantics {
        if (description.isNotEmpty()) contentDescription = description
    }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(label, Modifier.weight(1.2f), style = style)
        Text(local, Modifier.weight(1f), textAlign = TextAlign.Center, style = style, color = color)
        remote?.let { Text(it, Modifier.weight(1f), textAlign = TextAlign.Center, style = style, color = color) }
    }
}

@Composable
internal fun lastTransferLabel(drive: DriveSession): String? {
    val transfer = drive.lastTransfer ?: return null
    val date = displayDate(transfer.date) ?: return null
    return tr(if (transfer.sending) R.string.sync_last_sent else R.string.sync_last_received, date)
}

@Composable
private fun SyncWarning(message: String) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().background(colors.errorContainer, MaterialTheme.shapes.medium).padding(12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(LineIcons.Warning, null, Modifier.size(20.dp), tint = colors.onErrorContainer)
        Text(message, style = MaterialTheme.typography.bodyMedium, color = colors.onErrorContainer)
    }
}

@Composable
private fun TransferDetails(comparison: DriveComparison, warning: String) {
    val plan = comparison.plan
    val local = comparison.device
    val remote = comparison.remote
    val device = tr(R.string.this_device)
    val cloud = tr(R.string.drive)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        val colors = MaterialTheme.colorScheme
        Row(Modifier.fillMaxWidth().clearAndSetSemantics {}
            .background(colors.primaryContainer, MaterialTheme.shapes.medium).padding(12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = spacing) {
            Text(if (plan.sending) device else cloud, Modifier.weight(1f), textAlign = TextAlign.Center,
                style = MaterialTheme.typography.titleSmall, color = colors.onPrimaryContainer)
            Icon(LineIcons.ArrowRight, null, tint = colors.onPrimaryContainer)
            Text(if (plan.sending) cloud else device, Modifier.weight(1f), textAlign = TextAlign.Center,
                style = MaterialTheme.typography.titleSmall, color = colors.onPrimaryContainer)
        }
        Text(warning, style = MaterialTheme.typography.titleSmall)
        if (!plan.newCopy && remote == null) {
            SyncWarning(tr(if (plan.diverged) R.string.drive_multiple_copies else R.string.drive_unreadable))
        }
        ComparisonRow("", device, remote?.let { cloud }, heading = true)
        HorizontalDivider()
        ComparisonRow(tr(R.string.players), local.players.toString(), remote?.players?.toString())
        ComparisonRow(tr(R.string.teams), local.teams.toString(), remote?.teams?.toString())
        ComparisonRow(tr(R.string.matches), local.matches.toString(), remote?.matches?.toString())
        ComparisonRow(tr(R.string.favorites), local.favorites.toString(), remote?.favorites?.toString())
        if (local.latest != null || remote?.latest != null) {
            HorizontalDivider()
            Text(tr(R.string.last_match), style = MaterialTheme.typography.titleSmall)
            for ((source, info) in listOf(device to local, cloud to remote)) {
                if (info?.latest != null) {
                    Column {
                        Text(source + " · " + info.latest)
                        displayDate(info.updatedAt)?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                    }
                }
            }
        }
        displayDate(plan.head?.modifiedTime)?.let { Text(tr(R.string.drive_modified, it)) }
        Text(tr(if (comparison.includesPreferences) R.string.drive_settings_included else R.string.drive_settings_legacy))
        if (!plan.newCopy) Text(tr(R.string.drive_replace), style = MaterialTheme.typography.titleSmall)
    }
}

@Composable
private fun DriveConfirmation(comparison: DriveComparison, cancel: () -> Unit, confirm: () -> Unit) {
    val plan = comparison.plan
    val warning = tr(when {
        plan.newCopy -> R.string.drive_first_send
        plan.sending -> R.string.drive_send_warning
        else -> R.string.drive_get_warning
    })
    val icon = if (plan.sending) LineIcons.Upload else LineIcons.Download
    Dialog(onDismissRequest = cancel, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        CardFrame(Modifier.widthIn(max = 570.dp).fillMaxWidth().padding(12.dp)) {
            // Keep the entire comparison reachable even in landscape with large accessibility text.
            Column(Modifier.verticalScroll(rememberScrollState()).padding(18.dp), verticalArrangement = spacing) {
                Section(icon, tr(if (plan.sending) R.string.drive_send else R.string.drive_get))
                TransferDetails(comparison, warning)
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlineButton(tr(R.string.cancel), LineIcons.Close, onClick = cancel)
                    val colors = MaterialTheme.colorScheme
                    Button(onClick = confirm, modifier = Modifier.heightIn(min = 44.dp), shape = controlShape,
                        colors = if (plan.newCopy) ButtonDefaults.buttonColors()
                        else ButtonDefaults.buttonColors(containerColor = colors.error, contentColor = colors.onError)) {
                        ButtonLabel(tr(if (plan.sending) R.string.drive_confirm_send else R.string.drive_confirm_get), icon)
                    }
                }
            }
        }
    }
}

@Composable
internal fun DriveSettings(store: Engine) {
    val drive = store.drive
    val enabled = !drive.busy && !store.busy
    Panel {
        Section(LineIcons.Transfer, tr(R.string.drive)) {
            if (drive.busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
        }
        Toggle(tr(R.string.drive_use), drive.enabled, enabled = !drive.busy, change = drive::configure)
        val problem = drive.problem
        if (!drive.enabled) {
            Muted(tr(R.string.drive_off))
            return@Panel
        }
        lastTransferLabel(drive)?.let { label ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(if (drive.lastTransfer?.sending == true) LineIcons.Upload else LineIcons.Download,
                    null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(label, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if (problem != null) {
            val message = when (problem) {
                DriveProblem.ACCOUNT -> R.string.drive_account
                DriveProblem.ACCESS -> R.string.drive_access
                DriveProblem.UNAVAILABLE -> R.string.drive_unavailable
                DriveProblem.MISSING -> R.string.drive_missing
                DriveProblem.CHANGED -> R.string.drive_changed
                DriveProblem.DIVERGED -> R.string.drive_diverged
                DriveProblem.CAPACITY -> R.string.drive_capacity
                DriveProblem.STORAGE -> R.string.storage_failed
                DriveProblem.INVALID -> R.string.drive_invalid
                DriveProblem.EMPTY -> R.string.drive_empty
            }
            SyncWarning(tr(message))
            if (problem == DriveProblem.ACCOUNT) return@Panel
        } else if (drive.recovered) SyncWarning(tr(R.string.drive_recovered))
        if (store.view.list("matches").any { it.optString("status") == "in_progress" }) {
            Muted(tr(R.string.drive_pause))
            return@Panel
        }
        if (problem == null && !drive.recovered) {
            Muted(tr(if (drive.linked) R.string.drive_auto else R.string.drive_choose))
        }
        SoftButton(tr(R.string.drive_get), LineIcons.Download, Modifier.fillMaxWidth(), enabled) {
            drive.prepare(false)
        }
        val canSend = drive.linked || listOf("players", "teams", "matches").any {
            store.view.list(it).isNotEmpty()
        } || store.view.list("games").any { it.optBoolean("favorite") } ||
            store.view.optJSONObject("dartsPractice")?.optBoolean("favorite") == true
        if (canSend) {
            SoftButton(tr(R.string.drive_send), LineIcons.Upload, Modifier.fillMaxWidth(), enabled) {
                drive.prepare(true)
            }
        } else if (problem == null) Muted(tr(R.string.drive_empty))
    }
}
