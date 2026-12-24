package com.eclipse.android.manager

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ClipboardLoopGuardTest {

    @Test
    fun `suppresses identical text within window and allows after expiry`() {
        var now = 10_000L
        val guard = ClipboardLoopGuard(suppressionWindowMs = 1_500L) { now }

        guard.recordRemoteInjection("secret-token")
        assertTrue(guard.shouldSuppressLocalEvent("secret-token"))
        assertFalse(guard.shouldSuppressLocalEvent("different-text"))

        now += 2_000L
        assertFalse(guard.shouldSuppressLocalEvent("secret-token"))
    }
}
