package com.eclipse.android.manager

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context

/**
 * Pure-Kotlin loop-prevention guard so remotely injected clipboard text does not echo back.
 */
class ClipboardLoopGuard(
    private val suppressionWindowMs: Long = 1_500L,
    private val clockMs: () -> Long = { System.currentTimeMillis() }
) {
    private var lastInjectedText: String? = null
    private var lastInjectedAtMs: Long = 0L

    fun recordRemoteInjection(text: String) {
        lastInjectedText = text
        lastInjectedAtMs = clockMs()
    }

    fun shouldSuppressLocalEvent(text: String): Boolean {
        val injected = lastInjectedText ?: return false
        val elapsed = clockMs() - lastInjectedAtMs
        return text == injected && elapsed in 0..suppressionWindowMs
    }
}

/**
 * Monitors local clipboard changes (when foregrounded/permitted by Android 10+ OS rules)
 * and injects incoming remote clipboard updates from the paired desktop.
 */
class ClipboardSyncManager(
    context: Context,
    private val onLocalClipboardChanged: (String) -> Unit
) {
    private val clipboard =
        context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    private val loopGuard = ClipboardLoopGuard()
    private var isListening = false

    private val primaryClipListener = ClipboardManager.OnPrimaryClipChangedListener {
        val clip = clipboard.primaryClip ?: return@OnPrimaryClipChangedListener
        if (clip.itemCount == 0) return@OnPrimaryClipChangedListener
        val text = clip.getItemAt(0).text?.toString() ?: return@OnPrimaryClipChangedListener
        if (text.isEmpty() || loopGuard.shouldSuppressLocalEvent(text)) return@OnPrimaryClipChangedListener
        onLocalClipboardChanged(text)
    }

    fun start() {
        if (!isListening) {
            clipboard.addPrimaryClipChangedListener(primaryClipListener)
            isListening = true
        }
    }

    fun stop() {
        if (isListening) {
            clipboard.removePrimaryClipChangedListener(primaryClipListener)
            isListening = false
        }
    }

    fun injectText(text: String) {
        loopGuard.recordRemoteInjection(text)
        clipboard.setPrimaryClip(ClipData.newPlainText("ECLIPSE", text))
    }
}
