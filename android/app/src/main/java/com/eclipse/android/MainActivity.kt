package com.eclipse.android

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import com.eclipse.android.service.EclipseAccessibilityService
import com.eclipse.android.service.EclipseNotificationListener
import com.eclipse.android.service.ScreenCaptureService
import com.eclipse.android.ui.EclipseScreen
import com.eclipse.android.ui.PermissionChecklistState

class MainActivity : ComponentActivity() {

    private val sessionManager by lazy {
        (application as EclipseApplication).sessionManager
    }

    private var permissionsState by mutableStateOf(
        PermissionChecklistState(
            accessibilityEnabled = false,
            notificationListenerEnabled = false,
            storageGranted = false,
            postNotificationsGranted = false
        )
    )

    private val mediaProjectionLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        val data = result.data
        if (result.resultCode == Activity.RESULT_OK && data != null) {
            val metrics = resources.displayMetrics
            val rawW = metrics.widthPixels
            val rawH = metrics.heightPixels
            val scale = minOf(1f, 1920f / maxOf(rawW, rawH))
            val capW = ((rawW * scale).toInt() and 1.inv()).coerceAtLeast(320)
            val capH = ((rawH * scale).toInt() and 1.inv()).coerceAtLeast(320)
            val config = ScreenCaptureService.CaptureConfig(
                width = capW,
                height = capH,
                dpi = metrics.densityDpi,
                fps = 60,
                bitrateBps = 6_000_000
            )
            val intent = ScreenCaptureService.startIntent(
                context = this,
                resultCode = result.resultCode,
                resultData = data,
                config = config
            )
            ContextCompat.startForegroundService(this, intent)
        }
    }

    private val notificationPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) {
        refreshPermissionState()
    }

    private val storagePermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) {
        refreshPermissionState()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        sessionManager.start()
        refreshPermissionState()

        setContent {
            MaterialTheme {
                val sessionState by sessionManager.uiState.collectAsState()
                val captureState by ScreenCaptureService.captureState.collectAsState()

                EclipseScreen(
                    sessionState = sessionState,
                    captureState = captureState,
                    permissions = permissionsState,
                    onStartMirroring = ::requestMediaProjection,
                    onStopMirroring = {
                        startService(ScreenCaptureService.stopIntent(this))
                    },
                    onOpenAccessibilitySettings = {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    },
                    onOpenNotificationSettings = {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    },
                    onRequestStoragePermission = ::requestStorageAccess,
                    onRequestPostNotifications = ::requestPostNotifications,
                    onApprovePairing = { deviceId -> sessionManager.respondToPairing(deviceId, true) },
                    onRejectPairing = { deviceId -> sessionManager.respondToPairing(deviceId, false) },
                    onRevokeDevice = { deviceId -> sessionManager.revokeDevice(deviceId) },
                    onDisconnect = { sessionManager.disconnectCurrent() }
                )
            }
        }
    }

    override fun onResume() {
        super.onResume()
        refreshPermissionState()
    }

    private fun requestMediaProjection() {
        val manager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        mediaProjectionLauncher.launch(manager.createScreenCaptureIntent())
    }

    private fun requestPostNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    private fun requestStorageAccess() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
                data = Uri.parse("package:$packageName")
            }
            startActivity(intent)
        } else {
            storagePermissionLauncher.launch(
                arrayOf(
                    Manifest.permission.READ_EXTERNAL_STORAGE,
                    Manifest.permission.WRITE_EXTERNAL_STORAGE
                )
            )
        }
    }

    private fun refreshPermissionState() {
        val accEnabled = isAccessibilityServiceEnabled()
        val notifListenerEnabled = isNotificationListenerEnabled()
        val storageGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
        }
        val postNotifGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }

        permissionsState = PermissionChecklistState(
            accessibilityEnabled = accEnabled,
            notificationListenerEnabled = notifListenerEnabled,
            storageGranted = storageGranted,
            postNotificationsGranted = postNotifGranted
        )
    }

    private fun isAccessibilityServiceEnabled(): Boolean {
        val expected = ComponentName(this, EclipseAccessibilityService::class.java).flattenToString()
        val enabled = Settings.Secure.getString(
            contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ).orEmpty()
        return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
    }

    private fun isNotificationListenerEnabled(): Boolean {
        val expected = ComponentName(this, EclipseNotificationListener::class.java).flattenToString()
        val enabled = Settings.Secure.getString(
            contentResolver,
            "enabled_notification_listeners"
        ).orEmpty()
        return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
    }
}
