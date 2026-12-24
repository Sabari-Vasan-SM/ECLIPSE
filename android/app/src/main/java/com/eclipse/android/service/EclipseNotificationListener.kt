package com.eclipse.android.service

import android.app.Notification
import android.app.PendingIntent
import android.content.Intent
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Official NotificationListenerService to forward local Android notifications to the paired
 * desktop and execute supported remote actions or dismissals.
 */
class EclipseNotificationListener : NotificationListenerService() {

    data class ForwardedNotification(
        val key: String,
        val packageName: String,
        val appName: String,
        val title: String,
        val text: String,
        val timestampMs: Long,
        val actions: List<String>,
        val isOngoing: Boolean
    )

    interface Listener {
        fun onNotificationAdded(notification: ForwardedNotification)
        fun onNotificationRemoved(key: String)
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        _isConnected.value = true
    }

    override fun onListenerDisconnected() {
        _isConnected.value = false
        if (instance === this) {
            instance = null
        }
        super.onListenerDisconnected()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val statusBarNotification = sbn ?: return
        if (statusBarNotification.packageName == packageName) return
        val forwarded = toForwardedNotification(statusBarNotification)
        listener?.onNotificationAdded(forwarded)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        val key = sbn?.key ?: return
        listener?.onNotificationRemoved(key)
    }

    fun getCurrentNotifications(): List<ForwardedNotification> {
        return activeNotifications
            ?.filter { it.packageName != packageName }
            ?.map { toForwardedNotification(it) }
            .orEmpty()
    }

    fun dismissNotification(key: String): Boolean {
        return runCatching {
            cancelNotification(key)
            true
        }.getOrDefault(false)
    }

    fun triggerAction(key: String, actionIndex: Int): Boolean {
        val target = activeNotifications?.firstOrNull { it.key == key } ?: return false
        val action = target.notification.actions?.getOrNull(actionIndex) ?: return false
        val pendingIntent: PendingIntent = action.actionIntent ?: return false
        return runCatching {
            pendingIntent.send()
            true
        }.getOrDefault(false)
    }

    private fun toForwardedNotification(sbn: StatusBarNotification): ForwardedNotification {
        val extras = sbn.notification.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
        val appName = runCatching {
            val appInfo = packageManager.getApplicationInfo(sbn.packageName, 0)
            packageManager.getApplicationLabel(appInfo).toString()
        }.getOrDefault(sbn.packageName)

        val actionTitles = sbn.notification.actions
            ?.mapNotNull { it.title?.toString() }
            .orEmpty()

        return ForwardedNotification(
            key = sbn.key,
            packageName = sbn.packageName,
            appName = appName,
            title = title,
            text = text,
            timestampMs = sbn.postTime,
            actions = actionTitles,
            isOngoing = sbn.isOngoing
        )
    }

    override fun onUnbind(intent: Intent?): Boolean {
        _isConnected.value = false
        if (instance === this) {
            instance = null
        }
        return super.onUnbind(intent)
    }

    companion object {
        @Volatile
        var instance: EclipseNotificationListener? = null
            private set

        @Volatile
        var listener: Listener? = null

        private val _isConnected = MutableStateFlow(false)
        val isConnected: StateFlow<Boolean> = _isConnected.asStateFlow()
    }
}
