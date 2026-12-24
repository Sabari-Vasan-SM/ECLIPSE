package com.eclipse.android.manager

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class FileTransferManagerTest {

    @Rule
    @JvmField
    val tempFolder = TemporaryFolder()

    @Test
    fun `lists directories and reads or writes chunks safely`() {
        val root = tempFolder.newFolder("shared")
        File(root, "Download").mkdirs()
        val manager = FileTransferManager(root)

        val payload = "Hello ECLIPSE serverless P2P!".toByteArray()
        manager.writeChunk("Download/hello.txt", 0L, payload)

        val listResult = manager.listDirectory("Download")
        assertTrue(listResult.isSuccess)
        val entries = listResult.getOrThrow()
        assertEquals(1, entries.size)
        assertEquals("hello.txt", entries[0].name)
        assertEquals(payload.size.toLong(), entries[0].sizeBytes)

        val readBack = manager.readChunk("Download/hello.txt", 0L, 1024)
        assertArrayEquals(payload, readBack)
    }

    @Test(expected = IllegalArgumentException::class)
    fun `rejects path traversal outside root`() {
        val root = tempFolder.newFolder("shared")
        val manager = FileTransferManager(root)
        manager.resolveSafePath("../../etc/passwd")
    }
}
