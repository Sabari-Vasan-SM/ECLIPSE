package com.eclipse.android.session

import com.eclipse.android.manager.FileTransferManager
import com.eclipse.android.protocol.EclipseTransport
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

@OptIn(ExperimentalCoroutinesApi::class)
class EclipseSessionManagerTest {

    @Rule
    @JvmField
    val tempFolder = TemporaryFolder()

    private class FakeTransport : EclipseTransport {
        override val isNativeAvailable: Boolean = true
        val sentControls = mutableListOf<String>()
        var pairedJson = "[]"
        var revokedId: String? = null

        override fun init(storageDir: String, deviceName: String): Long = 1L
        override fun shutdown(handle: Long) = Unit
        override fun getLocalIdentity(handle: Long): String =
            """{"device_id":"abc123","device_name":"Pixel 8","fingerprint":"deadbeef"}"""

        override fun listPairedDevices(handle: Long): String = pairedJson
        override fun revokeDevice(handle: Long, deviceId: String): Boolean {
            revokedId = deviceId
            pairedJson = "[]"
            return true
        }

        override fun startServer(handle: Long, preferredPort: Int): Int = 42420
        override fun stopServer(handle: Long) = Unit
        override fun startAdvertising(handle: Long, port: Int, capsCsv: String): Boolean = true
        override fun stopAdvertising(handle: Long) = Unit
        override fun respondPairing(handle: Long, deviceId: String, accepted: Boolean): Boolean {
            if (accepted) {
                pairedJson = """[{"device_id":"$deviceId","device_name":"MacBook","fingerprint":"112233","paired_at_ms":100}]"""
            }
            return true
        }

        override fun disconnect(handle: Long) = Unit
        override fun sendControl(handle: Long, controlJson: String): Boolean {
            sentControls.add(controlJson)
            return true
        }

        override fun sendVideoFrame(
            handle: Long,
            codec: Int,
            flags: Int,
            ptsUs: Long,
            width: Int,
            height: Int,
            data: ByteArray
        ): Boolean = true

        override fun sendFile(
            handle: Long,
            transferId: String,
            localPath: String,
            remotePath: String
        ): Boolean = true

        override fun pollEvent(handle: Long): String? = null
    }

    @Test
    fun `handles pairing approval, ping-pong, file list, and revocation`() {
        val transport = FakeTransport()
        val root = tempFolder.newFolder("files")
        val session = EclipseSessionManager(
            transport = transport,
            storageDir = tempFolder.newFolder("core").absolutePath,
            deviceName = "Pixel 8",
            fileTransferManager = FileTransferManager(root),
            ioDispatcher = UnconfinedTestDispatcher()
        )

        assertTrue(session.start())
        assertEquals(42420, session.uiState.value.boundPort)

        session.handleNativeEvent(
            1L,
            """{"event":"pairing_required","data":{"device_id":"desk-1","device_name":"MacBook","fingerprint":"112233","sas_code":"482910"}}"""
        )
        assertNotNull(session.uiState.value.pendingPairing)
        assertEquals("482910", session.uiState.value.pendingPairing?.sasCode)

        session.respondToPairing("desk-1", accepted = true)
        assertNull(session.uiState.value.pendingPairing)
        assertEquals(1, session.uiState.value.pairedDevices.size)

        session.handleNativeEvent(
            1L,
            """{"event":"connected","data":{"device_id":"desk-1","device_name":"MacBook"}}"""
        )
        assertEquals("MacBook", session.uiState.value.connectedDevice?.deviceName)

        session.handleNativeEvent(
            1L,
            """{"event":"control","data":{"type":"Ping","ts_ms":123456}}"""
        )
        assertTrue(transport.sentControls.any { it.contains("Pong") && it.contains("123456") })

        session.handleNativeEvent(
            1L,
            """{"event":"control","data":{"type":"FileListRequest","path":""}}"""
        )
        assertTrue(transport.sentControls.any { it.contains("FileListResponse") })

        session.revokeDevice("desk-1")
        assertEquals("desk-1", transport.revokedId)
        assertNull(session.uiState.value.connectedDevice)
        assertTrue(session.uiState.value.pairedDevices.isEmpty())

        session.stop()
    }
}
