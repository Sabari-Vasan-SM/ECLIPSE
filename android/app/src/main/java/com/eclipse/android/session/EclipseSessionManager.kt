package com.eclipse.android.session

import com.eclipse.android.manager.AppManager
import com.eclipse.android.manager.ClipboardSyncManager
import com.eclipse.android.manager.FileTransferManager
import com.eclipse.android.protocol.ConnectedEventData
import com.eclipse.android.protocol.ControlMessageCodec
import com.eclipse.android.protocol.ControlMessageCodec.IncomingControl
import com.eclipse.android.protocol.DisconnectedEventData
import com.eclipse.android.protocol.EclipseJson
import com.eclipse.android.protocol.EclipseTransport
import com.eclipse.android.protocol.ErrorEventData
import com.eclipse.android.protocol.LocalIdentity
import com.eclipse.android.protocol.NativeEventEnvelope
import com.eclipse.android.protocol.NotificationActionDto
import com.eclipse.android.protocol.PairedDevice
import com.eclipse.android.protocol.PairingRequestInfo
import com.eclipse.android.protocol.ProtocolConstants
import com.eclipse.android.service.EclipseAccessibilityService
import com.eclipse.android.service.EclipseNotificationListener
import com.eclipse.android.service.ScreenCaptureService
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonObject

data class SessionUiState(
    val isNativeLoaded: Boolean = false,
    val isServerRunning: Boolean = false,
    val boundPort: Int = 0,
    val localIdentity: LocalIdentity = LocalIdentity(),
    val pairedDevices: List<PairedDevice> = emptyList(),
    val pendingPairing: PairingRequestInfo? = null,
    val connectedDevice: ConnectedEventData? = null,
    val lastError: String? = null
)

/**
 * Coordinates the Rust QUIC/mDNS core (via [EclipseTransport]) with Android services and managers.
 */
class EclipseSessionManager(
    private val transport: EclipseTransport,
    private val storageDir: String,
    private val deviceName: String,
    private val appManager: AppManager? = null,
    private val fileTransferManager: FileTransferManager? = null,
    private val clipboardSyncManager: ClipboardSyncManager? = null,
    private val displayWidthProvider: () -> Int = { 1080 },
    private val displayHeightProvider: () -> Int = { 2400 },
    private val acquireMulticastLock: () -> Unit = {},
    private val releaseMulticastLock: () -> Unit = {},
    ioDispatcher: CoroutineDispatcher = Dispatchers.IO
) {
    private val scope = CoroutineScope(SupervisorJob() + ioDispatcher)
    private var nativeHandle: Long = 0L
    private var pollJob: Job? = null

    private var lastMouseX: Float = 0f
    private var lastMouseY: Float = 0f
    private var isDragging: Boolean = false

    private val _uiState = MutableStateFlow(
        SessionUiState(isNativeLoaded = transport.isNativeAvailable)
    )
    val uiState: StateFlow<SessionUiState> = _uiState.asStateFlow()

    fun start(): Boolean {
        if (!transport.isNativeAvailable) {
            _uiState.value = _uiState.value.copy(
                isNativeLoaded = false,
                lastError = "Native library libeclipse_core.so not loaded"
            )
            return false
        }
        if (nativeHandle != 0L) return true

        val handle = transport.init(storageDir, deviceName)
        if (handle == 0L) {
            _uiState.value = _uiState.value.copy(lastError = "Failed to initialize native core")
            return false
        }
        nativeHandle = handle

        val identity = runCatching {
            EclipseJson.codec.decodeFromString<LocalIdentity>(transport.getLocalIdentity(handle))
        }.getOrDefault(LocalIdentity(deviceName = deviceName))

        val paired = parsePairedDevices(handle)
        val port = transport.startServer(handle, ProtocolConstants.DEFAULT_PORT)
        val advertising = if (port > 0) {
            acquireMulticastLock()
            val started = transport.startAdvertising(handle, port, ProtocolConstants.DEFAULT_CAPS_CSV)
            if (!started) {
                releaseMulticastLock()
            }
            started
        } else {
            false
        }

        _uiState.value = _uiState.value.copy(
            isNativeLoaded = true,
            isServerRunning = port > 0 && advertising,
            boundPort = port.coerceAtLeast(0),
            localIdentity = identity,
            pairedDevices = paired,
            lastError = if (port <= 0) "Failed to bind QUIC UDP port" else null
        )

        attachServiceCallbacks(handle)
        startPolling(handle)
        return port > 0
    }

    fun stop() {
        pollJob?.cancel()
        pollJob = null
        ScreenCaptureService.nalFrameListener = null
        EclipseNotificationListener.listener = null
        clipboardSyncManager?.stop()

        val handle = nativeHandle
        if (handle != 0L) {
            transport.stopAdvertising(handle)
            releaseMulticastLock()
            transport.stopServer(handle)
            transport.shutdown(handle)
            nativeHandle = 0L
        }
        _uiState.value = _uiState.value.copy(
            isServerRunning = false,
            connectedDevice = null,
            pendingPairing = null
        )
    }

    fun respondToPairing(deviceId: String, accepted: Boolean) {
        val handle = nativeHandle
        if (handle != 0L) {
            transport.respondPairing(handle, deviceId, accepted)
            _uiState.value = _uiState.value.copy(
                pendingPairing = null,
                pairedDevices = parsePairedDevices(handle)
            )
        }
    }

    fun revokeDevice(deviceId: String) {
        val handle = nativeHandle
        if (handle != 0L && transport.revokeDevice(handle, deviceId)) {
            val currentConnected = _uiState.value.connectedDevice
            _uiState.value = _uiState.value.copy(
                pairedDevices = parsePairedDevices(handle),
                connectedDevice = if (currentConnected?.deviceId == deviceId) null else currentConnected
            )
        }
    }

    fun disconnectCurrent() {
        val handle = nativeHandle
        if (handle != 0L) {
            transport.disconnect(handle)
            _uiState.value = _uiState.value.copy(connectedDevice = null)
        }
    }

    fun sendLocalClipboard(text: String) {
        val handle = nativeHandle
        if (handle != 0L && _uiState.value.connectedDevice != null) {
            transport.sendControl(handle, ControlMessageCodec.encodeClipboardUpdate(text))
        }
    }

    private fun attachServiceCallbacks(handle: Long) {
        ScreenCaptureService.nalFrameListener =
            ScreenCaptureService.NalFrameListener { data, ptsUs, isKeyFrame, isConfig ->
                if (_uiState.value.connectedDevice == null) return@NalFrameListener
                val state = ScreenCaptureService.captureState.value
                val codecId = if (state.codec == ScreenCaptureService.VideoCodec.H265) {
                    ProtocolConstants.CODEC_H265
                } else {
                    ProtocolConstants.CODEC_H264
                }
                var flags = 0
                if (isKeyFrame) flags = flags or ProtocolConstants.VIDEO_FLAG_KEYFRAME
                if (isConfig) flags = flags or ProtocolConstants.VIDEO_FLAG_CONFIG

                transport.sendVideoFrame(
                    handle = handle,
                    codec = codecId,
                    flags = flags,
                    ptsUs = ptsUs,
                    width = state.width,
                    height = state.height,
                    data = data
                )
            }

        EclipseNotificationListener.listener = object : EclipseNotificationListener.Listener {
            override fun onNotificationAdded(notification: EclipseNotificationListener.ForwardedNotification) {
                if (_uiState.value.connectedDevice == null) return
                val payload = ControlMessageCodec.encodeNotificationEvent(
                    action = "posted",
                    key = notification.key,
                    packageName = notification.packageName,
                    appName = notification.appName,
                    title = notification.title,
                    text = notification.text,
                    tsMs = notification.timestampMs,
                    actions = notification.actions.mapIndexed { idx, title ->
                        NotificationActionDto(id = idx.toString(), title = title)
                    }
                )
                transport.sendControl(handle, payload)
            }

            override fun onNotificationRemoved(key: String) {
                if (_uiState.value.connectedDevice == null) return
                val payload = ControlMessageCodec.encodeNotificationEvent(
                    action = "removed",
                    key = key,
                    packageName = "",
                    appName = "",
                    title = "",
                    text = "",
                    tsMs = System.currentTimeMillis(),
                    actions = emptyList()
                )
                transport.sendControl(handle, payload)
            }
        }
    }

    private fun startPolling(handle: Long) {
        pollJob?.cancel()
        pollJob = scope.launch {
            while (isActive && nativeHandle == handle) {
                var drained = 0
                while (drained < 32) {
                    val raw = transport.pollEvent(handle) ?: break
                    runCatching { handleNativeEvent(handle, raw) }
                        .onFailure { err ->
                            android.util.Log.e("ECLIPSE", "handleNativeEvent error", err)
                        }
                    drained++
                }
                delay(if (drained > 0) 2L else 12L)
            }
        }
    }

    internal fun handleNativeEvent(handle: Long, rawJson: String) {
        val envelope = runCatching {
            EclipseJson.codec.decodeFromString<NativeEventEnvelope>(rawJson)
        }.getOrNull() ?: return

        val data = envelope.data
        when (envelope.event) {
            "pairing_required" -> if (data != null) {
                val req = EclipseJson.codec.decodeFromJsonElement<PairingRequestInfo>(data)
                _uiState.value = _uiState.value.copy(pendingPairing = req)
            }

            "connected" -> if (data != null) {
                val conn = EclipseJson.codec.decodeFromJsonElement<ConnectedEventData>(data)
                _uiState.value = _uiState.value.copy(
                    connectedDevice = conn,
                    pendingPairing = null,
                    pairedDevices = parsePairedDevices(handle)
                )
                clipboardSyncManager?.start()
                ScreenCaptureService.instance?.requestKeyFrame()
            }

            "disconnected" -> {
                val disc = data?.let {
                    runCatching { EclipseJson.codec.decodeFromJsonElement<DisconnectedEventData>(it) }.getOrNull()
                }
                _uiState.value = _uiState.value.copy(
                    connectedDevice = null,
                    lastError = disc?.reason?.takeIf { it.isNotBlank() }
                )
                clipboardSyncManager?.stop()
            }

            "control" -> if (data != null) {
                val control = ControlMessageCodec.parse(data.jsonObject)
                dispatchControlMessage(handle, control)
            }

            "error" -> if (data != null) {
                val err = EclipseJson.codec.decodeFromJsonElement<ErrorEventData>(data)
                _uiState.value = _uiState.value.copy(lastError = "${err.code}: ${err.message}")
            }
        }
    }

    private fun dispatchControlMessage(handle: Long, msg: IncomingControl) {
        when (msg) {
            is IncomingControl.MouseEvent -> handleMouseEvent(msg)
            is IncomingControl.KeyEvent -> handleKeyEvent(msg)
            is IncomingControl.NavAction -> handleNavAction(msg.action)
            is IncomingControl.AppListRequest -> {
                val apps = appManager?.listLaunchableApps(msg.includeIcons).orEmpty()
                transport.sendControl(handle, ControlMessageCodec.encodeAppListResponse(apps))
            }

            is IncomingControl.LaunchAppRequest -> {
                val result = appManager?.launchApp(msg.packageName)
                val ok = result?.isSuccess == true
                val err = result?.exceptionOrNull()?.message
                transport.sendControl(
                    handle,
                    ControlMessageCodec.encodeLaunchAppResponse(msg.packageName, ok, err)
                )
            }

            is IncomingControl.ClipboardUpdate -> {
                if (msg.origin != "android" && msg.text.isNotEmpty()) {
                    clipboardSyncManager?.injectText(msg.text)
                }
            }

            is IncomingControl.NotificationAction -> {
                val notifService = EclipseNotificationListener.instance ?: return
                if (msg.actionId == "dismiss") {
                    notifService.dismissNotification(msg.key)
                } else {
                    msg.actionId.toIntOrNull()?.let { idx ->
                        notifService.triggerAction(msg.key, idx)
                    }
                }
            }

            is IncomingControl.VideoConfig -> {
                ScreenCaptureService.instance?.updateBitrate(msg.bitrateBps)
            }

            is IncomingControl.VideoFeedback -> {
                val capture = ScreenCaptureService.instance ?: return
                capture.onTransportFeedback(
                    rttMs = msg.rttMs,
                    packetLossRatio = msg.packetLossPct / 100f,
                    queuedFrames = 0
                )
                if (msg.requestKeyframe) {
                    capture.requestKeyFrame()
                }
            }

            is IncomingControl.FileListRequest -> {
                val result = fileTransferManager?.listDirectory(msg.path)
                val entries = result?.getOrNull().orEmpty()
                val error = result?.exceptionOrNull()?.message
                transport.sendControl(
                    handle,
                    ControlMessageCodec.encodeFileListResponse(msg.path, entries, error)
                )
            }

            is IncomingControl.FileTransferRequest -> {
                val fm = fileTransferManager
                if (fm == null) {
                    transport.sendControl(
                        handle,
                        ControlMessageCodec.encodeFileTransferAck(
                            msg.transferId,
                            accepted = false,
                            error = "File manager unavailable"
                        )
                    )
                    return
                }
                val safeFile = runCatching { fm.resolveSafePath(msg.remotePath) }.getOrNull()
                if (safeFile == null || (msg.direction == "download" && !safeFile.exists())) {
                    transport.sendControl(
                        handle,
                        ControlMessageCodec.encodeFileTransferAck(
                            msg.transferId,
                            accepted = false,
                            error = "Invalid or missing path"
                        )
                    )
                } else {
                    transport.sendControl(
                        handle,
                        ControlMessageCodec.encodeFileTransferAck(msg.transferId, accepted = true)
                    )
                    if (msg.direction == "download") {
                        transport.sendFile(handle, msg.transferId, safeFile.absolutePath, msg.remotePath)
                    }
                }
            }

            is IncomingControl.Ping -> {
                transport.sendControl(handle, ControlMessageCodec.encodePong(msg.tsMs))
            }

            is IncomingControl.SessionLock -> {
                if (msg.locked) {
                    EclipseAccessibilityService.instance
                        ?.performNavigation(EclipseAccessibilityService.NavAction.LOCK_SCREEN)
                }
            }

            is IncomingControl.Disconnect -> {
                _uiState.value = _uiState.value.copy(connectedDevice = null)
            }

            is IncomingControl.Unknown -> Unit
        }
    }

    private fun handleMouseEvent(msg: IncomingControl.MouseEvent) {
        val acc = EclipseAccessibilityService.instance ?: return
        val px = (msg.x.coerceIn(0f, 1f)) * displayWidthProvider().coerceAtLeast(1)
        val py = (msg.y.coerceIn(0f, 1f)) * displayHeightProvider().coerceAtLeast(1)

        when (msg.action) {
            "down" -> {
                lastMouseX = px
                lastMouseY = py
                isDragging = true
            }

            "up" -> {
                if (isDragging) {
                    val distSq = (px - lastMouseX) * (px - lastMouseX) + (py - lastMouseY) * (py - lastMouseY)
                    if (distSq > 64f) {
                        acc.performDrag(lastMouseX, lastMouseY, px, py)
                    } else if (msg.button == "right") {
                        acc.performLongPress(px, py)
                    } else {
                        acc.performClick(px, py)
                    }
                }
                isDragging = false
            }

            "scroll" -> acc.performScroll(px, py, msg.dx * 60f, msg.dy * 60f)
        }
    }

    private fun handleKeyEvent(msg: IncomingControl.KeyEvent) {
        val acc = EclipseAccessibilityService.instance ?: return
        if (msg.action == "text" && msg.text.isNotEmpty()) {
            acc.injectText(msg.text)
            return
        }
        if (msg.action == "down") {
            val hasModifier = (msg.modifiers and (ProtocolConstants.MOD_CTRL or ProtocolConstants.MOD_ALT or ProtocolConstants.MOD_META)) != 0
            val shortcut = when {
                (msg.modifiers and ProtocolConstants.MOD_CTRL) != 0 && msg.text.equals("c", true) -> "ctrl+c"
                (msg.modifiers and ProtocolConstants.MOD_CTRL) != 0 && msg.text.equals("v", true) -> "ctrl+v"
                (msg.modifiers and ProtocolConstants.MOD_CTRL) != 0 && msg.text.equals("x", true) -> "ctrl+x"
                (msg.modifiers and ProtocolConstants.MOD_CTRL) != 0 && msg.text.equals("a", true) -> "ctrl+a"
                msg.keyCode == 67L || msg.keyCode == 8L || msg.keyCode == 0x100000008L -> "backspace"
                msg.keyCode == 111L || msg.keyCode == 27L || msg.keyCode == 0x10000001bL -> "escape"
                else -> null
            }
            if (shortcut != null) {
                acc.handleShortcut(shortcut)
            } else if (!hasModifier && msg.text.isNotEmpty() && msg.text.all { !it.isISOControl() }) {
                acc.injectText(msg.text)
            }
        }
    }

    private fun handleNavAction(action: String) {
        val acc = EclipseAccessibilityService.instance ?: return
        val nav = when (action) {
            "back" -> EclipseAccessibilityService.NavAction.BACK
            "home" -> EclipseAccessibilityService.NavAction.HOME
            "recents" -> EclipseAccessibilityService.NavAction.RECENTS
            "notifications" -> EclipseAccessibilityService.NavAction.NOTIFICATIONS
            "power_dialog" -> EclipseAccessibilityService.NavAction.POWER_DIALOG
            "lock_screen" -> EclipseAccessibilityService.NavAction.LOCK_SCREEN
            else -> return
        }
        acc.performNavigation(nav)
    }

    private fun parsePairedDevices(handle: Long): List<PairedDevice> {
        return runCatching {
            EclipseJson.codec.decodeFromString<List<PairedDevice>>(
                transport.listPairedDevices(handle)
            )
        }.getOrDefault(emptyList())
    }
}
