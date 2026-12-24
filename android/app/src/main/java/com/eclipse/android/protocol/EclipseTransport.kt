package com.eclipse.android.protocol

import com.eclipse.app.nativebridge.NativeBridge

/**
 * Abstraction over [NativeBridge] to allow unit testing session orchestration without loading
 * the native `libeclipse_core.so` library on JVM host tests.
 */
interface EclipseTransport {
    val isNativeAvailable: Boolean
    fun init(storageDir: String, deviceName: String): Long
    fun shutdown(handle: Long)
    fun getLocalIdentity(handle: Long): String
    fun listPairedDevices(handle: Long): String
    fun revokeDevice(handle: Long, deviceId: String): Boolean
    fun startServer(handle: Long, preferredPort: Int): Int
    fun stopServer(handle: Long)
    fun startAdvertising(handle: Long, port: Int, capsCsv: String): Boolean
    fun stopAdvertising(handle: Long)
    fun respondPairing(handle: Long, deviceId: String, accepted: Boolean): Boolean
    fun disconnect(handle: Long)
    fun sendControl(handle: Long, controlJson: String): Boolean
    fun sendVideoFrame(
        handle: Long,
        codec: Int,
        flags: Int,
        ptsUs: Long,
        width: Int,
        height: Int,
        data: ByteArray
    ): Boolean

    fun sendFile(handle: Long, transferId: String, localPath: String, remotePath: String): Boolean
    fun pollEvent(handle: Long): String?
}

class NativeEclipseTransport : EclipseTransport {
    override val isNativeAvailable: Boolean
        get() = NativeBridge.isLibraryLoaded

    override fun init(storageDir: String, deviceName: String): Long =
        NativeBridge.nativeInit(storageDir, deviceName)

    override fun shutdown(handle: Long) = NativeBridge.nativeShutdown(handle)

    override fun getLocalIdentity(handle: Long): String =
        NativeBridge.nativeGetLocalIdentity(handle)

    override fun listPairedDevices(handle: Long): String =
        NativeBridge.nativeListPairedDevices(handle)

    override fun revokeDevice(handle: Long, deviceId: String): Boolean =
        NativeBridge.nativeRevokeDevice(handle, deviceId)

    override fun startServer(handle: Long, preferredPort: Int): Int =
        NativeBridge.nativeStartServer(handle, preferredPort)

    override fun stopServer(handle: Long) = NativeBridge.nativeStopServer(handle)

    override fun startAdvertising(handle: Long, port: Int, capsCsv: String): Boolean =
        NativeBridge.nativeStartAdvertising(handle, port, capsCsv)

    override fun stopAdvertising(handle: Long) = NativeBridge.nativeStopAdvertising(handle)

    override fun respondPairing(handle: Long, deviceId: String, accepted: Boolean): Boolean =
        NativeBridge.nativeRespondPairing(handle, deviceId, accepted)

    override fun disconnect(handle: Long) = NativeBridge.nativeDisconnect(handle)

    override fun sendControl(handle: Long, controlJson: String): Boolean =
        NativeBridge.nativeSendControl(handle, controlJson)

    override fun sendVideoFrame(
        handle: Long,
        codec: Int,
        flags: Int,
        ptsUs: Long,
        width: Int,
        height: Int,
        data: ByteArray
    ): Boolean = NativeBridge.nativeSendVideoFrame(handle, codec, flags, ptsUs, width, height, data)

    override fun sendFile(
        handle: Long,
        transferId: String,
        localPath: String,
        remotePath: String
    ): Boolean = NativeBridge.nativeSendFile(handle, transferId, localPath, remotePath)

    override fun pollEvent(handle: Long): String? = NativeBridge.nativePollEvent(handle)
}
