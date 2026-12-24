package com.eclipse.android.service

import kotlin.math.roundToInt

/**
 * Pure-Kotlin adaptive bitrate controller for MediaCodec video streaming.
 * Adjusts target bitrate based on transport RTT/loss/queue feedback within configured bounds.
 */
class AdaptiveBitrateController(
    private val minBitrateBps: Int = 1_000_000,
    private val maxBitrateBps: Int = 20_000_000,
    initialBitrateBps: Int = 6_000_000
) {
    var currentBitrateBps: Int = initialBitrateBps.coerceIn(minBitrateBps, maxBitrateBps)
        private set

    fun onNetworkFeedback(rttMs: Int, packetLossRatio: Float, queuedFrames: Int): Int {
        val next = when {
            packetLossRatio > 0.05f || queuedFrames >= 6 || rttMs > 150 -> {
                (currentBitrateBps * 0.70f).roundToInt()
            }
            packetLossRatio > 0.01f || queuedFrames >= 3 || rttMs > 80 -> {
                (currentBitrateBps * 0.85f).roundToInt()
            }
            packetLossRatio == 0f && queuedFrames <= 1 && rttMs in 0..40 -> {
                (currentBitrateBps * 1.10f).roundToInt()
            }
            else -> currentBitrateBps
        }
        currentBitrateBps = next.coerceIn(minBitrateBps, maxBitrateBps)
        return currentBitrateBps
    }

    fun setBitrate(bitrateBps: Int): Int {
        currentBitrateBps = bitrateBps.coerceIn(minBitrateBps, maxBitrateBps)
        return currentBitrateBps
    }
}
