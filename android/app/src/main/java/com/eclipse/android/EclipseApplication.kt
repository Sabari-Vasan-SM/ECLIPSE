package com.eclipse.android

import android.app.Application
import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import com.eclipse.android.manager.AppManager
import com.eclipse.android.manager.ClipboardSyncManager
import com.eclipse.android.manager.FileTransferManager
import com.eclipse.android.protocol.NativeEclipseTransport
import com.eclipse.android.session.EclipseSessionManager
import java.io.File

class EclipseApplication : Application() {

    lateinit var sessionManager: EclipseSessionManager
        private set

    private var multicastLock: WifiManager.MulticastLock? = null

    override fun onCreate() {
        super.onCreate()
        val storageDir = File(filesDir, "eclipse_core").apply { mkdirs() }.absolutePath
        val deviceName = "${Build.MANUFACTURER} ${Build.MODEL}".trim()
        val sharedRoot = Environment.getExternalStorageDirectory() ?: filesDir

        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        multicastLock = wifiManager?.createMulticastLock("eclipse_mdns")?.apply {
            setReferenceCounted(false)
        }

        lateinit var manager: EclipseSessionManager
        val clipboardSync = ClipboardSyncManager(this) { text ->
            manager.sendLocalClipboard(text)
        }
        manager = EclipseSessionManager(
            transport = NativeEclipseTransport(),
            storageDir = storageDir,
            deviceName = deviceName,
            appManager = AppManager(this),
            fileTransferManager = FileTransferManager(sharedRoot),
            clipboardSyncManager = clipboardSync,
            displayWidthProvider = {
                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
                    getSystemService(android.view.WindowManager::class.java).currentWindowMetrics.bounds.width()
                } else {
                    resources.displayMetrics.widthPixels
                }
            },
            displayHeightProvider = {
                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
                    getSystemService(android.view.WindowManager::class.java).currentWindowMetrics.bounds.height()
                } else {
                    resources.displayMetrics.heightPixels
                }
            },
            acquireMulticastLock = {
                multicastLock?.let { lock ->
                    if (!lock.isHeld) lock.acquire()
                }
            },
            releaseMulticastLock = {
                multicastLock?.let { lock ->
                    if (lock.isHeld) lock.release()
                }
            }
        )
        sessionManager = manager
    }
}
