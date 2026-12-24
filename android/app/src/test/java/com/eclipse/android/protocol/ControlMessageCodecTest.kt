package com.eclipse.android.protocol

import com.eclipse.android.protocol.ControlMessageCodec.IncomingControl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ControlMessageCodecTest {

    @Test
    fun `parses MouseEvent and KeyEvent from protocol JSON`() {
        val mouse = ControlMessageCodec.parseRaw(
            """{"type":"MouseEvent","action":"down","x":0.25,"y":0.75,"button":"left","dx":0.0,"dy":0.0}"""
        )
        assertTrue(mouse is IncomingControl.MouseEvent)
        mouse as IncomingControl.MouseEvent
        assertEquals("down", mouse.action)
        assertEquals(0.25f, mouse.x, 0.0001f)
        assertEquals("left", mouse.button)

        val key = ControlMessageCodec.parseRaw(
            """{"type":"KeyEvent","action":"down","key_code":66,"modifiers":2,"text":"c"}"""
        )
        assertTrue(key is IncomingControl.KeyEvent)
        key as IncomingControl.KeyEvent
        assertEquals(ProtocolConstants.MOD_CTRL, key.modifiers)
        assertEquals("c", key.text)
    }

    @Test
    fun `encodes AppListResponse and FileListResponse matching docs PROTOCOL md`() {
        val appJson = ControlMessageCodec.encodeAppListResponse(
            listOf(AppInfoDto("com.android.chrome", "Chrome", "131.0", "base64data"))
        )
        assertTrue(appJson.contains(""""type":"AppListResponse""""))
        assertTrue(appJson.contains(""""package_name":"com.android.chrome""""))

        val fileJson = ControlMessageCodec.encodeFileListResponse(
            path = "Download",
            entries = listOf(FileEntryDto("notes.txt", "Download/notes.txt", false, 42L, 1700000000000L))
        )
        assertTrue(fileJson.contains(""""type":"FileListResponse""""))
        assertTrue(fileJson.contains(""""is_dir":false"""))
    }
}
