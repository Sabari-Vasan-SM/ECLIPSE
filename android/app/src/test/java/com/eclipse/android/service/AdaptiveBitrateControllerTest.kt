package com.eclipse.android.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AdaptiveBitrateControllerTest {

    @Test
    fun `drops bitrate aggressively on high packet loss`() {
        val controller = AdaptiveBitrateController(
            minBitrateBps = 1_000_000,
            maxBitrateBps = 20_000_000,
            initialBitrateBps = 10_000_000
        )
        val next = controller.onNetworkFeedback(rttMs = 20, packetLossRatio = 0.08f, queuedFrames = 0)
        assertEquals(7_000_000, next)
    }

    @Test
    fun `ramps bitrate up on clean low-rtt link`() {
        val controller = AdaptiveBitrateController(
            minBitrateBps = 1_000_000,
            maxBitrateBps = 20_000_000,
            initialBitrateBps = 5_000_000
        )
        val next = controller.onNetworkFeedback(rttMs = 12, packetLossRatio = 0f, queuedFrames = 0)
        assertTrue(next > 5_000_000)
        assertEquals(5_500_000, next)
    }

    @Test
    fun `clamps bitrate within min and max bounds`() {
        val controller = AdaptiveBitrateController(
            minBitrateBps = 1_500_000,
            maxBitrateBps = 12_000_000,
            initialBitrateBps = 50_000_000
        )
        assertEquals(12_000_000, controller.currentBitrateBps)
        assertEquals(1_500_000, controller.setBitrate(100_000))
    }
}
