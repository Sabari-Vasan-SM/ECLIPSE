package com.eclipse.android.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cast
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Security
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.eclipse.android.protocol.PairedDevice
import com.eclipse.android.protocol.PairingRequestInfo
import com.eclipse.android.service.ScreenCaptureService
import com.eclipse.android.session.SessionUiState

data class PermissionChecklistState(
    val accessibilityEnabled: Boolean,
    val notificationListenerEnabled: Boolean,
    val storageGranted: Boolean,
    val postNotificationsGranted: Boolean
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EclipseScreen(
    sessionState: SessionUiState,
    captureState: ScreenCaptureService.CaptureState,
    permissions: PermissionChecklistState,
    onStartMirroring: () -> Unit,
    onStopMirroring: () -> Unit,
    onOpenAccessibilitySettings: () -> Unit,
    onOpenNotificationSettings: () -> Unit,
    onRequestStoragePermission: () -> Unit,
    onRequestPostNotifications: () -> Unit,
    onApprovePairing: (String) -> Unit,
    onRejectPairing: (String) -> Unit,
    onRevokeDevice: (String) -> Unit,
    onDisconnect: () -> Unit
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("ECLIPSE • Local P2P Desktop") }
            )
        }
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item {
                ConnectionStatusCard(
                    sessionState = sessionState,
                    captureState = captureState,
                    onStartMirroring = onStartMirroring,
                    onStopMirroring = onStopMirroring,
                    onDisconnect = onDisconnect
                )
            }

            item {
                IdentityCard(sessionState = sessionState)
            }

            item {
                PermissionsCard(
                    permissions = permissions,
                    onOpenAccessibilitySettings = onOpenAccessibilitySettings,
                    onOpenNotificationSettings = onOpenNotificationSettings,
                    onRequestStoragePermission = onRequestStoragePermission,
                    onRequestPostNotifications = onRequestPostNotifications
                )
            }

            item {
                Text(
                    text = "Paired Desktops (${sessionState.pairedDevices.size})",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.padding(top = 4.dp)
                )
            }

            if (sessionState.pairedDevices.isEmpty()) {
                item {
                    Card(modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = "No paired desktops yet. Open ECLIPSE on your Mac or Windows PC on the same Wi-Fi network to pair.",
                            style = MaterialTheme.typography.bodyMedium,
                            modifier = Modifier.padding(16.dp)
                        )
                    }
                }
            } else {
                items(sessionState.pairedDevices, key = { it.deviceId }) { device ->
                    PairedDeviceRow(
                        device = device,
                        onRevoke = { onRevokeDevice(device.deviceId) }
                    )
                }
            }

            item { Spacer(modifier = Modifier.height(16.dp)) }
        }
    }

    sessionState.pendingPairing?.let { req ->
        PairingApprovalDialog(
            request = req,
            onApprove = { onApprovePairing(req.deviceId) },
            onReject = { onRejectPairing(req.deviceId) }
        )
    }
}

@Composable
private fun ConnectionStatusCard(
    sessionState: SessionUiState,
    captureState: ScreenCaptureService.CaptureState,
    onStartMirroring: () -> Unit,
    onStopMirroring: () -> Unit,
    onDisconnect: () -> Unit
) {
    val connected = sessionState.connectedDevice
    Card(
        modifier = Modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(
            containerColor = if (connected != null) {
                MaterialTheme.colorScheme.primaryContainer
            } else {
                MaterialTheme.colorScheme.surfaceVariant
            }
        )
    ) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.Devices, contentDescription = null)
                Text(
                    text = when {
                        connected != null -> "Connected to ${connected.deviceName}"
                        sessionState.isServerRunning -> "Ready on LAN (UDP :${sessionState.boundPort})"
                        !sessionState.isNativeLoaded -> "Native Core Not Loaded (Build Rust JNI)"
                        else -> "Server Stopped"
                    },
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold
                )
            }

            if (captureState.isStreaming) {
                Text(
                    text = "Streaming ${captureState.codec.name} ${captureState.width}x${captureState.height} @ ${captureState.fps}fps (${captureState.bitrateBps / 1_000_000} Mbps)",
                    style = MaterialTheme.typography.bodySmall
                )
            }

            sessionState.lastError?.let { err ->
                Text(
                    text = err,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error
                )
            }

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (captureState.isStreaming) {
                    Button(
                        onClick = onStopMirroring,
                        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error)
                    ) {
                        Icon(Icons.Default.Cast, contentDescription = null)
                        Spacer(Modifier.padding(4.dp))
                        Text("Stop Mirroring")
                    }
                } else {
                    Button(onClick = onStartMirroring) {
                        Icon(Icons.Default.Cast, contentDescription = null)
                        Spacer(Modifier.padding(4.dp))
                        Text("Start Screen Mirroring")
                    }
                }

                if (connected != null) {
                    OutlinedButton(onClick = onDisconnect) {
                        Text("Disconnect")
                    }
                }
            }
        }
    }
}

@Composable
private fun IdentityCard(sessionState: SessionUiState) {
    val id = sessionState.localIdentity
    Card(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.Security, contentDescription = null)
                Text("Local Device Identity (Serverless TLS 1.3)", fontWeight = FontWeight.SemiBold)
            }
            Text("Name: ${id.deviceName.ifBlank { "Android Device" }}", style = MaterialTheme.typography.bodyMedium)
            Text(
                text = "Device ID: ${id.deviceId.ifBlank { "pending-native-init" }}",
                style = MaterialTheme.typography.bodySmall,
                fontFamily = FontFamily.Monospace
            )
            Text(
                text = "Fingerprint: ${id.fingerprint.take(16).ifBlank { "—" }}",
                style = MaterialTheme.typography.bodySmall,
                fontFamily = FontFamily.Monospace
            )
        }
    }
}

@Composable
private fun PermissionsCard(
    permissions: PermissionChecklistState,
    onOpenAccessibilitySettings: () -> Unit,
    onOpenNotificationSettings: () -> Unit,
    onRequestStoragePermission: () -> Unit,
    onRequestPostNotifications: () -> Unit
) {
    Card(modifier = Modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("Required Permissions", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)

            PermissionRow(
                icon = Icons.Default.TouchApp,
                title = "Accessibility (Mouse & Keyboard)",
                granted = permissions.accessibilityEnabled,
                onAction = onOpenAccessibilitySettings
            )
            PermissionRow(
                icon = Icons.Default.Notifications,
                title = "Notification Listener",
                granted = permissions.notificationListenerEnabled,
                onAction = onOpenNotificationSettings
            )
            PermissionRow(
                icon = Icons.Default.Storage,
                title = "Local File Access",
                granted = permissions.storageGranted,
                onAction = onRequestStoragePermission
            )
            PermissionRow(
                icon = Icons.Default.Lock,
                title = "Foreground Service Notification",
                granted = permissions.postNotificationsGranted,
                onAction = onRequestPostNotifications
            )
        }
    }
}

@Composable
private fun PermissionRow(
    icon: ImageVector,
    title: String,
    granted: Boolean,
    onAction: () -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, contentDescription = null)
            Text(title, style = MaterialTheme.typography.bodyMedium)
        }
        if (granted) {
            Icon(
                imageVector = Icons.Default.CheckCircle,
                contentDescription = "Granted",
                tint = MaterialTheme.colorScheme.primary
            )
        } else {
            TextButton(onClick = onAction) {
                Icon(Icons.Default.Warning, contentDescription = null, tint = MaterialTheme.colorScheme.error)
                Spacer(Modifier.padding(2.dp))
                Text("Enable")
            }
        }
    }
}

@Composable
private fun PairedDeviceRow(device: PairedDevice, onRevoke: () -> Unit) {
    Card(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Column {
                Text(device.deviceName, fontWeight = FontWeight.Medium)
                Text(
                    text = "ID: ${device.deviceId.take(12)}…  FP: ${device.fingerprint.take(12)}…",
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = FontFamily.Monospace
                )
            }
            IconButton(onClick = onRevoke) {
                Icon(
                    imageVector = Icons.Default.Delete,
                    contentDescription = "Revoke device",
                    tint = MaterialTheme.colorScheme.error
                )
            }
        }
    }
}

@Composable
private fun PairingApprovalDialog(
    request: PairingRequestInfo,
    onApprove: () -> Unit,
    onReject: () -> Unit
) {
    AlertDialog(
        onDismissRequest = onReject,
        title = { Text("Pair New Desktop?") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("${request.deviceName} wants to connect over local Wi-Fi.")
                Text(
                    text = "Verification Code: ${request.sasCode}",
                    style = MaterialTheme.typography.headlineSmall,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.Bold
                )
                Text(
                    text = "Fingerprint: ${request.fingerprint.take(16)}…",
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = FontFamily.Monospace
                )
                Text(
                    text = "Confirm this 6-digit code matches the code shown on your desktop.",
                    style = MaterialTheme.typography.bodySmall
                )
            }
        },
        confirmButton = {
            Button(onClick = onApprove) {
                Text("Approve")
            }
        },
        dismissButton = {
            TextButton(onClick = onReject) {
                Text("Reject")
            }
        }
    )
}
