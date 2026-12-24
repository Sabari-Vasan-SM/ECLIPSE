package com.eclipse.android.service

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.view.Surface
import com.eclipse.android.MainActivity
import com.eclipse.android.R
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.nio.ByteBuffer

/**
 * ForegroundService (type mediaProjection) that captures the Android display using official
 * MediaProjection + VirtualDisplay + hardware MediaCodec (H.264/H.265) and emits Annex-B NAL frames.
 */
class ScreenCaptureService : Service() {

    enum class VideoCodec(val mimeType: String) {
        H264(MediaFormat.MIMETYPE_VIDEO_AVC),
        H265(MediaFormat.MIMETYPE_VIDEO_HEVC)
    }

    data class CaptureConfig(
        val width: Int = 1920,
        val height: Int = 1080,
        val dpi: Int = 320,
        val fps: Int = 60,
        val bitrateBps: Int = 6_000_000,
        val codec: VideoCodec = VideoCodec.H264
    )

    data class CaptureState(
        val isStreaming: Boolean = false,
        val width: Int = 0,
        val height: Int = 0,
        val fps: Int = 0,
        val bitrateBps: Int = 0,
        val codec: VideoCodec = VideoCodec.H264
    )

    fun interface NalFrameListener {
        fun onNalFrame(
            data: ByteArray,
            presentationTimeUs: Long,
            isKeyFrame: Boolean,
            isConfig: Boolean
        )
    }

    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var mediaCodec: MediaCodec? = null
    private var inputSurface: Surface? = null
    private var codecThread: HandlerThread? = null
    private var codecHandler: Handler? = null
    private val bitrateController = AdaptiveBitrateController()
    @Volatile
    private var cachedConfigNal: ByteArray? = null

    private val projectionCallback = object : MediaProjection.Callback() {
        override fun onStop() {
            stopCapture()
            stopSelf()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
                val resultData = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(EXTRA_RESULT_DATA)
                }
                if (resultCode != Activity.RESULT_OK || resultData == null) {
                    stopSelf()
                    return START_NOT_STICKY
                }

                val config = CaptureConfig(
                    width = intent.getIntExtra(EXTRA_WIDTH, 1920),
                    height = intent.getIntExtra(EXTRA_HEIGHT, 1080),
                    dpi = intent.getIntExtra(EXTRA_DPI, resources.displayMetrics.densityDpi),
                    fps = intent.getIntExtra(EXTRA_FPS, 60),
                    bitrateBps = intent.getIntExtra(EXTRA_BITRATE_BPS, 6_000_000),
                    codec = if (intent.getStringExtra(EXTRA_CODEC) == VideoCodec.H265.name) {
                        VideoCodec.H265
                    } else {
                        VideoCodec.H264
                    }
                )

                val notification = buildNotification()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }

                startCapture(resultCode, resultData, config)
            }

            ACTION_STOP -> {
                stopCapture()
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopCapture()
        if (instance === this) {
            instance = null
        }
        super.onDestroy()
    }

    private fun startCapture(resultCode: Int, resultData: Intent, config: CaptureConfig) {
        stopCapture()

        val projectionManager =
            getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val projection = projectionManager.getMediaProjection(resultCode, resultData) ?: run {
            stopSelf()
            return
        }

        val thread = HandlerThread("EclipseMediaCodec").apply { start() }
        val handler = Handler(thread.looper)
        codecThread = thread
        codecHandler = handler

        projection.registerCallback(projectionCallback, handler)
        mediaProjection = projection

        bitrateController.setBitrate(config.bitrateBps)

        val format = MediaFormat.createVideoFormat(config.codec.mimeType, config.width, config.height).apply {
            setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
            )
            setInteger(MediaFormat.KEY_BIT_RATE, bitrateController.currentBitrateBps)
            setInteger(MediaFormat.KEY_FRAME_RATE, config.fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            setInteger(
                MediaFormat.KEY_BITRATE_MODE,
                MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                setInteger(MediaFormat.KEY_OPERATING_RATE, config.fps)
                setInteger(MediaFormat.KEY_PRIORITY, 0) // Realtime priority
            }
        }

        val encoder = MediaCodec.createEncoderByType(config.codec.mimeType)
        encoder.setCallback(
            object : MediaCodec.Callback() {
                override fun onInputBufferAvailable(codec: MediaCodec, index: Int) = Unit

                override fun onOutputBufferAvailable(
                    codec: MediaCodec,
                    index: Int,
                    info: MediaCodec.BufferInfo
                ) {
                    try {
                        val buffer: ByteBuffer? = codec.getOutputBuffer(index)
                        if (buffer != null && info.size > 0) {
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            val nalBytes = ByteArray(info.size)
                            buffer.get(nalBytes)

                            val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                            val isKeyFrame = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                            if (isConfig) {
                                cachedConfigNal = nalBytes
                            }
                            val payload = if (isKeyFrame && !isConfig && cachedConfigNal != null) {
                                val cfg = cachedConfigNal!!
                                ByteArray(cfg.size + nalBytes.size).also { combined ->
                                    System.arraycopy(cfg, 0, combined, 0, cfg.size)
                                    System.arraycopy(nalBytes, 0, combined, cfg.size, nalBytes.size)
                                }
                            } else {
                                nalBytes
                            }
                            nalFrameListener?.onNalFrame(
                                data = payload,
                                presentationTimeUs = info.presentationTimeUs,
                                isKeyFrame = isKeyFrame,
                                isConfig = isConfig
                            )
                        }
                    } finally {
                        codec.releaseOutputBuffer(index, false)
                    }
                }

                override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) {
                    stopCapture()
                }

                override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) = Unit
            },
            handler
        )

        encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = encoder.createInputSurface()
        encoder.start()

        mediaCodec = encoder
        inputSurface = surface

        virtualDisplay = projection.createVirtualDisplay(
            "EclipseVirtualDisplay",
            config.width,
            config.height,
            config.dpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            surface,
            null,
            handler
        )

        _captureState.value = CaptureState(
            isStreaming = true,
            width = config.width,
            height = config.height,
            fps = config.fps,
            bitrateBps = bitrateController.currentBitrateBps,
            codec = config.codec
        )
    }

    fun updateBitrate(newBitrateBps: Int) {
        val clamped = bitrateController.setBitrate(newBitrateBps)
        val codec = mediaCodec ?: return
        val params = Bundle().apply {
            putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, clamped)
        }
        codec.setParameters(params)
        _captureState.value = _captureState.value.copy(bitrateBps = clamped)
    }

    fun onTransportFeedback(rttMs: Int, packetLossRatio: Float, queuedFrames: Int) {
        val target = bitrateController.onNetworkFeedback(rttMs, packetLossRatio, queuedFrames)
        if (target != _captureState.value.bitrateBps) {
            updateBitrate(target)
        }
    }

    fun requestKeyFrame() {
        val codec = mediaCodec ?: return
        val params = Bundle().apply {
            putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
        }
        codec.setParameters(params)
    }

    private fun stopCapture() {
        virtualDisplay?.release()
        virtualDisplay = null

        runCatching { mediaCodec?.stop() }
        runCatching { mediaCodec?.release() }
        mediaCodec = null

        inputSurface?.release()
        inputSurface = null

        mediaProjection?.unregisterCallback(projectionCallback)
        mediaProjection?.stop()
        mediaProjection = null

        codecThread?.quitSafely()
        codecThread = null
        codecHandler = null

        _captureState.value = CaptureState(isStreaming = false)
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID,
                getString(R.string.capture_notification_channel_name),
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = getString(R.string.capture_notification_channel_desc)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val openAppIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, ScreenCaptureService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        return builder
            .setContentTitle(getString(R.string.capture_notification_title))
            .setContentText(getString(R.string.capture_notification_text))
            .setSmallIcon(android.R.drawable.ic_menu_view)
            .setContentIntent(openAppIntent)
            .addAction(
                Notification.Action.Builder(
                    null,
                    getString(R.string.stop_streaming),
                    stopIntent
                ).build()
            )
            .setOngoing(true)
            .build()
    }

    companion object {
        const val ACTION_START = "com.eclipse.android.action.START_CAPTURE"
        const val ACTION_STOP = "com.eclipse.android.action.STOP_CAPTURE"

        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"
        const val EXTRA_WIDTH = "width"
        const val EXTRA_HEIGHT = "height"
        const val EXTRA_DPI = "dpi"
        const val EXTRA_FPS = "fps"
        const val EXTRA_BITRATE_BPS = "bitrate_bps"
        const val EXTRA_CODEC = "codec"

        private const val CHANNEL_ID = "eclipse_screen_capture"
        private const val NOTIFICATION_ID = 1001

        @Volatile
        var instance: ScreenCaptureService? = null
            private set

        @Volatile
        var nalFrameListener: NalFrameListener? = null

        private val _captureState = MutableStateFlow(CaptureState())
        val captureState: StateFlow<CaptureState> = _captureState.asStateFlow()

        fun startIntent(
            context: Context,
            resultCode: Int,
            resultData: Intent,
            config: CaptureConfig = CaptureConfig()
        ): Intent = Intent(context, ScreenCaptureService::class.java).apply {
            action = ACTION_START
            putExtra(EXTRA_RESULT_CODE, resultCode)
            putExtra(EXTRA_RESULT_DATA, resultData)
            putExtra(EXTRA_WIDTH, config.width)
            putExtra(EXTRA_HEIGHT, config.height)
            putExtra(EXTRA_DPI, config.dpi)
            putExtra(EXTRA_FPS, config.fps)
            putExtra(EXTRA_BITRATE_BPS, config.bitrateBps)
            putExtra(EXTRA_CODEC, config.codec.name)
        }

        fun stopIntent(context: Context): Intent =
            Intent(context, ScreenCaptureService::class.java).apply {
                action = ACTION_STOP
            }
    }
}
