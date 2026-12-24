package com.eclipse.app.nativebridge

/**
 * Canonical JNI wrapper matching docs/PROTOCOL.md Section 5.
 * Package and class name MUST remain `com.eclipse.app.nativebridge.NativeBridge`
 * to match Rust `libeclipse_core.so` JNI symbols.
 */
object NativeBridge {
    @Volatile
    var isLibraryLoaded: Boolean = false
        private set

    init {
        isLibraryLoaded = try {
            System.loadLibrary("eclipse_core")
            true
        } catch (_: UnsatisfiedLinkError) {
            false
        }
    }

    external fun nativeInit(storageDir: String, deviceName: String): Long
    external fun nativeShutdown(handle: Long)

    external fun nativeGetLocalIdentity(handle: Long): String
    external fun nativeListPairedDevices(handle: Long): String
    external fun nativeRevokeDevice(handle: Long, deviceId: String): Boolean

    external fun nativeStartServer(handle: Long, preferredPort: Int): Int
    external fun nativeStopServer(handle: Long)

    external fun nativeStartAdvertising(handle: Long, port: Int, capsCsv: String): Boolean
    external fun nativeStopAdvertising(handle: Long)

    external fun nativeRespondPairing(handle: Long, deviceId: String, accepted: Boolean): Boolean
    external fun nativeDisconnect(handle: Long)

    external fun nativeSendControl(handle: Long, controlJson: String): Boolean
    external fun nativeSendVideoFrame(
        handle: Long,
        codec: Int,
        flags: Int,
        ptsUs: Long,
        width: Int,
        height: Int,
        data: ByteArray
    ): Boolean

    external fun nativeSendFile(
        handle: Long,
        transferId: String,
        localPath: String,
        remotePath: String
    ): Boolean

    external fun nativePollEvent(handle: Long): String?
}
