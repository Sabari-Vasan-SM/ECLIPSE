package com.eclipse.android.service

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Path
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Official AccessibilityService for injecting mouse clicks, drags, scrolls, gestures,
 * Android system navigation (Back/Home/Recents/Power), and keyboard text/shortcuts.
 * No root access or private APIs required.
 */
class EclipseAccessibilityService : AccessibilityService() {

    enum class NavAction {
        BACK,
        HOME,
        RECENTS,
        NOTIFICATIONS,
        QUICK_SETTINGS,
        POWER_DIALOG,
        LOCK_SCREEN
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        _isConnected.value = true
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit

    override fun onInterrupt() = Unit

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        _isConnected.value = false
        if (instance === this) {
            instance = null
        }
        return super.onUnbind(intent)
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    /**
     * Inject a single tap at normalized or absolute display coordinates (px).
     */
    fun performClick(x: Float, y: Float, durationMs: Long = 50L): Boolean {
        val path = Path().apply { moveTo(x, y) }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs.coerceAtLeast(10L))
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        runOnMain { dispatchGesture(gesture, null, null) }
        return true
    }

    /**
     * Inject a long-press (e.g. mapped from desktop right-click or hold).
     */
    fun performLongPress(x: Float, y: Float, durationMs: Long = 550L): Boolean =
        performClick(x, y, durationMs)

    /**
     * Inject a drag/swipe gesture from (startX, startY) to (endX, endY).
     */
    fun performDrag(
        startX: Float,
        startY: Float,
        endX: Float,
        endY: Float,
        durationMs: Long = 220L
    ): Boolean {
        val path = Path().apply {
            moveTo(startX, startY)
            lineTo(endX, endY)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs.coerceAtLeast(30L))
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        runOnMain { dispatchGesture(gesture, null, null) }
        return true
    }

    /**
     * Inject a scroll gesture centered at (x, y) with pixel deltas (deltaX, deltaY).
     */
    fun performScroll(x: Float, y: Float, deltaX: Float, deltaY: Float): Boolean {
        val endX = (x + deltaX).coerceAtLeast(0f)
        val endY = (y + deltaY).coerceAtLeast(0f)
        return performDrag(x, y, endX, endY, durationMs = 140L)
    }

    /**
     * Perform official global navigation actions.
     */
    fun performNavigation(action: NavAction): Boolean {
        val globalAction = when (action) {
            NavAction.BACK -> GLOBAL_ACTION_BACK
            NavAction.HOME -> GLOBAL_ACTION_HOME
            NavAction.RECENTS -> GLOBAL_ACTION_RECENTS
            NavAction.NOTIFICATIONS -> GLOBAL_ACTION_NOTIFICATIONS
            NavAction.QUICK_SETTINGS -> GLOBAL_ACTION_QUICK_SETTINGS
            NavAction.POWER_DIALOG -> GLOBAL_ACTION_POWER_DIALOG
            NavAction.LOCK_SCREEN -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    GLOBAL_ACTION_LOCK_SCREEN
                } else {
                    return false
                }
            }
        }
        runOnMain { performGlobalAction(globalAction) }
        return true
    }

    /**
     * Inject text into the currently focused editable AccessibilityNodeInfo.
     * Appends or replaces text cleanly without requiring a custom IME.
     */
    fun injectText(text: String, replaceExisting: Boolean = false): Boolean {
        val root = rootInActiveWindow ?: return false
        val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        return try {
            val existing = if (replaceExisting) "" else focused.text?.toString().orEmpty()
            val args = Bundle().apply {
                putCharSequence(
                    AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                    existing + text
                )
            }
            focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
        } finally {
            @Suppress("DEPRECATION")
            focused.recycle()
        }
    }

    /**
     * Handle common desktop keyboard shortcuts on the active window/focused node.
     */
    fun handleShortcut(shortcut: String): Boolean {
        val normalized = shortcut.lowercase()
        return when (normalized) {
            "back", "escape", "alt+left" -> performNavigation(NavAction.BACK)
            "home", "meta+h" -> performNavigation(NavAction.HOME)
            "recents", "alt+tab" -> performNavigation(NavAction.RECENTS)
            "ctrl+c", "meta+c" -> performNodeAction(AccessibilityNodeInfo.ACTION_COPY)
            "ctrl+v", "meta+v" -> performNodeAction(AccessibilityNodeInfo.ACTION_PASTE)
            "ctrl+x", "meta+x" -> performNodeAction(AccessibilityNodeInfo.ACTION_CUT)
            "ctrl+a", "meta+a" -> selectAllInFocusedNode()
            "backspace" -> deleteLastCharInFocusedNode()
            else -> false
        }
    }

    private fun performNodeAction(action: Int): Boolean {
        val root = rootInActiveWindow ?: return false
        val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        return try {
            focused.performAction(action)
        } finally {
            @Suppress("DEPRECATION")
            focused.recycle()
        }
    }

    private fun selectAllInFocusedNode(): Boolean {
        val root = rootInActiveWindow ?: return false
        val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        return try {
            val length = focused.text?.length ?: 0
            val args = Bundle().apply {
                putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, 0)
                putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, length)
            }
            focused.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, args)
        } finally {
            @Suppress("DEPRECATION")
            focused.recycle()
        }
    }

    private fun deleteLastCharInFocusedNode(): Boolean {
        val root = rootInActiveWindow ?: return false
        val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        return try {
            val current = focused.text?.toString().orEmpty()
            if (current.isEmpty()) return false
            val args = Bundle().apply {
                putCharSequence(
                    AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                    current.dropLast(1)
                )
            }
            focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
        } finally {
            @Suppress("DEPRECATION")
            focused.recycle()
        }
    }

    companion object {
        @Volatile
        var instance: EclipseAccessibilityService? = null
            private set

        private val _isConnected = MutableStateFlow(false)
        val isConnected: StateFlow<Boolean> = _isConnected.asStateFlow()
    }
}
